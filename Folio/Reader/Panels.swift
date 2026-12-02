import SwiftUI
import UniformTypeIdentifiers

struct SettingsPanel: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var importingFont = false
    @State private var fontError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    Toggle("夜间模式", isOn: Binding(
                        get: { library.settings.paper == .dark },
                        set: { library.setPaper($0 ? .dark : .white) }
                    ))
                    .tint(FolioColors.toggle)
                }
                Section {
                    Picker("字体", selection: setting(\.fontName)) {
                        ForEach(ReadingSettings.Typeface.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                        ForEach(library.fonts) { face in Text(face.label).tag(face.name) }
                    }
                    Button("导入字体文件") { importingFont = true }
                } header: {
                    Text("字体")
                } footer: {
                    Text("支持 TTF 和 OTF。导入仓耳玄三粗体文件后，将自动应用该字体。")
                }
                Section("排版") {
                    slider("字号", \.size, 14...34)
                    slider("行距", \.lineSpacing, 0...22)
                    slider("段距", \.paragraphSpacing, 0...24)
                    slider("左右页边距", \.margin, 15...46)
                    Picker("段首", selection: setting(\.indent)) {
                        ForEach(ReadingSettings.Indent.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Button("恢复默认排版") {
                        var defaults = ReadingSettings()
                        defaults.paper = library.settings.paper
                        defaults.fontName = library.settings.fontName
                        library.set(defaults)
                    }
                }
                Section {
                    Link("查看 Folio 版本", destination: URL(string: "https://github.com/yunnre060214-sudo/Folio/releases/latest")!)
                }
            }
            .scrollContentBackground(.hidden)
            .background(FolioColors.paper)
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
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
                        _ bounds: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(library.settings[keyPath: field].formatted(.number.precision(.fractionLength(0))) + " pt")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(FolioColors.ink)
            }
            Slider(value: setting(field), in: bounds, step: 1)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 3)
    }
}

struct DirectoryPanel: View {
    let chapters: [Chapter]
    let current: Int
    let editable: Bool
    let go: (Int) -> Void
    let rename: (Int) -> Void
    let merge: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(chapters.indices, id: \.self) { index in
                    HStack(spacing: 12) {
                        Button { go(index) } label: {
                            Text(chapters[index].displayTitle)
                                .fontWeight(index == current ? .semibold : .regular)
                                .foregroundStyle(FolioColors.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if editing {
                            Menu {
                                Button("修改标题") { rename(index) }
                                if index > 0 { Button("并入上一章") { merge(index) } }
                            } label: { Image(systemName: "ellipsis").frame(width: 34, height: 30) }
                            .accessibilityLabel("编辑此章")
                        }
                    }
                    .id(index)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(FolioColors.paper)
                .task { proxy.scrollTo(current, anchor: .center) }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if editable {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(editing ? "完成" : "编辑") { editing.toggle() }
                    }
                }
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
            .navigationTitle("书签与笔记")
            .navigationBarTitleDisplayMode(.inline)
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
    let onSave: (ReadingMark) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var text: String

    init(mark: ReadingMark, onSave: @escaping (ReadingMark) -> Void) {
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
                Divider()
                TextEditor(text: $text)
                    .focused($focused)
                    .accessibilityLabel("笔记内容")
            }
            .padding()
            .navigationTitle("笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var edited = mark
                        edited.note = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(edited)
                        dismiss()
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
    let jump: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Group {
                if hits.isEmpty {
                    if busy { ProgressView() }
                    else { Text(query.isEmpty ? "输入关键词" : "没有匹配的内容").foregroundStyle(FolioColors.ink) }
                } else {
                    List(hits) { hit in
                        Button { jump(hit.offset) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(document.chapters[document.index(containing: hit.offset)].displayTitle)
                                    .font(.footnote)
                                    .foregroundStyle(FolioColors.ink)
                                Text(hit.excerpt).foregroundStyle(.primary).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(FolioColors.paper)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FolioColors.paper)
            .navigationTitle("全文搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索当前书籍")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .task(id: query) {
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                hits = []
                guard !term.isEmpty else { busy = false; return }
                busy = true
                do { try await Task.sleep(for: .milliseconds(140)) }
                catch { return }
                let target = document
                let worker = Task.detached(priority: .userInitiated) { target.search(for: term) }
                let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                if !Task.isCancelled {
                    hits = result
                    busy = false
                }
            }
        }
    }
}
