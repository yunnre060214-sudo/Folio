import SwiftUI
import UIKit

struct DirectoryPanel: View {
    var book: Book? = nil
    let chapters: [Chapter]
    let current: Int
    let revision: Int
    let coverage: ChapterReadCoverage?
    let sourceLength: Int
    let editable: Bool
    let rescanText: String?
    let go: (Int) -> Void
    let update: ([Chapter]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.folioOptions) private var options
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var focusedChapter: Int?
    @ScaledMetric(relativeTo: .body) private var directoryRowHeight: CGFloat = 53
    @State private var query = DirectoryReviewInput.chapterTerm
    @State private var renameIndex: Int?
    @State private var mergeIndex: Int?
    @State private var chapterTitle = ""
    @State private var error: String?
    @State private var matches: [Int] = []
    @State private var completedSearch: SearchRequest?
    @State private var maintenance: Maintenance?
    @State private var locateRequest = 0
    @State private var fieldGeneration = 0
    @State private var volumeHeading = "全部章节"

    private struct SearchRequest: Hashable {
        let term: String
        let revision: Int
    }

    private struct DirectoryPosition: Hashable {
        let chapter: Int
        let revision: Int
    }

    private enum Maintenance: String, Identifiable {
        case rescan, rename
        static var initial: Self? { FolioQA.isBoard("E2", "E3", "L6") ? .rescan : (FolioQA.isBoard("E4") ? .rename : nil) }
        var id: Self { self }
    }

