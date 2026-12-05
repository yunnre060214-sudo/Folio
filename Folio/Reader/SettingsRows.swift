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

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(FolioColors.secondaryInk)
                }
            }
            Spacer(minLength: 6)
            if let value {
                Text(value).font(.callout)
                    .foregroundStyle(FolioColors.secondaryInk)
                    .multilineTextAlignment(.trailing)
            }
            if let disclosure {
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
