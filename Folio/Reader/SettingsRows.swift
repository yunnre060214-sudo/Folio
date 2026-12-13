import SwiftUI
import UIKit

struct SettingsRowLabel: View {
    let title: String
    var value: String?
    var detail: String?
    var disclosure: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                  : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(FolioColors.secondaryInk)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 6) }
            if let value {
                Text(value).font(.callout)
                    .foregroundStyle(FolioColors.secondaryInk)
                    .multilineTextAlignment(.trailing)
            }
            if let disclosure, !typeSize.isAccessibilitySize {
                Image(systemName: disclosure)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .accessibilityHidden(true)
            }
        }
        .settingsRow()
    }
}

struct SettingsChoice<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    @Environment(\.folioOptions) private var options

    var body: some View {
        Button {
            options(title: title, choices: values.map { option in
                FolioChoice(title: label(option), isSelected: option == selection) { selection = option }
            })
        } label: {
            SettingsRowLabel(title: title, value: label(selection), disclosure: "chevron.up.chevron.down")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }
}

extension View {
    func settingsRow() -> some View {
        frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget + 8, alignment: .leading)
            .padding(.horizontal, FolioDesign.panelRowInset)
            .contentShape(Rectangle())
    }
}

/// Quiet, text-only empty state shared by the reader's temporary panels.
struct PaperPanelStatus: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(FolioColors.ink)
            Text(detail).font(.footnote).foregroundStyle(FolioColors.secondaryInk)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, FolioDesign.inset)
        .accessibilityElement(children: .combine)
    }
}

/// Opaque Folio segmented control. At accessibility sizes, options reflow rather
/// than clipping their labels or shrinking the touch targets.
struct SettingsSegments<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    var identifier: (Value) -> String = { _ in "" }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(values, id: \.self) { value in
                let selected = selection == value
                Button { selection = value } label: {
                    Text(label(value))
                        .font(.folio(14, selected ? .medium : .regular))
                        .foregroundStyle(selected ? FolioColors.onAccent : FolioColors.secondaryInk)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 37)
                        .background(selected ? FolioColors.primaryFill : Color.clear, in: Capsule())
                        .frame(minHeight: FolioDesign.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier(value))
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, typeSize.isAccessibilitySize ? 3 : 0)
        .background(FolioColors.segmentFill, in: CapsuleOrRounded(isVertical: typeSize.isAccessibilitySize))
    }
}

private struct CapsuleOrRounded: Shape {
    var isVertical: Bool
    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: isVertical ? 16 : rect.height / 2).path(in: rect)
    }
}

struct SettingsSectionHeading: View {
    let title: String
    var value: String?

