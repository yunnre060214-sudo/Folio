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

    @Environment(\.dismiss) private var dismiss
    @State private var options = ImportOptions()
    @State private var ready: ImportOptions?
    @State private var scan: ChapterScan?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section("章节规则") {
                    ChapterRuleOptions(rule: $options.rule, pattern: $options.pattern)
                    Text("重新识别会取代当前目录，包括手动分章和改名。阅读位置与批注仍按原文定位。")
                        .font(.footnote)
                }
                if ready == options, let scan {
                    ChapterPreview(chapters: scan.chapters, report: scan.report, rule: options.rule)
                } else if ready != options {
                    Section { ProgressView("正在识别") }
                }
                if ready == options, let error { Section { Text(error) } }
            }
            .listStyle(.plain)
            .folioPanelTitle("重新识别目录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        guard ready == options, let scan else { return }
                        do {
                            try save(scan.chapters)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .disabled(ready != options || scan == nil)
                }
            }
        }
        .folioOptionHost()
        .task(id: options) {
            let request = options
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
        }
    }
}

struct ChapterBatchEditPanel: View {
    let chapters: [Chapter]
    let save: ([Chapter]) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var edits: [Int: String] = [:]
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(chapters) { chapter in
                TextField("章节标题", text: Binding(
                    get: { edits[chapter.id] ?? chapter.displayTitle },
                    set: { edits[chapter.id] = $0 }
                ))
                .accessibilityLabel("修改 \(chapter.displayTitle)")
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .folioPanelTitle("批量改名")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let updated = chapters.map { chapter in
                            guard let title = edits[chapter.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                                  !title.isEmpty, title != chapter.displayTitle else { return chapter }
                            var renamed = chapter
                            let parts = TextImport.heading(title) ?? ("", title)
                            renamed.number = parts.0
                            renamed.title = parts.1
                            return renamed
                        }
                        do {
                            try save(updated)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .disabled(edits.isEmpty)
                }
            }
            .alert("无法保存目录", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("好", role: .cancel) { error = nil } } message: { Text(error ?? "") }
        }
    }
}
