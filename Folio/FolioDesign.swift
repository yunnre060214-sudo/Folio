import SwiftUI

enum FolioColors {
    static let ink = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .white : .black
    })
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : .white
    })
    static let toggle = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.44, green: 0.68, blue: 1.00, alpha: 1)
            : UIColor(red: 0.00, green: 0.32, blue: 0.76, alpha: 1)
    })
    static let secondaryInk = Color(uiColor: UIColor { traits in
        if traits.accessibilityContrast == .high { return traits.userInterfaceStyle == .dark ? .white : .black }
        return traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.71, green: 0.76, blue: 0.83, alpha: 1)
            : UIColor(red: 0.31, green: 0.36, blue: 0.43, alpha: 1)
    })
    static let destructive = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.00, green: 0.53, blue: 0.51, alpha: 1)
            : UIColor(red: 0.67, green: 0.17, blue: 0.16, alpha: 1)
    })
    static let surface = ink.opacity(0.08)
    static let rule = ink.opacity(0.12)
}

enum FolioDesign {
    static let inset: CGFloat = 24
    static let tapTarget: CGFloat = 44
    static let controlRadius: CGFloat = 8
    static let panelSpacing: CGFloat = 22
    static let panelRowInset: CGFloat = 14
    static let icon = Font.system(size: 20, weight: .medium)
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

/// A flat single-pixel separator shared by the shelf and panel/reader chrome.
struct FolioDivider: View {
    var color: Color
    @Environment(\.displayScale) private var scale

    init(color: Color = FolioColors.rule) { self.color = color }
    var body: some View {
        Rectangle().fill(color)
            .frame(height: 1 / max(scale, 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct ReaderChromeRule: View {
    var body: some View { FolioDivider(color: FolioColors.ink.opacity(0.28)) }
}