    var body: some View {
        HStack {
            Text(title)
                .font(.folio(14, .medium))
                .foregroundStyle(FolioColors.accent)
                .accessibilityAddTraits(.isHeader)
            if let value {
                Spacer(minLength: 4)
                Text(value)
                    .font(.folio(14))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A flat row shared by the settings hierarchy and the in-reader typography panel.
struct SettingsFlatRow: View {
    let title: String
    var value: String?
    var leadingIcon: String?
    var disclosure = false
    var color = FolioColors.ink
    var height: CGFloat = 57
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            if let leadingIcon {
                FolioSymbol(leadingIcon, size: 22)
                    .foregroundStyle(leadingIcon == "undo" ? color : FolioColors.secondaryInk)
                    .frame(width: 22)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(title).font(.folio(16)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let value {
                    Text(value).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if disclosure {
                FolioSymbol("right", size: 20)
                    .foregroundStyle(FolioColors.muted)
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: height, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct SettingsFontSample: View {
    var typeface: String?
    var body: some View {
        VStack(spacing: 22) {
            Text("沿岸的灯火")
                .font(typeface.map { .custom($0, size: 22, relativeTo: .title2) } ?? .folioSerif(22, .bold))
                .foregroundStyle(FolioColors.ink)
            Text("直到天色微明，我们才看清彼岸。")
                .font(typeface.map { .custom($0, size: 17, relativeTo: .body) } ?? .folioSerif(17, .medium))
                .foregroundStyle(FolioColors.secondaryInk)
        }
        .multilineTextAlignment(.center)
        .padding(.top, 19)
        .padding(.bottom, 27)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 130)
        .background(FolioColors.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// A screenshot anchor on real production UI; nil on device or ordinary app launches.
    @ViewBuilder func settingsReviewAnchor(_ boards: String...) -> some View {
        if let board = FolioQA.board, boards.contains(board) {
            accessibilityIdentifier("review.\(board)")
        } else { self }
    }
}

/// Keep UISlider's native range, VoiceOver actions and RTL behavior while
/// drawing a compact Folio thumb and flat track.
struct SettingsMetricSlider: UIViewRepresentable {
    let title: String
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    let valueDescription: String
    let commit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.isContinuous = true
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.change(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.finish(_:)),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        slider.minimumValue = Float(bounds.lowerBound)
        slider.maximumValue = Float(bounds.upperBound)
        if abs(Double(slider.value) - value) > 0.0001 { slider.value = Float(value) }
        slider.accessibilityLabel = title
        slider.accessibilityIdentifier = title
        slider.accessibilityValue = valueDescription
        let accent = UIColor(FolioColors.accent).resolvedColor(with: slider.traitCollection)
        let panel = UIColor(FolioColors.panel).resolvedColor(with: slider.traitCollection)
        let rule = UIColor(FolioColors.rule).resolvedColor(with: slider.traitCollection)
        if context.coordinator.accent != accent || context.coordinator.panel != panel || context.coordinator.rule != rule {
            context.coordinator.accent = accent
            context.coordinator.panel = panel
            context.coordinator.rule = rule
            slider.setMinimumTrackImage(track(accent), for: .normal)
            slider.setMaximumTrackImage(track(rule), for: .normal)
            let thumb = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                let circle = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 18, height: 18))
                panel.setFill()
                circle.fill()
                accent.setStroke()
                circle.lineWidth = 2
                circle.stroke()
            }
            slider.setThumbImage(thumb, for: .normal)
            slider.setThumbImage(thumb, for: .highlighted)
        }
    }

    private func track(_ tint: UIColor) -> UIImage {
        let track = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 4)).image { _ in
            tint.setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 6, height: 4), cornerRadius: 2).fill()
        }
        return track.resizableImage(withCapInsets: UIEdgeInsets(top: 1, left: 2, bottom: 1, right: 2),
                                    resizingMode: .stretch)
    }

    final class Coordinator: NSObject {
        var parent: SettingsMetricSlider
        var accent: UIColor?
        var panel: UIColor?
        var rule: UIColor?

        init(_ parent: SettingsMetricSlider) { self.parent = parent }

        @objc func change(_ control: UISlider) {
            let min = parent.bounds.lowerBound
            let rounded = min + ((Double(control.value) - min) / parent.step).rounded() * parent.step
            parent.value = Swift.max(min, Swift.min(parent.bounds.upperBound, rounded))
            if !control.isTracking { parent.commit() }
        }

        @objc func finish(_ control: UISlider) { parent.commit() }
    }
}

/// The settings stack still owns navigation state. Draw its opaque chrome with
/// the shared paper header, and restore screen-edge back without eating vertical
/// scrolls or swipes that start on a control.
struct SettingsPageHeader<Trailing: View>: ViewModifier {
    let title: String
    let back: Bool
    var closeID: String? = nil
    let close: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                FolioPaperTopBar(title: title, back: back, closeIdentifier: closeID, close: close, trailing: trailing)
            }
            .toolbar(.hidden, for: .navigationBar)
            .simultaneousGesture(
                DragGesture(minimumDistance: 28, coordinateSpace: .local).onEnded { gesture in
                    guard back, gesture.startLocation.x <= 23,
                          gesture.translation.width >= 66,
                          gesture.translation.width > 2 * abs(gesture.translation.height) else { return }
                    close()
                },
                including: back ? .all : .none
            )
            .accessibilityAction(.escape, close)
    }
}

extension View {
    func settingsPageHeader<Trailing: View>(_ title: String, back: Bool = true, closeID: String? = nil,
                                             close: @escaping () -> Void,
                                             @ViewBuilder trailing: @escaping () -> Trailing) -> some View {
        modifier(SettingsPageHeader(title: title, back: back, closeID: closeID, close: close, trailing: trailing))
    }
}
