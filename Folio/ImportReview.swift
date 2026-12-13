import SwiftUI

struct ImportRequest: Identifiable {
    let id = UUID()
    let files: [ImportFileAccess]
}

struct ImportReview: View {
    let request: ImportRequest
    let finished: (Book?) -> Void
    var reselect: () -> Void = {}

    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var batch: ImportBatch?
    @State private var index = 0
    @State private var current: BookImportSource?
    @State private var successful: [ImportedEdition] = []
    @State private var failures: [ImportFailure] = []
    @State private var bulk = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var skipped: [String] = []
    @State private var saveTask: Task<Void, Never>?
    @State private var inspectingFailure: ImportFailure?

    private struct ImportedEdition: Identifiable {
        let book: Book
        let chapters: Int
        var id: String { book.id }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let batch, index >= batch.inputs.count {
                    if let failure = inspectingFailure {
                        failurePage(failure)
                    } else {
                        summary
                    }
                } else if let current, let batch, batch.inputs.indices.contains(index) {
                    ImportPreviewPanel(source: current, fileLabel: batch.inputs[index].label,
                                       index: index, total: batch.inputs.count, duplicate: library.duplicate(of: current),
                                       canBatch: index + 1 < batch.inputs.count && !bulk, saving: saving,
                                       saveError: saveError, close: { close() }, skip: skip, save: save)
                        .id(index)
                } else {
                    VStack(spacing: 0) {
                        ShelfPanelHeader(title: "导入书籍", leadingIcon: "close", leadingTitle: "关闭",
                                         back: { close() }, actionTitle: "关闭", action: { close() })
                        VStack(spacing: 10) {
                            ProgressView().tint(FolioColors.accent)
                            if let batch {
                                Text("正在处理第 \(index + 1) 项，共 \(batch.inputs.count) 项")
                                    .font(.folio(14))
                            } else {
                                Text("正在读取导入文件").font(.folio(14))
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .background(FolioColors.paper.ignoresSafeArea())
            .foregroundStyle(FolioColors.ink)
            .toolbar(.hidden, for: .navigationBar)
        }
        .folioOptionHost()
        .interactiveDismissDisabled()
        .task {
            let files = request.files
            do {
                let result = try await prepareImportWork { try BookLoader.batch(files) }
                try Task.checkCancellation()
                failures = result.failures
                batch = result
                if result.inputs.isEmpty && result.failures.count == 1 {
                    inspectingFailure = result.failures.first
                }
            } catch is CancellationError {
                return
            } catch {
                let failure = ImportFailure(name: "导入文件", message: ImportIssue(error).message, retry: nil)
                failures = [failure]
                inspectingFailure = failure
                batch = ImportBatch()
            }
        }
        .task(id: batch?.inputs.indices.contains(index) == true ? index : nil) {
            guard let batch, batch.inputs.indices.contains(index) else { return }
            let input = batch.inputs[index]
            let timing = ReadingTrace.signposter.beginInterval("Read Import Item", "\(index + 1)")
            defer { ReadingTrace.signposter.endInterval("Read Import Item", timing) }
            do {
                let source = try await prepareImportWork { try input.read() }
                try Task.checkCancellation()
                if bulk, library.duplicate(of: source) == nil {
                    do {
                        let preview = try await prepareImportWork { try BookLoader.prepare(source) }
                        try Task.checkCancellation()
                        if preview.needsReview || library.sameTitle(as: preview.item.book.title, excluding: source) != nil {
                            bulk = false
                            current = source
                            return
                        }
                        saving = true
                        defer { saving = false }
                        let book = try await library.storeImport(preview, source: source, decision: .add)
                        successful.append(edition(book, preview: preview))
                        advance()
                        return
                    } catch is CancellationError {
                        return
                    } catch {
                        bulk = false
                    }
                }
                bulk = false
                current = source
            } catch is CancellationError {
                return
            } catch {
                let issue = ImportIssue(error, name: input.label)
                let failure = ImportFailure(name: input.label, message: issue.message, retry: issue.canRetry ? .item(input) : nil)
                failures.append(failure)
                advance()
                if index >= batch.inputs.count && successful.isEmpty && failures.count == 1 {
                    inspectingFailure = failure
                }
            }
        }
    }

    private var summary: some View {
        VStack(spacing: 0) {
            ShelfPanelHeader(title: "导入结果", leadingIcon: "close", leadingTitle: "关闭",
                             back: { close() }, actionTitle: "完成", action: { close() })
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    FolioSymbol(successful.isEmpty ? "warning" : "checkCircle", size: 49)
                        .foregroundStyle(FolioColors.accent)
                        .accessibilityHidden(true)
                        .padding(.top, 48)
                    Text("已导入 \(successful.count) 本书")
                        .font(.folioSerif(28, .black))
                        .accessibilityLabel("已导入 \(successful.count) 本")
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(FolioQA.isBoard("C5") ? "review.C5" : "import.summary.count")
                        .padding(.top, 27)
                    Text("共 \(successful.count + skipped.count + failures.count) 个项目，跳过 \(skipped.count) 项，失败 \(failures.count) 项。")
                        .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        .padding(.top, 16)
                        .accessibilityLabel(skipped.isEmpty ? "没有跳过的项目" : "已跳过 \(skipped.count) 项")
                    ForEach(Array(successful.enumerated()), id: \.element.id) { position, edition in
                        Button { close(open: edition.book) } label: {
                            ShelfBookSummary(title: edition.book.title,
                                             subtitle: "\(edition.book.format.name)   ·   \(edition.chapters) 章",
                                             author: edition.book.author, key: edition.book.id,
                                             coverURL: library.coverURL(for: edition.book.id)) {
                                ShelfBookChevron()
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: 90, alignment: .top)
                        .padding(.top, position == 0 ? 39 : 18)
                    }
                    if !successful.isEmpty && (!skipped.isEmpty || !failures.isEmpty) {
                        Color.clear.frame(height: 22).accessibilityHidden(true)
                    }
                    ForEach(Array(skipped.enumerated()), id: \.offset) { _, name in
                        HStack {
                            Text(name).font(.folio(16))
                            Spacer(minLength: 10)
                            Text("已跳过").font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        }
                        .frame(minHeight: 56)
                        FolioDivider()
                    }
                    ForEach(failures) { failure in
                        Button {
                            inspectingFailure = failure
                        } label: {
                            HStack(spacing: 14) {
                                FolioSymbol("warning", size: 22)
                                    .foregroundStyle(FolioColors.destructive)
                                Text(failure.name).font(.folio(16))
                                    .foregroundStyle(FolioColors.destructive)
                                Spacer(minLength: 8)
                                Text("导入失败").font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                                ShelfBookChevron(size: 20)
                            }
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        FolioDivider()
                    }
                    if successful.count == 1, failures.isEmpty, let edition = successful.first {
                        Button("开始阅读《\(edition.book.title)》") { close(open: edition.book) }
                            .font(.folio(16, .medium)).foregroundStyle(FolioColors.accent)
                            .buttonStyle(.plain)
                            .frame(minHeight: FolioDesign.tapTarget)
                            .accessibilityIdentifier("import.read")
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.bottom, 18)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionFooter {
                    ShelfActionButton(title: "返回书架") { close() }
                        .accessibilityIdentifier("import.done")
                }
            }
        }
    }

    private func failurePage(_ failure: ImportFailure) -> some View {
        let isArchive = (failure.name as NSString).pathExtension.lowercased() == "zip"
        let isolatedFailure = successful.isEmpty && skipped.isEmpty && failures.count == 1
        return VStack(spacing: 0) {
            ShelfPanelHeader(title: "导入失败", leadingIcon: "left", leadingTitle: "返回导入结果",
                             back: { inspectingFailure = nil }, actionTitle: "关闭",
                             action: { if isolatedFailure { close() } else { inspectingFailure = nil } })
            ScrollView {
                VStack(spacing: 0) {
                    FolioSymbol("warning", size: 36)
                        .foregroundStyle(FolioColors.accent)
                        .frame(width: 74, height: 74)
                        .background(FolioColors.selection, in: Circle())
                        .accessibilityHidden(true)
                        .padding(.top, 91)
                    Text(isArchive ? "无法打开压缩包" : "无法导入文件")
                        .font(.folioSerif(22, .semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(FolioQA.isBoard("C6") ? "review.C6" : "import.failure.title")
                        .padding(.top, 24)
                    Text("\(failure.name)：\(failure.message)")
                        .font(.folio(15)).foregroundStyle(FolioColors.secondaryInk)
                        .multilineTextAlignment(.center).lineSpacing(5)
                        .padding(.top, 16)
                        .frame(maxWidth: 318)
                    ShelfActionButton(title: "重新选择文件") { reselect(); close() }
                        .frame(maxWidth: 192)
                        .padding(.top, 37)
                }
                .padding(.horizontal, FolioDesign.inset)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionFooter(bottom: 7) {
                    ShelfActionButton(title: "重试", kind: .secondary) {
                        guard let retryAction = failure.retry else { return }
                        retry(failure.id, action: retryAction)
                    }
                    .disabled(failure.retry == nil || saving)
                    .accessibilityLabel("重试\(failure.name)")
                    Button("跳过失败项") {
                        if isolatedFailure { close() }
                        else { inspectingFailure = nil }
                    }
                    .buttonStyle(.plain).font(.folio(15, .medium))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                }
            }
        }
    }

    private func edition(_ book: Book, preview: PreparedBook) -> ImportedEdition {
        ImportedEdition(book: book, chapters: preview.item.document.chapters.count)
    }

    private func save(_ preview: PreparedBook, _ decision: Library.ImportDecision, _ startBulk: Bool) {
        guard let current, !saving else { return }
        saving = true
        saveError = nil
        saveTask = Task { @MainActor in
            defer {
                saving = false
                saveTask = nil
            }
            do {
                let book = try await library.storeImport(preview, source: current, decision: decision)
                successful.append(edition(book, preview: preview))
                if startBulk { bulk = true }
                advance()
            } catch is CancellationError {
                return
            } catch {
                saveError = ImportIssue(error, name: current.filename).message
            }
        }
    }

    private func skip(_ failure: ImportIssue?) {
        guard !saving, let batch, batch.inputs.indices.contains(index) else { return }
        let item = batch.inputs[index]
        if let failure {
            failures.append(ImportFailure(name: item.label, message: failure.message, retry: failure.canRetry ? .item(item) : nil))
        } else {
            skipped.append(item.label)
        }
        advance()
    }

    private func advance() {
        current = nil
        saveError = nil
        index += 1
    }

    private func close(open book: Book? = nil) {
        saveTask?.cancel()
        finished(book)
        dismiss()
    }

    private func retry(_ id: UUID, action: ImportFailure.Retry) {
        guard !saving else { return }
        inspectingFailure = nil
        bulk = false
        switch action {
        case .item(let input):
            failures.removeAll { $0.id == id }
            batch?.inputs.append(input)
        case .file(let file):
            saving = true
            saveTask = Task { @MainActor in
                defer {
                    saveTask = nil
                    saving = false
                }
                do {
                    let result = try await prepareImportWork { try BookLoader.batch([file]) }
                    try Task.checkCancellation()
                    failures.removeAll { $0.id == id }
                    failures.append(contentsOf: result.failures)
                    batch?.inputs.append(contentsOf: result.inputs)
                } catch is CancellationError {
                    return
                } catch {
                    failures.removeAll { $0.id == id }
                    let issue = ImportIssue(error, name: file.url.lastPathComponent)
                    failures.append(ImportFailure(name: file.url.lastPathComponent, message: issue.message,
                                                  retry: issue.canRetry ? .file(file) : nil))
                }
            }
        }
    }
}

private struct ImportPreviewPanel: View {
    let source: BookImportSource
    let fileLabel: String
    let index: Int
    let total: Int
    let duplicate: Book?
    let canBatch: Bool
    let saving: Bool
    let saveError: String?
    let close: () -> Void
    let skip: (ImportIssue?) -> Void
    let save: (PreparedBook, Library.ImportDecision, Bool) -> Void

    @State private var options: ImportOptions = {
        var preferences = ImportOptions()
        // The photographed design represents the option enabled; real imports retain the existing default.
        if FolioQA.isBoard("C1", "C2", "C3", "J2") { preferences.filterAds = true }
        return preferences
    }()
    @State private var ready: ImportOptions?
    @State private var preview: PreparedBook?
    @State private var previewError: ImportIssue?
    @State private var showDuplicate = false
    @State private var presentedDuplicate = false
    @State private var showComparison = true
    @State private var details: ImportDetails?
    @State private var oldChapterCount: Int?
    @EnvironmentObject private var library: Library
    @Environment(\.folioOptions) private var choose
    @ScaledMetric(relativeTo: .body) private var rowHeight = 58.0

    private enum ImportDetails: String, Identifiable {
        case file, directory, issues, existing
        var id: String { rawValue }
    }

    var body: some View {
        let activePreview = ready == options ? preview : nil
        let error = ready == options ? previewError : nil
        let sameTitle = duplicate == nil ? activePreview.flatMap { library.sameTitle(as: $0.item.book.title, excluding: source) } : nil
        Group {
            if showComparison, let preview = activePreview, let sameTitle {
                versionComparison(preview: preview, book: sameTitle)
            } else {
                previewPage(preview: activePreview, error: error, sameTitle: sameTitle)
            }
        }
        .folioModalOverlay(isPresented: $showDuplicate, title: "已导入相同原文件", closeTitle: "跳过",
                           onCloseButton: { skip(nil) }) {
            if let activePreview, let duplicate {
                duplicateActions(preview: activePreview, book: duplicate)
            }
        }
        .fullScreenCover(item: $details) { destination in
            ImportDetailsScreen(page: destination, preview: activePreview, rule: options.rule,
                                filename: fileLabel, formattedBytes: formattedBytes, format: source.format.name,
                                existing: sameTitle, existingChapterCount: oldChapterCount) { details = nil }
        }
        .task(id: options) {
            let request = options
            do {
                if ready != nil { try await Task.sleep(for: .milliseconds(250)) }
                let result = try await prepareImportWork { try BookLoader.prepare(source, options: request) }
                try Task.checkCancellation()
                preview = result
                previewError = nil
                if duplicate != nil, !presentedDuplicate {
                    presentedDuplicate = true
                    showDuplicate = true
                }
                if FolioQA.isBoard("C2") { showEncoding(result.encoding) }
                if FolioQA.isBoard("C3") { showRules() }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                preview = nil
                previewError = ImportIssue(error, name: source.filename)
            }
            ready = request
        }
        .task(id: sameTitle?.id) {
            if let sameTitle, let document = try? await library.document(sameTitle.id), !Task.isCancelled {
                oldChapterCount = document.chapters.count
            }
        }
    }

    private func previewPage(preview: PreparedBook?, error: ImportIssue?, sameTitle: Book?) -> some View {
        VStack(spacing: 0) {
            ShelfPanelHeader(title: "导入书籍", leadingIcon: "close", leadingTitle: saving ? "取消导入" : "关闭",
                             back: close, actionTitle: error == nil ? "跳过" : "跳过失败项",
                             action: { skip(error) }, enabled: !saving)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button { details = .file } label: {
                        sourceRow(preview, subtitle: [fileLabel, formattedBytes].joined(separator: "   ·   "))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 26)
                    .padding(.bottom, 36)
                    if total > 1 {
                        Text("第 \(index + 1) 项，共 \(total) 项 · 剩余 \(total - index - 1) 项")
                            .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                            .padding(.bottom, 18)
                    }
                    if source.format != .epub {
                        sectionLabel("文本解析").padding(.bottom, 6)
                        importRow("编码", value: encodingLabel(preview?.encoding)) { showEncoding(preview?.encoding) }
                        if source.format == .txt {
                            importRow("章节规则", value: options.rule.rawValue) { showRules() }
                            if options.rule == .custom {
                                VStack(alignment: .leading, spacing: 8) {
                                    TextField("章节正则", text: $options.pattern, axis: .vertical)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .accessibilityIdentifier("chapter.pattern")
                                    Text("逐行完整匹配。例如 ^幕 [0-9]+ .+$")
                                        .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                                }.padding(.vertical, 12)
                                FolioDivider()
                            }
                            Toggle("过滤常见下载站广告行", isOn: $options.filterAds)
                                .tint(FolioColors.accent)
                                .font(.folio(16))
                                .padding(.trailing, 2)
                                .frame(minHeight: rowHeight)
                            FolioDivider()
                            if options.filterAds, let preview, preview.removedAds > 0 {
                                Text("移除 \(preview.removedAds) 行，原文件仍可导出")
                                    .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                                    .padding(.top, 8)
                            }
                        }
                    }
                    if let preview {
                        parsedPreview(preview)
                    } else if let error {
                        Text(error.message)
                            .font(.folio(15)).foregroundStyle(FolioColors.destructive)
                            .padding(.top, 26)
                    } else {
                        ProgressView("正在解析").tint(FolioColors.accent)
                            .frame(maxWidth: .infinity).padding(.top, 28)
                    }
                    if let saveError {
                        Text(saveError).font(.folio(15)).foregroundStyle(FolioColors.destructive)
                            .padding(.top, 15)
                    }
                    if let sameTitle, preview != nil {
                        Button("核对与《\(sameTitle.title)》的差异") { showComparison = true }
                            .font(.folio(16, .medium)).buttonStyle(.plain)
                            .foregroundStyle(FolioColors.accent).padding(.top, 15)
                    }
                    if canBatch, duplicate == nil, sameTitle == nil {
                        Text("批量导入时，其余书籍使用默认设置，遇到同名、重复、编码或分章异常时暂停确认。")
                            .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                            .padding(.top, 17)
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.bottom, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(saving)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionFooter {
                    if saving {
                        ProgressView("正在保存")
                            .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                    } else if let preview {
                        if duplicate != nil {
                            ShelfActionButton(title: "处理重复原文件") { showDuplicate = true }
                                .accessibilityIdentifier("import.duplicate.reopen")
                        } else if sameTitle != nil {
                            ShelfActionButton(title: "核对版本") { showComparison = true }
                        } else {
                            if canBatch {
                                ShelfActionButton(title: "批量导入", kind: .secondary) { save(preview, .add, true) }
                                    .accessibilityLabel("导入本书及其余书籍")
                            }
                            ShelfActionButton(title: "导入本书") { save(preview, .add, false) }
                                .accessibilityIdentifier("import.commit")
                        }
                    }
                }
            }
        }
    }

    private func parsedPreview(_ result: PreparedBook) -> some View {
        let chapters = result.item.document.chapters
        let reviewCount = result.report?.reviewCount ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            if let warning = result.encodingWarning {
                Text(warning).font(.folio(14)).foregroundStyle(FolioColors.warning)
                    .padding(.bottom, 18)
            }
            Button { details = reviewCount > 0 ? .issues : .directory } label: {
                HStack {
                    sectionLabel("目录预览")
                    Spacer(minLength: 8)
                    Text("\(chapters.count) 章" + (reviewCount > 0 ? "   ·   \(reviewCount) 处待核对" : ""))
                        .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                }
                .frame(minHeight: FolioDesign.tapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(FolioQA.isBoard("C1") ? "review.C1" : "import.preview.ready")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(chapters.prefix(2)) { chapter in
                    Text(chapter.displayTitle).font(.folioSerif(16))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
            .padding(.top, 4)
            .padding(.bottom, 4)
            .background(FolioColors.surface, in: .rect(cornerRadius: 12))
            .padding(.top, 4)
            if !result.excerpt.isEmpty {
                sectionLabel("正文预览").padding(.top, 26)
                Text(result.excerpt.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? result.excerpt)
                    .font(.folio(14))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .lineSpacing(6).lineLimit(2)
                    .textSelection(.enabled)
                    .padding(.top, 12)
            }
        }
        .padding(.top, 22)
    }

    private func versionComparison(preview: PreparedBook, book: Book) -> some View {
        VStack(spacing: 0) {
            ShelfPanelHeader(title: "核对版本", leadingIcon: "left", leadingTitle: "返回导入预览",
                             back: { showComparison = false }, actionTitle: "跳过", action: { skip(nil) }, enabled: !saving)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("同名书籍，内容不同").font(.folioSerif(28, .black))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(FolioQA.isBoard("C4") ? "review.C4" : "import.comparison.title")
                    Text("两份原文件的内容有差异，导入后将分开保存。")
                        .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        .padding(.top, 12)
                    sectionLabel("书架中的版本").padding(.top, 69)
                    Button { details = .existing } label: {
                        ShelfBookSummary(title: book.title,
                                         subtitle: [book.position > 0 ? "已读 " + book.folioShelfStatus : book.folioShelfStatus,
                                                    oldChapterCount.map { "\($0) 章" } ?? "", "\(book.marks.count) 条记录"]
                                            .filter { !$0.isEmpty }.joined(separator: "   ·   "),
                                         author: book.author, key: book.id, coverURL: library.coverURL(for: book.id)) {
                            ShelfBookChevron()
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 22).padding(.bottom, 34)
                    FolioDivider()
                    sectionLabel("准备导入的版本").padding(.top, 33)
                    Button { details = .file } label: {
                        sourceRow(preview, subtitle: "\(fileLabel)   ·   \(preview.item.document.chapters.count) 章")
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 22)
                    Text("原书的进度、书签和笔记都会保留在原书中。")
                        .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        .padding(.top, 65)
                    if total > 1 {
                        Text("第 \(index + 1) 项，共 \(total) 项 · 剩余 \(total - index - 1) 项")
                            .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                            .padding(.top, 12)
                    }
                    if let saveError {
                        Text(saveError).font(.folio(15)).foregroundStyle(FolioColors.destructive)
                            .padding(.top, 15)
                    }
                }
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 16)
                .padding(.bottom, 18)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionFooter(bottom: 6) {
                    if saving {
                        ProgressView("正在保存")
                            .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                    } else {
                        ShelfActionButton(title: "保留两本") { save(preview, .add, false) }
                            .accessibilityLabel("作为另一本导入")
                            .accessibilityIdentifier("import.commit")
                        Button("跳过此书") { skip(nil) }
                            .buttonStyle(.plain).font(.folio(15, .medium))
                            .foregroundStyle(FolioColors.secondaryInk)
                            .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                    }
                }
            }
        }
    }

    private func duplicateActions(preview: PreparedBook, book: Book) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if total > 1 {
                Text("第 \(index + 1) 项，共 \(total) 项 · 剩余 \(total - index - 1) 项")
                    .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                    .accessibilityIdentifier("import.duplicate.position")
            }
            Text("《\(book.title)》的原文件与书架版本一致。更新目录会保留进度与批注。")
                .font(.folio(14))
                .foregroundStyle(FolioColors.secondaryInk)
                .lineSpacing(5)
                .padding(.top, 9)
                .padding(.bottom, 33)
                .accessibilityIdentifier(FolioQA.isBoard("J2") ? "review.J2" : "import.duplicate.detail")
            if saving {
                ProgressView("正在保存").frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
            } else {
                ShelfActionButton(title: "更新原书目录") {
                    showDuplicate = false
                    save(preview, .replace(book.id), false)
                }
                ShelfActionButton(title: "保留两本", kind: .secondary) {
                    showDuplicate = false
                    save(preview, .keepBoth, false)
                }
            }
        }
        .padding(.horizontal, FolioDesign.inset)
        .padding(.bottom, 36)
    }

    private var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: Int64(source.data.count), countStyle: .file)
    }

    private func sourceRow(_ preview: PreparedBook?, subtitle: String) -> some View {
        let title = preview?.item.book.title ?? (source.filename as NSString).deletingPathExtension
        return ShelfBookSummary(title: title, subtitle: subtitle, author: preview?.item.book.author ?? "",
                                key: source.digest, coverURL: duplicate.map { library.coverURL(for: $0.id) },
                                imageData: preview?.cover) {
            ShelfBookChevron()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fileLabel)
        .accessibilityValue([title, subtitle].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityIdentifier("import.filename")
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
            .accessibilityAddTraits(.isHeader)
    }

    private func importRow(_ title: String, value: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 7) {
                    Text(title).font(.folio(16))
                    Spacer(minLength: 6)
                    Text(value).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        .multilineTextAlignment(.trailing)
                    ShelfBookChevron(size: 20)
                }
                .frame(minHeight: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            FolioDivider()
        }
    }

    private func encodingLabel(_ encoding: TextEncoding?) -> String {
        guard options.encoding == .automatic else { return options.encoding.rawValue }
        return encoding.map { "自动 · " + $0.rawValue } ?? options.encoding.rawValue
    }

    private func showEncoding(_ detected: TextEncoding?) {
        choose(title: "文本编码", cancelTitle: "完成", choices: TextEncoding.allCases.map { encoding in
            FolioChoice(title: encoding.rawValue, subtitle: encoding == .automatic ? detected.map { "识别为 " + $0.rawValue } : nil,
                        isSelected: options.encoding == encoding) {
                options.encoding = encoding
            }
        })
    }

    private func showRules() {
        choose(title: "章节规则", cancelTitle: "完成", choices: ChapterRule.folioChoices(selection: $options.rule))
    }

    private struct ImportDetailsScreen: View {
        @State var page: ImportDetails
        let preview: PreparedBook?
        let rule: ChapterRule
        let filename: String
        let formattedBytes: String
        let format: String
        let existing: Book?
        let existingChapterCount: Int?
        let close: () -> Void

        // Start with the issue breakdown when opened from a warning badge. From there,
        // the shared issue page returns to the same prepared document's complete directory.
        @State private var returnsFromFile = false
        @State private var returnsFromDirectory = false

        init(page: ImportDetails, preview: PreparedBook?, rule: ChapterRule,
             filename: String, formattedBytes: String, format: String, existing: Book?,
             existingChapterCount: Int?, close: @escaping () -> Void) {
            _page = State(initialValue: page)
            self.preview = preview
            self.rule = rule
            self.filename = filename
            self.formattedBytes = formattedBytes
            self.format = format
            self.existing = existing
            self.existingChapterCount = existingChapterCount
            self.close = close
        }

        var body: some View {
            Group {
                if page == .issues, let preview, let report = preview.report {
                    let document = preview.item.document
                    ChapterReviewDetails(scan: ChapterScan(chapters: document.chapters, report: report),
                                         source: document.text as NSString, showingIssues: true,
                                         goBack: { page = .directory })
                } else {
                    detailsPage
                }
            }
            .background(FolioColors.paper.ignoresSafeArea())
            .foregroundStyle(FolioColors.ink)
        }

        private var detailsPage: some View {
            VStack(spacing: 0) {
                ShelfPanelHeader(title: title, leadingIcon: "left", leadingTitle: backLabel,
                                 back: back, actionTitle: "完成", action: close)
                List {
                    switch page {
                    case .directory, .issues: directoryContents
                    case .file: fileContents
                    case .existing: existingContents
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }

        private var title: String {
            switch page {
            case .directory, .issues: "目录预览"
            case .file: "原文件信息"
            case .existing: "版本信息"
            }
        }

        private var backLabel: String {
            if page == .file, returnsFromDirectory { return "返回目录预览" }
            if page == .directory, returnsFromFile { return "返回原文件信息" }
            return "返回导入预览"
        }

        private func back() {
            if page == .file, returnsFromDirectory {
                returnsFromDirectory = false
                page = .directory
            } else if page == .directory, returnsFromFile {
                returnsFromFile = false
                page = .file
            } else {
                close()
            }
        }

        @ViewBuilder private var directoryContents: some View {
            if let preview {
                let document = preview.item.document
                Section {
                    Text(preview.report?.summary(for: rule) ?? "共 \(document.chapters.count) 章")
                        .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        .accessibilityIdentifier("import.directory.summary")
                    if let report = preview.report, report.reviewCount > 0 {
                        detailLink("查看识别问题", subtitle: "\(report.reviewCount) 处待核对",
                                   id: "import.directory.issues") { page = .issues }
                    } else if let report = preview.report {
                        ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, explanation in
                            Text(explanation).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        }
                    }
                    if !preview.excerpt.isEmpty, !returnsFromFile {
                        detailLink("查看正文预览", id: "import.directory.manuscript") {
                            returnsFromDirectory = true
                            page = .file
                        }
                    }
                }
                Section {
                    ForEach(document.chapters) { chapter in
                        Text(chapter.displayTitle)
                            .font(.folio(15)).padding(.vertical, 6)
                            .accessibilityIdentifier("import.directory.chapter.\(chapter.id)")
                    }
                } header: { detailTitle("完整目录") }
            }
        }

        @ViewBuilder private var fileContents: some View {
            Section {
                Text(filename).font(.folio(17, .medium))
                Text("\(format)   ·   \(formattedBytes)").font(.folio(14))
                    .foregroundStyle(FolioColors.secondaryInk)
            }
            if let preview {
                if !preview.excerpt.isEmpty {
                    Section {
                        Text(preview.excerpt).font(.folioSerif(16)).lineSpacing(6).textSelection(.enabled)
                    } header: { detailTitle("正文预览") }
                }
                if !returnsFromDirectory {
                    Section {
                        detailLink("查看完整目录", id: "import.file.directory") {
                            returnsFromFile = true
                            page = .directory
                        }
                    }
                }
            }
        }

        @ViewBuilder private var existingContents: some View {
            if let existing {
                Section {
                    Text(existing.title).font(.folioSerif(20, .bold))
                    Text(existing.format.name).font(.folio(15))
                    if let existingChapterCount { Text("\(existingChapterCount) 章").font(.folio(15)) }
                    Text(existing.folioShelfStatus).font(.folio(15))
                    Text("\(existing.marks.count) 条阅读记录").font(.folio(15))
                } header: { detailTitle("书架中的版本") }
            }
        }

        private func detailTitle(_ title: String) -> some View {
            Text(title).font(.folio(14, .medium)).foregroundStyle(FolioColors.accent)
                .accessibilityAddTraits(.isHeader).textCase(nil)
        }

        private func detailLink(_ title: String, subtitle: String? = nil, id: String,
                                action: @escaping () -> Void) -> some View {
            Button(action: action) {
                HStack(spacing: 10) {
                    Text(title).font(.folio(15, .medium))
                    Spacer(minLength: 4)
                    if let subtitle {
                        Text(subtitle).font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                    }
                    ShelfBookChevron(size: 20)
                }
                .frame(minHeight: FolioDesign.tapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
        }
    }
}

extension ChapterRule {
    static func folioChoices(selection: Binding<ChapterRule>) -> [FolioChoice] {
        allCases.map { rule in
            let presentation: (String, String)
            switch rule {
            case .automatic: presentation = ("book", "综合卷章编号、目录和正文判断")
            case .numbered: presentation = ("list", "按常见的章、节、回等标题识别")
            case .none: presentation = ("file", "将全文作为连续正文")
            case .custom: presentation = ("edit", "逐行匹配指定的标题格式")
            }
            return FolioChoice(title: rule.rawValue, icon: presentation.0, subtitle: presentation.1,
                               isSelected: selection.wrappedValue == rule) {
                selection.wrappedValue = rule
            }
        }
    }
}

private func actionFooter<Content: View>(bottom: CGFloat = 14, @ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 8, content: content)
        .padding(.horizontal, FolioDesign.inset)
        .padding(.top, 8)
        .padding(.bottom, bottom)
        .background(FolioColors.paper)
}
