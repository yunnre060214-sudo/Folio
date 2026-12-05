import SwiftUI

struct ImportRequest: Identifiable {
    let id = UUID()
    let files: [ImportFileAccess]
}

struct ImportReview: View {
    let request: ImportRequest
    let finished: (Book?) -> Void

    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var batch: ImportBatch?
    @State private var index = 0
    @State private var current: BookImportSource?
    @State private var successful: [Book] = []
    @State private var failures: [ImportFailure] = []
    @State private var bulk = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var skipped = 0
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                if let batch, index >= batch.inputs.count {
                    summary
                } else if let current, let batch {
                    ImportPreviewPanel(source: current, fileLabel: batch.inputs[index].label,
                                       index: index, total: batch.inputs.count, duplicate: library.duplicate(of: current),
                                       canBatch: index + 1 < batch.inputs.count && !bulk, saving: saving,
                                       saveError: saveError, skip: skip, save: save)
                        .id(index)
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        if let batch {
                            Text("正在处理第 \(index + 1) 项，共 \(batch.inputs.count) 项")
                                .font(.footnote)
                        } else {
                            Text("正在读取导入文件").font(.footnote)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .background(FolioColors.paper)
            .folioPanelTitle("导入书籍")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(saving ? "取消导入" : "关闭") { close() }
                }
            }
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
            } catch is CancellationError {
                return
            } catch {
                failures = [ImportFailure(name: "导入文件", message: error.localizedDescription, retry: nil)]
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
                        saving = true
                        defer { saving = false }
                        let book = try await library.storeImport(preview, source: source, decision: .add)
                        successful.append(book)
                        advance()
                        return
                    } catch is CancellationError {
                        return
                    } catch {
                        bulk = false
                    }
                }
                current = source
            } catch is CancellationError {
                return
            } catch {
                failures.append(ImportFailure(name: input.label, message: error.localizedDescription, retry: .item(input)))
                advance()
            }
        }
    }

    private var summary: some View {
        List {
            Section {
                Text("已导入 \(successful.count) 本")
                if skipped > 0 { Text("已跳过 \(skipped) 项") }
            }
            if !failures.isEmpty {
                Section("导入失败") {
                    ForEach(failures) { failure in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(failure.name).font(.callout.weight(.medium))
                            Text(failure.message).font(.footnote)
                            if let action = failure.retry {
                                Button("重试") { retry(failure.id, action: action) }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("重试\(failure.name)")
                                    .disabled(saving)
                            }
                        }
                    }
                }
            }
            Button("完成") { close() }.fontWeight(.semibold)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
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
                successful.append(book)
                if startBulk { bulk = true }
                if batch?.inputs.count == 1, failures.isEmpty { close() } else { advance() }
            } catch is CancellationError {
                return
            } catch {
                saveError = error.localizedDescription
            }
        }
    }

    private func skip(_ failure: String?) {
        if let failure, let batch {
            let item = batch.inputs[index]
            failures.append(ImportFailure(name: item.label, message: failure, retry: .item(item)))
        }
        else { skipped += 1 }
        advance()
    }

    private func advance() {
        current = nil
        saveError = nil
        index += 1
    }

    private func close() {
        saveTask?.cancel()
        let book = failures.isEmpty && batch?.inputs.count == 1 ? successful.first : nil
        finished(book)
        dismiss()
    }

    private func retry(_ id: UUID, action: ImportFailure.Retry) {
        guard !saving else { return }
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
                    failures.append(ImportFailure(name: file.url.lastPathComponent, message: error.localizedDescription,
                                                  retry: .file(file)))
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
    let skip: (String?) -> Void
    let save: (PreparedBook, Library.ImportDecision, Bool) -> Void

    @State private var options = ImportOptions()
    @State private var ready: ImportOptions?
    @State private var preview: PreparedBook?
    @State private var previewError: String?

    var body: some View {
        let activePreview = ready == options ? preview : nil
        let error = ready == options ? previewError : nil
        List {
            Section {
                Text(fileLabel)
                    .font(.headline)
                    .accessibilityIdentifier("import.filename")
                if total > 1 {
                    Text("第 \(index + 1) 项，共 \(total) 项 · 剩余 \(total - index - 1) 项")
                        .font(.footnote)
                }
                if let book = activePreview?.item.book {
                    if !book.author.isEmpty { Text(book.author).font(.footnote) }
                    Text(book.format.name).font(.footnote)
                }
            }
            if source.format != .epub {
                Section("文本解析") {
                    SettingsChoice(title: "编码", values: TextEncoding.allCases,
                                   selection: $options.encoding, label: \.rawValue)
                    if let encoding = activePreview?.encoding, options.encoding == .automatic {
                        Text("检测结果 · \(encoding.rawValue)").font(.footnote)
                    }
                    if source.format == .txt {
                        ChapterRuleOptions(rule: $options.rule, pattern: $options.pattern)
                        Toggle("过滤常见下载站广告行", isOn: $options.filterAds)
                            .tint(FolioColors.toggle)
                        if options.filterAds, let preview = activePreview {
                            Text("移除 \(preview.removedAds) 行，原文件仍可导出").font(.footnote)
                        }
                    }
                }
            }
            if let activePreview {
                if !activePreview.excerpt.isEmpty {
                    Section("正文预览") {
                        Text(activePreview.excerpt).font(.body).textSelection(.enabled).lineLimit(8)
                    }
                }
                ChapterPreview(chapters: activePreview.item.document.chapters, report: activePreview.report,
                               rule: options.rule)
            } else if let error {
                Section("预览失败") { Text(error) }
            } else {
                Section { ProgressView("正在解析") }
            }
            if let saveError { Section("保存失败") { Text(saveError) } }
            if let duplicate {
                Section {
                    Text("书架中已有《\(duplicate.title)》")
                    Text("替换会更新目录，并保留书籍资料、进度和批注。").font(.footnote)
                }
            } else if canBatch {
                Section {
                    Text("批量导入时，其余书籍使用默认设置，遇到重复文件或解析问题时暂停确认。")
                        .font(.footnote)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .disabled(saving)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    if saving {
                        ProgressView("正在保存")
                            .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                    } else {
                        Button(error == nil ? "跳过" : "跳过失败项") { skip(error) }
                            .padding(.horizontal, 4)
                        Spacer()
                        if let activePreview, let duplicate {
                            Button("替换原书") { save(activePreview, .replace(duplicate.id), false) }
                            primary("保留两本") { save(activePreview, .keepBoth, false) }
                        } else if let activePreview {
                            if canBatch {
                                Button("批量导入") { save(activePreview, .add, true) }
                                    .accessibilityLabel("导入本书及其余书籍")
                            }
                            primary("导入本书") { save(activePreview, .add, false) }
                        }
                    }
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .frame(minHeight: FolioDesign.tapTarget + 8)
            }
            .background(FolioColors.paper)
        }
        .task(id: options) {
            let request = options
            do {
                if ready != nil { try await Task.sleep(for: .milliseconds(250)) }
                let result = try await prepareImportWork { try BookLoader.prepare(source, options: request) }
                try Task.checkCancellation()
                preview = result
                previewError = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                preview = nil
                previewError = error.localizedDescription
            }
            ready = request
        }
    }

    private func primary(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).fontWeight(.semibold)
                .foregroundStyle(FolioColors.paper)
                .padding(.horizontal, 12)
                .frame(minHeight: FolioDesign.tapTarget)
                .background(FolioColors.ink, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
        }
        .buttonStyle(.plain)
    }
}
