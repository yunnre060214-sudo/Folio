import SwiftUI
import UIKit

enum ShelfLayout: String {
    case list, covers

    var alternate: Self { self == .list ? .covers : .list }
    var icon: String { self == .list ? "list.bullet" : "square.grid.2x2" }
    var title: String { self == .list ? "列表" : "封面" }
}

/// Keep the reader's return destination independent of live sort and scroll updates.
struct ShelfReturnLocation: Hashable {
    let anchorID: String?
    let openedBookID: String

    func target(in books: [Book]) -> String? {
        if let anchorID, books.contains(where: { $0.id == anchorID }) { return anchorID }
        return books.contains(where: { $0.id == openedBookID }) ? openedBookID : nil
    }
}

enum ShelfSort: String, CaseIterable {
    case recent, title, progress

    var label: String {
        switch self {
        case .recent: "最近阅读"
        case .title: "书名"
        case .progress: "阅读进度"
        }
    }

    var actionIcon: String {
        switch self {
        case .recent: "clock"
        case .title: "textformat"
        case .progress: "chart.bar.xaxis"
        }
    }

    func books(_ books: [Book], matching query: String) -> [Book] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return books.filter { book in
            term.isEmpty || book.title.localizedStandardContains(term) || book.author.localizedStandardContains(term)
        }.sorted { left, right in
            let leftPinned = left.pinned == true
            let rightPinned = right.pinned == true
            if leftPinned != rightPinned { return leftPinned }
            switch self {
            case .recent:
                if left.opened != right.opened { return left.opened > right.opened }
            case .progress:
                if left.progress != right.progress { return left.progress > right.progress }
            case .title:
                break
            }
            let nameOrder = left.title.localizedStandardCompare(right.title)
            return nameOrder == .orderedSame ? left.id < right.id : nameOrder == .orderedAscending
        }
    }
}

struct ShelfBookLabel: View {
    let book: Book
    let layout: ShelfLayout
    let coverURL: URL?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if layout == .list { row }
            else { cover }
        }
        .foregroundStyle(FolioColors.ink)
        .contentShape(Rectangle())
    }

    var progressLabel: String {
        let state = ShelfReadingState(book)
        if state == .savedPosition || (state == .reading && book.position > 0) {
            return state.label + " " + book.progress.formatted(.percent.precision(.fractionLength(0)))
        }
        return state.label
    }

    private var row: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(book.title)
                        .font(.system(.title3, design: .serif))
                        .lineLimit(2)
                    pin
                }
                Text([book.author, book.format.name].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(FolioColors.secondaryInk)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Text(progressLabel).font(.footnote.monospacedDigit()).multilineTextAlignment(.trailing)
                if book.position > 0 {
                    GeometryReader { proxy in
                        Capsule().fill(FolioColors.rule)
                            .overlay(alignment: .leading) {
                                Capsule().fill(FolioColors.ink).frame(width: proxy.size.width * book.progress)
                            }
                    }
                    .frame(width: 35, height: 2)
                    .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 17)
        .frame(minHeight: 75)
    }

    private var cover: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(0.73, contentMode: .fit)
                .overlay {
                    if let image {
                        GeometryReader { proxy in
                            Image(uiImage: image).resizable().scaledToFit()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .accessibilityHidden(true)
                        }
                    } else {
                        fallbackCover
                    }
                }
                .background(FolioColors.surface)
                .clipShape(.rect(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(FolioColors.rule) }
                .overlay(alignment: .topTrailing) {
                    if image != nil, book.pinned == true {
                        pin.padding(6).background(FolioColors.paper, in: Circle()).padding(5)
                    }
                }
            Text(book.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text([book.author, book.format.name].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(FolioColors.secondaryInk).lineLimit(1)
            Text(progressLabel).font(.caption.monospacedDigit()).lineLimit(2)
        }
        .task(id: coverURL) {
            image = nil
            guard let coverURL else { return }
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: coverURL) }.value
            guard !Task.isCancelled else { return }
            image = data.flatMap { UIImage(data: $0) }
        }
    }

    private var fallbackCover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Capsule().fill(FolioColors.ink.opacity(0.55)).frame(width: 15, height: 2).accessibilityHidden(true)
            Text(book.title)
                .font(.system(.headline, design: .serif, weight: .semibold))
                .lineLimit(4)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if !book.author.isEmpty { Text(book.author).font(.caption).lineLimit(1) }
                Spacer(minLength: 0)
                pin
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(11)
    }

    @ViewBuilder private var pin: some View {
        if book.pinned == true {
            Image(systemName: "pin.fill")
                .font(.caption2)
                .accessibilityHidden(true)
        }
    }
}

struct BookMetadataEditor: View {
    let save: (String, String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var author: String

    @State private var saveFailed = false
    init(book: Book, save: @escaping (String, String) -> Bool) {
        self.save = save
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("书名", text: $title)
                TextField("作者", text: $author)
                if saveFailed { Text("未保存，可重试。输入的内容仍在。").font(.footnote) }
            }
            .scrollContentBackground(.hidden)
            .background(FolioColors.paper)
            .folioPanelTitle("编辑书籍")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if save(cleanTitle, author.trimmingCharacters(in: .whitespacesAndNewlines)) { dismiss() }
                        else { saveFailed = true }
                    }
                    .disabled(cleanTitle.isEmpty)
                }
            }
        }
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct ShelfShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in onFinish() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
