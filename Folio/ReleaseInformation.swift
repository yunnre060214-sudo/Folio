import SwiftUI

/// The installer, SideStore feed and GitHub release use this same UTF-8 file.
struct ReleaseInformation: View {
    @Environment(\.dismiss) private var dismiss
    private struct Section {
        var title: String?
        var paragraphs: [String] = []
    }

    private let notes: [Section] = {
        guard let url = Bundle.main.url(forResource: "RELEASE_NOTES", withExtension: "md"),
              let document = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var sections: [Section] = []
        var pending = Section()
        for line in document.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("## ") {
                if !sections.isEmpty || !pending.paragraphs.isEmpty { break }
                continue
            }
            if text.hasPrefix("### ") {
                if pending.title != nil || !pending.paragraphs.isEmpty { sections.append(pending) }
                pending = Section(title: String(text.dropFirst(4)))
            } else if !text.isEmpty {
                pending.paragraphs.append(text.hasPrefix("- ") ? String(text.dropFirst(2)) : text)
            }
        }
        if pending.title != nil || !pending.paragraphs.isEmpty { sections.append(pending) }
        return sections
    }()

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 14) { brand; versionLabel }
                    VStack(alignment: .leading, spacing: 12) { brand; versionLabel }
                }
                .padding(.top, 65)
                .padding(.bottom, 27)
                .accessibilityElement(children: .combine)
                .settingsReviewAnchor("H5")
                FolioDivider()
                ForEach(notes.indices, id: \.self) { index in
                    let note = notes[index]
                    VStack(alignment: .leading, spacing: 16) {
                        if let title = note.title {
                            Text(title).font(.folioSerif(20, .bold))
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(note.paragraphs.indices, id: \.self) { paragraph in
                            Text(note.paragraphs[paragraph])
                                .font(.folio(14))
                                .foregroundStyle(FolioColors.secondaryInk)
                                .lineSpacing(5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, index == 0 ? 41 : 45)
                }
                Link("前往 GitHub 查看最新版本",
                     destination: URL(string: "https://github.com/yunnre060214-sudo/Folio/releases/latest")!)
                    .font(.folio(15, .medium))
                    .foregroundStyle(FolioColors.accent)
                    .frame(minHeight: FolioDesign.tapTarget)
                    .padding(.top, 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, FolioDesign.inset)
            .padding(.bottom, 22)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper)
        .settingsPageHeader("版本与更新", close: { dismiss() }) { EmptyView() }
    }

    private var brand: some View { Text("Folio").font(.folioBrand(62, .medium)).accessibilityAddTraits(.isHeader) }
    private var versionLabel: some View { Text(version).font(.folioNumber(20, .semibold)).foregroundStyle(FolioColors.accent) }
}
