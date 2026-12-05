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
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(font.label)
                        if let role = EditorialFaces.Role(rawValue: font.name) {
                            Text(role.usage).font(.footnote).foregroundStyle(FolioColors.secondaryInk)
                        }
                    }
                    Spacer()
                    Button("删除 \(font.label)", systemImage: "trash") { confirmRemoval(font) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .frame(minWidth: FolioDesign.tapTarget, minHeight: FolioDesign.tapTarget)
                        .contentShape(Rectangle())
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
        let names = library.fonts.filter { $0.file == font.file }.map(\.label).joined(separator: "、")
        options(title: "删除导入的字体？", detail: "将删除 \(names)。使用这些字体的书将切换到系统默认字体。", choices: [
            FolioChoice(title: "删除字体", icon: "trash", isDestructive: true) {
                do { try library.removeFont(font) }
                catch { deletionError = error.localizedDescription }
            }
        ])
    }

}
