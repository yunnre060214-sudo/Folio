import SwiftUI
import UniformTypeIdentifiers

struct SettingsPanel: View {
    var fromReader = false
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: FolioDesign.panelSpacing) {
                    ReadingNavigationControls()
                    SettingsGroup(title: "阅读背景", detail: "只改变正文纸色，应用于所有书籍。选定纸色后，切换界面外观不会改变它。") {
                        ReadingPaperPicker(selection: Binding(
                            get: { library.appearance.reading },
                            set: library.setReadingAppearance
                        ))
                    }
                    SettingsGroup(title: "外观", detail: "改变书架和菜单的颜色。只有阅读背景选了「跟随外观」，纸色才会一起变化。") {
                        SettingsChoice(title: "界面外观", values: AppearanceSettings.Interface.allCases, selection: Binding(
                            get: { library.appearance.interface },
                            set: library.setInterfaceAppearance
                        ), label: \.title)
                    }
                    if !fromReader {
                        SettingsGroup(title: "排版", detail: "使用独立排版的书不受影响。读书时可在正文底部的「排版」中边调整边预览。") {
                            NavigationLink {
                                DefaultTypographyPage(initial: library.settings)
                            } label: {
                                SettingsRowLabel(title: "通用排版", value: "\(library.settings.size.formatted()) pt",
                                                 disclosure: "chevron.right")
                            }
                        }
                        SettingsGroup(title: "关于") {
                            NavigationLink {
                                ReleaseInformation()
                            } label: {
                                SettingsRowLabel(title: "版本与更新",
                                                 value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                                                 disclosure: "chevron.right")
                            }
                        }
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.vertical, 16)
            }
            .buttonStyle(.plain)
            .foregroundStyle(FolioColors.ink)
            .background(FolioColors.paper)
            .folioPanelTitle(fromReader ? "阅读偏好" : "阅读设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .folioInterfaceAppearance(library.appearance.interface)
    }
}

private struct ReadingPaperPicker: View {
    @Binding var selection: AppearanceSettings.Reading
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(AppearanceSettings.Reading.allCases) { option in
                let paper = option.paper(for: colorScheme)
                let selected = selection == option
                Button {
                    selection = option
                } label: {
                    HStack(spacing: 9) {
                        Text("文")
                            .font(.system(.caption, design: .serif, weight: .semibold))
                            .foregroundStyle(Color(uiColor: paper.ink))
                            .frame(width: 27, height: 27)
                            .background(Color(uiColor: paper.background), in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(Color(uiColor: paper.ink).opacity(0.24))
                            }
                            .accessibilityHidden(true)
                        Text(option.title)
                            .font(.footnote.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? FolioColors.ink : FolioColors.secondaryInk)
                        Spacer(minLength: 0)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(FolioColors.toggle)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                    .background(FolioColors.paper, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("reading-paper-\(option.rawValue)")
            }
        }
        .padding(8)
    }
}

private struct DefaultTypographyPage: View {
    @EnvironmentObject private var library: Library
    @Environment(\.scenePhase) private var phase
    @State private var draft: ReadingSettings
    @State private var importingFont = false
    @State private var managingFonts = false
    @State private var fontError: String?

    init(initial: ReadingSettings) { _draft = State(initialValue: initial) }

    var body: some View {
        ReaderTypographyPanel(draft: $draft, fonts: library.fonts,
                              importFont: { importingFont = true }, manageFonts: { managingFonts = true },
                              commit: save)
            .folioPanelTitle("通用排版")
            .onDisappear(perform: save)
            .onChange(of: phase) { _, state in if state != .active { save() } }
            .onChange(of: library.fonts) { _, _ in draft = library.typographyWithAvailableFont(draft) }
            .fileImporter(isPresented: $importingFont, allowedContentTypes: [
                UTType(filenameExtension: "ttf") ?? .font, UTType(filenameExtension: "otf") ?? .font
            ]) { result in
                do {
                    let face = try library.importFont(result.get())
                    guard EditorialFaces.Role(rawValue: face.name) == nil else { return }
                    draft.fontName = face.name
                    save()
                } catch {
                    if (error as NSError).code != NSUserCancelledError { fontError = error.localizedDescription }
                }
            }
            .alert("字体导入失败", isPresented: Binding(get: { fontError != nil },
                                                      set: { if !$0 { fontError = nil } })) {
                Button("好", role: .cancel) { fontError = nil }
            } message: { Text(fontError ?? "") }
            .sheet(isPresented: $managingFonts) {
                NavigationStack {
                    ImportedFontsPanel()
                        .toolbar { ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { managingFonts = false }
                        } }
                }
                .folioOptionHost()
            }
    }

