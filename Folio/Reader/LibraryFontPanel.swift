import SwiftUI
import UIKit

struct ImportedFontsPanel: View {
    var initialFailure: String?
    var didImport: ((FontFace) -> Void)?
    @EnvironmentObject private var library: Library
    @Environment(\.folioOptions) private var options
    @State private var deletionError: String?
    @State private var importFailure: String?
    @State private var importing = false
    @State private var selectedFont: FontFace?
    @State private var initialized = false

    var body: some View {
        Group {
            if let importFailure {
                failurePage(importFailure)
            } else {
                fontList
            }
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper)
        .folioPanelTitle("已导入字体")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if importFailure == nil {
                    Button("导入") { importing = true }
                } else {
                    Button("完成") { importFailure = nil }
                }
            }
        }
        .tint(FolioColors.accent)
        .navigationDestination(item: $selectedFont) { font in
            FontDisplayNameEditor(font: font, remove: { confirmRemoval(font) })
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: SettingsFontImport.formats, onCompletion: handleImport)
        .alert("字体删除失败", isPresented: Binding(
            get: { deletionError != nil }, set: { if !$0 { deletionError = nil } }
        )) {
            Button("好", role: .cancel) { deletionError = nil }
        } message: { Text(deletionError ?? "") }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            importFailure = initialFailure
            prepareReview()
        }
    }

    private var fontList: some View {
        List {
            VStack(alignment: .leading, spacing: 0) {
                FolioDivider()
                SettingsFontSample().padding(.top, 24).padding(.bottom, 36)
                    .settingsReviewAnchor("G5")
                SettingsSectionHeading(title: "本机字体", value: "\(library.fonts.count) 款")
            }
            .padding(.bottom, 18)
            .listRowInsets(EdgeInsets(top: 0, leading: FolioDesign.inset, bottom: 0, trailing: FolioDesign.inset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            if library.fonts.isEmpty {
                Text("尚未导入字体")
                    .font(.folio(16))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .padding(.vertical, 12)
                    .listRowInsets(fontRowInsets)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(library.fonts) { font in
                Button { selectedFont = font } label: {
                    VStack(spacing: 0) {
                        fontRow(font)
                        FolioDivider()
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(library.displayName(for: font))
                .accessibilityHint("编辑显示名称、恢复原名或移除本机字体")
                .accessibilityIdentifier("fonts.installed.\(font.name)")
                .listRowInsets(fontRowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .swipeActions {
                    Button("删除", role: .destructive) { confirmRemoval(font) }
                }
            }
            Text("从「文件」导入有使用权的 TTF 或 OTF 字体。可为正文字体设置更容易辨认的名称。")
                .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                .lineSpacing(4)
                .padding(.top, 29)
                .padding(.bottom, 12)
                .listRowInsets(fontRowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("导入字体文件") { importing = true }
                .buttonStyle(FolioPrimaryButtonStyle())
                .frame(maxWidth: .infinity)
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 8)
                .padding(.bottom, 13)
                .background(FolioColors.paper)
        }
    }

    private var fontRowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: FolioDesign.inset, bottom: 0, trailing: FolioDesign.inset)
    }

    private func fontRow(_ font: FontFace) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                Text(library.displayName(for: font))
                    .font(.custom(font.name, size: 19, relativeTo: .headline))
                    .fontWeight(.semibold)
                Text(EditorialFaces.Role(rawValue: font.name)?.usage ?? "正文字体")
                    .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.folio(11)).foregroundStyle(FolioColors.secondaryInk)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 92)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func failurePage(_ detail: String) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                FolioDivider()
                Image(systemName: "exclamationmark.triangle")
                    .font(.folio(28)).foregroundStyle(FolioColors.accent)
                    .frame(width: 74, height: 74)
                    .background(FolioColors.selection, in: Circle())
                    .accessibilityHidden(true)
                    .padding(.top, 130)
                Text("字体导入失败")
                    .font(.folioSerif(22, .bold))
                    .accessibilityAddTraits(.isHeader)
                    .settingsReviewAnchor("K5")
                    .padding(.top, 24)
                Text(detail == ImportError.invalidFont.localizedDescription
                     ? "无法读取所选文件。请确认文件完整，并选择有效的 TTF 或 OTF 字体。" : detail)
                    .font(.folio(15))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .lineSpacing(4)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
                Button("重新选择") { importing = true }
                    .buttonStyle(FolioPrimaryButtonStyle())
                    .frame(maxWidth: 192)
                    .padding(.top, 30)
            }
            .padding(.horizontal, FolioDesign.inset)
            .padding(.bottom, 24)
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        do {
            let face = try library.importFont(result.get())
            importFailure = nil
            didImport?(face)
        } catch {
            if (error as NSError).code != NSUserCancelledError { importFailure = error.localizedDescription }
        }
    }

    private func confirmRemoval(_ font: FontFace) {
        let names = library.fonts.filter { $0.file == font.file }.map { library.displayName(for: $0) }
        let quoted = names.map { "「\($0)」" }.joined(separator: "、")
        options(title: "删除导入的字体？", detail: "删除\(quoted)后，使用这款字体的书籍会切换到系统字体。",
                cancelTitle: "取消", choices: [
            FolioChoice(title: "删除字体", isDestructive: true) {
                do { try library.removeFont(font) }
                catch { deletionError = error.localizedDescription }
            }
        ])
    }

    private func prepareReview() {
        #if DEBUG && targetEnvironment(simulator)
        if FolioQA.isBoard("K5") {
            do { handleImport(.success(try FolioReviewFixtures.invalidFontFile())) }
            catch { handleImport(.failure(error)) }
        } else if FolioQA.isBoard("G6", "J5"), let sample = library.fonts.first {
            selectedFont = sample
        }
        #endif
    }
}

