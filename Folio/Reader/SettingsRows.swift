import SwiftUI

struct SettingsGroup<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(FolioColors.ink.opacity(0.65))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 14)
            VStack(spacing: 0) { content }
                .background(FolioColors.surface, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(FolioColors.ink.opacity(0.65))
                    .padding(.horizontal, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsRule: View {
    var body: some View {
        Rectangle()
            .fill(FolioColors.rule)
            .frame(height: 1)
            .padding(.horizontal, 14)
            .accessibilityHidden(true)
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
                    Text(detail).font(.footnote).foregroundStyle(FolioColors.ink.opacity(0.65))
                }
            }
            Spacer(minLength: 6)
            if let value {
                Text(value).font(.callout)
                    .foregroundStyle(FolioColors.ink.opacity(0.7))
                    .multilineTextAlignment(.trailing)
            }
            if let disclosure {
                Image(systemName: disclosure)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(FolioColors.ink.opacity(0.6))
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
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
    }
}