    private func save() { library.set(draft) }
}

struct DirectoryPanel: View {
    let chapters: [Chapter]
    let current: Int
    let revision: Int
    let coverage: ChapterReadCoverage?
    let sourceLength: Int
    let editable: Bool
    let rescanText: String?
    let go: (Int) -> Void
    let rename: (Int) -> Void
    let merge: (Int) -> Void
    let update: ([Chapter]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.folioOptions) private var options
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var focusedChapter: Int?
    @State private var editing = false
    @State private var query = ""
    @State private var matches: [Int] = []
    @State private var completedSearch: SearchRequest?
    @State private var maintenance: Maintenance?
    @State private var locateRequest = 0
    @State private var visibleStart: Int?
    @State private var fieldGeneration = 0
    @State private var priorViewport: Viewport?

    private struct Viewport { let start: Int; let revision: Int }
    private struct VisibleDirectoryStart: PreferenceKey {
        static let defaultValue: Int? = nil
        static func reduce(value: inout Int?, nextValue: () -> Int?) {
            if let candidate = nextValue() { value = min(value ?? candidate, candidate) }
        }
    }

    private var directoryQuery: Binding<String> {
        Binding(get: { query }, set: { value in
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               priorViewport == nil, let visibleStart {
                priorViewport = Viewport(start: visibleStart, revision: revision)
            }
            query = value
        })
    }

    private struct SearchRequest: Hashable {
        let term: String
        let revision: Int
    }

    private struct DirectoryPosition: Hashable {
        let chapter: Int
        let revision: Int
        let searching: Bool
    }

    private enum Maintenance: String, Identifiable {
        case rescan, rename
        var id: Self { self }
    }

