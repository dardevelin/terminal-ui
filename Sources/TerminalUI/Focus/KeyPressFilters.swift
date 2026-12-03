import Foundation

// SwiftUI's filtered `onKeyPress` forms. Its `phases:` parameter is not
// offered: the input parser reports a press only — kitty's repeat and
// release events (the keyboard protocol's flag 2) are not asked for — so
// every key arrives as SwiftUI's `.down`.
//
// A filter matches a key as typed, not a chord: a named key with no modifier
// held, a character with neither Control nor Alt (Shift is part of the
// character). SwiftUI matches the key whatever is held; here views see a key
// before the app's bindings, and a filter for ↓ that took Shift+↓, or one
// for `c` that took Ctrl+C, would leave the app no way to bind them. A
// handler that wants chords takes every key with `onKeyPress(_:)`.

extension KeyEvent {
    /// Whether this press types `key` rather than holding it in a chord.
    func types(_ key: Key) -> Bool {
        guard self.key == key else { return false }
        return isTyped
    }

    /// Whether this press is a key as typed: no modifier on a named key,
    /// neither Control nor Alt on a character.
    var isTyped: Bool {
        if case .character = key {
            return !modifiers.contains(.ctrl) && !modifiers.contains(.alt)
        }
        return modifiers.isEmpty
    }
}

extension TerminalView {
    /// Run `action` when `key` is pressed while this view, or a view in it,
    /// holds focus — SwiftUI's `onKeyPress(_:action:)`. Return `.handled` to
    /// take the key, `.ignored` to pass it on; any other key passes on
    /// untouched.
    ///
    /// ```swift
    /// List(items) { … }
    ///     .onKeyPress(.return) { open(selection); return .handled }
    /// ```
    ///
    /// Matches the key as typed, with no Control or Alt held, and no
    /// modifier at all on a named key: Shift+↓ is not `.downArrow`. Take
    /// chords with the unfiltered form, `onKeyPress { event in … }`.
    public func onKeyPress(
        _ key: KeyEquivalent,
        action: @escaping () -> KeyEventResult
    ) -> ModifiedView<Self, OnKeyPressModifier> {
        onKeyPress { event in event.types(key.key) ? action() : .ignored }
    }

    /// Run `action` when any of `keys` is pressed while this view, or a view
    /// in it, holds focus — SwiftUI's `onKeyPress(keys:action:)`. The event
    /// says which; return `.handled` to take it, `.ignored` to pass it on.
    ///
    /// ```swift
    /// Grid(cells)
    ///     .onKeyPress(keys: [.upArrow, .downArrow]) { press in
    ///         model.step(press.key == .up ? -1 : 1)
    ///         return .handled
    ///     }
    /// ```
    ///
    /// Matches keys as ``onKeyPress(_:action:)`` does: typed, not in a chord.
    public func onKeyPress(
        keys: Set<KeyEquivalent>,
        action: @escaping (KeyEvent) -> KeyEventResult
    ) -> ModifiedView<Self, OnKeyPressModifier> {
        onKeyPress { event in
            keys.contains(KeyEquivalent(event.key)) && event.isTyped ? action(event) : .ignored
        }
    }

    /// Run `action` when a character in `characters` is typed while this
    /// view, or a view in it, holds focus — SwiftUI's
    /// `onKeyPress(characters:action:)`. Return `.handled` to take it,
    /// `.ignored` to pass it on.
    ///
    /// ```swift
    /// Board(model)
    ///     .onKeyPress(characters: .decimalDigits) { press in
    ///         guard case .character(let digit) = press.key else { return .ignored }
    ///         model.jump(to: digit)
    ///         return .handled
    ///     }
    /// ```
    ///
    /// A character matches when every Unicode scalar in it is in the set,
    /// and no Control or Alt is held: Ctrl+C is a chord, not a `c`.
    public func onKeyPress(
        characters: CharacterSet,
        action: @escaping (KeyEvent) -> KeyEventResult
    ) -> ModifiedView<Self, OnKeyPressModifier> {
        onKeyPress { event in
            guard case .character(let character) = event.key, event.isTyped,
                  character.unicodeScalars.allSatisfy({ characters.contains($0) })
            else { return .ignored }
            return action(event)
        }
    }
}
