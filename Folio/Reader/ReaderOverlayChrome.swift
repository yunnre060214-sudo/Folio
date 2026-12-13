import SwiftUI
import UIKit

enum ReaderOverlayPalette {
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    static func accent(on paper: ReadingSettings.Paper) -> UIColor {
        FolioPalette.ui(paper.isDark ? FolioPalette.mint : FolioPalette.jade)
    }

    static func warning(on paper: ReadingSettings.Paper) -> UIColor {
        FolioPalette.ui(paper.isDark ? 0xF1AA8C : FolioPalette.warm)
    }

    static func selection(on paper: ReadingSettings.Paper) -> UIColor {
        paper.isDark ? rgb(47, 88, 75) : rgb(185, 223, 207)
    }

    static func search(on paper: ReadingSettings.Paper) -> UIColor {
        paper.isDark ? rgb(103, 74, 42) : FolioPalette.ui(FolioPalette.highlight)
    }
}

/// A trailing reader counter belongs to the actual page or WebKit pagination model.
struct ReaderRunningHeader: View {
    let book: String
    let detail: String
    let font: Font
    let ink: Color

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(book).fontWeight(.bold).lineLimit(1)
                Spacer(minLength: 8)
                Text(detail).fontWeight(.medium).lineLimit(1).layoutPriority(1)
            }
            .font(font)
            .foregroundStyle(ink)
            .frame(height: 19)
            Spacer(minLength: 0)
            FolioDivider(color: ink.opacity(0.18))
        }
        .frame(height: 36)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Inline trays keep the live page visible. This is not an iOS system sheet:
/// page-turn and endpoint gestures remain available in the exposed area.
struct ReaderInlineTray<Content: View>: View {
    let title: String
    let closeTitle: String
    let closeLabel: String?
    let close: () -> Void
    var fill = false
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(FolioColors.handle)
                .frame(width: 40, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .accessibilityHidden(true)
            HStack {
                Text(title).font(.folio(19, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button(closeTitle, action: close)
                    .font(.folio(15, .semibold))
                    .foregroundStyle(FolioColors.accent)
                    .frame(minWidth: 48, minHeight: 44)
                    .accessibilityLabel(closeLabel ?? closeTitle)
            }
            .padding(.top, 5)
            if fill || typeSize.isAccessibilitySize {
                // A fixed-height tray must never compress multi-line guidance.
                // Large fonts and extra notices can always scroll below the title.
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            } else {
                content
            }
        }
        .padding(.horizontal, FolioDesign.inset)
        .padding(.bottom, 12)
        .buttonStyle(.plain)
        .foregroundStyle(FolioColors.ink)
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(FolioColors.panel)
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: FolioColors.ink.opacity(0.07), radius: 9, y: -3)
        }
        .accessibilityElement(children: .contain)
    }
}

struct ReaderPill: View {
    let text: String
    var spinning = false
    var minimumWidth: CGFloat? = nil
    var statusIdentifier: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            if spinning {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                    let angle = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1.15) / 1.15 * 360
                    FolioSymbol("refresh", size: 22, weight: .light)
                        .rotationEffect(.degrees(reduceMotion ? 0 : angle))
                }
            }
            Text(text).font(.folio(15, .medium))
                .accessibilityLabel(spinning ? "正在排版" : text)
                .accessibilityIdentifier(statusIdentifier ?? "")
        }
        .padding(.horizontal, 25)
        .frame(minWidth: minimumWidth, minHeight: 46)
        .foregroundStyle(FolioColors.onAccent)
        .background(FolioColors.ink, in: Capsule())
    }
}

struct ReaderTransientLayoutPill: View {
    @State private var visible = false
    var body: some View {
        ZStack {
            Color.clear.frame(width: 158, height: 46)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            if visible {
                ReaderPill(text: "正在排版…", spinning: true, minimumWidth: 158,
                           statusIdentifier: FolioQA.isBoard("M6") ? "review.M6" : "reader.layout.wait")
            }
        }
        .task {
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            visible = true
        }
    }
}

struct ReaderShareSheet: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
