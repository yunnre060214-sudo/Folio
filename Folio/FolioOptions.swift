import SwiftUI

/// One app-owned, opaque option surface per presentation root (window / sheet).
struct FolioChoice {
    let title: String
    let icon: String?
    let isSelected: Bool
    let isDestructive: Bool
    let action: () -> Void

    init(title: String, icon: String? = nil, isSelected: Bool = false,
         isDestructive: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.isDestructive = isDestructive
        self.action = action
    }
}

fileprivate struct FolioOptionRequest: Identifiable {
    let id = UUID()
    let title: String
    let detail: String?
    let choices: [FolioChoice]
    var cancelTitle = "取消"
    var onDismiss: (() -> Void)?
}

struct FolioOptionsAction {
    fileprivate var show: (FolioOptionRequest) -> Void = { _ in }
    fileprivate var close: () -> Void = { }

    func callAsFunction(title: String, detail: String? = nil, choices: [FolioChoice]) {
        show(FolioOptionRequest(title: title, detail: detail, choices: choices))
    }

    func dismiss() { close() }

    func notice(title: String, detail: String, onDismiss: @escaping () -> Void) {
        show(FolioOptionRequest(title: title, detail: detail, choices: [], cancelTitle: "好", onDismiss: onDismiss))
    }
}

private enum FolioOptionsKey: EnvironmentKey {
    static let defaultValue = FolioOptionsAction()
}

extension EnvironmentValues {
    var folioOptions: FolioOptionsAction {
        get { self[FolioOptionsKey.self] }
        set { self[FolioOptionsKey.self] = newValue }
    }
}

extension View {
    func folioOptionHost() -> some View { modifier(FolioOptionHost()) }

    func folioMessage(_ title: String, message: Binding<String?>) -> some View {
        modifier(FolioMessage(title: title, message: message))
    }
}

private struct FolioMessage: ViewModifier {
    let title: String
    @Binding var message: String?
    @Environment(\.folioOptions) private var options

    func body(content: Content) -> some View {
        content.onChange(of: message, initial: true) { _, next in
            guard let next else { return }
            options.notice(title: title, detail: next) {
                if message == next { message = nil }
            }
        }
    }
}

private struct FolioOptionHost: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var request: FolioOptionRequest?

    func body(content: Content) -> some View {
        ZStack {
            content
                .environment(\.folioOptions, FolioOptionsAction(show: show, close: { close() }))
                .accessibilityHidden(request != nil)
                .allowsHitTesting(request == nil)
            if let request {
                FolioColors.surface
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
                FolioOptionCard(request: request, cancel: { close() }, choose: { option in
                    close(then: option.action)
                })
                .id(request.id)
                .transition(reduceMotion ? .identity : .offset(y: 18))
            }
        }
    }

    private func show(_ newRequest: FolioOptionRequest) {
        withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) {
            request = newRequest
        }
    }

    private func close(then action: (() -> Void)? = nil) {
        guard let previous = request else { return }
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.13), completionCriteria: .logicallyComplete) {
            request = nil
        } completion: {
            previous.onDismiss?()
            action?()
        }
    }
}

private struct FolioOptionCard: View {
    let request: FolioOptionRequest
    let cancel: () -> Void
    let choose: (FolioChoice) -> Void

    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 49
    @AccessibilityFocusState private var focusedHeading: Bool

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(request.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($focusedHeading)
                    if let detail = request.detail {
                        Text(detail).font(.footnote).foregroundStyle(FolioColors.secondaryInk)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                Rectangle().fill(FolioColors.rule).frame(height: 1)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(request.choices.enumerated()), id: \.offset) { index, choice in
                            Button { choose(choice) } label: {
                                HStack(spacing: 12) {
                                    if let icon = choice.icon {
                                        Image(systemName: icon).frame(width: 25).accessibilityHidden(true)
                                    }
                                    Text(choice.title).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    if choice.isSelected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(FolioColors.toggle)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(choice.isDestructive ? FolioColors.destructive : FolioColors.ink)
                            .accessibilityLabel(choice.title)
                            .accessibilityAddTraits(choice.isSelected ? .isSelected : [])
                            if index != request.choices.count - 1 {
                                Rectangle().fill(FolioColors.rule).frame(height: 1)
                                    .padding(.leading, choice.icon == nil ? 18 : 55)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(CGFloat(request.choices.count) * (rowHeight + 1),
                                   max(72, proxy.size.height * 0.52)))
                Rectangle().fill(FolioColors.rule).frame(height: 1)
                Button(request.cancelTitle, action: cancel)
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityIdentifier("folio.options.cancel")
            }
            .foregroundStyle(FolioColors.ink)
            .frame(maxWidth: 410)
            .background(FolioColors.paper)
            .overlay { Rectangle().strokeBorder(FolioColors.rule).allowsHitTesting(false) }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, cancel)
        .task { await Task.yield(); focusedHeading = true }
    }
}
