import SwiftUI

/// Choices are data, not system menus: selections, subtitles and destructive
/// actions share the same flat presentation at every window / modal root.
struct FolioChoice {
    let title: String
    let icon: String?
    let subtitle: String?
    let isSelected: Bool
    let isDestructive: Bool
    let showsDisclosure: Bool
    let action: () -> Void

    init(title: String, icon: String? = nil, subtitle: String? = nil, isSelected: Bool = false,
         isDestructive: Bool = false, showsDisclosure: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.isSelected = isSelected
        self.isDestructive = isDestructive
        self.showsDisclosure = showsDisclosure
        self.action = action
    }
}

fileprivate struct FolioOptionRequest: Identifiable {
    let id = UUID()
    let title: String
    let detail: String?
    let cancelTitle: String
    let choices: [FolioChoice]

    var isConfirmation: Bool {
        detail != nil && choices.count == 1 && choices.first?.isDestructive == true
    }
}

struct FolioOptionsAction {
    fileprivate var show: (FolioOptionRequest) -> Void = { _ in }
    fileprivate var close: () -> Void = { }

    func callAsFunction(title: String, detail: String? = nil, cancelTitle: String = "完成",
                        choices: [FolioChoice]) {
        show(FolioOptionRequest(title: title, detail: detail, cancelTitle: cancelTitle, choices: choices))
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

    func folioModalOverlay<Panel: View>(
        isPresented: Binding<Bool>, title: String, closeTitle: String? = "关闭",
        onClose: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Panel
    ) -> some View {
        modifier(FolioOverlay(isPresented: isPresented, title: title, titleID: nil,
                              closeTitle: closeTitle, onClose: onClose, panel: content))
    }

    func folioConfirmation(
        isPresented: Binding<Bool>, title: String, detail: String, confirm: String,
        cancel: String = "取消", destructive: Bool = true, confirmationTitleID: String? = nil,
        onCancel: (() -> Void)? = nil, action: @escaping () -> Void
    ) -> some View {
        modifier(FolioOverlay(isPresented: isPresented, title: title, titleID: confirmationTitleID,
                              closeTitle: nil, onClose: onCancel) {
            FolioConfirmActions(detail: detail, confirm: confirm, cancel: cancel, destructive: destructive,
                                confirmAction: {
                // Call first so an item-backed binding still contains the original selection.
                action()
                isPresented.wrappedValue = false
            }, cancelAction: {
                isPresented.wrappedValue = false
                onCancel?()
            })
        })
    }
}

private struct FolioOverlay<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let titleID: String?
    let closeTitle: String?
    let onClose: (() -> Void)?
    let panel: () -> Panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!isPresented)
            .accessibilityHidden(isPresented)
            .overlay {
                if isPresented {
                    FolioBottomSheet(title: title, titleID: titleID, closeTitle: closeTitle, close: dismiss, panel: panel)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : FolioDesign.chromeAnimation, value: isPresented)
    }

    private func dismiss() {
        isPresented = false
        onClose?()
    }
}

private struct FolioOptionHost: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var request: FolioOptionRequest?

    func body(content: Content) -> some View {
        content
            .environment(\.folioOptions, FolioOptionsAction(show: show, close: { close() }))
            .accessibilityHidden(request != nil)
            .allowsHitTesting(request == nil)
            .overlay {
                if let request {
                    FolioBottomSheet(title: request.title, titleID: nil,
                                     closeTitle: request.isConfirmation ? nil : request.cancelTitle,
                                     close: { close() }) {
                        if request.isConfirmation, let choice = request.choices.first {
                            FolioConfirmActions(detail: request.detail ?? "", confirm: choice.title,
                                                cancel: request.cancelTitle == "完成" ? "取消" : request.cancelTitle,
                                                destructive: true, confirmAction: { close(then: choice.action) },
                                                cancelAction: { close() })
                        } else {
                            FolioChoiceList(request: request, choose: { close(then: $0.action) })
                        }
                    }
                    .id(request.id)
                    .transition(.opacity)
                }
            }
    }

    private func show(_ newRequest: FolioOptionRequest) {
        withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) { request = newRequest }
    }

    private func close(then action: (() -> Void)? = nil) {
        guard request != nil else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.13), completionCriteria: .logicallyComplete) {
            request = nil
        } completion: { action?() }
    }
}

