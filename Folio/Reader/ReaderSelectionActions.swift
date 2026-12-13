import UIKit

/// A snapshot of UIKit's available choices, not a replacement vocabulary.
/// The opaque Folio toolbar has no UIKit menu or private selectors of its own.
struct ReaderSelectionActions {
    struct Item: Identifiable, Equatable {
        let id: UUID
        let title: String
    }

    let items: [Item]
    let perform: @MainActor (UUID) -> Bool
}

@MainActor
final class ReaderSelectionActionBridge {
    struct Context: Equatable {
        let layout: UUID
        let page: Int
        let epoch: Int
    }

    @MainActor
    private enum Action {
        case control(UIAction), command(UICommand)

        var title: String {
            switch self {
            case .control(let action): return action.title
            case .command(let command): return command.title
            }
        }

        var attributes: UIMenuElement.Attributes {
            switch self {
            case .control(let action): return action.attributes
            case .command(let command): return command.attributes
            }
        }
    }

    private struct Session {
        let identity: UUID
        let range: NSRange
        let context: Context
        let choices: [(ReaderSelectionActions.Item, Action)]
    }

    private weak var owner: UITextView?
    private var session: Session?
    private let control = UIControl()

    func record(_ elements: [UIMenuElement], from view: UITextView, range: NSRange, context: Context) {
        clear()
        guard ownsSelection(view, range: range) else { return }
        var actions: [Action] = []
        func collect(_ elements: [UIMenuElement]) {
            for element in elements {
                if let menu = element as? UIMenu {
                    collect(menu.children)
                } else if let action = element as? UIAction {
                    actions.append(.control(action))
                } else if let command = element as? UICommand {
                    actions.append(.command(command))
                }
                // Only UIKit can fulfill its deferred menu objects; no private
                // introspection or re-creation of these actions.
            }
        }
        collect(elements)
        let choices = actions.compactMap { action -> (ReaderSelectionActions.Item, Action)? in
            let title = action.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, isAvailable(action, in: view) else { return nil }
            return (ReaderSelectionActions.Item(id: UUID(), title: title), action)
        }
        guard !choices.isEmpty else { return }
        owner = view
        session = Session(identity: UUID(), range: range, context: context, choices: choices)
    }

    func selectionDidChange(in view: UITextView) {
        if owner === view, let session, !ownsSelection(view, range: session.range) { clear() }
    }

    func clear() {
        session = nil
        owner = nil
    }

    func snapshot(for view: UITextView, range: NSRange, context: Context,
                  currentContext: @escaping () -> Context?, isActive: @escaping () -> Bool) -> ReaderSelectionActions? {
        guard let current = session, owner === view, current.range == range, current.context == context,
              ownsSelection(view, range: range), isActive() else {
            if owner === view { clear() }
            return nil
        }
        let available = current.choices.filter { isAvailable($0.1, in: view) }.map(\.0)
        guard !available.isEmpty else { clear(); return nil }
        let sessionID = current.identity
        return ReaderSelectionActions(items: available) { [weak self, weak view] id in
            guard let self, let view, let context = currentContext(), isActive() else { return false }
            return self.perform(id, sessionID: sessionID, in: view, context: context)
        }
    }

    private func ownsSelection(_ view: UITextView, range: NSRange) -> Bool {
        view.window != nil && view.isFirstResponder && range.length > 0 && view.selectedRange == range
    }

    private func isAvailable(_ action: Action, in view: UITextView) -> Bool {
        guard action.attributes.intersection([.hidden, .disabled]).isEmpty else { return false }
        switch action {
        case .control: return true
        case .command(let command):
            return view.target(forAction: command.action, withSender: UIApplication.shared) != nil
        }
    }

    private func perform(_ id: UUID, sessionID: UUID, in view: UITextView, context: Context) -> Bool {
        guard let current = session, current.identity == sessionID, current.context == context, owner === view,
              ownsSelection(view, range: current.range),
              let action = current.choices.first(where: { $0.0.id == id })?.1,
              isAvailable(action, in: view) else { return false }
        switch action {
        case .control(let action):
            control.sendAction(action)
            return true
        case .command(let command):
            guard let target = view.target(forAction: command.action, withSender: UIApplication.shared) else { return false }
            return UIApplication.shared.sendAction(command.action, to: target, from: command, for: nil)
        }
    }
}