    var body: some View {
        let search = SearchRequest(term: query.trimmingCharacters(in: .whitespacesAndNewlines), revision: revision)
        let searching = !search.term.isEmpty
        let filtered = DirectoryIndices(chapters: chapters, matches: completedSearch == search ? matches : [])
        VStack(spacing: 0) {
            FolioPaperTopBar(title: "目录", back: searching && completedSearch == search && filtered.isEmpty, close: { dismiss() }) {
                if searching && completedSearch == search && filtered.isEmpty {
                    FolioPaperTopAction(title: "清空", action: clearSearch)
                } else if editable {
                    FolioPaperTopAction(title: "管理", action: manageDirectory)
                        .accessibilityLabel("目录管理")
                }
            }
            CommittedSearchField(prompt: "搜索章节", text: query, clearLabel: "清空并返回目录", changed: { query = $0 })
                .id(fieldGeneration)
                .frame(height: 48)
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 18)
                .fixedSize(horizontal: false, vertical: true)
            if !searching || !filtered.isEmpty {
                HStack {
                    Text(searching ? "找到 \(filtered.count) 章" : volumeHeading)
                        .font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
                        .directoryReview(FolioQA.isBoard("D1") && searching, "D1")
                        .directoryReview(FolioQA.isBoard("A4") && !searching, "A4")
                    Spacer(minLength: 12)
                    if chapters.indices.contains(current) {
                        Button("定位当前章") {
                            if searching { clearSearch() }
                            locateRequest += 1
                        }
                        .buttonStyle(.plain)
                        .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("directory.locateCurrent")
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 18)
            }
            ZStack {
                // Keep the unfiltered list mounted with its native scroll position.
                GeometryReader { viewport in
                    ScrollViewReader { proxy in
                        directoryList(DirectoryIndices(chapters: chapters, matches: nil))
                            .task(id: DirectoryPosition(chapter: current, revision: revision)) {
                                guard chapters.indices.contains(current) else { return }
                                await Task.yield()
                                guard !Task.isCancelled else { return }
                                var transaction = Transaction()
                                transaction.disablesAnimations = true
                                let visibleRows = max(1, Int(viewport.size.height / (directoryRowHeight + 4)))
                                let contextRows = min(4, max(0, visibleRows - 2))
                                let firstRow = max(0, current - contextRows)
                                withTransaction(transaction) { proxy.scrollTo(chapters[firstRow].start, anchor: .top) }
                            }
                            .onChange(of: locateRequest) { _, _ in
                                guard chapters.indices.contains(current) else { return }
                                withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) {
                                    proxy.scrollTo(chapters[current].start, anchor: .center)
                                }
                                focusedChapter = current
                            }
                    }
                }
                .opacity(searching ? 0 : 1)
                .accessibilityHidden(searching)
                .allowsHitTesting(!searching)

                if searching {
                    if !filtered.isEmpty { directoryList(filtered) }
                    else if completedSearch == search {
                        DirectoryEmptyState(title: "没有匹配的章节", detail: "缩短关键词，或清空搜索查看全部目录。",
                                            icon: "toc", actionTitle: "清空搜索", topInset: 108, actionGap: 48, action: clearSearch)
                            .directoryReview(FolioQA.isBoard("M4"), "M4")
                    } else { ProgressView().accessibilityLabel("正在查找章节") }
                }
            }
            .padding(.top, searching && filtered.isEmpty ? 0 : 8)
        }
        .background(FolioColors.paper.ignoresSafeArea())
        .foregroundStyle(FolioColors.ink)
        .task(id: DirectoryPosition(chapter: current, revision: revision)) {
            guard chapters.indices.contains(current) else { return }
            let titles = chapters
            let stop = current
            let worker = Task.detached(priority: .utility) {
                titles[...stop].last(where: { DirectoryRole($0) == .volume })?.displayTitle ?? "全部章节"
            }
            let volume = await worker.value
            if !Task.isCancelled { volumeHeading = volume }
        }
        .task(id: search) {
            guard searching else { return }
            let titles = chapters
            let worker = Task.detached(priority: .userInitiated) {
                Chapter.matchingIndices(in: titles, query: search.term)
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            matches = result; completedSearch = search
        }
        .fullScreenCover(item: $maintenance) { operation in
            Group {
                switch operation {
                case .rescan:
                    if let rescanText {
                        ChapterRescanPanel(text: rescanText, save: update, book: book, chapterCount: chapters.count)
                    }
                case .rename:
                    ChapterBatchEditPanel(chapters: chapters, save: update, anchor: current)
                }
            }
            .folioOptionHost()
        }
        .folioModalOverlay(isPresented: Binding(
            get: { renameIndex != nil }, set: { if !$0 { renameIndex = nil } }
        ), title: "修改章节标题", closeTitle: "取消") {
            VStack(alignment: .leading, spacing: 12) {
                Text("章节标题").font(.folio(13)).foregroundStyle(FolioColors.secondaryInk).padding(.top, 14)
                TextField("章节标题", text: $chapterTitle)
                    .font(.folio(15))
                    .padding(.horizontal, 15).padding(.vertical, 17)
                    .background(FolioColors.panel, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(FolioColors.rule) }
                Text("标题将在目录和阅读页同步更新。")
                    .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk).padding(.top, 13)
                Button("保存", action: applyRename)
                    .buttonStyle(FolioPrimaryButtonStyle())
                    .disabled(chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .padding(.top, 39)
            }
            .padding(.bottom, 5)
            .padding(.horizontal, FolioDesign.inset)
            .directoryReview(FolioQA.isBoard("E5"), "E5")
        }
        .folioConfirmation(isPresented: Binding(
            get: { mergeIndex != nil }, set: { if !$0 { mergeIndex = nil } }
        ), title: "并入上一章？", detail: mergeMessage, confirm: "合并章节") {
            guard let index = mergeIndex, index > 0, chapters.indices.contains(index) else { return }
            var updated = chapters
            updated.remove(at: index)
            persist(updated)
        }
        .folioNotice("无法保存目录", message: $error)
        .task {
            await Task.yield()
            let following = min(current + 1, chapters.count - 1)
            if FolioQA.isBoard("E1") { manageDirectory() }
            else if FolioQA.isBoard("L3"), chapters.indices.contains(following) { chapterActions(following) }
            else if FolioQA.isBoard("E5"), chapters.indices.contains(following) { beginRename(following) }
            else if FolioQA.isBoard("E6"), following > 0 { mergeIndex = following }
            else { maintenance = Maintenance.initial }
        }
    }

