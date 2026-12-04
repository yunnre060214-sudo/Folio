import SwiftUI
import UniformTypeIdentifiers

struct SettingsPanel: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var importingFont = false
    @State private var fontError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    SettingsGroup(title: "外观") {
                        SettingsChoice(title: "界面颜色", values: AppearanceSettings.Interface.allCases, selection: Binding(
                            get: { library.appearance.interface },
                            set: library.setInterfaceAppearance
                        ), label: \.title)
                        SettingsRule()
                        SettingsChoice(title: "正文颜色", values: AppearanceSettings.Reading.allCases, selection: Binding(
                            get: { library.appearance.reading },
                            set: library.setReadingAppearance
                        ), label: \.title)
                    }
                    ReadingNavigationControls()
                    SettingsGroup(title: "字体") {
                        SettingsChoice(title: "字体", values: [ReadingSettings.systemFontName] + library.fonts.map(\.name),
                                       selection: setting(\.fontName)) { name in
                            library.fonts.first { $0.name == name }?.label ?? ReadingSettings.systemFontLabel
                        }
                        SettingsRule()
                        Button { importingFont = true } label: {
                            SettingsRowLabel(title: "导入字体文件", detail: "TTF 或 OTF", disclosure: "plus")
                        }
                        SettingsRule()
                        NavigationLink { ImportedFontsPanel() } label: {
                            SettingsRowLabel(title: "管理已导入字体", disclosure: "chevron.right")
                        }
                    }
                    SettingsGroup(title: "默认排版") {
                        slider("字号", \.size, 14...34, step: 0.5)
                        SettingsRule()
                        slider("行距", \.lineSpacing, 0...22)
                        SettingsRule()
                        slider("段距", \.paragraphSpacing, ReadingSettings.paragraphSpacingRange,
                               step: ReadingSettings.paragraphSpacingStep)
                        SettingsRule()
                        slider("字距", \.letterSpacing, ReadingSettings.trackingRange, step: ReadingSettings.trackingStep)
                        SettingsRule()
                        Toggle("收起段间单空行", isOn: Binding(
                            get: { library.settings.compactBlankLines ?? false },
                            set: { setting(\.compactBlankLines).wrappedValue = $0 }
                        ))
                        .toggleStyle(ReadingSwitchStyle())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .settingsRow()
                        SettingsRule()
                        slider("左边距", \.leftMargin, 15...54)
                        SettingsRule()
                        slider("右边距", \.rightMargin, 15...54)
                        SettingsRule()
                        SettingsChoice(title: "段首", values: ReadingSettings.Indent.allCases,
                                       selection: setting(\.indent), label: \.rawValue)
                        SettingsRule()
                        Button { library.set(ReadingSettings()) } label: {
                            SettingsRowLabel(title: "恢复默认排版")
                        }
                    }
                    SettingsGroup(title: "关于") {
                        Link(destination: URL(string: "https://github.com/yunnre060214-sudo/Folio/releases/latest")!) {
                            SettingsRowLabel(title: "版本与更新",
                                             value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                                             disclosure: "arrow.up.right")
                        }
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 12)
                .padding(.bottom, 26)
            }
            .buttonStyle(.plain)
            .foregroundStyle(FolioColors.ink)
            .background(FolioColors.paper)
            .folioPanelTitle("阅读设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .folioInterfaceAppearance(library.appearance.interface)
        .fileImporter(isPresented: $importingFont, allowedContentTypes: [
            UTType(filenameExtension: "ttf") ?? .font,
            UTType(filenameExtension: "otf") ?? .font
        ]) { result in
            do {
                let face = try library.importFont(result.get())
                var update = library.settings
                update.fontName = face.name
                library.set(update)
            } catch {
                if (error as NSError).code != NSUserCancelledError { fontError = error.localizedDescription }
            }
        }
        .alert("字体导入失败", isPresented: Binding(get: { fontError != nil }, set: { if !$0 { fontError = nil } })) {
            Button("好", role: .cancel) { fontError = nil }
        } message: { Text(fontError ?? "") }
    }

    private func setting<Value>(_ field: WritableKeyPath<ReadingSettings, Value>) -> Binding<Value> {
        Binding(get: { library.settings[keyPath: field] }, set: { value in
            var settings = library.settings
            settings[keyPath: field] = value
            library.set(settings)
        })
    }

    private func slider(_ title: String, _ field: WritableKeyPath<ReadingSettings, Double>,
                        _ bounds: ClosedRange<Double>, step: Double = 1) -> some View {
        let value = library.settings[keyPath: field].formatted(.number.precision(.fractionLength(0...2))) + " pt"
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(value)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(FolioColors.ink)
            }
            Slider(value: setting(field), in: bounds, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .tint(FolioColors.toggle)
        }
        .padding(.vertical, 8)
        .settingsRow()
    }
}

