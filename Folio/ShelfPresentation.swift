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
    case recent, title, progress, author

    var label: String {
        switch self {
        case .recent: "最近阅读"
        case .title: "书名"
        case .progress: "阅读进度"
        case .author: "作者"
        }
    }

    var actionIcon: String {
        switch self {
        case .recent: "clock"
        case .title: "book"
        case .progress: "gauge.with.dots.needle.33percent"
        case .author: "pencil"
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
            case .author:
                if left.author.isEmpty != right.author.isEmpty { return !left.author.isEmpty }
                let order = left.author.localizedStandardCompare(right.author)
                if order != .orderedSame { return order == .orderedAscending }
            case .title:
                break
            }
            let nameOrder = left.title.localizedStandardCompare(right.title)
            return nameOrder == .orderedSame ? left.id < right.id : nameOrder == .orderedAscending
        }
    }
}

extension Book {
    var folioShelfStatus: String {
        switch ShelfReadingState(self) {
        case .fullyRead: return "已读"
        case .unopened, .noRecord: return "未读"
        case .reading, .savedPosition, .reachedEnd:
            if position > 0 { return progress.formatted(.percent.precision(.fractionLength(0))) }
            return ShelfReadingState(self).label
        case .opened:
            if position > 0 { return progress.formatted(.percent.precision(.fractionLength(0))) }
            return "已打开"
        }
    }
}

/// Original EPUB covers remain dynamic. Text-only books get a small, deterministic
/// typographic cover derived from their own metadata, never a bundled sample cover.
struct ShelfCover: View {
    let title: String
    var author = ""
    var key = ""
    var coverURL: URL? = nil
    var imageData: Data? = nil
    var pinned = false
    @State private var image: UIImage?

    private var palette: (Color, Color) {
        let swatches: [(UInt32, UInt32)] = [
            (0x2E5350, 0xD5E3D5), (0x304762, 0xE0E8F1), (0x8A4A34, 0xF4DEBD),
            (0x36513D, 0xE3EACE), (0x263B55, 0xECD2A0), (0x854E4B, 0xF2DDCF)
        ]
        let seed = (key.isEmpty ? title : key).utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
        let pair = swatches[seed % swatches.count]
        return (Self.rgb(pair.0), Self.rgb(pair.1))
    }

    static func rgb(_ v: UInt32) -> Color {
        Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }

    var body: some View {
        GeometryReader { geometry in
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            } else {
                let w = geometry.size.width
                let h = geometry.size.height
                let inset = max(5, w * 0.12)
                let (base, ink) = palette
                ZStack(alignment: .topLeading) {
                    base
                    RoundedRectangle(cornerRadius: 2).strokeBorder(ink.opacity(0.28), lineWidth: 0.6)
                        .padding(inset * 0.67)
                    VStack(alignment: .leading, spacing: h * 0.05) {
                        Rectangle().fill(ink).frame(width: w * 0.18, height: 1)
                        Text(title).font(.system(size: max(7, w * 0.15), weight: .semibold, design: .serif))
                            .lineLimit(4).minimumScaleFactor(0.65)
                        Spacer(minLength: 0)
                        if !author.isEmpty {
                            Text(author).font(.system(size: max(6, w * 0.10)))
                                .lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                    .foregroundStyle(ink)
                    .padding(inset)
                }
            }
        }
        .overlay(alignment: .leading) {
            HStack(spacing: 0.5) {
                Rectangle().fill(.black.opacity(0.19)).frame(width: 1.5)
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1)
            }.padding(.leading, 3)
        }
        .overlay(alignment: .topTrailing) {
            if pinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(FolioColors.ink)
                    .padding(5)
                    .background(FolioColors.paper, in: Circle())
                    .padding(5)
            }
        }
        .clipShape(.rect(cornerRadius: 5))
        .shadow(color: .black.opacity(0.14), radius: 4, x: 1, y: 2)
        .accessibilityHidden(true)
        .task(id: coverURL) {
            image = nil
            if let imageData { image = UIImage(data: imageData); return }
            guard let coverURL else { return }
            let bitmap = await Task.detached(priority: .utility) { try? Data(contentsOf: coverURL, options: .mappedIfSafe) }.value
            guard !Task.isCancelled else { return }
            image = bitmap.flatMap { UIImage(data: $0) }
        }
        .onChange(of: imageData) { _, data in
            if let data { image = UIImage(data: data) }
            else if coverURL == nil { image = nil }
        }
    }
}

struct ShelfBookLabel: View {
    let book: Book
    let layout: ShelfLayout
    let coverURL: URL?

    private var cover: ShelfCover {
        ShelfCover(title: book.title, author: book.author, key: book.id, coverURL: coverURL, pinned: book.pinned == true)
    }

    var progressLabel: String {
        let state = ShelfReadingState(book)
        if book.position > 0 && state != .fullyRead {
            return state.label + " " + book.progress.formatted(.percent.precision(.fractionLength(0)))
        }
        return state.label
    }

