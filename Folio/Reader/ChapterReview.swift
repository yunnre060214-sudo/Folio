import SwiftUI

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
        // A concrete parent owns the scan task. Switching between preview and
        // diagnostics must not start another scan and erase unsaved renames.
        VStack(spacing: 0) {
            if let subpage, let scan {
                ChapterReviewDetails(scan: scan, source: text as NSString, showingIssues: subpage == .issues,
                                     goBack: { self.subpage = nil }, rename: renamePreviewChapter)
            } else { mainContent }
        }
        .task(id: options) {
            let request = options
            guard ready != request else { return }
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
                    .padding(.vertical, -4)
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
        .padding(.bottom, 4)
    }

    private func resultSection(_ scan: ChapterScan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("识别结果").font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
            HStack {
                Text("\(scan.chapters.count) 章").font(.folioSerif(30, .semibold))
                Spacer()
                if scan.report.needsReview {
                    Button("\(scan.report.reviewCount) 处待核对") { subpage = .issues }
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
            // The overview samples actual chapters; the complete directory still includes volume dividers.
            let sample = Array(scan.chapters.lazy.filter { !TextImport.isVolume($0.number) }.prefix(4))
            ForEach(sample.isEmpty ? Array(scan.chapters.prefix(4)) : sample) { chapter in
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

    private func renamePreviewChapter(at start: Int, title: String) -> Bool {
        guard ready == options, let scan,
              let index = scan.chapters.firstIndex(where: { $0.start == start }),
              let updated = ChapterReviewTitle.rename(scan.chapters[index], to: title) else { return false }
        var chapters = scan.chapters
        chapters[index] = updated
        var report = scan.report
        // The engine's first diagnostic pass runs before synthetic introductions/continuations are appended.
        report.inspect(chapters.filter(\.opensPage))
        self.scan = ChapterScan(chapters: chapters, report: report)
        return true
    }

    private func commit() {
        guard ready == options, let scan else { return }
        do { try save(scan.chapters); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

struct ChapterReviewDetails: View {
    let scan: ChapterScan
    let source: NSString
    let showingIssues: Bool
    let goBack: () -> Void
    private let rename: ((Int, String) -> Bool)?
    @State private var checking: Chapter?
    @State private var draftTitle = ""

    init(scan: ChapterScan, source: NSString, showingIssues: Bool,
         goBack: @escaping () -> Void, rename: ((Int, String) -> Bool)? = nil) {
        self.scan = scan
        self.source = source
        self.showingIssues = showingIssues
        self.goBack = goBack
        self.rename = rename
    }

    private var orderedWarnings: [ChapterReport.Warning] {
        scan.report.reviewWarnings.enumerated().sorted { left, right in
            let preceding = scan.report.reviewExamples.first { $0.issue == left.element.id }?.chapterStart ?? Int.max
            let following = scan.report.reviewExamples.first { $0.issue == right.element.id }?.chapterStart ?? Int.max
            return preceding == following ? left.offset < right.offset : preceding < following
        }.map(\.element)
    }

    var body: some View {
        VStack(spacing: 0) {
            FolioPaperTopBar(title: showingIssues ? "识别问题" : "目录预览", back: true, close: goBack) {
                FolioPaperTopAction(title: "完成", action: goBack)
                    .accessibilityIdentifier("chapter.issue.done")
            }
            if showingIssues {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(scan.report.needsReview ? "\(scan.report.reviewCount) 处待核对"
                             : (scan.report.reviewWarnings.isEmpty ? "暂无待核对项" : "识别提示"))
                            .font(.folioSerif(28, .black))
                            .accessibilityAddTraits(.isHeader)
                            .directoryReview(FolioQA.isBoard("E3") && scan.report.needsReview, "E3")
                        Text(scan.report.needsReview ? "可回看原文，再核对目录中的标题。"
                             : (scan.report.reviewWarnings.isEmpty ? "当前目录没有需要核对的问题。"
                                : "以下内容按原样保留在正文里，无需额外修改。"))
                            .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        ForEach(orderedWarnings) { warning in
                            let examples = scan.report.reviewExamples.filter { $0.issue == warning.id }
                            VStack(alignment: .leading, spacing: 14) {
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    FolioSymbol("warning", size: 22).foregroundStyle(FolioColors.warning)
                                        .accessibilityHidden(true)
                                    Text(issueTitle(warning.id)).font(.folio(17, .medium))
                                }
                                if examples.count != 1 || scan.report.count(for: warning.id) != 1 {
                                    Text(warning.message).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                                }
                                ForEach(examples) { example in
                                    if let chapter = scan.chapter(for: example) {
                                        Text(example.explanation).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                                        Button {
                                            draftTitle = chapter.displayTitle
                                            checking = chapter
                                        } label: {
                                            HStack {
                                                Text(chapter.displayTitle).font(.folio(16))
                                                Spacer()
                                                Text("核对").font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                                                FolioSymbol("right", size: 20)
                                                    .foregroundStyle(FolioColors.secondaryInk)
                                            }
                                            .frame(minHeight: 48).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.top, 14)
                                        .accessibilityIdentifier("chapter.issue.\(example.issue).\(example.chapterStart)")
                                    } else {
                                        Text(example.label).font(.folio(15)).padding(.vertical, 8)
                                    }
                                }
                                FolioDivider()
                            }
                            .padding(.top, 39)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, FolioDesign.inset)
                    .padding(.top, 14).padding(.bottom, FolioDesign.inset)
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
                FolioPaperTopBar(title: "核对章节", closeIdentifier: "chapter.issue.excerpt.close", close: { checking = nil }) { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(chapter.displayTitle).font(.folioSerif(20, .semibold)).accessibilityAddTraits(.isHeader)
                        Text(chapterExcerpt(chapter)).font(.folioSerif(17))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            .accessibilityIdentifier("chapter.issue.excerpt")
                        if let rename {
                            FolioDivider()
                            Text("章节标题").font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                            TextField("章节标题", text: $draftTitle)
                                .submitLabel(.done)
                                .onSubmit { stage(chapter, action: rename) }
                                .font(.folio(16))
                                .padding(14)
                                .background(FolioColors.paper, in: RoundedRectangle(cornerRadius: 12))
                                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(FolioColors.rule) }
                                .accessibilityIdentifier("chapter.review.title")
                            Text("只修改目录预览。选择「应用新目录」后，才会更新原书目录。")
                                .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                            Button("暂存修改") { stage(chapter, action: rename) }
                            .buttonStyle(FolioPrimaryButtonStyle())
                            .disabled(!canStage(chapter))
                            .accessibilityIdentifier("chapter.review.stage")
                        }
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

    private func canStage(_ chapter: Chapter) -> Bool {
        ChapterReviewTitle.rename(chapter, to: draftTitle) != nil &&
            draftTitle.trimmingCharacters(in: .whitespacesAndNewlines) != chapter.displayTitle
    }

    private func stage(_ chapter: Chapter, action: (Int, String) -> Bool) {
        guard canStage(chapter), action(chapter.start, draftTitle) else { return }
        checking = nil
    }

    private func issueTitle(_ issue: ChapterReport.Issue) -> String {
        switch issue {
        case .numbering: return "编号不连续"
        case .duplicate: return "标题重复"
        case .longBody: return "正文异常长"
        case .unrecognized: return "未识别到标题"
        case .contents: return "疑似前置目录"
        case .weakNumbering: return "编号缺少章节依据"
        case .emptyBody: return "无独立正文的标题"
        }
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
