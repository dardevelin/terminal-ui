/// A key as a keyboard shortcut or a key-press filter names it — SwiftUI's
/// `KeyEquivalent`, spelled the same way: a character literal (`"s"`) or a
/// named key (`.return`, `.escape`, `.upArrow`).
///
/// Holds the terminal's ``Key``; build one from a `Key` for a key SwiftUI
/// has no name for: `KeyEquivalent(.f(5))`.
///
/// Name a letter in lowercase. A terminal reports Ctrl+S and Ctrl+Shift+S
/// alike, as the letter `s` with Control held, so an uppercase letter only
/// matches a key press that typed it.
public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    /// The terminal key this names.
    public let key: Key

    /// The key that types `character`.
    public init(_ character: Character) {
        key = .character(character)
    }

    /// Any terminal key, including those SwiftUI has no name for.
    public init(_ key: Key) {
        self.key = key
    }

    /// The key that types the literal: `.keyboardShortcut("s")`.
    public init(extendedGraphemeClusterLiteral character: Character) {
        key = .character(character)
    }

    /// Return.
    public static let `return` = KeyEquivalent(Key.enter)
    /// Escape.
    public static let escape = KeyEquivalent(Key.escape)
    /// Tab.
    public static let tab = KeyEquivalent(Key.tab)
    /// The space bar.
    public static let space = KeyEquivalent(Character(" "))
    /// The key that deletes backward — Backspace, which a Mac keyboard labels
    /// Delete, as SwiftUI names it.
    public static let delete = KeyEquivalent(Key.backspace)
    /// The key that deletes forward — ``Key/delete``.
    public static let deleteForward = KeyEquivalent(Key.delete)
    /// Up arrow.
    public static let upArrow = KeyEquivalent(Key.up)
    /// Down arrow.
    public static let downArrow = KeyEquivalent(Key.down)
    /// Left arrow.
    public static let leftArrow = KeyEquivalent(Key.left)
    /// Right arrow.
    public static let rightArrow = KeyEquivalent(Key.right)
    /// Home.
    public static let home = KeyEquivalent(Key.home)
    /// End.
    public static let end = KeyEquivalent(Key.end)
    /// Page Up.
    public static let pageUp = KeyEquivalent(Key.pageUp)
    /// Page Down.
    public static let pageDown = KeyEquivalent(Key.pageDown)
}
