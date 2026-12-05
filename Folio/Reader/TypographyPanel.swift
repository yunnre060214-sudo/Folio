import SwiftUI

struct ReaderTypographyPanel: View {
    let settings: ReadingSettings
    @Binding var draft: ReadingSettings
    @Binding var advanced: Bool
    @Binding var bookOnly: Bool
    let readingAppearance: AppearanceSettings.Reading
    let setReadingAppearance: (AppearanceSettings.Reading) -> Void
    let fonts: [FontFace]
    let importFont: () -> Void
    let manageFonts: () -> Void
    let commit: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Text("排版")
                        .font(.system(size: 17, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Toggle("仅本书", isOn: $bookOnly)
                        .accessibilityLabel("排版仅应用到当前书籍")
                    readingAppearanceMenu
                    Button {
                        advanced.toggle()
                    } label: {
                        Text(advanced ? "常用" : "更多")
                            .font(.system(size: 13, weight: .medium))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(advanced ? "显示常用排版" : "显示更多排版")
                }
                .toggleStyle(ReadingSwitchStyle())
                Group {
                    if advanced { advancedControls }
                    else { commonControls }
                }
                .transition(.opacity)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("reader-typography")
        .foregroundStyle(FolioColors.ink)
        .tint(FolioColors.ink)
        .background(FolioColors.paper)
        .overlay(alignment: .top) {
            Rectangle().fill(FolioColors.rule).frame(height: 1)
        }
    }

    private var readingAppearanceMenu: some View {
        Menu {
            ForEach(AppearanceSettings.Reading.allCases) { appearance in
                Button { setReadingAppearance(appearance) } label: {
                    if readingAppearance == appearance { Label(appearance.title, systemImage: "checkmark") }
                    else { Text(appearance.title) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(readingAppearance.title).font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .fixedSize()
            .frame(minHeight: FolioDesign.tapTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("正文颜色")
        .accessibilityValue(readingAppearance.title)
    }

    private var commonControls: some View {
        VStack(spacing: 7) {
            sizeControl
            HStack(alignment: .top, spacing: 20) {
                metric("行距", \.lineSpacing, in: 0...22)
                metric("段距", $draft.paragraphSpacing, in: ReadingSettings.paragraphSpacingRange,
                       step: ReadingSettings.paragraphSpacingStep)
            }
            HStack(spacing: 9) {
                fontMenu
                indentMenu
            }
        }
    }

    private var advancedControls: some View {
        VStack(spacing: 5) {
            HStack(spacing: 18) {
                metric("左边距", \.leftMargin, in: 15...54)
                metric("右边距", \.rightMargin, in: 15...54)
            }
            HStack(spacing: 13) {
                metric("上留白", Binding($draft.topPadding, default: 0), in: 0...40)
                metric("下留白", Binding($draft.bottomPadding, default: 0), in: 0...40)
                metric("字距", $draft.letterSpacing, in: ReadingSettings.trackingRange,
                       step: ReadingSettings.trackingStep)
            }
            HStack(spacing: 9) {
                if settings.usesSystemTypeface { weightMenu }
                Menu {
                    Picker("正文对齐", selection: Binding($draft.justifyText, default: true)) {
                        Text("两端").tag(true)
                        Text("自然").tag(false)
                    }
                    Button("恢复默认排版") {
                        draft = ReadingSettings()
                        commit()
                    }
                } label: {
                    optionLabel("对齐", value: settings.justifyText == false ? "自然" : "两端")
                }
                .accessibilityLabel("正文对齐与恢复默认")
            }
            Toggle("收起段间单空行", isOn: Binding($draft.compactBlankLines, default: false))
                .onChange(of: draft.compactBlankLines) { _, _ in commit() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: settings.justifyText) { _, _ in commit() }
    }

    private var sizeControl: some View {
        HStack(spacing: 13) {
            Text("字号").font(.system(size: 14, weight: .medium))
            slider("字号", $draft.size, in: 14...34, step: 0.5)
            sizeStep(-1)
            Text(formatted(settings.size))
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .frame(width: 43, height: 28)
                .background(FolioColors.surface, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
                .accessibilityLabel("字号 \(formatted(settings.size))")
            sizeStep(1)
        }
        .frame(height: 44)
    }

    private func sizeStep(_ direction: Double) -> some View {
        Button {
            draft.size = (draft.size + direction).clamped(to: 14...34)
            commit()
        } label: {
            Image(systemName: direction < 0 ? "minus" : "plus")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction < 0 ? "减小字号" : "增大字号")
        .disabled(direction < 0 ? settings.size <= 14 : settings.size >= 34)
    }

    private func metric(_ name: String, _ field: WritableKeyPath<ReadingSettings, Double>,
                        in bounds: ClosedRange<Double>) -> some View {
        metric(name, $draft[dynamicMember: field], in: bounds)
    }

    private func metric(_ name: String, _ value: Binding<Double>, in bounds: ClosedRange<Double>,
                        step: Double = 1) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Text(name).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 3)
                Text(formatted(value.wrappedValue))
                    .font(.system(size: 11, design: .monospaced))
                    .accessibilityHidden(true)
            }
            slider(name, value, in: bounds, step: step)
        }
        .frame(maxWidth: .infinity)
    }

    private func slider(_ name: String, _ value: Binding<Double>, in bounds: ClosedRange<Double>,
                        step: Double) -> some View {
        Slider(value: value, in: bounds, step: step) { editing in
            if !editing { commit() }
        }
        .accessibilityLabel(name)
        .accessibilityValue(formatted(value.wrappedValue) + " pt")
        .tint(FolioColors.toggle)
    }

    private func formatted(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...2)))
    }

    private var weightMenu: some View {
        Menu {
            ForEach(ReadingSettings.BodyWeight.allCases, id: \.self) { weight in
                Button {
                    draft.bodyWeight = weight
                    commit()
                } label: {
                    if (settings.bodyWeight ?? .standard) == weight { Label(weight.rawValue, systemImage: "checkmark") }
                    else { Text(weight.rawValue) }
                }
            }
        } label: {
            optionLabel("字重", value: (settings.bodyWeight ?? .standard).rawValue)
        }
        .accessibilityLabel("选择字重")
    }

    private var fontMenu: some View {
        let selected = fonts.first { $0.name == settings.fontName }?.label ?? ReadingSettings.systemFontLabel
        return Menu {
            fontOption(name: ReadingSettings.systemFontName, label: ReadingSettings.systemFontLabel)
            if !fonts.isEmpty {
                Divider()
                ForEach(fonts) { face in fontOption(name: face.name, label: face.label) }
            }
            Divider()
            Button("导入字体文件", action: importFont)
            Button("管理已导入字体", action: manageFonts)
        } label: {
            optionLabel("字体", value: selected)
        }
        .accessibilityLabel("选择字体")
        .accessibilityValue(selected)
    }

    private func fontOption(name: String, label: String) -> some View {
        Button {
            draft.fontName = name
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
                    draft.indent = indent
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
        .background(FolioColors.surface, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
        .contentShape(Rectangle())
    }
}

private extension Binding {
    init(_ optional: Binding<Value?>, default fallback: Value) {
        self.init(get: { optional.wrappedValue ?? fallback }, set: { optional.wrappedValue = $0 })
    }
}

private extension Double {
    func clamped(to bounds: ClosedRange<Double>) -> Double {
        min(max(self, bounds.lowerBound), bounds.upperBound)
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
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "开" : "关")
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
