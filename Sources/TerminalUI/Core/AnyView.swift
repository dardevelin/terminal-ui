/// A view of any type, behind one type — SwiftUI's `AnyView`.
///
/// Use it where one place must hold views of different types: a value
/// stored in an array or a property, a function that returns one of several
/// views, rows of a ``ForEach`` that draw differently.
///
/// ```swift
/// func preview(for file: File) -> AnyView {
///     switch file.kind {
///     case .image: AnyView(ImageSummary(file))
///     case .text:  AnyView(TextPreview(file).padding(1))
///     }
/// }
/// ```
///
/// The type of the wrapped view is its identity, as an `if`'s branch is.
/// While the type stays the same from one update to the next, the view is
/// updated in place and keeps its `@TerminalState`, its focus and its
/// scroll. When the type changes, the old view leaves — its `onDisappear`
/// runs — and the new one is built afresh, its `onAppear` after. So
/// `AnyView(Counter())` and `AnyView(Counter().padding(0))` are different
/// views. Prefer `@TerminalViewBuilder` and `if`/`switch` where they will
/// do: they say the same thing and keep the types for the compiler.
///
/// A ``List`` sees through it, as SwiftUI's does: a wrapped ``ForEach``
/// gives a row per element, and a `.tag(_:)` on the wrapped view makes its
/// row selectable.
public struct AnyView: TerminalView {
    /// The wrapped view.
    let view: any TerminalView

    /// Wraps `view`, erasing its type.
    public init<V: TerminalView>(_ view: V) {
        self.view = view
    }

    /// Wraps `view`, erasing its type. The same as ``init(_:)``.
    public init<V: TerminalView>(erasing view: V) {
        self.view = view
    }

    @_documentation(visibility: internal)
    public var body: Never { fatalError("AnyView is reconciled by the graph; body is never called") }
}
