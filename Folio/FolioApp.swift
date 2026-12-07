import SwiftUI
import UniformTypeIdentifiers

@main
struct FolioApp: App {
    @StateObject private var library = FolioApp.makeLibrary()

    @MainActor private static func makeLibrary() -> Library {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-folio-test-reader") {
            return ReaderTestLibrary.make()
        }
        #endif
        return Library()
    }
    @MainActor private static var shelfDefaults: UserDefaults {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-folio-test-reader") {
            return ReaderTestLibrary.shelfDefaults
        }
        #endif
        return .standard
    }
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Shelf()
                .defaultAppStorage(Self.shelfDefaults)
                .folioOptionHost()
                .environmentObject(library)
                .tint(FolioColors.ink)
                .folioInterfaceAppearance(library.appearance.interface)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { library.flushOnBackground() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    library.discardReadingCache()
                }
        }
    }
}

private struct ReadingSession: Hashable {
    let book: Book
    let content: ReadingContent
    let pagination: PaginationCache
    let preview: Bool
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.book.id == rhs.book.id }

    func hash(into hasher: inout Hasher) { hasher.combine(book.id) }
}

struct Shelf: View {
    @EnvironmentObject private var library: Library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.folioOptions) private var options
    @FocusState private var searchFocused: Bool
    @ScaledMetric(relativeTo: .body) private var coverWidth = 103.0
    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkSize = 42.0
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var showSearch = false
    @State private var focusNewSearch = false
    @State private var query = ""
    @State private var importRequest: ImportRequest?
    @State private var pendingImportFiles: [ImportFileAccess] = []
    @State private var importedBookToOpen: Book?
    @State private var readingPath: [ReadingSession] = []
    @State private var exportFile: ShelfExport?
    @State private var editingBook: Book?
    @State private var didAutoread = false
    @State private var openingBook = false
    @State private var openTask: Task<Void, Never>?
    @State private var shelfPosition: String?
    @State private var visibleShelfAnchor: String?
    @State private var returnLocation: ShelfReturnLocation?
    @State private var pendingShelfRestore: ShelfReturnLocation?
    @State private var lastReadBookID: String?
    @State private var pendingLocateBookID: String?
    @State private var beforeShelfSearch: String?
    @State private var editedTitle: String?
    @AccessibilityFocusState private var focusedBookID: String?
    @AppStorage("folio.activeBook") private var activeBook = ""
    @AppStorage("folio.shelf.layout") private var layout = ShelfLayout.list
    @AppStorage("folio.shelf.sort") private var sort = ShelfSort.recent

    private struct ShelfExport: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct VisibleShelfBooks: PreferenceKey {
        static let defaultValue: Set<String> = []
        static func reduce(value: inout Set<String>, nextValue: () -> Set<String>) {
            value.formUnion(nextValue())
        }
    }

    private let types: [UTType] = [.plainText, .epub, .zip, UTType(filenameExtension: "md") ?? .text,
                                   UTType(filenameExtension: "markdown") ?? .text]

    var body: some View {
        NavigationStack(path: $readingPath) {
            shelf
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: ReadingSession.self) { session in
                    Reader(book: session.book, content: session.content, cache: session.pagination, preview: session.preview)
                        .toolbar(.hidden, for: .navigationBar)
                        .onDisappear {
                            if readingPath.isEmpty { presentPendingImports() }
                        }
                }
        }
        .onChange(of: readingPath.isEmpty) { _, returned in
            guard returned else { return }
            activeBook = ""
            pendingShelfRestore = returnLocation
            returnLocation = nil
            presentPendingImports()
        }
        .overlay(alignment: .top) {
            if !readingPath.isEmpty && !pendingImportFiles.isEmpty {
                Text("已接收文件，返回书架即可预览导入")
                    .font(.footnote).padding(8).background(FolioColors.paper)
                    .allowsHitTesting(false)
            }
        }
        .onOpenURL { enqueueImports([$0]) }
    }

    private var shelf: some View {
        let books = sort.books(library.books, matching: query)
        return VStack(alignment: .leading, spacing: 0) {
            header(lastReadBook: books.first(where: { $0.id == lastReadBookID }))
            if library.books.isEmpty {
                emptyShelf
            } else {
                shelfControls(count: books.count)
                if showSearch { searchField.transition(.opacity) }
                FolioDivider()
                    .padding(.horizontal, FolioDesign.inset)
                if books.isEmpty {
                    shelfPlaceholder("没有匹配的书籍", icon: "magnifyingglass", action: "清空搜索", detail: "可用书名或作者搜索；清空后返回完整书架。") {
                        query = ""
                        searchFocused = false
                    }
                } else {
                    bookCollection(books)
                }
            }
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let editedTitle, !openingBook {
                Text("已保存《\(editedTitle)》")
                    .font(.footnote).lineLimit(2).padding(10)
                    .background(FolioColors.paper, in: RoundedRectangle(cornerRadius: 6))
                    .allowsHitTesting(false)
                    .task(id: editedTitle) {
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { self.editedTitle = nil }
                    }
            } else if openingBook {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("正在打开").font(.footnote)
                    Button("取消", action: cancelOpening)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(FolioColors.toggle)
                        .frame(minHeight: FolioDesign.tapTarget)
                }
                .padding(.horizontal, 16)
                .background(FolioColors.paper, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
                .overlay { RoundedRectangle(cornerRadius: FolioDesign.controlRadius).strokeBorder(FolioColors.rule) }
                .padding(.bottom, 12)
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: types, allowsMultipleSelection: true, onCompletion: importBooks)
        .sheet(isPresented: $showSettings, onDismiss: presentPendingImports) {
            SettingsPanel().folioOptionHost()
        }
        .sheet(item: $editingBook, onDismiss: presentPendingImports) { book in
            BookMetadataEditor(book: book) { title, author in
                let saved = library.change(book.id) {
                    $0.title = title
                    $0.author = author
                }
                if saved { editedTitle = title }
                return saved
            }
        }
        .sheet(item: $importRequest, onDismiss: finishImport) { request in
            ImportReview(request: request) { importedBookToOpen = $0 }
        }
        .sheet(item: $exportFile, onDismiss: presentPendingImports) { file in
            ShelfShareSheet(url: file.url) { exportFile = nil }
        }
        .folioErrors(library)
        .onAppear {
            ReadingTrace.signposter.emitEvent("Shelf Appeared")
            presentPendingImports()
        }
        .task {
            guard !didAutoread else { return }
            didAutoread = true
            if let book = library.book(activeBook) { open(book) }
            else { activeBook = "" }
        }
    }

    private func header(lastReadBook: Book?) -> some View {
        HStack(spacing: 4) {
            Text("Folio")
                .font(Font(library.editorialFaces.font(.display, size: min(wordmarkSize, 64))))
                .tracking(-1)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shelf.brand")
            Spacer()
            if let book = lastReadBook, !openingBook {
                Button {
                    searchFocused = false
                    pendingLocateBookID = book.id
                } label: { FolioIcon("location") }
                .accessibilityLabel("定位刚才阅读的书")
                .accessibilityHint(book.title)
                .accessibilityIdentifier("shelf.locateLastRead")
            }
            Button { showSettings = true } label: { FolioIcon("gearshape") }
                .accessibilityLabel("阅读设置")
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-folio-test-import-review") {
                Button("样本") {
                    if let files = try? ReaderTestLibrary.importSamples() { enqueueImports(files) }
                }.accessibilityIdentifier("test.import")
            }
            #endif
            Button { showImporter = true } label: { FolioIcon("plus") }
                .accessibilityLabel("导入书籍")
        }
        .buttonStyle(.plain)
        .padding(.leading, FolioDesign.inset)
        .padding(.trailing, FolioDesign.inset - 8)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var emptyShelf: some View {
        shelfPlaceholder("书架为空", icon: "books.vertical", action: "导入书籍", detail: "TXT、EPUB、Markdown、ZIP") {
            showImporter = true
        }
    }

    private func shelfPlaceholder(_ title: String, icon: String, action: String, detail: String? = nil,
                                  perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon).font(.system(size: 32, weight: .light)).accessibilityHidden(true)
            Text(title).font(.title2.weight(.medium)).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.footnote) }
            Button(action: perform) {
                Text(action)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: FolioDesign.tapTarget)
                    .foregroundStyle(FolioColors.paper)
                    .background(FolioColors.ink, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, FolioDesign.inset)
        .padding(.bottom, 76)
    }

    private func shelfControls(count: Int) -> some View {
        HStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(showSearch ? "搜索结果" : "书架").font(.headline)
                Text("\(count) 本").font(.footnote.monospacedDigit())
                    .foregroundStyle(FolioColors.secondaryInk)
            }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(showSearch ? "找到 \(count) 本书" : "书架有 \(count) 本书")
            Spacer()
            Button {
                if showSearch {
                    searchFocused = false
                    query = ""
                    if let id = beforeShelfSearch {
                        pendingShelfRestore = ShelfReturnLocation(anchorID: id, openedBookID: id)
                    }
                    beforeShelfSearch = nil
                } else { beforeShelfSearch = visibleShelfAnchor ?? shelfPosition }
                focusNewSearch = !showSearch
                withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) { showSearch.toggle() }
            } label: {
                FolioIcon(showSearch ? "xmark" : "magnifyingglass")
            }
            .accessibilityLabel(showSearch ? "关闭书架搜索" : "搜索书架")
            Button {
                searchFocused = false
                withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) { layout = layout.alternate }
            } label: {
                FolioIcon(layout.alternate.icon)
            }
            .accessibilityLabel("切换到\(layout.alternate.title)模式")
            Button {
                searchFocused = false
                options(title: "书架排序", choices: ShelfSort.allCases.map { option in
                    FolioChoice(title: option.label, icon: option.actionIcon, isSelected: sort == option) {
                        sort = option
                    }
                })
            } label: {
                FolioIcon("arrow.up.arrow.down")
            }
            .accessibilityLabel("书架排序")
            .accessibilityValue(sort.label)
        }
        .buttonStyle(.plain)
        .padding(.leading, FolioDesign.inset)
        .padding(.trailing, FolioDesign.inset - 8)
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("搜索书名或作者", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .accessibilityIdentifier("shelf.search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: FolioDesign.tapTarget, height: FolioDesign.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .font(.callout)
        .padding(.leading, 12)
        .frame(minHeight: FolioDesign.tapTarget)
        .background(FolioColors.surface, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
        .padding(.horizontal, FolioDesign.inset)
        .padding(.bottom, 9)
        .task {
            guard focusNewSearch else { return }
            focusNewSearch = false
            searchFocused = true
        }
    }

    private func bookCollection(_ books: [Book]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                if layout == .covers {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: coverWidth, maximum: max(165, coverWidth)), spacing: 12)], spacing: 18) {
                        ForEach(books) { book in bookButton(book).id(book.id) }
                    }
                    .scrollTargetLayout()
                    .padding(.top, 16)
                    .transition(.opacity)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(books) { book in
                            VStack(spacing: 0) {
                                bookButton(book)
                                FolioDivider()
                            }
                            .id(book.id)
                        }
                    }
                    .scrollTargetLayout()
                    .transition(.opacity)
                }
            }
            .scrollPosition(id: $shelfPosition, anchor: .top)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.horizontal, FolioDesign.inset, for: .scrollContent)
            .contentMargins(.bottom, 20, for: .scrollContent)
            .onPreferenceChange(VisibleShelfBooks.self) { visible in
                // A grid's reported scroll-position ID may be any member of the top row.
                // Capture its leading fully visible book before a sort change can reflow the row.
                visibleShelfAnchor = books.first(where: { visible.contains($0.id) })?.id
            }
            .task(id: pendingShelfRestore) {
                guard let restore = pendingShelfRestore, readingPath.isEmpty else { return }
                await Task.yield()
                guard !Task.isCancelled, pendingShelfRestore == restore else { return }
                pendingShelfRestore = nil
                guard let id = restore.target(in: books) else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { proxy.scrollTo(id, anchor: .top) }
                // Avoid having VoiceOver scroll away from the restored viewport.
                if id == restore.openedBookID { focusedBookID = id }
            }
            .onChange(of: pendingLocateBookID) { _, id in
                guard let id else { return }
                pendingLocateBookID = nil
                guard books.contains(where: { $0.id == id }) else { return }
                withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) {
                    proxy.scrollTo(id, anchor: .center)
                }
                focusedBookID = id
            }
        }
    }

    private func bookButton(_ book: Book) -> some View {
        let coverURL = layout == .covers && book.format == .epub ? library.coverURL(for: book.id) : nil
        let label = ShelfBookLabel(book: book, layout: layout, coverURL: coverURL)
        // Separate tap and long press so releasing after a long press never opens the book.
        return label
            .contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.45, maximumDistance: 12)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        switch result {
                        case .first(true): showBookActions(book)
                        case .first(false): break
                        case .second: openFromShelf(book)
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(book.title)
            .accessibilityValue([book.author, book.format.name, label.progressLabel, book.pinned == true ? "已置顶" : ""]
                .filter { !$0.isEmpty }.joined(separator: "，"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openFromShelf(book) }
            .accessibilityAction(named: Text("书籍操作")) { showBookActions(book) }
            .accessibilityFocused($focusedBookID, equals: book.id)
            .accessibilityIdentifier("shelf.book.\(book.id)")
            .background {
                GeometryReader { geometry in
                    let bounds = geometry.bounds(of: .scrollView)
                    let visible = bounds.map { $0.minY <= 0.5 && $0.maxY >= geometry.size.height - 0.5 } ?? false
                    Color.clear.preference(key: VisibleShelfBooks.self, value: visible ? [book.id] : [])
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }

    private func openFromShelf(_ book: Book) {
        let anchor = visibleShelfAnchor ?? shelfPosition
        searchFocused = false
        open(book, shelfAnchor: anchor)
    }

    private func showBookActions(_ item: Book) {
        guard readingPath.isEmpty, let book = library.book(item.id) else { return }
        searchFocused = false
        if openingBook { cancelOpening() }
        var choices = [
            FolioChoice(title: book.pinned == true ? "取消置顶" : "置顶",
                        icon: book.pinned == true ? "pin.slash" : "pin") {
                library.change(book.id) { $0.pinned = $0.pinned == true ? nil : true }
            },
            FolioChoice(title: "编辑书籍", icon: "pencil") {
                editingBook = library.book(book.id)
            }
        ]
        if let original = library.originalURL(for: book) {
            choices.append(FolioChoice(title: "导出原文件", icon: "square.and.arrow.up") {
                exportFile = ShelfExport(url: original)
            })
        }
        choices.append(FolioChoice(title: "删除书籍", icon: "trash", isDestructive: true) {
            options(title: "删除书籍及其阅读记录？", detail: "《\(book.title)》的本机副本、导入原件、进度和批注会一并删除。「文件」中的源文件不受影响。", choices: [
                FolioChoice(title: "删除书籍", icon: "trash", isDestructive: true) {
                    guard let current = library.book(book.id) else { return }
                    library.remove(current)
                }
            ])
        })
        options(title: "书籍操作", detail: book.title, choices: choices)
    }

    private func open(_ book: Book, preview: Bool = false, shelfAnchor: String? = nil) {
        guard readingPath.isEmpty, importRequest == nil, pendingImportFiles.isEmpty else { return }
        ReadingTrace.signposter.emitEvent("Open Book Requested")
        openTask?.cancel()
        openingBook = true
        openTask = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    openingBook = false
                    openTask = nil
                }
            }
            do {
                let reading = try await library.readingContent(book.id)
                guard !Task.isCancelled, let current = library.book(book.id) else { return }
                guard !reading.content.document.chapters.isEmpty else { throw ImportError.empty }
                returnLocation = ShelfReturnLocation(anchorID: shelfAnchor ?? visibleShelfAnchor ?? shelfPosition,
                                                    openedBookID: current.id)
                lastReadBookID = current.id
                activeBook = current.id
                library.recordReading(current.id, opened: .now)
                readingPath.append(ReadingSession(book: current, content: reading.content,
                                                  pagination: reading.pagination, preview: preview))
            } catch {
                if !Task.isCancelled {
                    if activeBook == book.id { activeBook = "" }
                    library.error = "无法打开《\(book.title)》。\(error.localizedDescription)"
                }
            }
        }
    }

    private func cancelOpening() {
        openTask?.cancel()
        openTask = nil
        openingBook = false
        activeBook = ""
    }

    private func importBooks(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { library.error = error.localizedDescription }
        case .success(let urls): enqueueImports(urls)
        }
    }

    private func enqueueImports(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL).map(ImportFileAccess.init)
        guard !files.isEmpty else { return }
        pendingImportFiles += files
        options.dismiss()
        cancelOpening()
        if !readingPath.isEmpty { return }
        if showSettings { showSettings = false }
        else if editingBook != nil { editingBook = nil }
        else if exportFile != nil { exportFile = nil }
        else { presentPendingImports() }
    }

    private func presentPendingImports() {
        guard readingPath.isEmpty, importRequest == nil, !pendingImportFiles.isEmpty else { return }
        importRequest = ImportRequest(files: pendingImportFiles)
        pendingImportFiles = []
    }

    private func finishImport() {
        if !pendingImportFiles.isEmpty { presentPendingImports() }
        else if let book = importedBookToOpen { open(book) }
        importedBookToOpen = nil
    }

}

extension View {
    func folioErrors(_ library: Library) -> some View {
        alert("Folio", isPresented: Binding(
            get: { library.error != nil }, set: { if !$0 { library.error = nil } }
        )) {
            Button("好", role: .cancel) { library.error = nil }
        } message: {
            Text(library.error ?? "")
        }
    }
}