    var body: some View {
        let search = SearchRequest(term: query.trimmingCharacters(in: .whitespacesAndNewlines), revision: revision)
        let searching = !search.term.isEmpty
        let rows = DirectoryIndices(chapters: chapters, matches: searching ? (completedSearch == search ? matches : []) : nil)
        NavigationStack {
            VStack(spacing: 0) {
                CommittedSearchField(prompt: "搜索章节", began: {
                    if !searching, priorViewport == nil, let visibleStart {
                        priorViewport = Viewport(start: visibleStart, revision: revision)
                    }
                }, changed: { directoryQuery.wrappedValue = $0 })
                    .id(fieldGeneration)
                    .frame(height: 46)
                    .padding(.horizontal, FolioDesign.inset - 8)
                ScrollViewReader { proxy in
                    List(rows) { row in
                        let index = row.index
                        let start = row.id
                        let end = index + 1 < chapters.count ? chapters[index + 1].start : sourceLength
                        let span = ChapterReadCoverage.Span(start: start, end: end)
                        let read = coverage?.contains(span) == true
                        let partial = !read && coverage?.overlaps(span) == true
                        let role = DirectoryRole(chapters[index])
                        HStack(spacing: 16) {
                            Button { go(index) } label: {
                                HStack(spacing: 11) {
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(index == current ? FolioColors.toggle : .clear)
                                        .frame(width: 3, height: 18)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        if role == .volume || role == .appendix {
                                            Text(role == .volume ? "分卷" : "附录").font(.caption2.weight(.medium))
                                                .foregroundStyle(FolioColors.secondaryInk)
                                        }
                                        Text(chapters[index].displayTitle)
                                            .font(role == .volume ? .headline : (role == .continuation ? .callout : .body))
                                            .fontWeight(index == current ? .semibold : .regular)
                                            .foregroundStyle(read ? FolioColors.secondaryInk : FolioColors.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if partial { Text("部分已读").font(.caption2).foregroundStyle(FolioColors.secondaryInk) }
                                    }
                                    .padding(.leading, role == .continuation ? 18 : (role == .chapter ? 7 : 0))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(minHeight: 46)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(chapters[index].displayTitle)
                            .accessibilityValue(read ? "已阅读" : (partial ? "部分已读" : "无已读记录"))
                            .accessibilityAddTraits(index == current ? .isSelected : [])
                            .accessibilityHint(index == current ? "当前阅读章节" : "")
                            .accessibilityFocused($focusedChapter, equals: index)
                            .accessibilityIdentifier("directory.chapter.\(index)")
                            if editing {
                                Button {
                                    var actions = [FolioChoice(title: "修改标题", icon: "pencil") { rename(index) }]
                                    if index > 0 {
                                        actions.append(FolioChoice(title: "并入上一章", icon: "arrow.turn.up.left") { merge(index) })
                                    }
                                    options(title: chapters[index].displayTitle, choices: actions)
                                } label: { FolioIcon("ellipsis") }
                                .accessibilityLabel("编辑此章")
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 7, leading: FolioDesign.inset - 10,
                                                  bottom: 7, trailing: FolioDesign.inset))
                        .listRowSeparatorTint(FolioColors.rule)
                        .background {
                            if !searching {
                                GeometryReader { proxy in
                                    let visible = proxy.bounds(of: .scrollView).map {
                                        $0.minY <= 0.5 && $0.maxY >= proxy.size.height - 0.5
                                    } ?? false
                                    Color.clear.preference(key: VisibleDirectoryStart.self, value: visible ? start : nil)
                                }
                                .accessibilityHidden(true)
                            }
                        }
                    }
                    .onPreferenceChange(VisibleDirectoryStart.self) { start in
                        if !searching, let start { visibleStart = start }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(FolioColors.paper)
                    .overlay {
                        if searching && rows.isEmpty {
                            if completedSearch == search {
                                PaperPanelStatus(title: "没有匹配的章节", detail: "缩短关键词，或清空搜索以查看全部目录。")
                            } else { ProgressView().accessibilityLabel("正在查找章节") }
                        }
                    }
                    .task(id: search) {
                        guard searching else { return }
                        let titles = chapters
                        let worker = Task.detached(priority: .userInitiated) {
                            Chapter.matchingIndices(in: titles, query: search.term)
                        }
                        let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                        guard !Task.isCancelled else { return }
                        matches = result
                        completedSearch = search
                    }
                    .task(id: DirectoryPosition(chapter: current, revision: revision, searching: searching)) {
                        guard !searching, chapters.indices.contains(current) else { return }
                        // Let an edited/initial dataset mount before asking List for a far-off row.
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        let restore = priorViewport.flatMap { $0.revision == revision ? $0.start : nil }
                        priorViewport = nil
                        withTransaction(transaction) {
                            proxy.scrollTo(restore ?? chapters[current].start, anchor: restore == nil ? .center : .top)
                        }
                    }
                    .onChange(of: locateRequest) { _, _ in
                        guard !searching, chapters.indices.contains(current) else { return }
                        withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) {
                            proxy.scrollTo(chapters[current].start, anchor: .center)
                        }
                        focusedChapter = current
                    }
                }
            }
            .folioPanelTitle("目录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if searching {
                    ToolbarItem(placement: .primaryAction) {
                        Button("清空") { directoryQuery.wrappedValue = ""; fieldGeneration += 1 }
                            .accessibilityLabel("清空并返回目录")
                    }
                } else if chapters.indices.contains(current) {
                    ToolbarItem(placement: .primaryAction) {
                        Button { locateRequest += 1 } label: { FolioIcon("location") }
                            .accessibilityLabel("定位当前章")
                            .accessibilityIdentifier("directory.locateCurrent")
                    }
                }
                if editable {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(editing ? "完成" : "编辑") { editing.toggle() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            var actions = [FolioChoice]()
                            if rescanText != nil {
                                actions.append(FolioChoice(title: "重新识别目录", icon: "text.magnifyingglass") { maintenance = .rescan })
                            }
                            actions.append(FolioChoice(title: "批量改名", icon: "pencil") { maintenance = .rename })
                            options(title: "目录管理", choices: actions)
                        } label: { FolioIcon("ellipsis.circle") }
                        .accessibilityLabel("目录管理")
                    }
                }
            }
        }
        .sheet(item: $maintenance) { operation in
            switch operation {
            case .rescan:
                if let rescanText { ChapterRescanPanel(text: rescanText, save: update) }
            case .rename:
                ChapterBatchEditPanel(chapters: chapters, save: update)
            }
        }
    }
}

