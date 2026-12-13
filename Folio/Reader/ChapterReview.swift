import SwiftUI

struct ChapterRuleOptions: View {
    @Binding var rule: ChapterRule
    @Binding var pattern: String

    var body: some View {
        SettingsChoice(title: "章节规则", values: ChapterRule.allCases, selection: $rule, label: \.rawValue)
        if rule == .custom {
            TextField("章节正则", text: $pattern, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("chapter.pattern")
            Text("逐行完整匹配。例如 ^幕 [0-9]+ .+$").font(.footnote)
        }
    }
}

struct ChapterPreview: View {
    let chapters: [Chapter]
    let report: ChapterReport?
    let rule: ChapterRule

    var body: some View {
        Section("目录预览") {
            if let report {
                Text(report.summary(for: rule)).font(.footnote)
                ForEach(report.warnings, id: \.self) { Text($0).font(.footnote) }
                if !report.examples.isEmpty {
                    NavigationLink("查看编号与重复项") {
                        List(report.examples.indices, id: \.self) { Text(report.examples[$0]) }
                            .listStyle(.plain)
                            .folioPanelTitle("识别问题")
                    }
                }
            }
            ForEach(chapters.prefix(4)) { Text($0.displayTitle) }
            if chapters.count > 4 {
                NavigationLink("查看完整目录 · \(chapters.count) 项") {
                    List(chapters) { Text($0.displayTitle) }
                        .listStyle(.plain)
                        .folioPanelTitle("目录预览")
                }
            }
        }
    }
}

struct ChapterRescanPanel: View {
    let text: String
    let save: ([Chapter]) throws -> Void
    var book: Book? = nil
    var chapterCount: Int? = nil
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.folioOptions) private var optionsMenu
    @State private var options = ImportOptions()
    @State private var ready: ImportOptions?
    @State private var scan: ChapterScan?
    @State private var error: String?
    @State private var subpage: Subpage?

    private enum Subpage: String, Identifiable {
        case issues, preview
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if let subpage, let scan {
                ChapterReviewDetails(scan: scan, source: text as NSString, showingIssues: subpage == .issues,
                                     goBack: { self.subpage = nil })
            } else { mainContent }
        }
        .task(id: options) {
            let request = options
            await rescan(request)
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            FolioPaperTopBar(title: "重新识别目录", back: true, close: { dismiss() }) {
                FolioPaperTopAction(title: "应用", action: commit)
                    .disabled(ready != options || scan == nil)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let book {
                        Button(action: { dismiss() }) { bookRow(book) }
                            .buttonStyle(.plain)
                            .accessibilityHint("返回目录")
                        FolioDivider()
                    }
                    Button(action: chooseRule) {
                        HStack {
                            Text("章节规则").font(.folio(15))
                            Spacer(minLength: 12)
                            Text(options.rule.rawValue).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                            FolioSymbol("right", size: 20).foregroundStyle(FolioColors.secondaryInk)
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    FolioDivider()
                    if options.rule == .custom {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("章节正则").font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                            TextField("章节正则", text: $options.pattern, axis: .vertical)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.folio(16))
                                .padding(.horizontal, 15).padding(.vertical, 17)
                                .frame(minHeight: 56, alignment: .leading)
                                .background(FolioColors.panel, in: RoundedRectangle(cornerRadius: 12))
                                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(FolioColors.rule) }
                                .accessibilityIdentifier("chapter.pattern")
                            Text("逐行完整匹配，最多 240 个字符。")
                                .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                        }
                    }
                    if ready == options, let scan {
                        if options.rule != .custom { resultSection(scan) }
                        previewSection(scan).padding(.top, options.rule == .custom ? 16 : 0)
                        Text("应用会取代手动分章和改名，但阅读位置与批注仍按原文定位。")
                            .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                    } else if ready != options {
                        ProgressView("正在识别").frame(maxWidth: .infinity)
                    }
                    if ready == options, let error {
                        Text(error).font(.folio(14)).foregroundStyle(FolioColors.destructive)
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 34).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)

