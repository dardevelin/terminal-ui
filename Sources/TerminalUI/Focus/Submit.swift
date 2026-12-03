/// What kinds of field a submit action listens to — SwiftUI's
/// `SubmitTriggers`. Text fields are the only kind there is here: a terminal
/// framework has no search field of its own.
public struct SubmitTriggers: OptionSet, Sendable, Hashable {
    /// The trigger bits; use the named members.
    public let rawValue: Int

    /// Creates a set from its bits; prefer the named members.
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Return in a ``TextInput``.
    public static let text = SubmitTriggers(rawValue: 1 << 0)
}

/// The submit actions a field sees: every `.onSubmit` above it up to the
/// nearest `.submitScope()`, outermost first, as the environment builds them.
struct SubmitActions: @unchecked Sendable {
    struct Entry {
        let triggers: SubmitTriggers
        let action: () -> Void
    }

    private(set) var entries: [Entry] = []

    mutating func append(_ entry: Entry) {
        entries.append(entry)
    }

    /// Runs every action listening to `trigger`, innermost first — the order
    /// a submission travels, from the field up the hierarchy. Returns whether
    /// any ran: a field with none passes its Return on.
    func submit(_ trigger: SubmitTriggers) -> Bool {
        let listening = entries.reversed().filter { $0.triggers.contains(trigger) }
        for entry in listening {
            entry.action()
        }
        return !listening.isEmpty
    }
}

extension EnvironmentValues {
    /// Every `.onSubmit` around this view, as ``TextInput`` reads it when the
    /// user presses Return.
    var submitActions: SubmitActions {
        get { self[SubmitActionsKey.self] }
        set { self[SubmitActionsKey.self] = newValue }
    }
}

private enum SubmitActionsKey: EnvironmentKey {
    static let defaultValue = SubmitActions()
}

/// Payload of `.onSubmit(of:_:)`: an action every text field in the subtree
/// runs when the user submits it.
public struct OnSubmitModifier: ViewModifier, _AnyEnvironmentModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Void
    /// The fields this action listens to.
    public let triggers: SubmitTriggers
    /// Runs when a field in the subtree is submitted.
    public let action: () -> Void

    /// Adds ``action`` to the actions the subtree's fields run, inside the
    /// ones they inherit.
    public func apply(to env: inout EnvironmentValues) {
        env.submitActions.append(SubmitActions.Entry(triggers: triggers, action: action))
    }
}

/// Payload of `.submitScope(_:)`: whether a submission inside stops before
/// the `.onSubmit` actions above.
public struct SubmitScopeModifier: ViewModifier, _AnyEnvironmentModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Bool
    /// Whether the scope stops submissions; `false` leaves them alone.
    public let isBlocking: Bool

    /// Drops the inherited actions from the subtree's environment when
    /// blocking, so its fields run only the ones declared inside it.
    public func apply(to env: inout EnvironmentValues) {
        if isBlocking {
            env.submitActions = SubmitActions()
        }
    }
}

extension TerminalView {
    /// Run `action` when the user submits a text field in this view: presses
    /// Return in a ``TextInput`` that holds focus. On one field, or on a form
    /// to submit from any field in it — SwiftUI's `onSubmit(of:_:)`.
    ///
    /// ```swift
    /// Form {
    ///     TextInput("User: ", text: $user)
    ///     TextInput("Password: ", text: $password)
    /// }
    /// .onSubmit { model.logIn() }
    /// ```
    ///
    /// Submitting is the field's own response to Return, so the key goes no
    /// further: an `.onKeyPress`, an action or a default-action button above
    /// does not see it. A field with no `.onSubmit` around it leaves Return to
    /// them, as before. Every `.onSubmit` around the field runs, the innermost
    /// first; ``submitScope(_:)`` stops the ones above it.
    public func onSubmit(of triggers: SubmitTriggers = .text,
                         _ action: @escaping () -> Void) -> ModifiedView<Self, OnSubmitModifier> {
        ModifiedView(content: self, modifier: OnSubmitModifier(triggers: triggers, action: action))
    }

    /// Keep submissions from this view's fields away from the `.onSubmit`
    /// actions declared above it — a tags field inside a login form, whose
    /// Return should not log in. SwiftUI's `submitScope(_:)`.
    public func submitScope(_ isBlocking: Bool = true) -> ModifiedView<Self, SubmitScopeModifier> {
        ModifiedView(content: self, modifier: SubmitScopeModifier(isBlocking: isBlocking))
    }
}