struct MarksPanel: View {
    let marks: [ReadingMark]
    let jump: (Int) -> Void
    let edit: (ReadingMark) -> Void
    let remove: (ReadingMark) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter: ReadingMark.Kind?
    @Environment(\.folioOptions) private var options

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("类型", selection: $filter) {
                    Text("全部").tag(ReadingMark.Kind?.none)
                    ForEach(ReadingMark.Kind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .padding()
                let items = marks.filter { filter == nil || filter == $0.kind }.sorted { $0.offset < $1.offset }
                if items.isEmpty {
                    PaperPanelStatus(title: filter.map { "还没有" + $0.title } ?? "暂无记录",
                                     detail: "在正文下拉可添加书签，长按选中文字可划线或写笔记。")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(items) { mark in
                            VStack(alignment: .leading, spacing: 7) {
                                Text(mark.kind.title).font(.caption).foregroundStyle(FolioColors.ink)
                                if !mark.note.isEmpty { Text(mark.note).foregroundStyle(.primary).lineLimit(3) }
                                Text(mark.quote).font(mark.note.isEmpty ? .body : .footnote)
                                    .foregroundStyle(FolioColors.ink)
                                    .lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        .gesture(LongPressGesture(minimumDuration: 0.45, maximumDistance: 12)
                            .exclusively(before: TapGesture()).onEnded { result in
                                switch result {
                                case .first(true): markOptions(mark)
                                case .first(false): break
                                case .second: jump(mark.offset)
                                }
                            })
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { jump(mark.offset) }
                        .accessibilityAction(named: Text("记录操作")) { markOptions(mark) }
                        .swipeActions {
                            Button("删除") { confirmRemoval(mark) }.tint(FolioColors.destructive)
                            if mark.kind == .note { Button("编辑") { edit(mark) }.tint(Color(white: 0.37)) }
                        }

                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(FolioColors.paper)
                }
            }
            .background(FolioColors.paper)
            .folioPanelTitle("书签与笔记")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }

    private func markOptions(_ mark: ReadingMark) {
        var choices = [FolioChoice]()
        if mark.kind == .note { choices.append(FolioChoice(title: "编辑笔记", icon: "pencil") { edit(mark) }) }
        choices.append(FolioChoice(title: "删除", icon: "trash", isDestructive: true) { confirmRemoval(mark) })
        options(title: mark.kind.title, choices: choices)
    }

    private func confirmRemoval(_ mark: ReadingMark) {
        options(title: "删除这条记录？", detail: mark.quote, choices: [
            FolioChoice(title: "删除", icon: "trash", isDestructive: true) { remove(mark) }
        ])
    }
}

struct NoteEditor: View {
    let mark: ReadingMark
    let onSave: (ReadingMark) -> Bool
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text: String
    @State private var saveFailed = false

    init(mark: ReadingMark, onSave: @escaping (ReadingMark) -> Bool) {
        self.mark = mark
        self.onSave = onSave
        _text = State(initialValue: mark.note)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(mark.quote)
                    .font(.callout)
                    .foregroundStyle(FolioColors.ink)
                    .lineLimit(4)
                    .padding(.horizontal, 5)
                Rectangle().fill(FolioColors.rule).frame(height: 1)
                    .accessibilityHidden(true)
                TextEditor(text: $text)
                    .focused($focused)
                    .accessibilityLabel("笔记内容")
                if saveFailed { Text("无法保存笔记。可重试或复制笔记内容。").font(.footnote) }
            }
            .padding()
            .background(FolioColors.paper)
            .folioPanelTitle("笔记")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var edited = mark
                        edited.note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if onSave(edited) { dismiss() }
                        else { saveFailed = true }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task { focused = true }
        }
    }
}