            Button("应用新目录", action: commit)
                .buttonStyle(FolioPrimaryButtonStyle())
                .disabled(ready != options || scan == nil)
                .padding(.horizontal, FolioDesign.inset)
                .padding(.vertical, 10)
                .directoryReview(FolioQA.isBoard("E2") && ready == options && scan != nil, "E2")
                .directoryReview(FolioQA.isBoard("L6") && ready == options && scan != nil && options.rule == .custom, "L6")
        }
        .background(FolioColors.paper.ignoresSafeArea())
        .foregroundStyle(FolioColors.ink)
    }

    private func rescan(_ request: ImportOptions) async {
        do {
            if ready != nil { try await Task.sleep(for: .milliseconds(250)) }
            let result = try await prepareImportWork {
                try TextImport.scanChapters(in: text, rule: request.rule, pattern: request.pattern)
            }
            try Task.checkCancellation()
            scan = result
            error = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            scan = nil
            self.error = error.localizedDescription
        }
        ready = request
        if FolioQA.isBoard("E3"), let scan, !scan.report.warnings.isEmpty { subpage = .issues }
    }

    init(text: String, save: @escaping ([Chapter]) throws -> Void, book: Book? = nil, chapterCount: Int? = nil) {
        self.text = text
        self.save = save
        self.book = book
        self.chapterCount = chapterCount
        if FolioQA.isBoard("L6") {
            var initial = ImportOptions()
            initial.rule = .custom
            initial.pattern = "^第[一二三四五六七八九十百]+章.*$"
            _options = State(initialValue: initial)
        }
    }

    private func bookRow(_ book: Book) -> some View {
        HStack(spacing: 18) {
            ShelfCover(title: book.title, author: book.author, key: book.id, coverURL: library.coverURL(for: book.id))
                .frame(width: 55, height: 77)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 9) {
                Text(book.title).font(.folioSerif(18, .bold))
                Text([book.format.name, chapterCount.map { "当前 \($0) 章" }].compactMap { $0 }.joined(separator: "   ·   "))
                    .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
            }
            Spacer(minLength: 0)
            FolioSymbol("right", size: 23)
                .foregroundStyle(FolioColors.secondaryInk).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.bottom, 10)
    }

    private func resultSection(_ scan: ChapterScan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("识别结果").font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
            HStack {
                Text("\(scan.chapters.count) 章").font(.folioSerif(30, .semibold))
                Spacer()
                if scan.report.needsReview {
                    Button("\(issueCount(scan.report)) 处待核对") { subpage = .issues }
                        .font(.folio(14, .medium)).foregroundStyle(FolioColors.warning)
                        .frame(minHeight: 44).buttonStyle(.plain)
                }
            }
            FolioDivider().padding(.top, 19)
        }
        .padding(.vertical, 10)
    }

    private func previewSection(_ scan: ChapterScan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("目录预览").font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
                Spacer()
                if !scan.report.warnings.isEmpty {
                    Button("查看编号与重复项") { subpage = .issues }
                        .frame(minHeight: 44).buttonStyle(.plain)
                        .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                }
            }
            .padding(.bottom, 8)
            ForEach(scan.chapters.prefix(4)) { chapter in
                Text(chapter.displayTitle).font(.folio(15))
                    .frame(maxWidth: .infinity, minHeight: 51, alignment: .leading)
                FolioDivider()
            }
            if scan.chapters.count > 4 {
                Button("查看完整目录 · \(scan.chapters.count) 项") { subpage = .preview }
                    .frame(minHeight: 44).buttonStyle(.plain)
                    .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
            }
        }
    }

    private func chooseRule() {
        optionsMenu(title: "章节规则", cancelTitle: "完成", choices: ChapterRule.folioChoices(selection: $options.rule))
    }

    private func commit() {
        guard ready == options, let scan else { return }
        do { try save(scan.chapters); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

private func issueCount(_ report: ChapterReport) -> Int {
    report.emptyHeadings + report.numberingCount + report.duplicateCount + report.longBlocks + (report.noHeadingsInLongText ? 1 : 0)
}

private struct ChapterReviewDetails: View {
    let scan: ChapterScan
    let source: NSString
    let showingIssues: Bool
    let goBack: () -> Void
    @State private var checking: Chapter?

    var body: some View {
        VStack(spacing: 0) {
            FolioPaperTopBar(title: showingIssues ? "识别问题" : "目录预览", back: true, close: goBack) {
                FolioPaperTopAction(title: "完成", action: goBack)
            }
            if showingIssues {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("\(issueCount(scan.report)) 处待核对").font(.folioSerif(28, .semibold))
                            .accessibilityAddTraits(.isHeader)
                            .directoryReview(FolioQA.isBoard("E3"), "E3")
                        Text("这些标题保留在目录中，你可以核对后再修改。")
                            .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        ForEach(Array(scan.report.warnings.enumerated()), id: \.offset) { _, warning in
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    FolioSymbol("warning", size: 22).foregroundStyle(FolioColors.warning)
                                        .accessibilityHidden(true)
                                    Text(issueTitle(warning)).font(.folio(16, .semibold))
                                }
                                Text(warning).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                                ForEach(scan.report.examples.filter {
                                    ($0.hasPrefix("编号") && warning.contains("编号不连续"))
                                        || ($0.hasPrefix("重复") && warning.contains("重复"))
                                }, id: \.self) { example in
                                    if let chapter = exampleChapter(example) {
                                        Text(example).font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                                        Button {
                                            checking = chapter
                                        } label: {
                                            HStack {
                                                Text(chapter.displayTitle).font(.folio(15, .medium))
                                                Spacer()
                                                Text("核对").font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                                                FolioSymbol("right", size: 20)
                                                    .foregroundStyle(FolioColors.secondaryInk).accessibilityHidden(true)
                                            }
                                            .frame(minHeight: 48).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Text(example).font(.folio(15)).padding(.vertical, 8)
                                    }
                                }
                                FolioDivider()
                            }
                            .padding(.top, 20)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(FolioDesign.inset)
                }
                Button("返回目录预览", action: goBack)
                    .buttonStyle(FolioPrimaryButtonStyle()).padding(.horizontal, FolioDesign.inset).padding(.vertical, 10)
            } else {
                List(scan.chapters) { chapter in
                    Text(chapter.displayTitle).font(.folio(15))
                        .listRowBackground(Color.clear).listRowSeparatorTint(FolioColors.rule)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(FolioColors.paper.ignoresSafeArea())
        .foregroundStyle(FolioColors.ink)
        .sheet(item: $checking) { chapter in
            VStack(spacing: 0) {
                FolioPaperTopBar(title: "核对章节", close: { checking = nil }) { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(chapter.displayTitle).font(.folioSerif(20, .semibold)).accessibilityAddTraits(.isHeader)
                        Text(chapterExcerpt(chapter)).font(.folioSerif(17))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(FolioDesign.inset)
                }
            }
            .foregroundStyle(FolioColors.ink)
            .background(FolioColors.panel.ignoresSafeArea())
            .presentationBackground(FolioColors.panel)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func issueTitle(_ warning: String) -> String {
        if warning.contains("编号不连续") { return "编号不连续" }
        if warning.contains("编号重复") { return "标题重复" }
        if warning.contains("异常长") { return "正文异常长" }
        if warning.contains("未识别") { return "未识别到标题" }
        if warning.contains("前置目录") { return "疑似前置目录" }
        if warning.contains("列表式编号") { return "编号缺少章节依据" }
        return "无独立正文的标题"
    }

    private func exampleChapter(_ diagnostic: String) -> Chapter? {
        guard let separator = diagnostic.range(of: " · ") else { return nil }
        let title = diagnostic[separator.upperBound...]
        return scan.chapters.first { $0.displayTitle == title }
    }

    private func chapterExcerpt(_ chapter: Chapter) -> String {
        guard chapter.bodyStart < source.length else { return "无单独正文。" }
        let next = scan.chapters.first { $0.start > chapter.start }?.start ?? source.length
        let length = max(0, min(320, next - chapter.bodyStart, source.length - chapter.bodyStart))
        guard length > 0 else { return "无单独正文。" }
        let range = source.rangeOfComposedCharacterSequences(for: NSRange(location: chapter.bodyStart, length: length))
        return source.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            + (chapter.bodyStart + length < next ? "…" : "")
    }
}

struct ChapterBatchEditPanel: View {
    let chapters: [Chapter]
    let save: ([Chapter]) throws -> Void
    var anchor: Int = 0
    @Environment(\.dismiss) private var dismiss
    @State private var edits: [Int: String] = [:]
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            FolioPaperTopBar(title: "批量改名", back: true, close: { dismiss() }) {
                FolioPaperTopAction(title: "保存", action: commit).disabled(edits.isEmpty)
            }
            Text("逐项修改章名，章节顺序与正文保持不变。")
                .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 27).padding(.bottom, 31)
                .directoryReview(FolioQA.isBoard("E4"), "E4")
            ScrollViewReader { proxy in
                List(chapters) { chapter in
                    HStack(spacing: 16) {
                        if let ordinal = ChapterReport.ordinal(chapter.number) {
                            Text(ordinal.formatted(.number.precision(.integerLength(2...))))
                                .font(.folioNumber(16)).foregroundStyle(FolioColors.muted)
                                .frame(minWidth: 36, alignment: .leading)
                                .accessibilityHidden(true)
                        }
                        TextField("章节标题", text: Binding(
                            get: { edits[chapter.id] ?? (chapter.number.isEmpty ? chapter.displayTitle : chapter.openingTitle) },
                            set: { edits[chapter.id] = $0 }
                        ))
                        .font(.folioSerif(17))
                        .accessibilityLabel("修改 \(chapter.displayTitle)")
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 65)
                    .background(FolioColors.panel, in: RoundedRectangle(cornerRadius: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: FolioDesign.inset, bottom: 8, trailing: FolioDesign.inset))
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .task {
                    guard chapters.indices.contains(anchor) else { return }
                    await Task.yield()
                    let start = max(0, anchor - 4)
                    proxy.scrollTo(chapters[start].id, anchor: .top)
                    if FolioQA.isBoard("E4"), anchor > 1 {
                        let chapter = chapters[anchor - 2]
                        edits[chapter.id] = chapter.openingTitle + " "
                    }
                }
            }
            Button("保存修改", action: commit)
                .buttonStyle(FolioPrimaryButtonStyle()).disabled(edits.isEmpty)
                .padding(.horizontal, FolioDesign.inset).padding(.vertical, 10)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper.ignoresSafeArea())
        .folioNotice("无法保存目录", message: $error)
    }

    private func commit() {
        let updated = chapters.map { chapter in
            guard let title = edits[chapter.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, title != chapter.displayTitle else { return chapter }
            var renamed = chapter
            if let parts = TextImport.heading(title) {
                renamed.number = parts.0
                renamed.title = parts.1
            } else { renamed.title = title }
            return renamed
        }
        do { try save(updated); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
