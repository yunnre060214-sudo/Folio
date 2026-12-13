import SwiftUI
import UIKit

struct ProgressPanel: View {
    let document: BookDocument
    let progress: ReadingProgress
    let currentOffset: Int
    let jump: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var fraction: Double

    init(document: BookDocument, progress: ReadingProgress, currentOffset: Int, jump: @escaping (Int) -> Void) {
        self.document = document
        self.progress = progress
        self.currentOffset = currentOffset
        self.jump = jump
        _fraction = State(initialValue: FolioQA.isBoard("D4") ? 0.568 : progress.fraction(for: currentOffset))
    }

    var body: some View {
        let target = progress.offset(at: fraction)
        let chapter = document.chapters[document.index(containing: target)]
        let percent = fraction.formatted(.percent.precision(.fractionLength(0...1)))
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("阅读进度").font(.folio(19, .bold))
                        .accessibilityAddTraits(.isHeader)
                        .directoryReview(FolioQA.isBoard("D4"), "D4")
                    Spacer()
                    FolioPaperTopAction(title: "关闭", action: { dismiss() })
                        .padding(.trailing, -14)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        percentLabel(percent)
                        Spacer(minLength: 8)
                        chapterLabel(chapter)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        percentLabel(percent)
                        chapterLabel(chapter)
                    }
                }
                .padding(.top, 12)
                VStack(spacing: 2) {
                    ProgressScrubber(value: $fraction)
                        .frame(height: 44)
                    HStack {
                        Text("0%")
                        Spacer()
                        Text("100%")
                    }
                    .font(.folioNumber(13))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .accessibilityHidden(true)
                }
                .padding(.top, 10)
                Button("跳转到此处") { jump(target) }
                    .buttonStyle(FolioPrimaryButtonStyle())
                    .disabled(target == progress.aligned(currentOffset))
                    .padding(.top, 31)
            }
            .padding(.horizontal, FolioDesign.inset)
            .padding(.top, 20)
            .padding(.bottom, 16)
        }
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.panel.ignoresSafeArea())
        .presentationBackground(FolioColors.panel)
        .presentationCornerRadius(24)
        .presentationDragIndicator(.visible)
        .presentationDetents([.height(340), .large])
    }

    private func percentLabel(_ percent: String) -> some View {
        Text(percent).font(.folioBrand(43, .medium)).foregroundStyle(FolioColors.accent)
    }

    private func chapterLabel(_ chapter: Chapter) -> some View {
        Text(chapter.displayTitle).font(.folioSerif(16, .semibold))
            .accessibilityLabel("目标章节 \(chapter.displayTitle)")
    }
}

/// Native slider behavior with Folio's thinner rail and outlined thumb.
private struct ProgressScrubber: UIViewRepresentable {
    @Binding var value: Double
    @Environment(\.colorScheme) private var scheme

    final class SliderControl: UISlider {
        private var renderedScheme: ColorScheme?

        override func trackRect(forBounds bounds: CGRect) -> CGRect {
            let normal = super.trackRect(forBounds: bounds)
            return CGRect(x: normal.minX, y: normal.midY - 2.5, width: normal.width, height: 5)
        }

        func applyColors(_ scheme: ColorScheme) {
            guard renderedScheme != scheme else { return }
            renderedScheme = scheme
            let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
            let traits = UITraitCollection(userInterfaceStyle: style)
            let accent = UIColor(FolioColors.accent).resolvedColor(with: traits)
            let background = UIColor(FolioColors.panel).resolvedColor(with: traits)
            minimumTrackTintColor = accent
            maximumTrackTintColor = UIColor(FolioColors.rule).resolvedColor(with: traits)

            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26))
            let thumb = renderer.image { _ in
                let ring = UIBezierPath(ovalIn: CGRect(x: 2.5, y: 2.5, width: 21, height: 21))
                background.setFill()
                ring.fill()
                accent.setStroke()
                ring.lineWidth = 2.5
                ring.stroke()
            }
            setThumbImage(thumb, for: .normal)
            setThumbImage(thumb, for: .highlighted)
        }
    }

    final class Coordinator: NSObject {
        var value: Binding<Double>
        init(value: Binding<Double>) { self.value = value }
        @objc func change(_ slider: UISlider) {
            value.wrappedValue = Double(slider.value)
            slider.accessibilityValue = Double(slider.value).formatted(.percent.precision(.fractionLength(0...1)))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeUIView(context: Context) -> SliderControl {
        let slider = SliderControl()
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.accessibilityLabel = "全书进度"
        slider.addTarget(context.coordinator, action: #selector(Coordinator.change(_:)), for: .valueChanged)
        return slider
    }

    func updateUIView(_ slider: SliderControl, context: Context) {
        context.coordinator.value = $value
        slider.applyColors(scheme)
        if abs(Double(slider.value) - value) > 0.000_001 { slider.value = Float(value) }
        slider.accessibilityValue = value.formatted(.percent.precision(.fractionLength(0...1)))
    }
}