struct DirectoryPanel: View {
    let chapters: [Chapter]
    let current: Int
    let revision: Int
    let editable: Bool
    let rescanText: String?
    let go: (Int) -> Void
    let rename: (Int) -> Void
    let merge: (Int) -> Void
    let update: ([Chapter]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var query = ""
    @State private var matches: [Int] = []
    @State private var completedSearch: SearchRequest?
    @State private var maintenance: Maintenance?

    private struct SearchRequest: Hashable {
        let term: String
        let revision: Int
    }

    private enum Maintenance: String, Identifiable {
        case rescan, rename
        var id: Self { self }
    }

    var body: some View {
        let search = SearchRequest(term: query.trimmingCharacters(in: .whitespacesAndNewlines), revision: revision)
        let searching = !search.term.isEmpty
        let indices = !searching ? Array(chapters.indices) : (completedSearch == search ? matches : [])
        NavigationStack {
            ScrollViewReader { proxy in
                List(indices, id: \.self) { index in
                    HStack(spacing: 12) {
                        Button { go(index) } label: {
                            Text(chapters[index].displayTitle)
                                .fontWeight(index == current ? .semibold : .regular)
                                .foregroundStyle(FolioColors.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(index == current ? .isSelected : [])
                        if editing {
                            Menu {
                                Button("修改标题") { rename(index) }
                                if index > 0 { Button("并入上一章") { merge(index) } }
                            } label: { FolioIcon("ellipsis") }
                            .accessibilityLabel("编辑此章")
                        }
                    }
                    .id(index)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(FolioColors.paper)
                .overlay {
                    if searching && indices.isEmpty {
                        if completedSearch == search { Text("没有匹配的章节").foregroundStyle(FolioColors.ink) }
                        else { ProgressView() }
                    }
                }
                .task(id: search) {
                    guard searching else {
                        await Task.yield()
                        if !Task.isCancelled { proxy.scrollTo(current, anchor: .center) }
                        return
                    }
                    let titles = chapters
                    let worker = Task.detached(priority: .userInitiated) {
                        Chapter.matchingIndices(in: titles, query: search.term)
                    }
                    let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                    guard !Task.isCancelled else { return }
                    matches = result
                    completedSearch = search
                }
            }
            .folioPanelTitle("目录")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索章节")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if editable {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(editing ? "完成" : "编辑") { editing.toggle() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            if rescanText != nil {
                                Button("重新识别目录") { maintenance = .rescan }
                            }
                            Button("批量改名") { maintenance = .rename }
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
    @State private var toRemove: ReadingMark?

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
                    Text("暂无记录")
                        .foregroundStyle(FolioColors.ink)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(items) { mark in
                        Button { jump(mark.offset) } label: {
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
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("删除") { toRemove = mark }.tint(Color(white: 0.22))
                            if mark.kind == .note { Button("编辑") { edit(mark) }.tint(Color(white: 0.37)) }
                        }
                        .contextMenu {
                            if mark.kind == .note { Button("编辑笔记") { edit(mark) } }
                            Button("删除") { toRemove = mark }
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
        .confirmationDialog("删除这条记录？", isPresented: Binding(
            get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }
        ), titleVisibility: .visible, presenting: toRemove) { mark in
            Button("删除") { remove(mark) }
        }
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
    @State private var hits: [SearchHit] = []
    @State private var nextOffset: Int?
    @State private var busy = false

    private struct Request: Hashable {
        let query: String
        let offset: Int

        var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    var body: some View {
        let current = request
        let groups = Dictionary(grouping: hits) { document.index(containing: $0.offset) }
        NavigationStack {
            VStack(spacing: 0) {
                CommittedSearchField(prompt: "搜索当前书籍", changed: updateQuery)
                    .frame(height: 48)
                    .padding(.horizontal, FolioDesign.inset - 8)
                if hits.isEmpty {
                    Group {
                        if busy { ProgressView() }
                        else {
                            Text(current.term.isEmpty ? "输入关键词" : "没有匹配的内容")
                                .foregroundStyle(FolioColors.ink)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(groups.keys.sorted(), id: \.self) { chapter in
                            Section(document.chapters[chapter].displayTitle) {
                                ForEach(groups[chapter] ?? []) { hit in
                                    Button { jump(hit) } label: {
                                        excerpt(hit)
                                            .font(.callout)
                                            .foregroundStyle(FolioColors.ink)
                                            .lineLimit(3)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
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
        hits = []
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
        hits.append(contentsOf: page.hits)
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
    let changed: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed) }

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
    }

    final class Coordinator: NSObject, UISearchBarDelegate {
        var changed: (String) -> Void

        init(changed: @escaping (String) -> Void) { self.changed = changed }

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
