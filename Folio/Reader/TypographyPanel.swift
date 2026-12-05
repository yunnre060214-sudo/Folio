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
    @State private var section = Section.text
    @State private var confirmation: Confirmation?

    private enum Confirmation { case reset, followDefault }

    var body: some View {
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
                            .frame(minHeight: 44)
                        }
                        metric("字距", $draft.letterSpacing, in: ReadingSettings.trackingRange,
                               step: ReadingSettings.trackingStep)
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
                        Button("恢复出厂排版…") { confirmation = .reset }
                            .frame(minHeight: 44)
                    }
                }
                .font(.subheadline)
                .padding(.vertical, 5)
            }
            .id(section)
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .foregroundStyle(FolioColors.ink)
        .tint(FolioColors.toggle)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .confirmationDialog(confirmation == .followDefault ? "改用通用排版？" : "恢复出厂排版？",
                            isPresented: Binding(get: { confirmation != nil },
                                                 set: { if !$0 { confirmation = nil } }),
                            titleVisibility: .visible, presenting: confirmation) { operation in
            switch operation {
            case .followDefault:
                Button("舍弃本书排版，跟随通用排版") { bookOnly?.wrappedValue = false }
            case .reset:
                Button("恢复出厂排版") { draft = ReadingSettings(); commit() }
            }
            Button("取消", role: .cancel) {}
        } message: { operation in
            if operation == .followDefault {
                Text("本书将跟随通用设置，其他书籍不变。")
            } else if bookOnly?.wrappedValue == true {
                Text("只重置本书的排版，不改变书签或阅读位置。")
            } else {
                Text("所有跟随通用排版的书籍都将使用出厂值；独立排版的书籍不变。")
            }
        }
    }

    private func scopeMenu(_ scope: Binding<Bool>) -> some View {
        Menu {
            if scope.wrappedValue {
                Button("改用通用排版…") { confirmation = .followDefault }
            } else {
                Button("仅为本书调整") { scope.wrappedValue = true }
            }
            Divider()
            Button("恢复出厂排版…") { confirmation = .reset }
        } label: {
            HStack(spacing: 4) {
                Text(scope.wrappedValue ? "仅本书" : "通用排版")
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
        }
        .foregroundStyle(FolioColors.ink)
        .accessibilityLabel("排版应用范围")
        .accessibilityValue(scope.wrappedValue ? "仅本书" : "通用排版")
        .accessibilityIdentifier("typography.scope")
    }

    private var sizeControl: some View {
        HStack(spacing: 6) {
            Text("字号 \(formatted(draft.size))").monospacedDigit().fixedSize()
            sizeStep(-1)
            slider("字号", $draft.size, in: ReadingSettings.sizeRange, step: ReadingSettings.sizeStep)
            sizeStep(1)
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
        Menu {
            Picker(title, selection: immediate(value)) {
                ForEach(values, id: \.self) { option in Text(label(option)).tag(option) }
            }
        } label: { menuLabel(title, label(value.wrappedValue)) }
        .accessibilityLabel(title)
        .accessibilityValue(label(value.wrappedValue))
    }

    private var fontMenu: some View {
        let selected = fonts.first { $0.name == draft.fontName }?.label ?? ReadingSettings.systemFontLabel
        return Menu {
            Picker("字体", selection: immediate($draft.fontName)) {
                Text(ReadingSettings.systemFontLabel).tag(ReadingSettings.systemFontName)
                ForEach(fonts) { face in Text(face.label).tag(face.name) }
            }
            Divider()
            Button("导入字体文件", action: importFont)
            if !fonts.isEmpty { Button("管理已导入字体", action: manageFonts) }
        } label: { menuLabel("字体", selected) }
        .accessibilityLabel("字体")
        .accessibilityValue(selected)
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
