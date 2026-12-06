import SwiftUI

struct SettingsGroup<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(FolioColors.secondaryInk)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, FolioDesign.panelRowInset)
            VStack(spacing: 0) { content }
                .background(FolioColors.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(FolioColors.secondaryInk)
                    .padding(.horizontal, FolioDesign.panelRowInset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsRule: View {
    var body: some View {
        FolioDivider()
            .padding(.horizontal, FolioDesign.panelRowInset)
    }
}

struct SettingsRowLabel: View {
    let title: String
    var value: String?
    var detail: String?
    var disclosure: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                  : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(FolioColors.secondaryInk)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 6) }
            if let value {
                Text(value).font(.callout)
                    .foregroundStyle(FolioColors.secondaryInk)
                    .multilineTextAlignment(.trailing)
            }
            if let disclosure, !typeSize.isAccessibilitySize {
                Image(systemName: disclosure)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .accessibilityHidden(true)
            }
        }
        .settingsRow()
    }
}

struct SettingsChoice<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    @Environment(\.folioOptions) private var options

    var body: some View {
        Button {
            options(title: title, choices: values.map { option in
                FolioChoice(title: label(option), isSelected: option == selection) { selection = option }
            })
        } label: {
            SettingsRowLabel(title: title, value: label(selection), disclosure: "chevron.up.chevron.down")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }
}

extension View {
    func settingsRow() -> some View {
        frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget + 8, alignment: .leading)
            .padding(.horizontal, FolioDesign.panelRowInset)
            .contentShape(Rectangle())
    }
}

/// Quiet, text-only empty state shared by the reader's temporary panels.
struct PaperPanelStatus: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(FolioColors.ink)
            Text(detail).font(.footnote).foregroundStyle(FolioColors.secondaryInk)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, FolioDesign.inset)
        .accessibilityElement(children: .combine)
    }
}
