import SwiftUI

/// The installer, SideStore feed and GitHub release use this same UTF-8 file.
struct ReleaseInformation: View {
    private let lines: [String] = {
        guard let url = Bundle.main.url(forResource: "RELEASE_NOTES", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).dropFirst().compactMap { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return text.hasPrefix("- ") ? String(text.dropFirst(2)) : text
        }
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Folio " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                    .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index]).font(.body).fixedSize(horizontal: false, vertical: true)
                }
                Link("前往 GitHub 查看最新版本", destination: URL(string: "https://github.com/yunnre060214-sudo/Folio/releases/latest")!)
                    .font(.callout.weight(.medium))
                    .frame(minHeight: FolioDesign.tapTarget)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(FolioDesign.inset)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper)
        .folioPanelTitle("版本与更新")
    }
}