    private var mergeMessage: String {
        guard let index = mergeIndex, index > 0, chapters.indices.contains(index) else { return "" }
        let incoming = chapters[index]
        let previous = chapters[index - 1]
        return "「\(incoming.openingTitle.isEmpty ? incoming.displayTitle : incoming.openingTitle)」的正文将接到「\(previous.openingTitle.isEmpty ? previous.displayTitle : previous.openingTitle)」末尾，目录中将减少一个章节。"
    }

    private func clearSearch() { query = ""; fieldGeneration += 1 }

    private func manageDirectory() {
        var actions: [FolioChoice] = []
        if rescanText != nil {
            actions.append(FolioChoice(title: "重新识别目录", icon: "refresh", showsDisclosure: true) { maintenance = .rescan })
        }
        actions.append(FolioChoice(title: "批量改名", icon: "edit", showsDisclosure: true) { maintenance = .rename })
        options(title: "目录管理", cancelTitle: "关闭", choices: actions)
    }

    private func chapterActions(_ index: Int) {
        var choices = [FolioChoice(title: "修改标题", icon: "edit", showsDisclosure: true) { beginRename(index) }]
        if index > 0 {
            choices.append(FolioChoice(title: "并入上一章", icon: "undo", isDestructive: true, showsDisclosure: true) {
                mergeIndex = index
            })
        }
        options(title: "编辑此章", detail: chapters[index].displayTitle, cancelTitle: "取消", choices: choices)
    }

    private func beginRename(_ index: Int) {
        chapterTitle = chapters[index].displayTitle
        renameIndex = index
    }

    private func applyRename() {
        guard let index = renameIndex, chapters.indices.contains(index),
              let revised = ChapterReviewTitle.rename(chapters[index], to: chapterTitle) else { return }
        renameIndex = nil
        var updated = chapters
        updated[index] = revised
        persist(updated)
    }

    private func persist(_ updated: [Chapter]) {
        do { try update(updated) } catch { self.error = error.localizedDescription }
    }

    private func directoryList(_ rows: DirectoryIndices) -> some View {
        List(rows) { row in directoryRow(row) }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(FolioColors.paper)
    }

