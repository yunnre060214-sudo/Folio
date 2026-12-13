import SwiftUI

struct SettingsScopeDiscard {
    let detail: String
    let action: () -> Void
}

/// One set of controls powers the live reader and the default typography page.
struct ReaderTypographyPanel: View {
    enum Section: String, CaseIterable, Identifiable {
        case text, paragraph, page
        var id: Self { self }
        var title: String {
            switch self {
            case .text: return "文字"
            case .paragraph: return "段落"
            case .page: return "页边距"
            }
        }
    }

    private enum Page { case settings, scope, typefaces, textDetails, paragraphDetails }
    @Binding var draft: ReadingSettings
    var bookOnly: Binding<Bool>?
    var bookTitle: String?
    var confirmScopeDiscard: ((SettingsScopeDiscard) -> Void)?
    let fonts: [FontFace]
    let importFont: () -> Void
    let manageFonts: () -> Void
    var done: (() -> Void)?
    let commit: () -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.folioOptions) private var options
    @State private var section = Section.text
    @State private var page = Page.settings
    @State private var showingRoles = false
    @State private var initializedReview = false
    @State private var compactHeight = false

    private var dense: Bool { bookOnly != nil && compactHeight && !typeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            if bookOnly != nil {
                Capsule().fill(FolioColors.handle)
                    .frame(width: 40, height: 4)
                    .padding(.top, dense ? 6 : 10)
                    .accessibilityHidden(true)
                header
            }
            switch page {
            case .settings: settingsBody
            case .scope: scopeBody
            case .typefaces: fontPicker
            case .textDetails: textDetails
            case .paragraphDetails: paragraphDetails
            }
        }
        .padding(.horizontal, FolioDesign.inset)
        .foregroundStyle(FolioColors.ink)
        .tint(FolioColors.accent)
        .background {
            if bookOnly == nil {
                FolioColors.paper.ignoresSafeArea(edges: .bottom)
            } else {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                    .fill(FolioColors.panel)
                    .shadow(color: FolioColors.ink.opacity(0.08), radius: 15, x: 0, y: -3)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.height < 300
        } action: { compactHeight = $0 }
        .accessibilityAction(.escape) {
            if page != .settings { page = .settings }
            else { done?() }
        }
        .fullScreenCover(isPresented: $showingRoles, onDismiss: {
            if pendingFontManagement {
                pendingFontManagement = false
                manageFonts()
            }
        }) {
            NavigationStack {
                FontRolesPage(settings: draft, manageFonts: {
                    showingRoles = false
                    // The parent presents the font library after the roles cover has left the screen.
                    pendingFontManagement = true
                }, close: { showingRoles = false })
            }
            .tint(FolioColors.accent)
        }
        .task { await prepareReview() }
    }

    @State private var pendingFontManagement = false

    private var header: some View {
        HStack(spacing: 12) {
            Text(pageTitle).font(.folio(19, .semibold)).accessibilityAddTraits(.isHeader)
                .settingsReviewAnchor("A5", "G3", "G4", "L1", "M2")
            if page == .settings, let bookOnly {
                Button { page = .scope } label: {
                    HStack(spacing: 7) {
                        Text(bookOnly.wrappedValue ? "仅本书" : "通用排版").font(.folio(15, .medium))
                        Image(systemName: "chevron.down").font(.folio(11)).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 14)
                }
                .foregroundStyle(FolioColors.accent)
                .accessibilityLabel("排版应用范围")
                .accessibilityValue(bookOnly.wrappedValue ? "仅本书" : "通用排版")
                .accessibilityIdentifier("typography.scope")
            }
            Spacer(minLength: 0)
            if page == .settings, let done {
                panelAction("完成", identifier: "typography.done", action: done)
            } else if page == .scope {
                panelAction("完成") { page = .settings }
            } else {
                panelAction("返回排版") { page = .settings }
            }
        }
        .frame(minHeight: dense ? 44 : 52)
        .padding(.bottom, dense ? 3 : 6)
    }

    private var pageTitle: String {
        switch page {
        case .settings: return "排版"
        case .scope: return "排版应用范围"
        case .typefaces: return "正文字体"
        case .textDetails: return "文字细节"
        case .paragraphDetails: return "段落细节"
        }
    }

    private var settingsBody: some View {
        Group {
            if bookOnly == nil {
                ScrollView {
                    VStack(spacing: 0) {
                        SettingsFontSample()
                            .padding(.top, 24)
                            .padding(.bottom, 30)
                            .settingsReviewAnchor("H4")
                        tabs
                        VStack(spacing: 0) { settingsRows }
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 30)
                    }.padding(.bottom, 20)
                }
            } else {
                tabs
                panelScroll { settingsRows }.id(section)
                    .padding(.top, dense ? 2 : 6)
            }
        }
    }

    private var tabs: some View {
        SettingsSegments(values: Section.allCases, selection: $section, label: \.title) {
            "typography.section.\($0.rawValue)"
        }
    }

    @ViewBuilder private var settingsRows: some View {
        switch section {
        case .text:
            if bookOnly == nil {
                metric("字号", $draft.size, in: ReadingSettings.sizeRange, step: ReadingSettings.sizeStep)
                    .padding(.bottom, 15)
                fontMenu
                FolioDivider()
                if draft.usesSystemTypeface { boldControl; FolioDivider() }
                lineSpacing.padding(.top, 8)
                letterSpacing.padding(.top, 6)
                Button { showingRoles = true } label: {
                    SettingsFlatRow(title: "字体分工与替代", disclosure: true)
                }
                .padding(.top, 12)
                FolioDivider()
            } else {
                sizeControl
                fontMenu
                FolioDivider()
            }
            if bookOnly != nil { textDetailsRow; FolioDivider() }
        case .paragraph:
            lineSpacing
            metric("段距", $draft.paragraphSpacing, in: ReadingSettings.paragraphSpacingRange,
                   step: ReadingSettings.paragraphSpacingStep)
            metric("首行缩进", indentNumber, in: 0...2) { "\(formatted($0)) 字" }
            Button { page = .paragraphDetails } label: {
                SettingsFlatRow(title: "正文对齐", value: draft.justifyText == false ? "自然对齐" : "两端对齐",
                                disclosure: true, height: 49)
            }
            .accessibilityIdentifier("typography.paragraphDetails")
            FolioDivider()
        case .page:
            metric("左边距", $draft.leftMargin, in: 15...54)
            metric("右边距", $draft.rightMargin, in: 15...54)
            metric("上留白", Binding($draft.topPadding, default: 0), in: 0...40)
            metric("下留白", Binding($draft.bottomPadding, default: 0), in: 0...40)
        }
        if bookOnly == nil {
            Button { reset() } label: {
                SettingsFlatRow(title: "恢复出厂排版", leadingIcon: "undo",
                                disclosure: true, color: FolioColors.destructive, height: 74)
            }
            .padding(.top, section == .text ? 6 : 0)
            .accessibilityIdentifier("typography.reset.defaults")
            FolioDivider()
            if section == .text { textDetailsRow; FolioDivider() }
        }
    }

    private var textDetailsRow: some View {
        Button { page = .textDetails } label: {
            SettingsFlatRow(title: "纸色与间距", value: library.appearance.reading.title,
                            disclosure: true, height: dense ? 46 : 59)
        }
        // VoiceOver announcements name the persisted setting; on-screen copy names the subpage.
        .accessibilityLabel("阅读纸色")
        .accessibilityValue(library.appearance.reading.title)
        .accessibilityIdentifier("typography.textDetails")
    }

    private var textDetails: some View {
        panelScroll {
            if bookOnly == nil { standaloneHeader }
            ReadingPaperPicker(selection: Binding(get: { library.appearance.reading },
                                                  set: library.setReadingAppearance))
                .padding(.top, 4)
                .padding(.bottom, 3)
            if draft.usesSystemTypeface { boldControl; FolioDivider() }
            lineSpacing
            letterSpacing
            Button { showingRoles = true } label: {
                SettingsFlatRow(title: "字体分工与替代", disclosure: true)
            }
            .padding(.top, 12)
        }
    }

    private var paragraphDetails: some View {
        panelScroll {
            if bookOnly == nil { standaloneHeader }
            SettingsSectionHeading(title: "正文对齐")
                .padding(.top, 12).padding(.bottom, 22)
            SettingsSegments(values: [true, false],
                             selection: immediate(Binding($draft.justifyText, default: true)),
                             label: { $0 ? "两端对齐" : "自然对齐" })
                .padding(.bottom, 30)
            Toggle("收起段间单空行", isOn: immediate(Binding($draft.compactBlankLines, default: false)))
                .font(.folio(16)).frame(minHeight: 55)
                .accessibilityIdentifier("typography.compactBlankLines")
            FolioDivider()
            Text("保留段落之间的间距，收起多余的单行空白。")
                .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 22)
        }
    }

    private var standaloneHeader: some View {
        HStack {
            Text(pageTitle).font(.folio(19, .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            panelAction("返回排版") { page = .settings }
        }
        .padding(.top, 8)
    }

    private var scopeBody: some View {
        panelScroll {
            scopeRow("通用排版", "使用同一套设置的书会一起变化", icon: "shelf",
                     selected: bookOnly?.wrappedValue == false) {
                if bookOnly?.wrappedValue == true { confirmDefaultScope() }
                else { page = .settings }
            }
            FolioDivider()
            scopeRow("仅为本书调整", bookTitle.map { "单独保存《\($0)》的排版" } ?? "单独保存当前书籍的排版", icon: "book",
                     selected: bookOnly?.wrappedValue == true) {
                if bookOnly?.wrappedValue == false { bookOnly?.wrappedValue = true }
                page = .settings
            }
            FolioDivider()
            Button { reset() } label: {
                SettingsFlatRow(title: "恢复出厂排版", leadingIcon: "undo",
                                disclosure: true, color: FolioColors.destructive, height: dense ? 54 : 75)
            }
            FolioDivider()
        }
    }

    private func scopeRow(_ title: String, _ detail: String, icon: String, selected: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                FolioSymbol(icon, size: 22)
                    .foregroundStyle(selected ? FolioColors.accent : FolioColors.secondaryInk)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.folio(16, selected ? .semibold : .regular))
                    Text(detail).font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                }
                Spacer(minLength: 0)
                if selected {
                    FolioSymbol("check", size: 24, weight: .regular)
                        .foregroundStyle(FolioColors.accent)
                        .padding(.trailing, 5)
                }
            }
            .foregroundStyle(selected ? FolioColors.accent : FolioColors.ink)
            .frame(minHeight: dense ? 58 : 75)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func confirmDefaultScope() {
        let detail = bookTitle.map { "将舍弃《\($0)》的独立排版，以后这本书会跟随通用设置。" }
            ?? "将舍弃本书的独立排版，以后这本书会跟随通用设置。"
        let request = SettingsScopeDiscard(detail: detail) {
            bookOnly?.wrappedValue = false
            page = .settings
        }
        if let confirmScopeDiscard { confirmScopeDiscard(request) }
        else {
            options(title: "改用通用排版？", detail: detail, cancelTitle: "取消", choices: [
                FolioChoice(title: "舍弃本书排版", isDestructive: true, action: request.action)
            ])
        }
    }

    private func reset() {
        SettingsResetConfirmation.present(using: options, bookOnly: bookOnly?.wrappedValue == true) {
            draft = ReadingSettings.factory
            commit()
            page = .settings
        }
    }

    private var sizeControl: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                   : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Text("字号").font(.folio(16))
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: 16) {
                sizeStep(-1)
                Text(formatted(draft.size)).font(.folioNumber(19, .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 40)
                    .accessibilityLabel("字号")
                    .accessibilityValue(formatted(draft.size) + " pt")
                    .accessibilityIdentifier("typography.size.value")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: changeSize(1)
                        case .decrement: changeSize(-1)
                        @unknown default: break
                        }
                    }
                sizeStep(1)
            }
        }
        .frame(minHeight: dense ? 46 : 61)
    }

    private func changeSize(_ direction: Double) { draft.stepSize(direction); commit() }

    private func sizeStep(_ direction: Double) -> some View {
        Button { changeSize(direction) } label: {
            FolioSymbol(direction < 0 ? "minus" : "plus", size: 20)
                .frame(width: 44, height: 44)
                .background(FolioColors.surface, in: Circle())
                .contentShape(Circle())
        }
        .foregroundStyle(FolioColors.secondaryInk)
        .accessibilityLabel(direction < 0 ? "减小字号" : "增大字号")
        .accessibilityIdentifier(direction < 0 ? "typography.size.minus" : "typography.size.plus")
        .disabled(direction < 0 ? draft.size <= ReadingSettings.sizeRange.lowerBound
                                : draft.size >= ReadingSettings.sizeRange.upperBound)
    }

    private var boldControl: some View {
        Toggle("系统粗体", isOn: immediate(Binding(get: { draft.bodyWeight == .bold },
                                              set: { draft.bodyWeight = $0 ? .bold : .standard })))
            .font(.folio(16))
            .frame(minHeight: dense ? 46 : 57)
            .accessibilityIdentifier("typography.systemBold")
    }

    private var lineSpacing: some View {
        metric("行距", $draft.lineSpacing, in: 0...22) { spacing in
            let measuredLineHeight = Double(draft.font(size: draft.size).lineHeight)
            return ((measuredLineHeight + spacing) / max(1, draft.size))
                .formatted(.number.precision(.fractionLength(1))) + " 倍"
        }
        .settingsReviewAnchor("G1")
    }

    private var letterSpacing: some View {
        metric("字距", $draft.letterSpacing, in: ReadingSettings.trackingRange,
               step: ReadingSettings.trackingStep)
    }

    private var indentNumber: Binding<Double> {
        Binding(get: { Double(draft.indent.count) }, set: { value in
            switch Int(value.rounded()) {
            case 2: draft.indent = .two
            case 1: draft.indent = .one
            default: draft.indent = .none
            }
        })
    }

    private func metric(_ name: String, _ value: Binding<Double>, in bounds: ClosedRange<Double>, step: Double = 1,
                        display: ((Double) -> String)? = nil) -> some View {
        let description = display?(value.wrappedValue) ?? formatted(value.wrappedValue) + " pt"
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                                   : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(name).font(.folio(15))
                .frame(minWidth: typeSize.isAccessibilitySize ? nil : 80, alignment: .leading)
                .accessibilityHidden(true)
            SettingsMetricSlider(title: name, value: value, bounds: bounds, step: step,
                                 valueDescription: description, commit: commit)
                .frame(height: 44)
            Text(description).font(.folioNumber(14, .medium)).monospacedDigit()
                .foregroundStyle(FolioColors.accent)
                .frame(minWidth: typeSize.isAccessibilitySize ? nil : 58, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(minHeight: dense ? 44 : 49)
        .settingsReviewAnchor(name == "左边距" ? "G2" : "")
    }

    private var bodyFonts: [FontFace] { fonts.filter { EditorialFaces.Role(rawValue: $0.name) == nil } }

    private var fontMenu: some View {
        let selected = draft.fontName == ReadingSettings.systemSerifFontName ? ReadingSettings.systemSerifFontLabel :
            (bodyFonts.first { $0.name == draft.fontName }.map { library.displayName(for: $0) } ?? "系统黑体")
        return Button { page = .typefaces } label: {
            SettingsFlatRow(title: "正文字体", value: selected, disclosure: true, height: dense ? 46 : 57)
        }
        .accessibilityLabel("字体").accessibilityValue(selected)
        .accessibilityHint("选择正文字体，或管理本机字体")
    }

    private var fontPicker: some View {
        VStack(spacing: 0) {
            if bookOnly == nil { standaloneHeader }
            panelScroll {
                fontChoice(ReadingSettings.systemSerifFontLabel, key: ReadingSettings.systemSerifFontName)
                FolioDivider()
                fontChoice("系统黑体", key: ReadingSettings.systemFontName)
                FolioDivider()
                ForEach(bodyFonts) { face in
                    fontChoice(library.displayName(for: face), key: face.name)
                    FolioDivider()
                }
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                panelAction("导入字体文件", action: importFont).frame(maxWidth: .infinity)
                panelAction("管理已导入字体", action: manageFonts).frame(maxWidth: .infinity)
            }
            .padding(.bottom, dense ? 8 : 23)
        }
    }

    private func fontChoice(_ title: String, key: String) -> some View {
        let selected = draft.fontName == key
        return Button {
            immediate($draft.fontName).wrappedValue = key
            page = .settings
        } label: {
            HStack {
                Text(title).font(.folio(16, selected ? .semibold : .regular))
                Spacer(minLength: 6)
                if selected {
                    FolioSymbol("check", size: 24, weight: .regular)
                        .foregroundStyle(FolioColors.accent)
                        .padding(.trailing, 5)
                }
            }
            .foregroundStyle(selected ? FolioColors.accent : FolioColors.ink)
            .frame(minHeight: dense ? 44 : 50)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("fonts.choose.\(key)")
    }

    private func panelAction(_ title: String, identifier: String? = nil,
                             action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.folio(15, .medium))
            .foregroundStyle(FolioColors.accent)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityIdentifier(identifier ?? title)
    }

    private func panelScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, dense ? 3 : 6)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    /// A pick or toggle is complete immediately; a slider commits on release.
    private func immediate<T>(_ binding: Binding<T>) -> Binding<T> {
        Binding(get: { binding.wrappedValue }, set: { newValue in
            binding.wrappedValue = newValue
            commit()
        })
    }

    private func formatted(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func prepareReview() async {
        guard let board = FolioQA.board, !initializedReview, bookOnly != nil else { return }
        initializedReview = true
        switch board {
        case "G1": section = .paragraph
        case "G2": section = .page
        case "G3": page = .scope
        case "G4": page = .typefaces
        case "L1": page = .textDetails
        case "M2": page = .paragraphDetails
        case "J3":
            // Exercise the same confirmation action as a user switching scopes.
            await Task.yield()
            confirmDefaultScope()
        default: break
        }
    }
}

private extension Binding {
    init(_ optional: Binding<Value?>, default fallback: Value) {
        self.init(get: { optional.wrappedValue ?? fallback }, set: { optional.wrappedValue = $0 })
    }
}