private struct FolioBottomSheet<Panel: View>: View {
    let title: String
    let titleID: String?
    let closeTitle: String?
    let close: () -> Void
    @ViewBuilder let panel: () -> Panel
    @AccessibilityFocusState private var focusedHeading: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            FolioColors.backdrop
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                sheetContent.fixedSize(horizontal: false, vertical: true)
                ScrollView { sheetContent }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
            }
            .frame(maxWidth: .infinity)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                    .fill(FolioColors.panel)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .shadow(color: Color.black.opacity(0.07), radius: 14, y: -4)
            }
            .foregroundStyle(FolioColors.ink)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, close)
            .task { await Task.yield(); focusedHeading = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private var sheetContent: some View {
        VStack(spacing: 0) {
            VStack(spacing: 5) {
                Capsule().fill(FolioColors.handle).frame(width: 40, height: 4)
                    .padding(.top, 10).accessibilityHidden(true)
                HStack(spacing: 8) {
                    Text(title)
                        .font(.folio(19, .bold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(titleID ?? title)
                        .accessibilityFocused($focusedHeading)
                    Spacer(minLength: 0)
                    if let closeTitle {
                        Button(closeTitle, action: close)
                            .buttonStyle(.plain)
                            .font(.folio(15, .medium))
                            .foregroundStyle(FolioColors.accent)
                            .frame(minWidth: 60, minHeight: FolioDesign.tapTarget)
                            .accessibilityIdentifier("folio.options.cancel")
                    }
                }
                .padding(.leading, FolioDesign.inset)
                .padding(.trailing, closeTitle == nil ? FolioDesign.inset : 22)
                .frame(minHeight: 44)
            }
            .padding(.bottom, 15)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { value in
                if value.translation.height > 44 && value.translation.height > abs(value.translation.width) { close() }
            })
            panel()
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, closeTitle == nil ? 9 : 18)
    }
}

private struct FolioConfirmActions: View {
    let detail: String
    let confirm: String
    let cancel: String
    let destructive: Bool
    let confirmAction: () -> Void
    let cancelAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(detail)
                .font(.folio(14))
                .lineSpacing(4)
                .foregroundStyle(FolioColors.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
                .padding(.bottom, 24)
            Button(confirm, action: confirmAction)
                .buttonStyle(FolioPrimaryButtonStyle(destructive: destructive))
                .accessibilityIdentifier("folio.options.confirm")
            Button(action: cancelAction) {
                Text(cancel)
                    .font(.folio(15, .medium))
                    .foregroundStyle(FolioColors.secondaryInk)
                    .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .accessibilityIdentifier("folio.options.cancel")
        }
        .padding(.horizontal, FolioDesign.inset)
    }
}

private struct FolioChoiceList: View {
    let request: FolioOptionRequest
    let choose: (FolioChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let detail = request.detail {
                Text(detail).font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
            }
            ForEach(Array(request.choices.enumerated()), id: \.offset) { _, choice in
                Button { choose(choice) } label: {
                    row(choice)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.title)
                .accessibilityValue(choice.subtitle ?? "")
                .accessibilityAddTraits(choice.isSelected ? .isSelected : [])
                .overlay(alignment: .bottom) { FolioDivider() }
            }
        }
        .padding(.horizontal, FolioDesign.inset)
    }

    private func row(_ choice: FolioChoice) -> some View {
        let color = choice.isDestructive ? FolioColors.destructive :
            (choice.isSelected ? FolioColors.accent : FolioColors.ink)
        let subtitles = request.choices.allSatisfy { $0.subtitle != nil }
        let height: CGFloat = subtitles ? 79 : (choice.subtitle == nil ? 58 : 65)
        return HStack(spacing: 14) {
            if let icon = choice.icon {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(choice.isSelected || choice.isDestructive ? color : FolioColors.secondaryInk)
                    .frame(width: 22)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(choice.title).font(.folio(16, choice.isSelected ? .medium : .regular))
                if let subtitle = choice.subtitle {
                    Text(subtitle).font(.folio(13)).foregroundStyle(FolioColors.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if choice.isSelected {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(FolioColors.accent).frame(width: 22).accessibilityHidden(true)
            } else if choice.showsDisclosure {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .regular))
                    .foregroundStyle(FolioColors.muted).frame(width: 18).accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(color)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .contentShape(Rectangle())
    }
}