    private func directoryRow(_ row: DirectoryIndices.Row) -> some View {
        let index = row.index
        let start = row.id
        let chapter = chapters[index]
        let end = index + 1 < chapters.count ? chapters[index + 1].start : sourceLength
        let span = ChapterReadCoverage.Span(start: start, end: end)
        let read = coverage?.contains(span) == true
        let partial = !read && coverage?.overlaps(span) == true
        let role = DirectoryRole(chapter)
        let selected = index == current
        let color = selected ? FolioColors.accent : (read ? FolioColors.readInk : FolioColors.ink)
        let ordinal = ChapterReport.ordinal(chapter.number)
        return HStack(spacing: 0) {
            Button { go(index) } label: {
                HStack(spacing: 14) {
                    if let ordinal {
                        Text(ordinal.formatted(.number.grouping(.never).precision(.integerLength(2...))))
                            .font(.folioNumber(16, .semibold))
                            .frame(minWidth: 31, alignment: .leading)
                    }
                    Text(ordinal == nil || chapter.openingTitle.isEmpty ? chapter.displayTitle : chapter.openingTitle)
                        .font(.folio(17, selected || role == .volume ? .semibold : .regular))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if selected || read || partial {
                        FolioSymbol(selected ? "book" : (read ? "check" : "circle.lefthalf.filled"),
                                    size: selected ? 23 : (read ? 19 : 13))
                            .frame(width: 28)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, editable && !selected && !read && !partial ? 0 : 12)
                .frame(maxWidth: .infinity, minHeight: directoryRowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chapter.displayTitle)
            .accessibilityValue(read ? "已阅读" : (partial ? "部分已读" : "无已读记录"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(selected ? "当前阅读章节" : "")
            .accessibilityFocused($focusedChapter, equals: index)
            .accessibilityIdentifier("directory.chapter.\(index)")
            .modifier(DirectoryRowLongPress(editable: editable, edit: { chapterActions(index) }, activate: { go(index) }))
            .accessibilityAction(named: Text("编辑此章")) { if editable { chapterActions(index) } }

            if editable && !selected && !read && !partial {
                Button { chapterActions(index) } label: {
                    FolioSymbol("more", size: 19)
                        .foregroundStyle(FolioColors.secondaryInk)
                        .frame(width: 53, height: directoryRowHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("编辑此章")
            }
        }
        .foregroundStyle(color)
        .background(selected ? FolioColors.selection : .clear, in: RoundedRectangle(cornerRadius: 10))
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

}

struct SearchPanel: View {
    let document: BookDocument
    let jump: (SearchHit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var request = Request(query: DirectoryReviewInput.bookTerm, offset: 0)
    @State private var sections: [ResultSection] = []
    @State private var resultCount = 0
    @State private var showingAllLoadedHits = false
    private struct ResultSection: Identifiable {
        let id: Int
        var hits: [NumberedHit]
    }
    private struct NumberedHit: Identifiable {
        let ordinal: Int
        let hit: SearchHit
        var id: Int { hit.id }
    }
    @State private var nextOffset: Int?
    @State private var busy = false

    private struct Request: Hashable {
        let query: String
        let offset: Int

        var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    var body: some View {
        let current = request
        VStack(spacing: 0) {
            FolioPaperTopBar(title: "全文搜索", closeLabel: "返回正文", close: { dismiss() }) {
                FolioPaperTopAction(title: "关闭", action: { dismiss() })
            }
            CommittedSearchField(prompt: "搜索当前书籍", text: current.query, clearLabel: "清空全文搜索", changed: updateQuery)
                .frame(height: 48)
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 21)

            if sections.isEmpty {
                if busy || (!current.term.isEmpty && finishedQuery != current.term) {
                    ProgressView().accessibilityLabel("正在查找正文")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if current.term.isEmpty {
                    PaperPanelStatus(title: "输入关键词", detail: "在本书正文中查找字词或句子。")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    DirectoryEmptyState(title: "没有匹配的内容", detail: "请检查标点和空格，或换个关键词。",
                                        icon: "search", actionTitle: "重新搜索", topInset: 96, actionGap: 48, action: { updateQuery("") })
                        .directoryReview(FolioQA.isBoard("K2"), "K2")
                }
            } else {
                Text("\(sections.count) 章中有 \(resultCount) 处匹配")
                    .font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, FolioDesign.inset)
                    .padding(.top, 28)
                    .padding(.bottom, 5)
                    .directoryReview(FolioQA.isBoard("D2"), "D2")

                List {
                    ForEach(sections) { section in
                        Section {
                            ForEach(visibleHits(section)) { entry in
                                let hit = entry.hit
                                Button { jump(hit) } label: {
                                    HStack(spacing: 12) {
                                        excerpt(hit, bodyStart: document.chapters[section.id].bodyStart).font(.folio(15)).foregroundStyle(FolioColors.secondaryInk).lineLimit(4)
                                        Spacer(minLength: 8)
                                        FolioSymbol("right", size: 19)
                                            .foregroundStyle(FolioColors.secondaryInk).accessibilityHidden(true)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("search.hit.\(hit.offset)")
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(FolioColors.rule)
                                .listRowInsets(EdgeInsets(top: 6, leading: FolioDesign.inset, bottom: 6, trailing: FolioDesign.inset))
                            }
                        } header: {
                            Text(document.chapters[section.id].displayTitle)
                                .font(.folioSerif(18, .semibold)).foregroundStyle(FolioColors.ink)
                                .textCase(nil)
                                .padding(.top, section.id == sections.first?.id ? 3 : 10)
                                .padding(.bottom, 6)
                        }
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListHeaderHeight, 0)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)

                if busy {
                    ProgressView().frame(maxWidth: .infinity).padding(12)
                } else if hasCollapsedHits || nextOffset != nil {
                    Button("加载更多结果") {
                        if hasCollapsedHits {
                            showingAllLoadedHits = true
                        } else if let nextOffset {
                            busy = true
                            request = Request(query: current.query, offset: nextOffset)
                        }
                    }
                    .buttonStyle(FolioSecondaryButtonStyle())
                    .padding(.horizontal, FolioDesign.inset)
                    .padding(.vertical, 10)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FolioColors.paper.ignoresSafeArea())
        .foregroundStyle(FolioColors.ink)
        .task(id: current) { await load(current) }
    }

    @State private var finishedQuery: String?

    private var hasCollapsedHits: Bool {
        !showingAllLoadedHits && sections.contains { visibleHits($0).count < $0.hits.count }
    }

    private func visibleHits(_ section: ResultSection) -> [NumberedHit] {
        guard !showingAllLoadedHits else { return section.hits }
        guard document.chapters.indices.contains(section.id) else { return [] }
        let bodyStart = document.chapters[section.id].bodyStart
        let bodyHits = section.hits.filter { $0.hit.offset >= bodyStart }
        let pool = bodyHits.isEmpty ? section.hits : bodyHits
        return Array(pool.prefix(section.id == sections.first?.id ? 2 : 1))
    }

    private func updateQuery(_ query: String) {
        guard query != request.query else { return }
        ReadingTrace.signposter.emitEvent("Search Input Committed")
        let updated = Request(query: query, offset: 0)
        request = updated
        sections = []
        showingAllLoadedHits = false
        resultCount = 0
        nextOffset = nil
        finishedQuery = nil
        busy = !updated.term.isEmpty
    }

    private func load(_ search: Request) async {
        guard !search.term.isEmpty else { return }
        if search.offset == 0 {
            do { try await Task.sleep(for: .milliseconds(140)) }
            catch { return }
        }
        let target = document
        let query = search.term
        let worker = Task.detached(priority: .userInitiated) { target.searchPage(for: query, from: search.offset) }
        let page = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, request == search else { return }
        for hit in page.hits {
            let chapter = target.index(containing: hit.offset)
            guard target.chapters.indices.contains(chapter) else { continue }
            if sections.last?.id != chapter {
                sections.append(ResultSection(id: chapter, hits: []))
            }
            let last = sections.count - 1
            resultCount += 1
            sections[last].hits.append(NumberedHit(ordinal: resultCount, hit: hit))
        }
        nextOffset = page.nextOffset
        finishedQuery = query
        busy = false
        if search.offset == 0 {
            ReadingTrace.signposter.emitEvent("First Search Results Published", "\(page.hits.count) hits")
        }
    }

    private func excerpt(_ hit: SearchHit, bodyStart: Int) -> Text {
        let original = hit.excerpt as NSString
        let terminals = CharacterSet(charactersIn: "。！？!?")
        var lower = 0
        var upper = original.length
        if !showingAllLoadedHits {
            // The group header already displays the chapter title. For a body hit,
            // skip the heading when it happens to be in the canonical context window.
            if hit.offset >= bodyStart {
                lower = max(0, hit.match.location - (hit.offset - bodyStart))
            }
            let before = original.rangeOfCharacter(from: terminals, options: [.backwards],
                range: NSRange(location: lower, length: hit.match.location - lower))
            if before.location != NSNotFound { lower = NSMaxRange(before) }
            let after = original.rangeOfCharacter(from: terminals, options: [],
                range: NSRange(location: NSMaxRange(hit.match), length: original.length - NSMaxRange(hit.match)))
            if after.location != NSNotFound {
                upper = NSMaxRange(after)
                if upper < original.length, [0x300D, 0x300F, 0x201D].contains(Int(original.character(at: upper))) { upper += 1 }
            }
            // Keep canonical UTF-16 navigation unchanged; normalize only the presentation excerpt.
            while lower < hit.match.location,
                  [0x20, 0x2026, 0x3000].contains(Int(original.character(at: lower))) { lower += 1 }
        }
        let snippet = original.substring(with: NSRange(location: lower, length: upper - lower))
        var value = AttributedString(snippet)
        let match = NSRange(location: hit.match.location - lower, length: hit.match.length)
        if let range = Range(match, in: snippet),
           let start = AttributedString.Index(range.lowerBound, within: value),
           let end = AttributedString.Index(range.upperBound, within: value) {
            value[start..<end].foregroundColor = FolioColors.warning
        }
        return Text(value)
    }
}

private struct CommittedSearchField: View {
    let prompt: String
    let text: String
    let clearLabel: String
    let changed: (String) -> Void

    var body: some View {
        HStack(spacing: 5) {
            FolioSymbol("search", size: 24)
                .foregroundStyle(FolioColors.secondaryInk)
                .padding(.leading, 14)
            NativeCommittedSearchField(prompt: prompt, text: text, changed: changed)
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
            if !text.isEmpty {
                Button { changed("") } label: {
                    FolioSymbol("close", size: 19)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(FolioColors.secondaryInk)
                .accessibilityLabel(clearLabel)
                .padding(.trailing, 4)
            }
        }
        .frame(height: 48)
        .background(FolioColors.searchFill, in: Capsule())
    }
}

/// The SwiftUI capsule already owns both ornaments. A standalone search field
/// keeps text, marked input, placeholder and caret in a single native rectangle,
/// without relying on the private leading icon width of a particular UISearchBar.
final class FolioSearchInput: UISearchTextField {
    func applySearchStyle(prompt: String) {
        font = UIFontMetrics(forTextStyle: .body).scaledFont(for: FolioTypeface.interfaceText(size: 16))
        adjustsFontForContentSizeCategory = true
        textColor = UIColor(FolioColors.ink)
        attributedPlaceholder = NSAttributedString(
            string: prompt, attributes: [.foregroundColor: UIColor(FolioColors.muted)]
        )
        accessibilityLabel = prompt
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: min(4, bounds.width / 2), dy: 0) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { textRect(forBounds: bounds) }
    override func placeholderRect(forBounds bounds: CGRect) -> CGRect { textRect(forBounds: bounds) }
}

private struct NativeCommittedSearchField: UIViewRepresentable {
    let prompt: String
    let text: String
    let changed: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed) }

    func makeUIView(context: Context) -> FolioSearchInput {
        let field = FolioSearchInput(frame: .zero)
        field.applySearchStyle(prompt: prompt)
        field.accessibilityTraits.insert(.searchField)
        field.autocapitalizationType = .none
        field.returnKeyType = .search
        field.text = text
        field.delegate = context.coordinator
        field.backgroundColor = .clear
        field.borderStyle = .none
        field.leftView = nil
        field.leftViewMode = .never
        field.clearButtonMode = .never
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.edited(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: FolioSearchInput, context: Context) {
        context.coordinator.changed = changed
        if field.markedTextRange == nil, field.text != text { field.text = text }
    }

    final class Coordinator: NSObject, UISearchTextFieldDelegate {
        var changed: (String) -> Void
        init(changed: @escaping (String) -> Void) { self.changed = changed }

        @objc func edited(_ field: UITextField) {
            if field.markedTextRange == nil { changed(field.text ?? "") }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.unmarkText()
            edited(field)
            field.resignFirstResponder()
            return true
        }
    }
}

private struct DirectoryRowLongPress: ViewModifier {
    let editable: Bool
    let edit: () -> Void
    let activate: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if editable {
            content.highPriorityGesture(LongPressGesture(minimumDuration: 0.45, maximumDistance: 10)
                .exclusively(before: TapGesture()).onEnded { result in
                    switch result {
                    case .first(true): edit()
                    case .first(false): break
                    case .second: activate()
                    }
                })
        } else { content }
    }
}

private enum DirectoryReviewInput {
    static var chapterTerm: String {
        #if DEBUG && targetEnvironment(simulator)
        return FolioQA.isBoard("D1") ? "渡口" : (FolioQA.isBoard("M4") ? "钟楼" : "")
        #else
        return ""
        #endif
    }
    static var bookTerm: String {
        #if DEBUG && targetEnvironment(simulator)
        return FolioQA.isBoard("D2") ? "渡口" : (FolioQA.isBoard("K2") ? "老船长" : "")
        #else
        return ""
        #endif
    }
}
