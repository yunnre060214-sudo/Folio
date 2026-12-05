import SwiftUI

/// One app-owned, opaque option surface per presentation root (window / sheet).
/// Native document pickers, share sheets and the system text-selection menu stay native.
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
}

struct FolioOptionsAction {
    fileprivate var show: (FolioOptionRequest) -> Void = { _ in }
    fileprivate var close: () -> Void = { }

    func callAsFunction(title: String, detail: String? = nil, choices: [FolioChoice]) {
        show(FolioOptionRequest(title: title, detail: detail, choices: choices))
    }

    func dismiss() { close() }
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
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                FolioOptionCard(request: request, cancel: { close() }, choose: { option in
                    close(then: option.action)
                })
                .id(request.id)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(y: 22).combined(with: .scale(scale: 0.97, anchor: .bottom)).combined(with: .opacity),
                    removal: .offset(y: 10).combined(with: .opacity)
                ))
            }
        }
    }

    private func show(_ newRequest: FolioOptionRequest) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.12)) {
            request = newRequest
        }
    }

    private func close(then action: (() -> Void)? = nil) {
        guard request != nil else { return }
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.13), completionCriteria: .logicallyComplete) {
            request = nil
        } completion: { action?() }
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
                Button("取消", action: cancel)
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityIdentifier("folio.options.cancel")
            }
            .foregroundStyle(FolioColors.ink)
            .frame(maxWidth: 410)
            .background(FolioColors.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, cancel)
        .task { await Task.yield(); focusedHeading = true }
    }
}
