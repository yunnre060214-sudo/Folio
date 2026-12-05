import SwiftUI

enum FolioColors {
    static let ink = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .white : .black
    })
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : .white
    })
    static let toggle = Color(red: 0.00, green: 0.39, blue: 0.91)
    static let secondaryInk = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.71, green: 0.76, blue: 0.83, alpha: 1)
            : UIColor(red: 0.31, green: 0.36, blue: 0.43, alpha: 1)
    })
    static let destructive = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.00, green: 0.53, blue: 0.51, alpha: 1)
            : UIColor(red: 0.67, green: 0.17, blue: 0.16, alpha: 1)
    })
    static let surface = Color(uiColor: UIColor { traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? 0.12 : 0.95, alpha: 1)
    })
    static let rule = Color(uiColor: UIColor { traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? 0.26 : 0.84, alpha: 1)
    })
}

enum FolioDesign {
    static let inset: CGFloat = 24
    static let tapTarget: CGFloat = 44
    static let controlRadius: CGFloat = 8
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

    func folioPanelTitle<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        folioPanelTitle(title, leading: { EmptyView() }, trailing: trailing)
    }

    func folioPanelTitle<Leading: View, Trailing: View>(_ title: String, @ViewBuilder leading: () -> Leading,
                                                      @ViewBuilder trailing: () -> Trailing) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                leading()
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing()
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .buttonStyle(.plain)
            .foregroundStyle(FolioColors.ink)
            .background(FolioColors.paper.ignoresSafeArea(edges: .top))
            .overlay(alignment: .bottom) { Rectangle().fill(FolioColors.rule).frame(height: 1) }
        }
        .background(FolioColors.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    func folioBackPanelTitle(_ title: String) -> some View {
        folioPanelTitle(title, leading: { FolioBackButton() }, trailing: { EmptyView() })
    }

    func folioHeaderAction() -> some View {
        frame(minWidth: FolioDesign.tapTarget, minHeight: FolioDesign.tapTarget)
            .contentShape(Rectangle())
    }
}

private struct FolioBackButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: { FolioIcon("chevron.left") }
            .accessibilityLabel("返回")
    }
}