struct SearchPanel: View {
    let document: BookDocument
    let jump: (SearchHit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var request = Request(query: "", offset: 0)
    @State private var sections: [ResultSection] = []
    @State private var resultCount = 0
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

        NavigationStack {
            VStack(spacing: 0) {
                CommittedSearchField(prompt: "搜索当前书籍", changed: updateQuery)
                    .frame(height: 48)
                    .padding(.horizontal, FolioDesign.inset - 8)
                if sections.isEmpty {
                    Group {
                        if busy { ProgressView().accessibilityLabel("正在查找正文") }
                        else {
                            PaperPanelStatus(title: current.term.isEmpty ? "输入关键词" : "没有匹配的内容",
                                            detail: current.term.isEmpty ? "在本书正文中查找字词或句子。" : "试试更短的词，或检查标点和空格。")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(sections) { section in
                            Section(document.chapters[section.id].displayTitle) {
                                ForEach(section.hits) { entry in
                                    let hit = entry.hit
                                    Button { jump(hit) } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text("第 \(entry.ordinal) 处")
                                                .font(.caption.monospacedDigit()).foregroundStyle(FolioColors.secondaryInk)
                                            excerpt(hit).font(.callout).foregroundStyle(FolioColors.ink).lineLimit(4)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("search.hit.\(hit.offset)")
                                }
                            }
                        }
                        if busy {
                            ProgressView().frame(maxWidth: .infinity)
                        } else if let nextOffset {
                            Button("加载更多结果") {
                                busy = true
                                request = Request(query: current.query, offset: nextOffset)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(FolioColors.paper)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FolioColors.paper)
            .folioPanelTitle("全文搜索")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .task(id: current) { await load(current) }
        }
    }

    private func updateQuery(_ query: String) {
        guard query != request.query else { return }
        ReadingTrace.signposter.emitEvent("Search Input Committed")
        let updated = Request(query: query, offset: 0)
        request = updated
        sections = []
        resultCount = 0
        nextOffset = nil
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
        busy = false
        if search.offset == 0 {
            ReadingTrace.signposter.emitEvent("First Search Results Published", "\(page.hits.count) hits")
        }
    }

    private func excerpt(_ hit: SearchHit) -> Text {
        var value = AttributedString(hit.excerpt)
        if let range = Range(hit.match, in: hit.excerpt),
           let lower = AttributedString.Index(range.lowerBound, within: value),
           let upper = AttributedString.Index(range.upperBound, within: value) {
            value[lower..<upper].font = .callout.bold()
        }
        return Text(value)
    }
}

private struct CommittedSearchField: UIViewRepresentable {
    let prompt: String
    var began: () -> Void = {}
    let changed: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(began: began, changed: changed) }

    func makeUIView(context: Context) -> UISearchBar {
        let field = UISearchBar()
        field.searchBarStyle = .minimal
        field.placeholder = prompt
        field.autocapitalizationType = .none
        field.delegate = context.coordinator
        return field
    }

    func updateUIView(_ field: UISearchBar, context: Context) {
        context.coordinator.changed = changed
        context.coordinator.began = began
    }

    final class Coordinator: NSObject, UISearchBarDelegate {
        var changed: (String) -> Void
        var began: () -> Void

        init(began: @escaping () -> Void, changed: @escaping (String) -> Void) {
            self.began = began; self.changed = changed
        }
        func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) { began() }

        func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
            if searchBar.searchTextField.markedTextRange == nil { changed(searchText) }
        }

        func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
            searchBar.searchTextField.unmarkText()
            changed(searchBar.text ?? "")
            searchBar.resignFirstResponder()
        }
    }
}
