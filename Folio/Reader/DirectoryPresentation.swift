import SwiftUI

/// Paper surfaces share the app's color and type tokens while keeping the system's
/// status bar, keyboard and safe areas.
struct FolioPaperTopBar<Trailing: View>: View {
    let title: String
    var back = false
    var closeIdentifier: String? = nil
    var closeLabel: String? = nil
    var leadingIcon: String? = nil
    let close: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @ScaledMetric(relativeTo: .headline) private var barHeight = 53.0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack {
                    Button(action: close) {
                        FolioSymbol(leadingIcon ?? (back ? "left" : "close"), size: 24)
                            .frame(width: 44, height: barHeight).contentShape(Rectangle())
                    }
                    .accessibilityLabel(closeLabel ?? (back ? "返回" : "关闭"))
                    .accessibilityIdentifier(closeIdentifier ?? "panel.close")
                    Spacer(minLength: 0)
                    trailing().frame(minWidth: 44, minHeight: barHeight)
                }
                .padding(.leading, 9)
                Text(title).font(.folio(18, .bold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 79)
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilitySortPriority(1)
            }
            .offset(y: -6)
            .buttonStyle(.plain)
            .foregroundStyle(FolioColors.ink)
            FolioDivider().padding(.horizontal, FolioDesign.inset)
        }
        .background(FolioColors.paper)
    }
}

struct DirectoryEmptyState: View {
    let title: String
    let detail: String
    let icon: String
    let actionTitle: String
    var topInset: CGFloat = 96
    var actionGap: CGFloat = 32
    let action: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            contents
            ScrollView { contents }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var contents: some View {
        VStack(spacing: 16) {
            FolioSymbol(icon, size: 36)
                .frame(width: 74, height: 74)
                .foregroundStyle(FolioColors.accent)
                .background(FolioColors.selection, in: Circle())
                .accessibilityHidden(true)
            Text(title).font(.folioSerif(22, .semibold)).accessibilityAddTraits(.isHeader).padding(.top, 8)
            Text(detail).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(actionTitle, action: action)
                .buttonStyle(FolioPrimaryButtonStyle())
                .frame(maxWidth: 192)
                .padding(.top, actionGap)
        }
        .padding(.horizontal, FolioDesign.inset + 14)
        .padding(.top, topInset)
        .padding(.bottom, 32)
    }
}

struct FolioPaperTopAction: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.folio(15, .medium)).foregroundStyle(FolioColors.accent)
            .frame(minWidth: 70, minHeight: 44)
            .padding(.trailing, 11)
    }
}

extension View {
    /// The marker is attached to real content, never a placeholder route.
    func directoryReview(_ enabled: Bool, _ board: String) -> some View {
        modifier(DirectoryReviewMarker(enabled: enabled, board: board))
    }
}

private struct DirectoryReviewMarker: ViewModifier {
    let enabled: Bool
    let board: String

    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.accessibilityIdentifier("review." + board) }
        else { content }
    }
}
