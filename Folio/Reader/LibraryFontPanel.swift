import SwiftUI

struct ImportedFontsPanel: View {
    @EnvironmentObject private var library: Library
    @Environment(\.folioOptions) private var options
    @State private var deletionError: String?

    var body: some View {
        List {
            if library.fonts.isEmpty {
                Text("尚未导入字体")
            }
            ForEach(library.fonts) { font in
                NavigationLink {
                    FontDisplayNameEditor(font: font, remove: { confirmRemoval(font) })
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(library.displayName(for: font))
                        Text(EditorialFaces.Role(rawValue: font.name)?.usage ?? "正文字体")
                            .font(.footnote).foregroundStyle(FolioColors.secondaryInk)
                    }.frame(minHeight: 44)
                }
                .accessibilityIdentifier("fonts.installed.\(font.name)")
                .accessibilityHint("编辑显示名称、恢复原名或移除本机字体")
                .swipeActions {
                    Button("删除", role: .destructive) { confirmRemoval(font) }
                }
            }
        }
        .listStyle(.plain)
        .foregroundStyle(FolioColors.ink)
        .scrollContentBackground(.hidden)
        .background(FolioColors.paper)
        .folioPanelTitle("已导入字体")
        .alert("字体删除失败", isPresented: Binding(
            get: { deletionError != nil }, set: { if !$0 { deletionError = nil } }
        )) {
            Button("好", role: .cancel) { deletionError = nil }
        } message: { Text(deletionError ?? "") }
    }
    private func confirmRemoval(_ font: FontFace) {
        let names = library.fonts.filter { $0.file == font.file }.map { library.displayName(for: $0) }.joined(separator: "、")
        options(title: "删除导入的字体？", detail: "将删除 \(names)。使用这些字体的书将切换到系统默认字体。", choices: [
            FolioChoice(title: "删除字体", icon: "trash", isDestructive: true) {
                do { try library.removeFont(font) }
                catch { deletionError = error.localizedDescription }
            }
        ])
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
        Form {
            Section("显示名称") {
                TextField(font.label, text: $draft).textInputAutocapitalization(.never)
                    .accessibilityLabel("字体显示名称").accessibilityIdentifier("fonts.alias")
                if let failure { Text(failure).font(.footnote).foregroundStyle(FolioColors.destructive) }
                Button("恢复原名") { save("") }
                    .disabled(library.fontAliases[font.aliasKey] == nil && draft.isEmpty)
            }
            Section("字体信息") {
                LabeledContent("原始名称", value: font.label)
                LabeledContent("内部名称", value: font.name)
                LabeledContent("用途", value: EditorialFaces.Role(rawValue: font.name)?.usage ?? "正文字体")
                Text("显示名称只在 Folio 本机生效，不会改变原字体、当前选用的字体或书籍排版。")
                    .font(.footnote).foregroundStyle(FolioColors.secondaryInk)
            }
            Section { Button("移除本机字体", role: .destructive, action: remove) }
        }
        .scrollContentBackground(.hidden).background(FolioColors.paper)
        .folioPanelTitle("字体详情")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("保存") { save(draft) } } }
        .onAppear {
            guard !loaded else { return }
            draft = library.fontAliases[font.aliasKey] ?? ""
            loaded = true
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
