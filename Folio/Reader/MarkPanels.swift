import SwiftUI

struct MarksPanel: View {
    let index: MarkIndex
    @Binding var focusedBookmarks: Set<UUID>?
    let jump: (Int) -> Void
    let edit: (ReadingMark) -> Void
    let remove: (ReadingMark) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.folioOptions) private var options
    @State private var filter: ReadingMark.Kind?
    @State private var detail: UUID?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("记录类型", selection: $filter) {
                    Text("全部").tag(ReadingMark.Kind?.none)
                    ForEach(ReadingMark.Kind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.segmented).padding()
                .onChange(of: filter) { _, _ in focusedBookmarks = nil }
                if focusedBookmarks != nil {
                    HStack { Text("本页书签").font(.subheadline); Spacer(); Button("查看全部记录") { focusedBookmarks = nil } }
                        .padding(.horizontal).padding(.bottom, 6)
                }
                let items = index.rows.filter { (focusedBookmarks?.contains($0.id) ?? true) && (filter == nil || filter == $0.mark.kind) }
                if items.isEmpty {
                    PaperPanelStatus(title: filter.map { "还没有" + $0.title } ?? "暂无记录",
                                     detail: "在正文下拉添加书签；长按选中文字，可划线或写笔记。")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(items) { row in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(row.mark.kind.title, systemImage: row.mark.kind.icon).font(.caption.weight(.semibold))
                                Text(row.location).font(.caption).foregroundStyle(.secondary)
                                Text(preview(row.mark)).lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            .gesture(LongPressGesture(minimumDuration: 0.45, maximumDistance: 12)
                                .exclusively(before: TapGesture()).onEnded { gesture in
                                    switch gesture {
                                    case .first(true): recordOptions(row)
                                    case .first(false): break
                                    case .second: activate(row)
                                    }
                                })
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { activate(row) }
                            .accessibilityAction(named: Text("记录操作")) { recordOptions(row) }
                            .accessibilityIdentifier("marks.jump." + row.id.uuidString)
                            .accessibilityHint(row.located ? "跳转到原文" : "查看保留的记录")
                            Button { detail = row.id } label: {
                                Image(systemName: "info.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("查看" + row.mark.kind.title + "详情")
                            .accessibilityIdentifier("marks.detail." + row.id.uuidString)
                        }
                        .padding(.vertical, 3)
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("删除") { confirmRemoval(row) }.tint(FolioColors.destructive)
                            if row.mark.kind == .note { Button("编辑") { edit(row.mark) }.tint(Color(white: 0.37)) }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(FolioColors.paper)
            .folioPanelTitle("书签、划线与笔记")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .navigationDestination(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } })) {
                if let row = index.rows.first(where: { $0.id == detail }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(row.location).font(.headline)
                            if !row.mark.note.isEmpty { block("笔记内容", row.mark.note) }
                            block("原文摘录", row.mark.quote.isEmpty ? "此记录没有摘录。" : row.mark.quote)
                            if row.located {
                                Button("回到原文") { jump(row.mark.offset) }.accessibilityIdentifier("marks.go")
                            } else {
                                Text("无法核对原文，已保留摘录和笔记。").font(.footnote)
                            }
                            if row.mark.kind == .note {
                                Button("编辑笔记") { edit(row.mark) }.accessibilityIdentifier("marks.edit")
                            }
                            Button("删除" + row.mark.kind.title, role: .destructive) { confirmRemoval(row) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                    .folioPanelTitle(row.mark.kind.title + "详情")
                }
            }
        }
    }

    private func activate(_ row: MarkIndex.Row) {
        if row.located { jump(row.mark.offset) } else { detail = row.id }
    }

    private func recordOptions(_ row: MarkIndex.Row) {
        var choices = [FolioChoice(title: "查看详情", icon: "info.circle") { detail = row.id }]
        if row.mark.kind == .note { choices.append(FolioChoice(title: "编辑笔记", icon: "pencil") { edit(row.mark) }) }
        choices.append(FolioChoice(title: "删除", icon: "trash", isDestructive: true) { confirmRemoval(row) })
        options(title: row.mark.kind.title, detail: row.location, choices: choices)
    }

    private func block(_ title: String, _ content: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(content).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
    private func preview(_ mark: ReadingMark) -> String {
        let raw = mark.note.isEmpty ? mark.quote : mark.note
        if raw.isEmpty { return "无摘录" }
        let prefix = raw.prefix(150)
        return String(prefix) + (prefix.endIndex != raw.endIndex ? "…" : "")
    }
    private func confirmRemoval(_ row: MarkIndex.Row) {
        options(title: "删除这条" + row.mark.kind.title + "？", detail: row.location, choices: [
            FolioChoice(title: "删除", icon: "trash", isDestructive: true) {
                if detail == row.id { detail = nil }; remove(row.mark)
            }
        ])
    }
}

struct NoteEditor: View {
    let onSave: (ReadingMark) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.folioOptions) private var options
    @FocusState private var focused: Bool
    @State private var draft: NoteDraft

    init(mark: ReadingMark, onSave: @escaping (ReadingMark) -> Bool) {
        self.onSave = onSave
        _draft = State(initialValue: NoteDraft(mark))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if !draft.original.quote.isEmpty {
                    Text(String(draft.original.quote.prefix(150)))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    Rectangle().fill(FolioColors.rule).frame(height: 1).accessibilityHidden(true)
                }
                TextEditor(text: $draft.text)
                    .focused($focused).accessibilityLabel("笔记内容").accessibilityIdentifier("note.text")
                HStack {
                    Text(draft.failed ? "未保存，草稿仍在" : (draft.dirty ? "有未保存的修改" : "尚无新修改"))
                        .font(.caption).accessibilityIdentifier("note.state")
                    Spacer()
                    if draft.failed {
                        Button("复制草稿") { UIPasteboard.general.string = draft.text }
                    }
                    if focused { Button("收起键盘") { focused = false } }
                }
                .foregroundStyle(FolioColors.ink)
            }
            .padding()
            .background(FolioColors.paper)
            .folioPanelTitle("笔记")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: close).accessibilityIdentifier("note.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.failed ? "重试保存" : "保存") {
                        if draft.commit(onSave) {
                            UIAccessibility.post(notification: .announcement, argument: "笔记已保存")
                            dismiss()
                        }
                    }
                    .disabled(draft.cleanText.isEmpty)
                    .accessibilityIdentifier("note.save")
                }
            }
            .task { focused = true }
        }
        // A swipe may dismiss a clean editor; a dirty sheet is never discarded by a swipe.
        .interactiveDismissDisabled(draft.dirty)
    }

    private func close() {
        guard draft.dirty else { dismiss(); return }
        focused = false
        options(title: "放弃未保存的修改？", detail: "已保存的笔记不会改变。", choices: [
            FolioChoice(title: "继续编辑", icon: "pencil") { focused = true },
            FolioChoice(title: "放弃修改", icon: "trash", isDestructive: true) { dismiss() }
        ])
    }
}
