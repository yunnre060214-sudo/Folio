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
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Shelf()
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
    @FocusState private var searchFocused: Bool
    @ScaledMetric(relativeTo: .body) private var coverWidth = 103.0
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var showSearch = false
    @State private var query = ""
    @State private var importRequest: ImportRequest?
    @State private var pendingImportFiles: [ImportFileAccess] = []
    @State private var importedBookToOpen: Book?
    @State private var readingPath: [ReadingSession] = []
    @State private var pendingDelete: Book?
    @State private var editingBook: Book?
    @State private var didAutoread = false
    @State private var openingBook = false
    @State private var openTask: Task<Void, Never>?
    @State private var shelfPosition: String?
    @AppStorage("folio.activeBook") private var activeBook = ""
    @AppStorage("folio.shelf.layout") private var layout = ShelfLayout.list
    @AppStorage("folio.shelf.sort") private var sort = ShelfSort.recent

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
            if returned { activeBook = "" }
        }
        .onOpenURL { enqueueImports([$0]) }
    }

    private var shelf: some View {
        let books = sort.books(library.books, matching: query)
        return VStack(alignment: .leading, spacing: 0) {
            header
            if library.books.isEmpty {
                emptyShelf
            } else {
                shelfControls(count: books.count)
                if showSearch { searchField.transition(.opacity) }
                Rectangle().fill(FolioColors.rule).frame(height: 1)
                    .padding(.horizontal, FolioDesign.inset)
                    .accessibilityHidden(true)
                if books.isEmpty {
                    shelfPlaceholder("没有匹配的书籍", icon: "magnifyingglass", action: "清空搜索") {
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
            if openingBook {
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
        .sheet(isPresented: $showSettings, onDismiss: presentPendingImports) { SettingsPanel() }
        .sheet(item: $editingBook, onDismiss: presentPendingImports) { book in
            BookMetadataEditor(book: book) { title, author in
                library.change(book.id) {
                    $0.title = title
                    $0.author = author
                }
            }
        }
        .sheet(item: $importRequest, onDismiss: finishImport) { request in
            ImportReview(request: request) { importedBookToOpen = $0 }
        }
        .confirmationDialog("删除书籍及其阅读记录？", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { item in
            Button("删除《\(item.title)》") { library.remove(item) }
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

    private var header: some View {
        HStack(spacing: 4) {
            Text("Folio")
                .font(.system(.largeTitle, design: .serif, weight: .regular))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { showSettings = true } label: { FolioIcon("gearshape") }
                .accessibilityLabel("阅读设置")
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
            Text("\(count) 本").font(.footnote.monospacedDigit())
                .accessibilityLabel(showSearch ? "找到 \(count) 本书" : "书架有 \(count) 本书")
            Spacer()
            Button {
                if showSearch {
                    searchFocused = false
                    query = ""
                }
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
            Menu {
                Picker("排序", selection: $sort) {
                    ForEach(ShelfSort.allCases, id: \.self) { option in Text(option.label).tag(option) }
                }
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
        .task { searchFocused = true }
    }

    private func bookCollection(_ books: [Book]) -> some View {
        ScrollView {
            if layout == .covers {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: coverWidth, maximum: max(165, coverWidth)), spacing: 12)], spacing: 18) {
                    ForEach(books) { book in bookButton(book) }
                }
                .scrollTargetLayout()
                .padding(.top, 16)
                .transition(.opacity)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(books) { book in
                        bookButton(book)
                        Rectangle().fill(FolioColors.rule).frame(height: 1)
                            .accessibilityHidden(true)
                    }
                }
                .scrollTargetLayout()
                .transition(.opacity)
            }
        }
        .scrollPosition(id: $shelfPosition)
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.horizontal, FolioDesign.inset, for: .scrollContent)
        .contentMargins(.bottom, 20, for: .scrollContent)
    }

    private func bookButton(_ book: Book) -> some View {
        let coverURL = layout == .covers && book.format == .epub ? library.coverURL(for: book.id) : nil
        let label = ShelfBookLabel(book: book, layout: layout, coverURL: coverURL)
        return Button {
            searchFocused = false
            open(book)
        } label: { label }
        .buttonStyle(.plain)
        .accessibilityLabel(book.title)
        .accessibilityValue([book.author, book.format.name, label.progressLabel, book.pinned == true ? "已置顶" : ""]
            .filter { !$0.isEmpty }.joined(separator: "，"))
        .contextMenu {
            Button(book.pinned == true ? "取消置顶" : "置顶") {
                library.change(book.id) { $0.pinned = $0.pinned == true ? nil : true }
            }
            Button("编辑书籍") { editingBook = book }
            if let original = library.originalURL(for: book) {
                ShareLink(item: original) { Label("导出原文件", systemImage: "square.and.arrow.up") }
            }
            Button("删除书籍") { pendingDelete = book }
        }
        .id(book.id)
    }

    private func open(_ book: Book, preview: Bool = false) {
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
        cancelOpening()
        if !readingPath.isEmpty { readingPath.removeAll() }
        else if showSettings { showSettings = false }
        else if editingBook != nil { editingBook = nil }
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
