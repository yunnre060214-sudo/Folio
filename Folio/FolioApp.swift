import SwiftUI
import UniformTypeIdentifiers

@main
struct FolioApp: App {
    @StateObject private var library = Library()

    var body: some Scene {
        WindowGroup {
            Shelf()
                .environmentObject(library)
                .tint(FolioColors.ink)
                .preferredColorScheme(library.settings.paper == .dark ? .dark : .light)
        }
    }
}

enum FolioColors {
    static let ink = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .white : .black
    })
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : .white
    })
    static let toggle = Color(red: 0.00, green: 0.39, blue: 0.91)
}

private struct ReadingSession: Identifiable {
    let book: Book
    let document: BookDocument
    let preview: Bool
    var id: String { book.id }
}

struct Shelf: View {
    @EnvironmentObject private var library: Library
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var busy = false
    @State private var session: ReadingSession?
    @State private var pendingDelete: Book?
    @State private var didAutoread = false
    @AppStorage("folio.activeBook") private var activeBook = ""

    private var sorted: [Book] { library.books.sorted { $0.opened > $1.opened } }
    private let types: [UTType] = [.plainText, .epub, UTType(filenameExtension: "md") ?? .text,
                                   UTType(filenameExtension: "markdown") ?? .text]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Folio")
                    .font(.system(size: 49, weight: .regular, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 21, weight: .regular))
                        .frame(width: 45, height: 45)
                }
                .accessibilityLabel("阅读设置")
                Button { showImporter = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 23, weight: .regular))
                        .frame(width: 44, height: 45)
                }
                .accessibilityLabel("导入书籍")
                .disabled(busy)
            }
            .foregroundStyle(Color.primary)
            .padding(.top, 23)
            .padding(.bottom, 26)
            .padding(.horizontal, 28)
            if sorted.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Button("导入书籍") { showImporter = true }
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 13)
                        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                        .disabled(busy)
                    Text("TXT、EPUB、Markdown")
                        .font(.footnote)
                        .foregroundStyle(FolioColors.ink)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, 30)
                .padding(.bottom, 72)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(sorted) { book in
                            Button { open(book) } label: { shelfRow(book) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("删除书籍") { pendingDelete = book }
                                }
                            Divider().overlay(Color.primary.opacity(0.04))
                        }
                    }
                    .padding(.horizontal, 29)
                }
            }
        }
        .background(FolioColors.paper.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if busy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在导入").font(.footnote)
                }
                .padding(12)
                .background(FolioColors.paper, in: RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 12)
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: types, allowsMultipleSelection: true, onCompletion: importBooks)
        .sheet(isPresented: $showSettings) { SettingsPanel() }
        .fullScreenCover(item: $session, onDismiss: { activeBook = "" }) { session in
            Reader(book: session.book, document: session.document, preview: session.preview)
                .environmentObject(library)
        }
        .confirmationDialog("删除书籍及其阅读记录？", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { item in
            Button("删除《\(item.title)》") { library.remove(item) }
        }
        .folioErrors(library)
        .task {
            guard !didAutoread else { return }
            didAutoread = true
            if let book = library.book(activeBook) { open(book) }
        }
    }

    private func shelfRow(_ book: Book) -> some View {
        HStack(alignment: .center, spacing: 15) {
            VStack(alignment: .leading, spacing: 8) {
                Text(book.title)
                    .font(.system(size: 22, weight: .regular, design: .serif))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text([book.author, book.format.name].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(FolioColors.ink)
            }
            Spacer(minLength: 12)
            Text(book.progress.formatted(.percent.precision(.fractionLength(0))))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(FolioColors.ink)
                .accessibilityLabel("阅读进度 \(book.progress.formatted(.percent))")
        }
        .padding(.vertical, 19)
        .contentShape(Rectangle())
    }

    private func open(_ book: Book, preview: Bool = false) {
        do {
            let document = try library.document(book.id)
            guard !document.chapters.isEmpty else { throw ImportError.empty }
            activeBook = book.id
            library.change(book.id) { $0.opened = .now }
            session = ReadingSession(book: book, document: document, preview: preview)
        } catch { library.error = error.localizedDescription }
    }

    private func importBooks(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { library.error = error.localizedDescription }
        case .success(let urls):
            guard !urls.isEmpty else { return }
            busy = true
            Task { @MainActor in
                var imported: Book?
                var isNew = false
                var errors: [String] = []
                for url in urls {
                    do {
                        let item = try await Task.detached(priority: .userInitiated) { try BookLoader.load(url) }.value
                        isNew = library.book(item.book.id) == nil
                        imported = try library.add(item)
                    } catch { errors.append("\(url.lastPathComponent)  \(error.localizedDescription)") }
                }
                busy = false
                if let imported, urls.count == 1 { open(imported, preview: isNew && imported.format == .txt) }
                if !errors.isEmpty { library.error = errors.joined(separator: "\n") }
            }
        }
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
