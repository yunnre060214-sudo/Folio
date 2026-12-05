import SwiftUI
import UIKit

struct FolioToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 12) {
                Text(title)
                Spacer(minLength: 8)
                RoundedRectangle(cornerRadius: 4)
                    .fill(isOn ? FolioColors.toggle : FolioColors.surface)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(isOn ? FolioColors.toggle : FolioColors.secondaryInk) }
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(isOn ? Color.white : FolioColors.secondaryInk)
                            .frame(width: 17, height: 17)
                            .padding(.horizontal, 4)
                    }
                    .frame(width: 44, height: 25)
            }
            .frame(minHeight: FolioDesign.tapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(FolioColors.ink)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

struct FolioTabs<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                        .foregroundStyle(selected ? FolioColors.ink : FolioColors.secondaryInk)
                        .background(selected ? FolioColors.paper : FolioColors.surface)
                        .overlay(alignment: .bottom) {
                            if selected { Rectangle().fill(FolioColors.toggle).frame(height: 2) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(FolioColors.rule)
        .padding(1)
        .background(FolioColors.rule)
        .accessibilityElement(children: .contain)
    }
}

struct FolioSearchField: View {
    let prompt: String
    let text: String
    let changed: (String) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            CommittedSearchText(prompt: prompt, text: text, changed: changed)
            if !text.isEmpty {
                Button { changed("") } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
            }
        }
        .padding(.leading, 10)
        .frame(height: FolioDesign.tapTarget)
        .foregroundStyle(FolioColors.secondaryInk)
        .background(FolioColors.surface)
        .overlay { Rectangle().strokeBorder(FolioColors.rule).allowsHitTesting(false) }
    }
}

private struct CommittedSearchText: UIViewRepresentable {
    let prompt: String
    let text: String
    let changed: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.placeholder = prompt
        field.accessibilityLabel = prompt
        field.textColor = .label
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = .none
        field.returnKeyType = .search
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.editing(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.changed = changed
        if field.markedTextRange == nil, field.text != text { field.text = text }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var changed: (String) -> Void

        init(changed: @escaping (String) -> Void) { self.changed = changed }

        @objc func editing(_ field: UITextField) {
            if field.markedTextRange == nil { changed(field.text ?? "") }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.unmarkText()
            changed(field.text ?? "")
            field.resignFirstResponder()
            return false
        }
    }
}

/// Uses a native slider's touch and accessibility behavior with opaque, app-drawn artwork.
struct FolioSlider: UIViewRepresentable {
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    var step: Double?
    let label: String
    let formatted: (Double) -> String
    var commit: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FlatSlider {
        let slider = FlatSlider(frame: .zero)
        slider.minimumValue = Float(bounds.lowerBound)
        slider.maximumValue = Float(bounds.upperBound)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.finished),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ slider: FlatSlider, context: Context) {
        context.coordinator.parent = self
        slider.step = step.map(Float.init)
        if !slider.isTracking { slider.value = Float(value) }
        slider.accessibilityLabel = label
        slider.accessibilityValue = formatted(value)
        slider.setDarkTrack(context.environment.colorScheme == .dark)
    }

    final class Coordinator: NSObject {
        var parent: FolioSlider

        init(_ parent: FolioSlider) { self.parent = parent }

        @objc func changed(_ slider: UISlider) {
            let raw = Double(slider.value)
            let lower = parent.bounds.lowerBound
            let snapped = parent.step.map { lower + ((raw - lower) / $0).rounded() * $0 } ?? raw
            let next = min(parent.bounds.upperBound, max(lower, snapped))
            slider.value = Float(next)
            parent.value = next
            slider.accessibilityValue = parent.formatted(next)
            if !slider.isTracking { finished() }
        }

        @objc func finished() { parent.commit() }
    }

    final class FlatSlider: UISlider {
        var step: Float?
        private var darkTrack: Bool?

        override init(frame: CGRect) {
            super.init(frame: frame)
            let blue = UIColor(FolioColors.toggle)
            let thumb = Self.solidImage(blue, size: CGSize(width: 16, height: 20))
            setThumbImage(thumb, for: .normal)
            setThumbImage(thumb, for: .highlighted)
            let track = CGSize(width: 2, height: 4)
            setMinimumTrackImage(Self.solidImage(blue, size: track).resizableImage(withCapInsets: .zero), for: .normal)
        }

        func setDarkTrack(_ dark: Bool) {
            guard darkTrack != dark else { return }
            darkTrack = dark
            let track = CGSize(width: 2, height: 4)
            let gray = UIColor(white: dark ? 0.34 : 0.80, alpha: 1)
            setMaximumTrackImage(Self.solidImage(gray, size: track).resizableImage(withCapInsets: .zero), for: .normal)
        }

        required init?(coder: NSCoder) { nil }

        override func accessibilityIncrement() { adjust(by: step ?? (maximumValue - minimumValue) / 20) }
        override func accessibilityDecrement() { adjust(by: -(step ?? (maximumValue - minimumValue) / 20)) }

        private func adjust(by amount: Float) {
            value = min(maximumValue, max(minimumValue, value + amount))
            sendActions(for: .valueChanged)
        }

        private static func solidImage(_ color: UIColor, size: CGSize) -> UIImage {
            UIGraphicsImageRenderer(size: size).image { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }.withRenderingMode(.alwaysOriginal)
        }
    }
}