    var body: some View {
        Group {
            if layout == .list {
                HStack(spacing: 17) {
                    cover.frame(width: 50, height: 70)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(book.title).font(.folio(17, .medium)).lineLimit(2)
                        Text([book.author, book.folioShelfStatus].filter { !$0.isEmpty }.joined(separator: "   ·   "))
                            .font(.folio(13))
                            .foregroundStyle(FolioColors.secondaryInk)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7.5)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    cover.aspectRatio(106.0 / 148.0, contentMode: .fit)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(book.title).font(.folio(15, .medium)).lineLimit(1)
                        Text(book.folioShelfStatus).font(.folioNumber(12))
                            .foregroundStyle(FolioColors.secondaryInk).lineLimit(1)
                    }
                    .padding(.trailing, 27)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .foregroundStyle(FolioColors.ink)
        .contentShape(Rectangle())
    }
}

/// Search, import and book operations use one compact title-and-cover row.
struct ShelfBookSummary<Trailing: View>: View {
    let title: String
    var subtitle = ""
    var author = ""
    var key = ""
    var coverURL: URL? = nil
    var imageData: Data? = nil
    var coverWidth: CGFloat = 55
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 18) {
            ShelfCover(title: title, author: author, key: key, coverURL: coverURL, imageData: imageData)
                .frame(width: coverWidth, height: coverWidth * 1.40)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.folioSerif(18, .bold))
                    .foregroundStyle(FolioColors.ink)
                    .lineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.folio(14))
                        .foregroundStyle(FolioColors.secondaryInk)
                        .lineLimit(3)
                }
            }
            Spacer(minLength: 4)
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct ShelfBookChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(FolioColors.secondaryInk)
            .padding(.horizontal, 8)
            .accessibilityHidden(true)
    }
}

struct ShelfPanelHeader: View {
    let title: String
    let leadingIcon: String
    let leadingTitle: String
    let back: () -> Void
    let actionTitle: String
    let action: () -> Void
    var enabled = true

    var body: some View {
        FolioPaperTopBar(title: title,
                         back: leadingIcon == "chevron.backward" || leadingIcon == "chevron.left",
                         closeLabel: leadingTitle, leadingIcon: leadingIcon, close: back) {
            FolioPaperTopAction(title: actionTitle, action: action)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.4)
        }
    }
}

struct ShelfActionButton: View {
    let title: String
    var kind: Kind = .primary
    let action: () -> Void

    enum Kind { case primary, secondary, destructive }

    var body: some View {
        switch kind {
        case .primary:
            Button(title, action: action).buttonStyle(FolioPrimaryButtonStyle())
        case .secondary:
            Button(title, action: action).buttonStyle(FolioSecondaryButtonStyle())
        case .destructive:
            Button(title, action: action).buttonStyle(FolioPrimaryButtonStyle(destructive: true))
        }
    }
}

struct BookMetadataEditor: View {
    let book: Book
    let coverURL: URL?
    let save: (String, String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var author: String
    @State private var saveFailed = false

    init(book: Book, coverURL: URL?, save: @escaping (String, String) -> Bool) {
        self.book = book
        self.coverURL = coverURL
        self.save = save
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
    }

    var body: some View {
        VStack(spacing: 0) {
            ShelfPanelHeader(title: "编辑书籍", leadingIcon: "chevron.backward", leadingTitle: "取消",
                             back: { dismiss() }, actionTitle: "保存", action: commit, enabled: !cleanTitle.isEmpty)
                .accessibilityIdentifier("review.B5")
            ScrollView {
                VStack(alignment: .leading, spacing: 31) {
                    ShelfCover(title: book.title, author: book.author, key: book.id, coverURL: coverURL)
                        .frame(width: 106, height: 148)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 51)
                        .padding(.bottom, 18)
                    field("书名", text: $title)
                    field("作者", text: $author)
                    Text("修改书架上显示的书名和作者，原文件保持不变。")
                        .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    if saveFailed {
                        Text("未保存，可重试。输入的内容仍在。")
                            .font(.folio(14)).foregroundStyle(FolioColors.destructive)
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.bottom, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ShelfActionButton(title: "保存", action: commit)
                    .disabled(cleanTitle.isEmpty)
                    .opacity(cleanTitle.isEmpty ? 0.45 : 1)
                    .padding(.horizontal, FolioDesign.inset)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
                    .background(FolioColors.paper)
            }
        }
        .background(FolioColors.paper.ignoresSafeArea())
        .foregroundStyle(FolioColors.ink)
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(label).font(.folio(14, .medium)).foregroundStyle(FolioColors.secondaryInk)
            TextField(label, text: text)
                .font(.folio(16))
                .padding(.horizontal, 15)
                .padding(.vertical, 14)
                .frame(minHeight: 56)
                .background(FolioColors.panel, in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(FolioColors.rule) }
                .accessibilityLabel(label)
        }
    }

    private func commit() {
        guard !cleanTitle.isEmpty else { return }
        if save(cleanTitle, author.trimmingCharacters(in: .whitespacesAndNewlines)) { dismiss() }
        else { saveFailed = true }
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
