import SwiftUI
import UIKit

struct MarksPanel: View {
    let index: MarkIndex
    @Binding var focusedBookmarks: Set<UUID>?
    let jump: (Int) -> Void
    let edit: (ReadingMark) -> Void
    let remove: (ReadingMark) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.folioOptions) private var options
    @State private var filter: ReadingMark.Kind? = FolioQA.isBoard("K6") ? .note : nil
    @State private var detail: UUID?
    @State private var deletion: MarkIndex.Row?
    @State private var detent: PresentationDetent = .large
    private let bookmarkDetent = PresentationDetent.height(387)

    var body: some View {
        recordsNavigation
        .foregroundStyle(FolioColors.ink)
        .presentationDetents(focusedBookmarks == nil ? [.large] : [bookmarkDetent, .large], selection: $detent)
        .presentationBackground(FolioColors.panel)
        .presentationCornerRadius(24)
        .presentationDragIndicator(focusedBookmarks == nil ? .hidden : .visible)
        .onChange(of: detail) { _, selected in
            if selected != nil { detent = .large }
            else if focusedBookmarks != nil { detent = bookmarkDetent }
        }
        .folioConfirmation(isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), title: deletion.map { "删除这条" + $0.mark.kind.title + "？" } ?? "删除记录？",
            detail: deletionMessage, confirm: deletion?.mark.kind == .note ? "删除笔记" : "删除") {
            guard let row = deletion else { return }
            if detail == row.id { detail = nil }
            remove(row.mark)
        }
        .task { await enterRecords() }
    }

    private var recordsNavigation: some View {
        NavigationStack {
            Group {
                if focusedBookmarks != nil {
                    bookmarkList
                } else {
                    recordList
                }
            }
            .background((focusedBookmarks == nil ? FolioColors.paper : FolioColors.panel).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } })) {
                if let row = index.rows.first(where: { $0.id == detail }) {
                    recordDetail(row)
                        .toolbar(.hidden, for: .navigationBar)
                }
            }
        }
    }

    @MainActor
    private func enterRecords() async {
        if focusedBookmarks != nil { detent = bookmarkDetent }
        #if DEBUG && targetEnvironment(simulator)
        guard FolioQA.board != nil else { return }
        await Task.yield()
        guard let note = index.rows.last(where: { $0.mark.kind == .note }) else { return }
        if FolioQA.isBoard("F5") { detail = note.id }
        else if FolioQA.isBoard("M5") { recordOptions(note) }
        else if FolioQA.isBoard("L4") { deletion = note }
        #endif
    }

    private var items: [MarkIndex.Row] {
        let filtered = index.rows.filter {
            (focusedBookmarks?.contains($0.id) ?? true) && (filter == nil || filter == $0.mark.kind)
        }
        // Records on a specific page stay in reading order. The library-wide view starts
        // with the latest point in the book, with no invented timestamps for legacy records.
        return focusedBookmarks == nil ? Array(filtered.reversed()) : filtered
    }

    private var recordList: some View {
        VStack(spacing: 0) {
            FolioPaperTopBar(title: "书签、划线与笔记", closeLabel: "返回正文", close: { dismiss() }) {
                FolioPaperTopAction(title: "关闭", action: { dismiss() })
            }
            filterControl
                .padding(.horizontal, FolioDesign.inset).padding(.top, 23).padding(.bottom, 11)
                .directoryReview(FolioQA.isBoard("F4") && filter == nil && !items.isEmpty, "F4")
                .directoryReview(FolioQA.isBoard("K6") && filter == .note && !items.isEmpty, "K6")

            if items.isEmpty {
                DirectoryEmptyState(title: filter.map { "还没有" + $0.title } ?? "暂无记录",
                                    detail: "在正文下拉添加书签。 长按选中文字，可以划线或写笔记。",
                                    icon: filter.map { $0 == .bookmark ? "mark" : markSymbol($0) } ?? "mark", actionTitle: "回到正文", action: { dismiss() })
                    .directoryReview(FolioQA.isBoard("K3") && filter == nil, "K3")
            } else {
                rows
            }
        }
    }

    private var filterControl: some View {
        ViewThatFits(in: .horizontal) {
            filterButtons
            ScrollView(.horizontal, showsIndicators: false) { filterButtons }
        }
        .padding(3)
        .background(FolioColors.segmentFill, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("记录类型")
    }

    private var filterButtons: some View {
        HStack(spacing: 0) {
            filterButton(nil)
            ForEach(ReadingMark.Kind.allCases, id: \.self) { kind in filterButton(kind) }
        }
    }

    private func filterButton(_ kind: ReadingMark.Kind?) -> some View {
        Button {
            filter = kind
            focusedBookmarks = nil
        } label: {
            Text(kind?.title ?? "全部")
                .font(.folio(14, .medium)).lineLimit(1)
                .foregroundStyle(filter == kind ? FolioColors.onAccent : FolioColors.secondaryInk)
                .frame(minWidth: 49, maxWidth: .infinity, minHeight: 37)
                .background(filter == kind ? FolioColors.primaryFill : .clear, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(filter == kind ? .isSelected : [])
    }

    private var bookmarkList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("本页书签").font(.folio(18, .semibold)).accessibilityAddTraits(.isHeader)
                    .directoryReview(FolioQA.isBoard("D5") && items.count >= 2
                                     && items.allSatisfy { $0.mark.kind == .bookmark }, "D5")
                Spacer()
                FolioPaperTopAction(title: "全部记录", action: showAll)
                    .padding(.trailing, -(FolioDesign.inset - 8))
            }
            .padding(.horizontal, FolioDesign.inset).padding(.top, 17)
            rows.padding(.top, 17)
            Button("查看全部记录", action: showAll)
                .buttonStyle(FolioSecondaryButtonStyle())
                .padding(.horizontal, FolioDesign.inset).padding(.top, 5).padding(.bottom, 15)
        }
    }

    private func showAll() {
        detent = .large
        focusedBookmarks = nil
        filter = nil
    }

    private var rows: some View {
        List(items) { row in
            recordRow(row)
                .listRowInsets(EdgeInsets(top: 0, leading: FolioDesign.inset, bottom: 0, trailing: FolioDesign.inset))
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(FolioColors.rule)
                .swipeActions {
                    Button("删除") { deletion = row }.tint(FolioColors.destructive)
                    if row.mark.kind == .note { Button("编辑") { edit(row.mark) }.tint(FolioColors.secondaryInk) }
                }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func recordRow(_ row: MarkIndex.Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 2) {
                if focusedBookmarks == nil {
                    HStack(spacing: 8) {
                        FolioSymbol(markSymbol(row.mark.kind), size: 20)
                        Text(row.mark.kind.title)
                            .font(.folio(13, .medium))
                    }
                    .foregroundStyle(FolioColors.accent)
                    .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Text(row.location).foregroundStyle(FolioColors.secondaryInk)
                        .font(.folio(12)).lineLimit(2).accessibilityHidden(true)
                } else {
                    FolioSymbol("marked", size: 22).foregroundStyle(FolioColors.accent)
                    Text(row.chapter ?? row.location).font(.folio(15, .semibold)).padding(.leading, 11)
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                }
                Button { recordOptions(row) } label: {
                    FolioSymbol("more", size: focusedBookmarks == nil ? 20 : 24)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("记录操作")
                .accessibilityIdentifier("marks.detail." + row.id.uuidString)
                .accessibilityAction(named: Text("查看详情")) { detail = row.id }
                // The ellipsis is a single visible affordance; VoiceOver also gets
                // a direct detail action from the tappable record below.
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(preview(row.mark.quote)).font(.folioSerif(16))
                        .foregroundStyle(focusedBookmarks == nil ? FolioColors.ink : FolioColors.secondaryInk)
                        .lineLimit(3)
                    if !row.mark.note.isEmpty {
                        markExcerpt(preview(row.mark.note), serif: false).padding(.top, 11)
                    }
                }
                .padding(.top, 9)
                .padding(.bottom, 15)
                .padding(.leading, focusedBookmarks == nil ? 0 : 35)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(LongPressGesture(minimumDuration: 0.45, maximumDistance: 12)
                    .exclusively(before: TapGesture()).onEnded { gesture in
                        switch gesture {
                        case .first(true): recordOptions(row)
                        case .first(false): break
                        case .second: activate(row)
                        }
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([row.mark.kind.title, row.location, preview(row.mark.quote), row.mark.note]
                    .filter { !$0.isEmpty }.joined(separator: "，"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { activate(row) }
                .accessibilityAction(named: Text("记录操作")) { recordOptions(row) }
                .accessibilityIdentifier("marks.jump." + row.id.uuidString)
                .accessibilityHint(row.located ? "跳转到原文" : "查看保留的记录")


            }
        }
        .frame(minHeight: focusedBookmarks != nil ? 124 : (row.mark.kind == .note ? 168 : 141), alignment: .topLeading)
    }

    private func recordDetail(_ row: MarkIndex.Row) -> some View {
        VStack(spacing: 0) {
            FolioPaperTopBar(title: "记录详情", back: true, close: { detail = nil }) {
                if row.mark.kind == .note {
                    FolioPaperTopAction(title: "编辑", action: { edit(row.mark) })
                        .accessibilityIdentifier("marks.edit")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(row.location).font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
                        .directoryReview(FolioQA.isBoard("F5"), "F5")
                    Text("“").font(.folioBrand(64, .medium)).foregroundStyle(FolioColors.accent)
                        .padding(.bottom, 8)
                        .accessibilityHidden(true)
                    Text(row.mark.quote.isEmpty ? "此记录没有摘录。" : unquoted(row.mark.quote))
                        .font(.folioSerif(23, .semibold))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(minHeight: 92, alignment: .topLeading)
                    FolioDivider()
                    if !row.mark.note.isEmpty {
                        Text("笔记内容").font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
                            .padding(.top, 19)
                        Text(row.mark.note).font(.folio(17)).textSelection(.enabled)
                            .padding(.top, 14)
                            .frame(minHeight: 182, alignment: .topLeading)
                    }
                    if !row.located {
                        Text("无法核对原文，已保留摘录和笔记。")
                            .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                    }
                    Button { deletion = row } label: {
                        HStack(spacing: 13) {
                            FolioSymbol("trash", size: 22)
                            Text("删除这条" + row.mark.kind.title)
                            Spacer()
                            FolioSymbol("right", size: 20).foregroundStyle(FolioColors.muted)
                        }
                        .font(.folio(15)).foregroundStyle(FolioColors.destructive)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除" + row.mark.kind.title)
                    FolioDivider()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 40).padding(.bottom, 36)
            }
            if row.located {
                Button("回到原文") { jump(row.mark.offset) }
                    .buttonStyle(FolioPrimaryButtonStyle()).accessibilityIdentifier("marks.go")
                    .padding(.horizontal, FolioDesign.inset).padding(.top, 10).padding(.bottom, 15)
            }
        }
        .background(FolioColors.paper.ignoresSafeArea())
    }

    private func unquoted(_ text: String) -> String {
        if text.first == "「", text.last == "」", text.count >= 2 {
            return String(text.dropFirst().dropLast())
        }
        return text
    }

    private func activate(_ row: MarkIndex.Row) {
        if row.located { jump(row.mark.offset) } else { detail = row.id }
    }

    private var deletionMessage: String {
        guard let deletion else { return "" }
        return deletion.mark.kind == .note
            ? "笔记和对应的摘录会从记录中移除。书籍正文保持不变。"
            : "此记录将从列表中移除。书籍正文保持不变。"
    }

    private func recordOptions(_ row: MarkIndex.Row) {
        var choices: [FolioChoice] = []
        if row.located {
            choices.append(FolioChoice(title: "跳转到原文", icon: "book", showsDisclosure: true) { jump(row.mark.offset) })
        }
        choices.append(FolioChoice(title: "查看详情", icon: "notes", showsDisclosure: true) { detail = row.id })
        if row.mark.kind == .note {
            choices.append(FolioChoice(title: "编辑笔记", icon: "edit", showsDisclosure: true) { edit(row.mark) })
        }
        choices.append(FolioChoice(title: "删除" + row.mark.kind.title, icon: "trash", isDestructive: true, showsDisclosure: true) {
            deletion = row
        })
        options(title: "记录操作", cancelTitle: "取消", choices: choices)
    }
}

private func markSymbol(_ kind: ReadingMark.Kind) -> String {
    switch kind {
    case .bookmark: return "marked"
    case .highlight: return "pen"
    case .note: return "edit"
    }
}

private func markExcerpt(_ text: String, serif: Bool) -> some View {
    Text(text)
        .font(serif ? .folioSerif(18) : .folio(14))
        .foregroundStyle(serif ? FolioColors.ink : FolioColors.secondaryInk)
        .lineLimit(serif ? 5 : 3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, serif ? 19 : 13)
        .padding(.vertical, serif ? 13 : 2)
        .frame(maxWidth: .infinity, minHeight: serif ? 71 : nil, alignment: .leading)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1).fill(FolioColors.accent)
                .frame(width: serif ? 3 : 2)
                .accessibilityHidden(true)
        }
}

private func quotedMarkExcerpt(_ quote: String) -> String {
    guard !quote.hasPrefix("「"), !quote.hasPrefix("“"), !quote.hasPrefix("『") else { return quote }
    return "「" + quote + "」"
}

private func preview(_ raw: String) -> String {
    guard !raw.isEmpty else { return "无摘录" }
    let prefix = raw.prefix(150)
    return String(prefix) + (prefix.endIndex != raw.endIndex ? "…" : "")
}

struct NoteEditor: View {
    let onSave: (ReadingMark) -> Bool
    let chapterTitle: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var draft: NoteDraft
    @State private var confirming = false

    init(mark: ReadingMark, chapterTitle: String? = nil, onSave: @escaping (ReadingMark) -> Bool) {
        self.onSave = onSave
        self.chapterTitle = chapterTitle
        _draft = State(initialValue: NoteDraft(mark))
    }

    var body: some View {
        VStack(spacing: 0) {
            let saveLabel = draft.failed ? "重试保存" : "保存"
            FolioPaperTopBar(title: draft.original.note.isEmpty ? "写笔记" : "编辑笔记",
                            back: true, closeIdentifier: "note.cancel", closeLabel: "取消", close: close) {
                FolioPaperTopAction(title: saveLabel, action: commit)
                    .disabled(draft.cleanText.isEmpty)
                    .accessibilityIdentifier("note.save")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let chapterTitle {
                        Text(chapterTitle).font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
                    }
                    if !draft.original.quote.isEmpty {
                        markExcerpt(quotedMarkExcerpt(preview(draft.original.quote)), serif: true)
                            .padding(.top, 14).padding(.bottom, 26)
                    }
                    Text("笔记内容").font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                    TextEditor(text: $draft.text)
                        .focused($focused).accessibilityLabel("笔记内容").accessibilityIdentifier("note.text")
                        .font(.folio(16)).scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 55, maxHeight: draft.text.count > 55 ? 155 : 70)
                        .background(FolioColors.panel, in: RoundedRectangle(cornerRadius: 11))
                        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(FolioColors.rule) }
                        .directoryReview(FolioQA.isBoard("F6"), "F6")
                    HStack {
                        if draft.failed { FolioSymbol("warning", size: 23).foregroundStyle(FolioColors.destructive) }
                        Text(draft.failed ? "未保存，草稿仍在" : (draft.dirty ? "有未保存的修改" : "尚无新修改"))
                            .font(.folio(draft.failed ? 15 : 13, draft.failed ? .semibold : .regular))
                            .foregroundStyle(draft.failed ? FolioColors.destructive : FolioColors.secondaryInk)
                            .accessibilityIdentifier("note.state")
                        Spacer()
                        if focused { Button("收起键盘") { focused = false }.font(.folio(13)).frame(minHeight: 44) }
                    }
                    .padding(.top, draft.failed ? 29 : 5)
                    if draft.failed {
                        Text("你可以先复制这段笔记，稍后再试。")
                            .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk).padding(.top, 5)
                            .directoryReview(FolioQA.isBoard("K4"), "K4")
                        Button("复制草稿") { UIPasteboard.general.string = draft.text }
                            .buttonStyle(FolioSecondaryButtonStyle()).padding(.top, 27)
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 40).padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            Button(draft.failed ? "重试保存" : "保存笔记", action: commit)
                .buttonStyle(FolioPrimaryButtonStyle())
                .disabled(draft.cleanText.isEmpty)
                .padding(.horizontal, FolioDesign.inset).padding(.vertical, 10)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper.ignoresSafeArea())
        .interactiveDismissDisabled(draft.dirty)
        .folioConfirmation(isPresented: $confirming, title: "放弃未保存的修改？",
            detail: "本次编辑的内容将丢失。上次保存的笔记仍会保留。",
            confirm: "放弃修改", cancel: "继续编辑", onCancel: { focused = true }) { dismiss() }
        .task {
            if FolioQA.isBoard("K4") {
                _ = draft.commit { _ in false }
            } else if FolioQA.isBoard("F6") {
                draft.text += " "
            } else if FolioQA.isBoard("J6") {
                draft.text += " "
                close()
            } else if FolioQA.board == nil {
                focused = true
            }
        }
    }

    private func commit() {
        if draft.commit(onSave) {
            UIAccessibility.post(notification: .announcement, argument: "笔记已保存")
            dismiss()
        }
    }

    private func close() {
        guard draft.dirty else { dismiss(); return }
        focused = false
        confirming = true
    }
}
