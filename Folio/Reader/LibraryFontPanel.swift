import SwiftUI

struct ImportedFontsPanel: View {
    @EnvironmentObject private var library: Library
    @State private var pendingDeletion: FontFace?
    @State private var deletionError: String?

    var body: some View {
        List {
            if library.fonts.isEmpty {
                Text("尚未导入字体")
            }
            ForEach(library.fonts) { font in
                HStack {
                    Text(font.label)
                    Spacer()
                    Button("删除 \(font.label)", systemImage: "trash") { pendingDeletion = font }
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
        .confirmationDialog("删除导入的字体？", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { font in
            Button("删除字体") {
                do { try library.removeFont(font) }
                catch { deletionError = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: { font in
            let names = library.fonts.filter { $0.file == font.file }.map(\.label).joined(separator: "、")
            Text("将删除 \(names)。使用这些字体的书籍会切换到系统默认字体。")
        }
        .alert("字体删除失败", isPresented: Binding(
            get: { deletionError != nil }, set: { if !$0 { deletionError = nil } }
        )) {
            Button("好", role: .cancel) { deletionError = nil }
        } message: { Text(deletionError ?? "") }
    }
}
