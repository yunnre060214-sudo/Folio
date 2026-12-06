import SwiftUI

/// Shared by the live reader and the shelf's default typography editor.
struct ReaderTypographyPanel: View {
    enum Section: String, CaseIterable, Identifiable {
        case text = "文字", paragraph = "段落", page = "页边距"
        var id: Self { self }
    }

    @Binding var draft: ReadingSettings
    var bookOnly: Binding<Bool>?
    let fonts: [FontFace]
    let importFont: () -> Void
    let manageFonts: () -> Void
    var done: (() -> Void)?
    let commit: () -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var section = Section.text
    @State private var showingTypefaces = false
    @Environment(\.folioOptions) private var options

    private enum Confirmation { case reset, followDefault }

    @ViewBuilder var body: some View {
        if showingTypefaces { fontPicker }
        else { settingsBody }
    }

    private var settingsBody: some View {
        VStack(spacing: 0) {
            if let bookOnly, let done {
                HStack(spacing: 8) {
                    Text("排版").font(.headline).accessibilityAddTraits(.isHeader)
                    scopeMenu(bookOnly)
                    Spacer(minLength: 0)
                    Button("完成", action: done)
                        .frame(minWidth: 44, minHeight: 44)
                        .foregroundStyle(FolioColors.ink)
                        .accessibilityIdentifier("typography.done")
                }
            }
            Picker("排版类别", selection: $section) {
                ForEach(Section.allCases) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("typography.sections")
            ScrollView {
                VStack(spacing: 4) {
                    switch section {
                    case .text:
                        sizeControl
                        fontMenu
                        if draft.usesSystemTypeface {
                            Toggle("系统粗体", isOn: immediate(Binding(
                                get: { draft.bodyWeight == .bold },
                                set: { draft.bodyWeight = $0 ? .bold : .standard }
                            )))
                            .toggleStyle(.switch)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .accessibilityIdentifier("typography.systemBold")
                        }
                        choice("阅读纸色", AppearanceSettings.Reading.allCases,
                               Binding(get: { library.appearance.reading }, set: library.setReadingAppearance), label: \.title)
                        metric("行距", $draft.lineSpacing, in: 0...22)
                        metric("字距", $draft.letterSpacing, in: ReadingSettings.trackingRange,
                               step: ReadingSettings.trackingStep)
                        fontRoles
                    case .paragraph:
                        metric("行距", $draft.lineSpacing, in: 0...22)
                        metric("段距", $draft.paragraphSpacing, in: ReadingSettings.paragraphSpacingRange,
                               step: ReadingSettings.paragraphSpacingStep)
                        choice("首行缩进", ReadingSettings.Indent.allCases, $draft.indent, label: \.rawValue)
                        choice("正文对齐", [true, false], Binding($draft.justifyText, default: true)) {
                            $0 ? "两端对齐" : "自然对齐"
                        }
                        Toggle("收起段间单空行", isOn: immediate(Binding($draft.compactBlankLines, default: false)))
                            .frame(minHeight: 44)
                    case .page:
                        metric("左边距", $draft.leftMargin, in: 15...54)
                        metric("右边距", $draft.rightMargin, in: 15...54)
                        metric("上留白", Binding($draft.topPadding, default: 0), in: 0...40)
                        metric("下留白", Binding($draft.bottomPadding, default: 0), in: 0...40)
                    }
                    if bookOnly == nil {
                        Button("恢复出厂排版…") { confirm(.reset) }
                            .frame(minHeight: 44)
                    }
                }
                .font(.subheadline)
                // Keep the native switch thumb and expanded hit target clear of the scroll clip,
                // including its trailing edge on compact screens.
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity)
            }
            .id(section)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .accessibilityAction(.escape) { done?() }
        .foregroundStyle(FolioColors.ink)
        .tint(FolioColors.toggle)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
    }

    private func confirm(_ operation: Confirmation) {
        let follow = operation == .followDefault
        let detail = follow ? "本书将跟随通用设置，其他书籍不变。" :
            (bookOnly?.wrappedValue == true ? "只重置本书的排版，不改变书签或阅读位置。" :
                "所有跟随通用排版的书籍都将使用出厂值；独立排版的书籍不变。")
        options(title: follow ? "改用通用排版？" : "恢复出厂排版？", detail: detail, choices: [
            FolioChoice(title: follow ? "舍弃本书排版，跟随通用排版" : "恢复出厂排版", icon: "arrow.counterclockwise") {
                if follow { bookOnly?.wrappedValue = false }
                else { draft = ReadingSettings(); commit() }
            }
        ])
    }

    private func scopeMenu(_ scope: Binding<Bool>) -> some View {
        Button {
            let scopeChoice = scope.wrappedValue
                ? FolioChoice(title: "改用通用排版…", icon: "books.vertical") { confirm(.followDefault) }
                : FolioChoice(title: "仅为本书调整", icon: "book") { scope.wrappedValue = true }
            options(title: "排版应用范围", choices: [
                scopeChoice, FolioChoice(title: "恢复出厂排版…", icon: "arrow.counterclockwise") { confirm(.reset) }
            ])
        } label: {
            HStack(spacing: 4) {
                Text(scope.wrappedValue ? "仅本书" : "通用排版")
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
        }
        .foregroundStyle(FolioColors.ink)
        .buttonStyle(.plain)
        .accessibilityLabel("排版应用范围")
        .accessibilityValue(scope.wrappedValue ? "仅本书" : "通用排版")
        .accessibilityIdentifier("typography.scope")
    }

    private var sizeControl: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                                   : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Text("字号 \(formatted(draft.size))").monospacedDigit().fixedSize()
            HStack(spacing: 6) {
                sizeStep(-1)
                slider("字号", $draft.size, in: ReadingSettings.sizeRange, step: ReadingSettings.sizeStep)
                sizeStep(1)
            }
        }
        .frame(minHeight: 44)
    }

