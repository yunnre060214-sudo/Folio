import SwiftUI

struct ReaderTypographyPanel: View {
    @Binding var settings: ReadingSettings
    @Binding var bookOnly: Bool
    @Binding var nightMode: Bool
    let fonts: [FontFace]
    let importFont: () -> Void
    let commit: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 14) {
                        Text("排版")
                            .font(.system(size: 17, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        Toggle("仅本书", isOn: $bookOnly)
                            .accessibilityLabel("排版仅应用到当前书籍")
                        Toggle("夜间", isOn: $nightMode)
                    }
                    .toggleStyle(ReadingSwitchStyle())
                    .frame(minHeight: 36)
                    sizeControl
                    HStack(alignment: .top, spacing: 16) {
                        metric("页边距", \.margin, in: 15...46)
                        metric("行距", \.lineSpacing, in: 0...22)
                        metric("段距", \.paragraphSpacing, in: 0...24)
                    }
                    HStack(spacing: 9) {
                        fontMenu
                        indentMenu
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 9)
                .frame(minHeight: proxy.size.height, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .accessibilityIdentifier("reader-typography")
        .foregroundStyle(FolioColors.ink)
        .tint(FolioColors.ink)
        .background(FolioColors.paper)
        .overlay(alignment: .top) {
            Rectangle().fill(FolioColors.ink.opacity(0.16)).frame(height: 1)
        }
    }

    private var sizeControl: some View {
        HStack(spacing: 13) {
            Text("字号").font(.system(size: 14, weight: .medium))
            slider("字号", \.size, in: 14...34)
            Text(settings.size.formatted(.number.precision(.fractionLength(0))))
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .frame(width: 34, height: 28)
                .background(FolioColors.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
        }
        .frame(height: 36)
    }

    private func metric(_ name: String, _ field: WritableKeyPath<ReadingSettings, Double>,
                        in bounds: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Text(name).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 3)
                Text(settings[keyPath: field].formatted(.number.precision(.fractionLength(0))))
                    .font(.system(size: 11, design: .monospaced))
                    .accessibilityHidden(true)
            }
            slider(name, field, in: bounds)
        }
        .frame(maxWidth: .infinity)
    }

    private func slider(_ name: String, _ field: WritableKeyPath<ReadingSettings, Double>,
                        in bounds: ClosedRange<Double>) -> some View {
        Slider(value: Binding(get: { settings[keyPath: field] }, set: { settings[keyPath: field] = $0 }),
               in: bounds, step: 1) { editing in
            if !editing { commit() }
        }
        .accessibilityLabel(name)
    }

    private var fontMenu: some View {
        Menu {
            ForEach(ReadingSettings.Typeface.allCases, id: \.rawValue) { face in
                fontOption(name: face.rawValue, label: face.rawValue)
            }
            if !fonts.isEmpty {
                Divider()
                ForEach(fonts) { face in fontOption(name: face.name, label: face.label) }
            }
            Divider()
            Button("导入字体文件", action: importFont)
        } label: {
            optionLabel("字体", value: fonts.first { $0.name == settings.fontName }?.label ?? settings.fontName)
        }
        .accessibilityLabel("选择字体")
    }

    private func fontOption(name: String, label: String) -> some View {
        Button {
            settings.fontName = name
            commit()
        } label: {
            if settings.fontName == name { Label(label, systemImage: "checkmark") }
            else { Text(label) }
        }
    }

    private var indentMenu: some View {
        Menu {
            ForEach(ReadingSettings.Indent.allCases, id: \.self) { indent in
                Button {
                    settings.indent = indent
                    commit()
                } label: {
                    if settings.indent == indent { Label(indent.rawValue, systemImage: "checkmark") }
                    else { Text(indent.rawValue) }
                }
            }
        } label: {
            optionLabel("首行", value: settings.indent.rawValue)
        }
        .accessibilityLabel("首行缩进")
    }

    private func optionLabel(_ name: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 13))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .foregroundStyle(FolioColors.ink)
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: 38)
        .background(FolioColors.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}

struct ReadingSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                configuration.label.font(.system(size: 12, weight: .medium))
                    .fixedSize()
                Capsule()
                    .fill(configuration.isOn ? FolioColors.toggle : FolioColors.ink.opacity(0.26))
                    .frame(width: 33, height: 19)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 13, height: 13).padding(3)
                    }
            }
            .foregroundStyle(FolioColors.ink)
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "开" : "关")
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
