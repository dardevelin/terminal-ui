/// A key and the modifiers held with it, which press a control from anywhere
/// in its window — SwiftUI's `KeyboardShortcut`.
///
/// A terminal has no Command key, so where SwiftUI defaults to Command this
/// defaults to Control: `.keyboardShortcut("s")` is Ctrl+S. Some Control
/// chords are other keys to a terminal — Ctrl+I is Tab, Ctrl+M is Return,
/// Ctrl+H is Backspace — and cannot be told apart from them.
public struct KeyboardShortcut: Hashable, Sendable {
    /// The key pressed.
    public let key: KeyEquivalent
    /// The modifiers held with it; empty for the bare key.
    public let modifiers: KeyModifiers

    /// A shortcut of `key` with `modifiers` held, Control unless stated.
    public init(_ key: KeyEquivalent, modifiers: KeyModifiers = .ctrl) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Return: the shortcut of the button that confirms — OK, Save, Send.
    /// A focused control that takes Return itself, such as another button or
    /// a field with an `.onSubmit`, keeps it.
    public static let defaultAction = KeyboardShortcut(.return, modifiers: [])

    /// Escape: the shortcut of the button that backs out — Cancel, Close.
    /// It answers Escape before the framework's own, which dismisses the
    /// presentation on top.
    public static let cancelAction = KeyboardShortcut(.escape, modifiers: [])

    /// The binding the action dispatcher matches a key press against.
    var binding: InputBinding {
        .keyboard(key.key, modifiers)
    }
}

/// Payload of `.keyboardShortcut(_:)`: the shortcut that presses the control
/// it is applied to.
public struct KeyboardShortcutModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Void
    /// The shortcut, or nil for none.
    public let shortcut: KeyboardShortcut?
    /// What readouts call the action: the button's label, when it has one.
    let title: String?
}

extension KeyboardShortcutModifier: _LifecycleModifier {
    func onConstructOrUpdate(node: AttributeNode) {
        node.keyboardShortcut = shortcut.map { AttributeNode.ShortcutStamp(shortcut: $0, title: title) }
    }
}

extension AttributeNode {
    /// A `.keyboardShortcut` as stamped on its modifier node.
    struct ShortcutStamp {
        let shortcut: KeyboardShortcut
        let title: String?
    }

    /// The control a shortcut on this node presses: the first focusable in
    /// it, in Tab order. A click presses the same one.
    var shortcutTarget: AttributeNode? {
        var pending: [AttributeNode] = [self]
        while !pending.isEmpty {
            let node = pending.removeFirst()
            if node.isFocusable { return node }
            pending.insert(contentsOf: node.children.filter { $0 !== node.presentedContent }, at: 0)
        }
        return nil
    }

    /// The shortcut on this node as an action bound to its key, which the
    /// dispatcher matches as it matches any `.actions` binding. Built when a
    /// key is matched, so whether it may fire is the control's state then:
    /// a disabled control has no key handler and takes no focus.
    var shortcutScope: ActionScope? {
        guard let stamp = keyboardShortcut else { return nil }
        let target = shortcutTarget.flatMap { $0.participatesInFocus && !$0.isDisabled && $0._keyHandler != nil ? $0 : nil }
        let chord = KeyChord(stamp.shortcut.key.key, stamp.shortcut.modifiers)
        let action = Action(
            id: ActionID("shortcut.\(chord.formatted(.named))"),
            title: .literal(stamp.title ?? chord.formatted(.named)),
            isEnabled: target != nil,
            perform: { [weak target] in
                // The press a click makes: `.activate` presses a button and
                // types nothing into a field.
                guard let target, let handler = target._keyHandler else { return }
                _ = GraphContext.$currentRoutingNodeID.withValue(target.id) {
                    handler(KeyEvent(key: .activate))
                }
            }
        )
        return ActionScope(boundActions: [action.bound(to: stamp.shortcut.binding)])
    }
}

extension TerminalView {
    /// Press this control with `key` and `modifiers` from anywhere in its
    /// window, as SwiftUI's `keyboardShortcut(_:modifiers:)` does. Control is
    /// held unless stated: `.keyboardShortcut("s")` is Ctrl+S.
    ///
    /// ```swift
    /// Button("Save") { model.save() }
    ///     .keyboardShortcut("s")
    /// ```
    ///
    /// See ``keyboardShortcut(_:)`` for when the shortcut answers.
    public func keyboardShortcut(
        _ key: KeyEquivalent,
        modifiers: KeyModifiers = .ctrl
    ) -> ModifiedView<Self, KeyboardShortcutModifier> {
        keyboardShortcut(KeyboardShortcut(key, modifiers: modifiers))
    }

    /// Press this control with `shortcut` from anywhere in its window — on a
    /// ``Button``, its action runs; on any other control, what a click on it
    /// does. `nil` gives it none. SwiftUI's `keyboardShortcut(_:)`.
    ///
    /// ```swift
    /// HStack {
    ///     Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
    ///     Button("Send") { send() }.keyboardShortcut(.defaultAction)
    /// }
    /// ```
    ///
    /// The shortcut is an action bound to its key, matched after the focused
    /// view and the `.actions` around it have passed the key on, and before
    /// the framework's own bindings: so a field keeps the letters typed into
    /// it, a focused button keeps Return, and `.cancelAction` answers Escape
    /// in place of the framework's dismissal. When two controls share a
    /// shortcut the first in Tab order has it.
    ///
    /// The window is the presentation on top: a shortcut behind a presented
    /// sheet or alert is silent until it is dismissed. A disabled control's
    /// shortcut is silent too, and passes the key on.
    public func keyboardShortcut(
        _ shortcut: KeyboardShortcut?
    ) -> ModifiedView<Self, KeyboardShortcutModifier> {
        let title = (self as? Button).flatMap { $0.label.isEmpty ? nil : $0.label }
        return ModifiedView(content: self, modifier: KeyboardShortcutModifier(shortcut: shortcut, title: title))
    }
}