    private func sizeStep(_ direction: Double) -> some View {
        Button {
            draft.stepSize(direction)
            commit()
        } label: {
            Image(systemName: direction < 0 ? "minus" : "plus")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction < 0 ? "减小字号" : "增大字号")
        .accessibilityIdentifier(direction < 0 ? "typography.size.minus" : "typography.size.plus")
        .disabled(direction < 0 ? draft.size <= ReadingSettings.sizeRange.lowerBound
                                : draft.size >= ReadingSettings.sizeRange.upperBound)
    }

    private func metric(_ name: String, _ value: Binding<Double>, in bounds: ClosedRange<Double>,
                        step: Double = 1) -> some View {
        HStack(spacing: 10) {
            Text(name).fixedSize()
            slider(name, value, in: bounds, step: step)
            Text(formatted(value.wrappedValue)).monospacedDigit()
                .frame(minWidth: 32, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
    }

    private func slider(_ name: String, _ value: Binding<Double>, in bounds: ClosedRange<Double>,
                        step: Double) -> some View {
        Slider(value: value, in: bounds, step: step) { editing in
            if !editing { commit() }
        }
        .accessibilityLabel(name)
        .accessibilityValue(formatted(value.wrappedValue) + " pt")
    }

    /// A pick or toggle is complete immediately; slider drags only commit on release.
    private func immediate<T>(_ binding: Binding<T>) -> Binding<T> {
        Binding(get: { binding.wrappedValue }, set: { newValue in
            binding.wrappedValue = newValue
            commit()
        })
    }

    private func formatted(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func choice<T: Hashable>(_ title: String, _ values: [T], _ value: Binding<T>,
                                     label: @escaping (T) -> String) -> some View {
        Button {
            options(title: title, choices: values.map { option in
                FolioChoice(title: label(option), isSelected: option == value.wrappedValue) {
                    immediate(value).wrappedValue = option
                }
            })
        } label: { menuLabel(title, label(value.wrappedValue)) }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label(value.wrappedValue))
    }

    private var fontRoles: some View {
        DisclosureGroup("字体分工与替代") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(EditorialFaces.Role.allCases, id: \.rawValue) { role in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(role.usage).font(.footnote.weight(.semibold))
                        Text(library.editorialFaces.status(role)).font(.footnote)
                    }.accessibilityElement(children: .combine)
                }
                Text("正文使用上方所选字体；所选字体没有的字由系统逐字补齐。标题字库仅可在本机导入，不随安装包提供。")
                    .font(.footnote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(FolioColors.secondaryInk)
            .padding(.vertical, 8)
        }.padding(.vertical, 8)
    }

    private var bodyFonts: [FontFace] { fonts.filter { EditorialFaces.Role(rawValue: $0.name) == nil } }

    private var fontMenu: some View {
        let selected = bodyFonts.first { $0.name == draft.fontName }.map { library.displayName(for: $0) } ?? ReadingSettings.systemFontLabel
        return Button { showingTypefaces = true } label: { menuLabel("字体", selected) }
            .buttonStyle(.plain).accessibilityLabel("字体").accessibilityValue(selected)
            .accessibilityHint("选择正文字体，或管理本机字体")
    }

    // One page within the existing typography footprint. There is no interim
    // options popover to dismiss before opening Files or the font library.
    private var fontPicker: some View {
        VStack(spacing: 0) {
            HStack {
                Button { showingTypefaces = false } label: {
                    Label("排版", systemImage: "chevron.left").frame(minHeight: 44)
                }
                .accessibilityLabel("返回排版")
                Spacer()
                Text("正文字体").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let done { Button("完成", action: done).frame(minWidth: 44, minHeight: 44) }
                else { Color.clear.frame(width: 44, height: 1).accessibilityHidden(true) }
            }
            FolioDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    fontChoice(ReadingSettings.systemFontLabel, key: ReadingSettings.systemFontName)
                    ForEach(bodyFonts) { face in
                        fontChoice(library.displayName(for: face), key: face.name)
                    }
                    if bodyFonts.isEmpty {
                        Text("尚无导入的正文字体。章题和页眉专用字体不会出现在这里。")
                            .font(.footnote).foregroundStyle(FolioColors.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 5)
                    }
                    FolioDivider()
                    Button(action: importFont) { fontAction("导入字体文件", symbol: "plus") }
                    Button(action: manageFonts) { fontAction("管理已导入字体", symbol: "textformat") }
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 16)
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .buttonStyle(.plain)
        .accessibilityAction(.escape) { showingTypefaces = false }
    }

    private func fontChoice(_ title: String, key: String) -> some View {
        let selected = draft.fontName == key
        return Button {
            immediate($draft.fontName).wrappedValue = key
            showingTypefaces = false
        } label: {
            HStack {
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
        }.accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("fonts.choose.\(key)")
    }

    private func fontAction(_ title: String, symbol: String) -> some View {
        HStack { Label(title, systemImage: symbol); Spacer() }
            .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
    }

    private func menuLabel(_ name: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(name)
            Spacer(minLength: 6)
            Text(value).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
        }
        .foregroundStyle(FolioColors.ink)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private extension Binding {
    init(_ optional: Binding<Value?>, default fallback: Value) {
        self.init(get: { optional.wrappedValue ?? fallback }, set: { optional.wrappedValue = $0 })
    }
}