private struct FontDisplayNameEditor: View {
    let font: FontFace
    let remove: () -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var failure: String?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FolioDivider()
                SettingsFontSample(typeface: font.name)
                    .padding(.top, 24)
                    .padding(.bottom, 26)
                    .settingsReviewAnchor("G6")
                HStack {
                    Text("显示名称").font(.folio(14, .medium)).foregroundStyle(FolioColors.secondaryInk)
                    Spacer(minLength: 8)
                    Button("恢复原名") { save("") }
                        .font(.folio(15, .medium))
                        .frame(minHeight: 44)
                        .padding(.horizontal, 14)
                        .foregroundStyle(FolioColors.accent)
                        .disabled(library.fontAliases[font.aliasKey] == nil && draft.isEmpty)
                }
                TextField(font.label, text: $draft)
                    .font(.folio(16))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .background(FolioColors.panel, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(FolioColors.rule) }
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit { save(draft) }
                    .accessibilityLabel("字体显示名称")
                    .accessibilityIdentifier("fonts.alias")
                if let failure {
                    Text(failure).font(.folio(14)).foregroundStyle(FolioColors.destructive)
                        .padding(.top, 6)
                }
                SettingsSectionHeading(title: "字体信息").padding(.top, 51).padding(.bottom, 15)
                SettingsFlatRow(title: "原始名称", value: font.label)
                FolioDivider()
                SettingsFlatRow(title: "内部名称", value: font.name)
                FolioDivider()
                SettingsFlatRow(title: "用途", value: EditorialFaces.Role(rawValue: font.name)?.usage ?? "正文字体")
                FolioDivider()
            }
            .padding(.horizontal, FolioDesign.inset)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("移除本机字体", role: .destructive, action: remove)
                .buttonStyle(FolioPrimaryButtonStyle(destructive: true))
                .frame(maxWidth: .infinity)
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 8)
                .padding(.bottom, 26)
                .background(FolioColors.paper)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper)
        .folioPanelTitle("字体详情")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("保存") { save(draft) } } }
        .onAppear {
            guard !loaded else { return }
            draft = library.fontAliases[font.aliasKey] ?? ""
            loaded = true
        }
        .task {
            if FolioQA.isBoard("J5") { await Task.yield(); remove() }
        }
        .onChange(of: library.fonts) { _, installed in
            if !installed.contains(font) { dismiss() }
        }
    }

    private func save(_ value: String) {
        do { try library.setDisplayName(value, for: font); dismiss() }
        catch { failure = error.localizedDescription }
    }
}

struct FontRolesPage: View {
    let settings: ReadingSettings
    let manageFonts: () -> Void
    var close: (() -> Void)?
    @EnvironmentObject private var library: Library
    @ScaledMetric(relativeTo: .title2) private var displaySize = 28.0
    @ScaledMetric(relativeTo: .body) private var titleSize = 16.0
    @ScaledMetric(relativeTo: .body) private var bodySize = 19.0

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                FolioDivider()
                specimen("章号、章名与书架字标", example: "第一章　章标题",
                         face: Font(library.editorialFaces.font(.display, size: displaySize)),
                         detail: "优先使用已导入的方正大标宋_GBK，缺少时回退到系统衬线字体。")
                    .settingsReviewAnchor("L2")
                FolioDivider()
                specimen("运行页眉", example: "书名　·　当前章节",
                         face: Font(library.editorialFaces.font(.runningTitle, size: titleSize)),
                         detail: "优先使用方正小标宋_GBK。修改正文字体不会改变页眉。")
                FolioDivider()
                specimen("正文", example: "船离开码头的时候，天还没有亮。",
                         face: Font(settings.font(size: bodySize)), detail: "正文使用排版面板里选定的字体。")
                FolioDivider()
                DisclosureGroup("查看本机实际字体") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(EditorialFaces.Role.allCases, id: \.rawValue) { role in
                            Text(library.editorialFaces.status(role))
                        }
                        Text("所选字体没有的字由系统逐字补齐。专用章题和页眉字体可在本机导入。")
                    }
                    .font(.folio(14))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                }
                .font(.folio(15, .medium))
                .padding(.vertical, 12)
            }
            .padding(.horizontal, FolioDesign.inset)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("管理已导入字体", action: manageFonts)
                .buttonStyle(FolioPrimaryButtonStyle())
                .padding(.horizontal, FolioDesign.inset)
                .padding(.top, 6)
                .padding(.bottom, 11)
                .background(FolioColors.paper)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper)
        .folioPanelTitle("字体分工与替代")
        .toolbar {
            if let close {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: close) { Image(systemName: "chevron.left") }
                        .accessibilityLabel("返回排版")
                }
            }
        }
    }

    private func specimen(_ title: String, example: String, face: Font, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeading(title: title)
            Text(example).font(face)
                .padding(.top, 29).padding(.bottom, 24)
            Text(detail).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk).lineSpacing(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 35)
    }
}
