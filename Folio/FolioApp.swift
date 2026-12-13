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
                .tint(FolioColors.accent)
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
    @Environment(\.dynamicTypeSize) private var typeSize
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
    @State private var actionBook: Book?
    @State private var deletingBook: Book?
    @State private var heroChapter = ""
    @State private var didOpenReview = false
    @State private var reopenImporter = false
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
    @AppStorage("folio.shelf.layout") private var layout = ShelfLayout.covers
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
        let books = sort.books(library.books, matching: showSearch ? query : "")
        let hero = continueBook
        return VStack(alignment: .leading, spacing: 0) {
            if showSearch {
                searchPage(books)
            } else {
                header
                if library.books.isEmpty {
                    emptyShelf
                } else {
                    bookCollection(books, hero: hero)
                        .id("shelf-main")
                }
            }
        }
        .task(id: hero.map { HeroLocation(id: $0.id, position: $0.position) }) {
            heroChapter = ""
            guard let hero, readingPath.isEmpty else { return }
            if let document = try? await library.document(hero.id), !Task.isCancelled {
                let index = document.chapters.lastIndex { $0.start <= hero.position } ?? 0
                if document.chapters.indices.contains(index) {
                    let chapter = document.chapters[index]
                    heroChapter = [chapter.number, chapter.title].filter { !$0.isEmpty }.joined(separator: "  ")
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
        .fullScreenCover(isPresented: $showSettings, onDismiss: presentPendingImports) {
            SettingsPanel().folioOptionHost()
        }
        .fullScreenCover(item: $editingBook, onDismiss: presentPendingImports) { book in
            BookMetadataEditor(book: book, coverURL: library.coverURL(for: book.id)) { title, author in
                let saved = library.change(book.id) {
                    $0.title = title
                    $0.author = author
                }
                if saved { editedTitle = title }
                return saved
            }
        }
        .fullScreenCover(item: $importRequest, onDismiss: finishImport) { request in
            ImportReview(request: request, finished: { importedBookToOpen = $0 }, reselect: { reopenImporter = true })
        }
        .sheet(item: $exportFile, onDismiss: presentPendingImports) { file in
            ShelfShareSheet(url: file.url) { exportFile = nil }
        }
        .folioModalOverlay(isPresented: Binding(get: { actionBook != nil }, set: { if !$0 { actionBook = nil } }),
                           title: "书籍操作") {
            if let book = actionBook { bookActions(book) }
        }
        .folioConfirmation(isPresented: Binding(get: { deletingBook != nil }, set: { if !$0 { deletingBook = nil } }),
                           title: "删除《\(deletingBook?.title ?? "")》？",
                           detail: "将同时删除这本书的阅读进度、书签、划线和笔记。删除后无法撤销。「文件」中的源文件不受影响。",
                           confirm: "删除书籍", confirmationTitleID: "删除书籍及其阅读记录？") { [deletingBook] in
            if let item = deletingBook, let current = library.book(item.id) { library.remove(current) }
        }
        .folioErrors(library)
        .onAppear {
            ReadingTrace.signposter.emitEvent("Shelf Appeared")
            presentPendingImports()
        }
        .task {
            guard !didAutoread else { return }
            didAutoread = true
            if runShelfReview() { return }
            if let book = library.book(activeBook) { open(book) }
            else { activeBook = "" }
        }
    }

    private struct HeroLocation: Equatable { let id: String; let position: Int }

    private var continueBook: Book? {
        if let lastReadBookID, let justOpened = library.book(lastReadBookID) { return justOpened }
        return library.books.lazy.filter {
            $0.readerOpened == true || $0.position > 0 || $0.chapterReadCoverage?.spans.isEmpty == false
        }.max { lhs, rhs in
            lhs.opened == rhs.opened ? lhs.id > rhs.id : lhs.opened < rhs.opened
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Folio")
                .font(library.editorialFaces.hasDisplay
                      ? .custom(EditorialFaces.Role.display.rawValue, size: 46, relativeTo: .largeTitle)
                      : .folioBrand(46, .medium))
                .tracking(-0.9)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("shelf.brand")
            Spacer(minLength: 2)
            if let book = continueBook, lastReadBookID == book.id {
                locateButton(book)
            }
            Button { beginSearch() } label: { shelfIcon("magnifyingglass") }
                .accessibilityLabel("搜索书架")
            Button { showSettings = true } label: { shelfIcon("gearshape") }
                .accessibilityLabel("阅读设置")
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-folio-test-import-review") {
                Button("样本") {
                    if let files = try? ReaderTestLibrary.importSamples() { enqueueImports(files) }
                }.accessibilityIdentifier("test.import")
            }
            #endif
            Button { showImporter = true } label: {
                shelfIcon("plus")
                    .foregroundStyle(FolioColors.onAccent)
                    .background(FolioColors.primaryFill, in: Circle())
            }
            .accessibilityLabel("导入书籍")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, FolioDesign.inset)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    private func shelfIcon(_ name: String, size: CGFloat = 19) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .regular))
            .frame(width: FolioDesign.tapTarget, height: FolioDesign.tapTarget)
            .contentShape(Rectangle())
    }

    private func locateButton(_ book: Book) -> some View {
        Button {
            searchFocused = false
            pendingLocateBookID = book.id
        } label: {
            shelfIcon("location", size: 16)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("定位刚才阅读的书")
        .accessibilityHint(book.title)
        .accessibilityIdentifier("shelf.locateLastRead")
    }

    private var emptyShelf: some View {
        ScrollView {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    Image("ShelfLandscape").resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                        .accessibilityHidden(true)
                }
                .aspectRatio(402.0 / 227.0, contentMode: .fit)
                .padding(.top, 69)
                Text("导入第一本书").font(.folioSerif(28, .black))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("review.B6")
                    .multilineTextAlignment(.center)
                    .padding(.top, 55)
                Text("从「文件」选取 TXT、EPUB、Markdown 或 ZIP，导入后即可离线阅读。")
                    .font(.folio(15))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .frame(maxWidth: 326)
                    .padding(.horizontal, FolioDesign.inset)
                    .padding(.top, 25)
                ShelfActionButton(title: "导入书籍") { showImporter = true }
                    .frame(maxWidth: 200)
                    .padding(.top, 54)
                    .padding(.bottom, 32)
            }
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func shelfControls(count: Int) -> some View {
        HStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("书架").font(.folioSerif(22, .semibold))
                Text(count.formatted()).font(.folioNumber(17, .medium))
                    .foregroundStyle(FolioColors.secondaryInk)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("书架有 \(count) 本书")
            .accessibilityIdentifier(FolioQA.isBoard("A1", "B1", "H6") ? "review.\(FolioQA.board ?? "")" : "shelf.count")
            Spacer(minLength: 0)
            Button(action: showSort) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 11) {
                        Text(sort.label).font(.folio(15)).foregroundStyle(FolioColors.secondaryInk).fixedSize()
                        shelfIcon("line.3.horizontal.decrease", size: 17)
                    }
                    shelfIcon("line.3.horizontal.decrease", size: 17)
                }
            }
            .accessibilityLabel("书架排序")
            .accessibilityValue(sort.label)
            Button {
                withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) { layout = layout.alternate }
            } label: {
                shelfIcon(layout == .covers ? "list.bullet.rectangle" : "square.grid.2x2", size: 18)
            }
            .accessibilityLabel("切换到\(layout.alternate.title)模式")
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
        .padding(.bottom, layout == .covers ? 11 : 4)
    }

    private func showSort() {
        options(title: "书架排序", cancelTitle: "完成", choices: ShelfSort.allCases.map { option in
            FolioChoice(title: option.label, icon: option.actionIcon, isSelected: sort == option) {
                sort = option
            }
        })
    }

    private func beginSearch(_ term: String = "", focus: Bool = true) {
        beforeShelfSearch = visibleShelfAnchor ?? shelfPosition
        focusNewSearch = focus
        query = term
        showSearch = true
    }

    private func exitSearch() {
        searchFocused = false
        focusNewSearch = false
        query = ""
        showSearch = false
        if let id = beforeShelfSearch {
            pendingShelfRestore = ShelfReturnLocation(anchorID: id, openedBookID: id)
        }
        beforeShelfSearch = nil
    }

    private func searchPage(_ books: [Book]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ShelfPanelHeader(title: "搜索书架", leadingIcon: "chevron.backward", leadingTitle: "返回书架",
                             back: exitSearch, actionTitle: "取消", action: exitSearch)
            searchField
            if books.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 29, weight: .light)).foregroundStyle(FolioColors.accent)
                            .frame(width: 74, height: 74)
                            .background(FolioColors.selection, in: Circle())
                            .accessibilityHidden(true)
                        Text("没有匹配的书籍").font(.folioSerif(22, .semibold))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("review.K1")
                            .padding(.top, 26)
                        Text("试试更短的书名，或输入作者名。")
                            .font(.folio(15)).foregroundStyle(FolioColors.secondaryInk)
                            .multilineTextAlignment(.center).padding(.top, 16)
                        ShelfActionButton(title: "清空搜索") { query = ""; searchFocused = false }
                            .frame(maxWidth: 192)
                            .padding(.top, 58)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, FolioDesign.inset)
                    .padding(.top, 90)
                    .padding(.bottom, 22)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                bookCollection(books, hero: nil)
                    .id("shelf-search")
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass").foregroundStyle(FolioColors.secondaryInk)
                .accessibilityHidden(true)
            TextField("搜索书名或作者", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .accessibilityIdentifier("shelf.search")
            if let lastReadBookID, let book = library.book(lastReadBookID),
               sort.books([book], matching: query).isEmpty == false {
                locateButton(book)
            }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12))
                        .foregroundStyle(FolioColors.secondaryInk)
                        .frame(width: FolioDesign.tapTarget, height: FolioDesign.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .font(.folio(16))
        .padding(.leading, 16)
        .frame(minHeight: 48)
        .background(FolioColors.surface, in: Capsule())
        .padding(.horizontal, FolioDesign.inset)
        .padding(.top, 26)
        .task {
            guard focusNewSearch else { return }
            focusNewSearch = false
            searchFocused = true
        }
    }

    private func bookCollection(_ books: [Book], hero: Book?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if showSearch {
                        HStack {
                            Text("找到 \(books.count) 本书")
                                .font(.folio(14, .medium))
                                .foregroundStyle(FolioColors.accent)
                                .accessibilityIdentifier("review.B2")
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 36)
                        .padding(.bottom, 22)
                    } else {
                        if let hero {
                            continueCard(hero)
                                .padding(.bottom, 15)
                        }
                        shelfControls(count: books.count)
                    }

                    if layout == .covers && !showSearch {
                        let columns = [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 142 : 99), spacing: 20)]
                        LazyVGrid(columns: columns, spacing: 17) {
                            ForEach(books) { book in bookButton(book).id(book.id) }
                        }
                        .scrollTargetLayout()
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(books) { book in
                                VStack(spacing: 0) {
                                    bookButton(book)
                                    if !showSearch { FolioDivider().padding(.leading, 66) }
                                }
                                .id(book.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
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
        let coverURL = library.coverURL(for: book.id)
        let label = ShelfBookLabel(book: book, layout: layout, coverURL: coverURL)
        let isList = layout == .list || showSearch
        return ZStack(alignment: isList ? .trailing : .bottomTrailing) {
            bookTapTarget(book, label: label)
            if !showSearch {
                Button { showBookActions(book) } label: {
                    shelfIcon("ellipsis", size: isList ? 19 : 14)
                        .foregroundStyle(FolioColors.secondaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("《\(book.title)》的书籍操作")
                .accessibilityIdentifier("shelf.bookActions.\(book.id)")
                .padding(.trailing, isList ? 0 : -8)
            }
        }
    }

    private func bookTapTarget(_ book: Book, label: ShelfBookLabel) -> some View {
        Group {
            if showSearch {
                ShelfBookSummary(title: book.title,
                                 subtitle: [book.author, book.position > 0 ? "读至 " + book.folioShelfStatus : book.folioShelfStatus]
                                    .filter { !$0.isEmpty }.joined(separator: "   ·   "),
                                 author: book.author, key: book.id, coverURL: library.coverURL(for: book.id)) {
                    ShelfBookChevron()
                }
                .padding(.bottom, 15)
            } else {
                label
            }
        }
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
        actionBook = book
    }

    private func bookActions(_ book: Book) -> some View {
        VStack(spacing: 0) {
            Button {
                actionBook = nil
                openFromShelf(book)
            } label: {
                ShelfBookSummary(title: book.title,
                                 subtitle: [book.author, book.format.name, book.folioShelfStatus]
                                    .filter { !$0.isEmpty }.joined(separator: "   ·   "),
                                 author: book.author, key: book.id, coverURL: library.coverURL(for: book.id)) {
                    ShelfBookChevron()
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            .padding(.bottom, 19)
            .accessibilityIdentifier("review.B4")
            shelfActionRow(book.pinned == true ? "取消置顶" : "置顶", icon: book.pinned == true ? "pin.slash" : "pin") {
                actionBook = nil
                library.change(book.id) { $0.pinned = $0.pinned == true ? nil : true }
            }
            shelfActionRow("编辑书籍", icon: "pencil") {
                actionBook = nil
                editingBook = library.book(book.id)
            }
            if let original = library.originalURL(for: book) {
                shelfActionRow("导出原文件", icon: "square.and.arrow.up", disclosure: false) {
                    actionBook = nil
                    exportFile = ShelfExport(url: original)
                }
            }
            shelfActionRow("删除书籍", icon: "trash", destructive: true) {
                actionBook = nil
                deletingBook = book
            }
        }
        .padding(.horizontal, FolioDesign.inset)
    }

    private func shelfActionRow(_ title: String, icon: String, disclosure: Bool = true,
                                destructive: Bool = false, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 15) {
                    Image(systemName: icon).font(.system(size: 17, weight: .regular))
                        .foregroundStyle(destructive ? FolioColors.destructive : FolioColors.secondaryInk)
                        .frame(width: 20).accessibilityHidden(true)
                    Text(title).font(.folio(16))
                    Spacer(minLength: 0)
                    if disclosure { ShelfBookChevron() }
                }
                .frame(minHeight: 58)
                .contentShape(Rectangle())
                .foregroundStyle(destructive ? FolioColors.destructive : FolioColors.ink)
            }
            .buttonStyle(.plain)
            FolioDivider()
        }
    }

    private func continueCard(_ book: Book) -> some View {
        Button {
            openFromShelf(book)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Spacer(minLength: 16)
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(book.title).font(.folioSerif(26, .bold)).lineLimit(2)
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(heroChapter.isEmpty ? ShelfReadingState(book).label : heroChapter)
                                .font(.folio(13, .medium)).lineLimit(1)
                            Text(book.progress.formatted(.percent.precision(.fractionLength(0))))
                                .font(.folioNumber(13, .medium))
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(ShelfCover.rgb(0x1B2928))
                        .frame(width: 40, height: 40)
                        .background(ShelfCover.rgb(0xFAF9F5), in: Circle())
                        .accessibilityHidden(true)
                }
                GeometryReader { geometry in
                    Capsule().fill(.white.opacity(0.36))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white).frame(width: geometry.size.width * book.progress)
                        }
                }
                .frame(height: 2)
                .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.bottom, 19)
            .frame(minHeight: typeSize.isAccessibilitySize ? 237 : 202)
            .background {
                GeometryReader { geometry in
                    Image("ShelfLandscape").resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }
                .overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.19),
                                           .init(color: ShelfCover.rgb(0x101918).opacity(0.92), location: 1.0)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
            .clipShape(.rect(cornerRadius: 15))
            .contentShape(.rect(cornerRadius: 15))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("继续阅读《\(book.title)》")
        .accessibilityValue([heroChapter, book.folioShelfStatus].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityIdentifier("shelf.continue")
        .accessibilityAction(named: Text("定位刚才阅读的书")) {
            pendingLocateBookID = book.id
        }

    }

    private func runShelfReview() -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        guard !didOpenReview, let board = FolioQA.board else { return false }
        didOpenReview = true
        switch board {
        case "A1", "B1", "B6": return true
        case "H6": library.setInterfaceAppearance(.dark)
        case "H1", "H3", "H4", "H5", "G5", "G6", "J4", "J5", "K5", "L2": showSettings = true
        case "B2": beginSearch("海风", focus: false)
        case "K1": beginSearch("潮汐", focus: false)
        case "B3": showSort()
        case "B4":
            if let book = library.book(FolioReviewFixtures.primaryBookID) { showBookActions(book) }
        case "B5": editingBook = library.book(FolioReviewFixtures.primaryBookID)
        case "J1": deletingBook = library.book(FolioReviewFixtures.primaryBookID)
        case "C1", "C2", "C3", "C4", "C5", "C6", "J2":
            if let files = try? ReaderTestLibrary.reviewImportFiles(board: board) { enqueueImports(files) }
        default: return false
        }
        return true
        #else
        return false
        #endif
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
        actionBook = nil
        deletingBook = nil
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
        else if reopenImporter { showImporter = true }
        reopenImporter = false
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
