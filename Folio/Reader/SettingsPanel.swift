import SwiftUI
import UniformTypeIdentifiers

struct SettingsPanel: View {
    var fromReader = false
    var enableFormattedReading: (() -> Void)?
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.folioOptions) private var options
    @AppStorage("folio.pageTurnStyle") private var turnStyle = PageTurnStyle.defaultStyle
    @AppStorage("folio.pageTapZone") private var tapZone = PageTapZone.edges
    @AppStorage("folio.pageTurnHaptics") private var haptics = false
    @State private var path: [Destination] = []
    @State private var initializedReview = false

    private enum Destination: Hashable { case navigation, typography, release, fonts, roles }

    var body: some View {
        NavigationStack(path: $path) {
            settings
                .navigationDestination(for: Destination.self) { destination in
                    switch destination {
                    case .navigation:
                        SettingsPageTurning(style: $turnStyle, tapZone: $tapZone) {
                            if path.last == .navigation { path.removeLast() }
                        }
                    case .typography:
                        DefaultTypographyPage(initial: library.settings)
                    case .release:
                        ReleaseInformation()
                    case .fonts:
                        ImportedFontsPanel()
                    case .roles:
                        FontRolesPage(settings: library.settings, manageFonts: { path.append(.fonts) })
                    }
                }
        }
        .tint(FolioColors.accent)
        .folioInterfaceAppearance(library.appearance.interface)
        .task { await prepareReview() }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FolioDivider()
                SettingsSectionHeading(title: "翻页")
                    .padding(.top, 32)
                    .padding(.bottom, 9)
                    .settingsReviewAnchor("H1", "H2")
                navigationRow("翻页动画", value: turnStyle.rawValue)
                FolioDivider()
                navigationRow("点按翻页", value: tapZone.rawValue)
                FolioDivider()
                Toggle("翻页触感", isOn: $haptics)
                    .font(.folio(16))
                    .tint(FolioColors.accent)
                    .frame(minHeight: 57)
                FolioDivider()

                SettingsSectionHeading(title: "阅读背景", value: "应用于所有书籍")
                    .padding(.top, 32)
                    .padding(.bottom, 22)
                ReadingPaperPicker(selection: Binding(get: { library.appearance.reading },
                                                       set: library.setReadingAppearance))
                    .padding(.bottom, 38)

                SettingsSectionHeading(title: "界面外观")
                    .padding(.bottom, 20)
                SettingsSegments(values: AppearanceSettings.Interface.allCases,
                                 selection: Binding(get: { library.appearance.interface },
                                                    set: library.setInterfaceAppearance), label: \.title) {
                    "settings.appearance.\($0.rawValue)"
                }
                Text("选择固定纸色后，切换外观会保留该纸色。")
                    .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                    .padding(.top, 18)

                if !fromReader {
                    NavigationLink(value: Destination.typography) {
                        SettingsFlatRow(title: "通用排版", value: "\(library.settings.size.formatted()) pt",
                                        leadingIcon: "textformat.size", disclosure: true)
                    }.accessibilityIdentifier("settings.defaultTypography")
                    FolioDivider()
                    NavigationLink(value: Destination.release) {
                        SettingsFlatRow(title: "版本与更新",
                                        value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                                        leadingIcon: "info.circle", disclosure: true)
                    }.accessibilityIdentifier("settings.release")
                    FolioDivider()
                }
                if let enableFormattedReading {
                    SettingsSectionHeading(title: "阅读方式").padding(.top, 26)
                    Button(action: enableFormattedReading) {
                        SettingsFlatRow(title: "显示 Markdown 排版", leadingIcon: "doc.richtext", disclosure: true)
                    }
                    FolioDivider()
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, FolioDesign.inset)
            .padding(.bottom, 20)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper)
        .folioPanelTitle(fromReader ? "阅读偏好" : "阅读设置")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("关闭")
                    .foregroundStyle(FolioColors.ink)
            }
            ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
        }
        .accessibilityAction(.escape) { dismiss() }
    }

    private func navigationRow(_ title: String, value: String) -> some View {
        NavigationLink(value: Destination.navigation) {
            SettingsFlatRow(title: title, value: value, disclosure: true)
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func prepareReview() async {
        guard let board = FolioQA.board, !initializedReview else { return }
        initializedReview = true
        if ["H1", "H2", "J4"].contains(board) { haptics = true }
        switch board {
        case "H3": path = [.navigation]
        case "H4": path = [.typography]
        case "H5": path = [.release]
        case "G5", "G6", "J5", "K5": path = [.fonts]
        case "L2": path = [.roles]
        case "J4":
            await Task.yield()
            SettingsResetConfirmation.present(using: options, bookOnly: false) { library.set(ReadingSettings.factory) }
        default: break
        }
    }
}

struct ReadingPaperPicker: View {
    @Binding var selection: AppearanceSettings.Reading
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var tileHeight = 46.0

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 2 : 6)
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(AppearanceSettings.Reading.allCases) { option in
                let paper = option.paper(for: colorScheme)
                let selected = selection == option
                Button { selection = option } label: {
                    VStack(spacing: 8) {
                        Text("文")
                            .font(.folioSerif(19, .semibold))
                            .foregroundStyle(Color(uiColor: paper.ink))
                            .frame(maxWidth: min(48, tileHeight), minHeight: tileHeight)
                            .background(option == .appearance ? FolioColors.paper : Color(uiColor: paper.background),
                                        in: RoundedRectangle(cornerRadius: 11))
                            .overlay {
                                RoundedRectangle(cornerRadius: 11).strokeBorder(
                                    selected ? FolioColors.accent : FolioColors.rule, lineWidth: selected ? 2 : 1)
                            }
                            .accessibilityHidden(true)
                        Text(option == .appearance ? "跟随" : option.title)
                            .font(.folio(13, selected ? .semibold : .regular))
                            .foregroundStyle(selected ? FolioColors.accent : FolioColors.secondaryInk)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("reading-paper-\(option.rawValue)")
            }
        }
    }
}

