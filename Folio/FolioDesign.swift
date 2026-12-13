import SwiftUI
import UIKit

/// Capture routes are only available inside a UUID-isolated simulator library.
/// Release builds cannot read launch arguments, choose a fixture, or jump to a state.
enum FolioQA {
    #if DEBUG && targetEnvironment(simulator)
    static let board: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-folio-test-reader"),
              let session = args.firstIndex(of: "-folio-test-session"), args.indices.contains(session + 1),
              UUID(uuidString: args[session + 1]) != nil,
              let flag = args.firstIndex(of: "-folio-review-board"), args.indices.contains(flag + 1)
        else { return nil }
        let id = args[flag + 1]
        guard id.utf8.count == 2, let group = id.utf8.first, let index = id.utf8.last,
              (65...77).contains(group), (49...54).contains(index) else { return nil }
        return id
    }()
    #else
    static let board: String? = nil
    #endif

    static func isBoard(_ ids: String...) -> Bool {
        guard let board else { return false }
        return ids.contains(board)
    }
}

/// Folio / 色彩. The interface follows the window; reading paper resolves separately.
enum FolioPalette {
    static let ink = 0x1B2928, sub = 0x566461, dim = 0x737D79, faint = 0x9CA5A0
    static let paper = 0xFAF9F5, bg = 0xF4F3ED, white = 0xFFFFFF, rule = 0xE1E4DD
    static let jade = 0x08665B, tint = 0xE2EFE9, warm = 0xAC492D, highlight = 0xF7DFAC
    static let black = 0x101918, night = 0x172322, nightInk = 0xE1E1D6, nightSub = 0x9AABA6
    static let mint = 0x90D6BE, red = 0xAC392D, blue = 0xDFEAF1, sand = 0xF4EAD4
    static let leaf = 0xE3ECE1, zero = 0x000000

    static func ui(_ value: Int) -> UIColor {
        UIColor(red: CGFloat(value >> 16 & 255) / 255,
                green: CGFloat(value >> 8 & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

enum FolioColors {
    private typealias P = FolioPalette
    private static func pair(_ light: Int, _ dark: Int, high: (Int, Int)? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            if traits.accessibilityContrast == .high, let high {
                return P.ui(isDark ? high.1 : high.0)
            }
            return P.ui(isDark ? dark : light)
        })
    }

    static let ink = pair(P.ink, P.nightInk, high: (P.zero, P.white))
    static let paper = pair(P.paper, P.night)
    static let surface = pair(P.bg, 0x263534)
    static let searchFill = pair(0xEDEFEA, 0x2A3937)
    static let segmentFill = pair(0xE9ECE5, 0x2B3B39)
    static let readInk = pair(P.faint, P.nightSub, high: (P.sub, P.nightInk))
    static let panel = pair(P.white, 0x20302F)
    static let secondaryInk = pair(P.sub, P.nightSub, high: (P.ink, P.white))
    static let muted = pair(P.dim, P.faint, high: (P.ink, P.nightInk))
    static let rule = pair(P.rule, 0x364441, high: (P.dim, P.faint))
    static let accent = pair(P.jade, P.mint, high: (0x044A41, 0xB1F8DF))
    static let toggle = accent
    static let onAccent = pair(P.white, P.black)
    static let primaryFill = pair(P.ink, P.mint)
    static let selection = pair(P.tint, 0x294941)
    static let warning = pair(P.warm, 0xF1AA8C)
    static let destructive = pair(P.red, 0xFF9F91)
    static let destructiveFill = pair(P.red, 0xB83F33)
    static let backdrop = Color(uiColor: P.ui(P.black)).opacity(0.32)
    static let handle = pair(0xC8CECA, 0x64736F)
}

extension Font {
    private static func metric(_ size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<13: return .caption
        case ..<14: return .footnote
        case ..<16: return .subheadline
        case ..<19: return .body
        case ..<22: return .title3
        case ..<26: return .title2
        case ..<32: return .title
        default: return .largeTitle
        }
    }

    static func folio(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(FolioTypeface.sans, size: size, relativeTo: metric(size)).weight(weight)
    }

    static func folioSerif(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .custom(FolioTypeface.serif, size: size, relativeTo: metric(size)).weight(weight)
    }

    static func folioNumber(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .custom(FolioTypeface.numbers, size: size, relativeTo: metric(size)).weight(weight)
    }

    static func folioBrand(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .custom(FolioTypeface.brand, size: size, relativeTo: .largeTitle).weight(weight)
    }
}

struct FolioPrimaryButtonStyle: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.folio(16, .medium))
            .foregroundStyle(destructive ? Color.white : FolioColors.onAccent)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(destructive ? FolioColors.destructiveFill : FolioColors.primaryFill, in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.42)
    }
}

struct FolioSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.folio(16, .medium))
            .foregroundStyle(FolioColors.accent)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(FolioColors.selection, in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.42)
    }
}

enum FolioDesign {
    static let inset: CGFloat = 22
    static let tapTarget: CGFloat = 44
    static let controlRadius: CGFloat = 12
    static let panelSpacing: CGFloat = 22
    static let panelRowInset: CGFloat = 14
    static let icon = Font.system(size: 19, weight: .regular)
    static let chromeAnimation = Animation.easeOut(duration: 0.13)
}

struct FolioIcon: View {
    let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        Image(systemName: name)
            .font(FolioDesign.icon)
            .frame(width: FolioDesign.tapTarget, height: FolioDesign.tapTarget)
            .contentShape(Rectangle())
    }
}

private struct FolioWindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> AppearanceView { AppearanceView() }

    func updateUIView(_ view: AppearanceView, context: Context) {
        view.style = style
        view.applyStyle()
    }

    final class AppearanceView: UIView {
        var style = UIUserInterfaceStyle.unspecified
        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyStyle()
        }

        func applyStyle() {
            // Use the shared window so removing an override also updates open presentations.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, window.overrideUserInterfaceStyle != style else { return }
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

extension View {
    func folioInterfaceAppearance(_ appearance: AppearanceSettings.Interface) -> some View {
        background {
            FolioWindowAppearance(style: appearance.interfaceStyle)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    func folioPanelTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(FolioColors.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

/// A one-point rule shared by the shelf and reader chrome.
struct FolioDivider: View {
    var color: Color

    init(color: Color = FolioColors.rule) { self.color = color }
    var body: some View {
        Rectangle().fill(color)
            .frame(height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct ReaderChromeRule: View {
    var body: some View { FolioDivider() }
}