private struct SettingsPageTurning: View {
    @Binding var style: PageTurnStyle
    @Binding var tapZone: PageTapZone
    let done: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FolioDivider()
                SettingsSectionHeading(title: "翻页动画")
                    .padding(.top, 32).padding(.bottom, 20)
                    .settingsReviewAnchor("H3")
                SettingsSegments(values: PageTurnStyle.allCases, selection: $style, label: \.rawValue) {
                    "settings.turnStyle.\($0 == .slide ? "slide" : "instant")"
                }
                SettingsSectionHeading(title: "点按翻页")
                    .padding(.top, 40).padding(.bottom, 22)
                SettingsTapDiagram(zone: tapZone)
                    .accessibilityLabel(tapZone.instructions)
                    .accessibilityIdentifier("settings.tapPreview")
                    .padding(.bottom, 27)
                ForEach(PageTapZone.allCases, id: \.self) { zone in
                    Button { tapZone = zone } label: {
                        HStack(spacing: 8) {
                            Text(zone.rawValue)
                            Spacer()
                            if tapZone == zone {
                                Image(systemName: "checkmark").accessibilityHidden(true)
                            }
                        }
                        .font(.folio(16)).foregroundStyle(tapZone == zone ? FolioColors.accent : FolioColors.ink)
                        .frame(minHeight: 57)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tapZone == zone ? .isSelected : [])
                    FolioDivider()
                }
                Text("左手和右手模式下，轻点对应侧的上半区向前翻，下半区向后翻。")
                    .font(.folio(14))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .padding(.top, 26)
            }
            .padding(.horizontal, FolioDesign.inset)
            .padding(.bottom, 20)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper)
        .folioPanelTitle("翻页")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成", action: done) } }
    }
}

private struct SettingsTapDiagram: View {
    let zone: PageTapZone
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            let edge = geometry.size.width * (zone == .edges ? 0.22 : 0.33)
            HStack(spacing: 0) {
                switch zone {
                case .edges, .wide:
                    cell("上一页", turn: true).frame(width: edge)
                    cell("显示工具栏", turn: false)
                    cell("下一页", turn: true).frame(width: edge)
                case .leftHand:
                    side.frame(width: edge)
                    cell("显示工具栏", turn: false)
                case .rightHand:
                    cell("显示工具栏", turn: false)
                    side.frame(width: edge)
                case .disabled:
                    cell("显示工具栏", turn: false)
                }
            }
            .background(FolioColors.surface, in: RoundedRectangle(cornerRadius: 11))
        }
        .frame(height: typeSize.isAccessibilitySize ? 190 : 124)
        .accessibilityElement(children: .ignore)
    }

    private var side: some View {
        VStack(spacing: 2) {
            cell("上一页", turn: true)
            cell("下一页", turn: true)
        }
    }

    private func cell(_ text: String, turn: Bool) -> some View {
        Text(text)
            .font(.folio(14, .medium))
            .foregroundStyle(turn ? FolioColors.accent : FolioColors.secondaryInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(turn ? FolioColors.selection : Color.clear, in: RoundedRectangle(cornerRadius: 11))
    }
}

enum SettingsResetConfirmation {
    static func present(using options: FolioOptionsAction, bookOnly: Bool, action: @escaping () -> Void) {
        let detail = bookOnly ? "只重置本书的排版。阅读位置与批注都会保留。" :
            "通用排版将恢复默认值。已单独设置排版的书籍、阅读位置与批注都会保留。"
        options(title: "恢复出厂排版？", detail: detail, cancelTitle: "取消", choices: [
            FolioChoice(title: "恢复出厂排版", isDestructive: true, action: action)
        ])
    }
}

private struct DefaultTypographyPage: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var draft: ReadingSettings
    @State private var importingFont = false
    @State private var managingFonts = false
    @State private var fontError: String?

    init(initial: ReadingSettings) { _draft = State(initialValue: initial) }

    var body: some View {
        ReaderTypographyPanel(draft: $draft, fonts: library.fonts,
                              importFont: { importingFont = true }, manageFonts: { managingFonts = true },
                              commit: save)
            .accessibilityHidden(managingFonts || importingFont)
            .allowsHitTesting(!managingFonts && !importingFont)
            .folioPanelTitle("通用排版")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { save(); dismiss() }
                }
            }
            .onDisappear(perform: save)
            .onChange(of: phase) { _, state in if state != .active { save() } }
            .onChange(of: library.fonts) { _, _ in draft = library.typographyWithAvailableFont(draft) }
            .fileImporter(isPresented: $importingFont, allowedContentTypes: SettingsFontImport.formats) { result in
                do { didImport(try library.importFont(result.get())) }
                catch {
                    if (error as NSError).code != NSUserCancelledError {
                        fontError = error.localizedDescription
                        managingFonts = true
                    }
                }
            }
            .fullScreenCover(isPresented: $managingFonts, onDismiss: { fontError = nil }) {
                NavigationStack {
                    ImportedFontsPanel(initialFailure: fontError, didImport: didImport)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { managingFonts = false }.accessibilityIdentifier("fonts.manage.done")
                            }
                        }
                }
                .folioOptionHost()
            }
    }

    private func didImport(_ face: FontFace) {
        if EditorialFaces.Role(rawValue: face.name) == nil {
            draft.fontName = face.name
            save()
        }
    }

    private func save() { library.set(draft) }
}

enum SettingsFontImport {
    static let formats: [UTType] = [
        UTType(filenameExtension: "ttf") ?? .font,
        UTType(filenameExtension: "otf") ?? .font
    ]
}
