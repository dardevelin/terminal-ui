/// A button that triggers an action on Enter/Space when focused.
///
/// Renders as `[ label ]` and joins the Tab order through the framework's
/// `.focusable` machinery: Tab (or a click) focuses it, and Enter, Space, or
/// a click on the focused button fires `action`. Highlights when
/// keyboard-focused, shows underline on mouse hover. A `.disabled()`
/// ancestor paints the label gray and takes the button out of the Tab
/// order. Reach for ``Toggle`` when the press should flip persistent on/off
/// state, or ``NavigationLink`` when it should push a screen — a `Button`
/// is a one-shot action.
///
/// Usage:
/// ```swift
/// Button("Submit") {
///     handleSubmit()
/// }
/// ```
///
/// Two buttons side by side, writing into an `@Observable` model the way
/// the Storybook does:
/// ```swift
/// VStack {
///     Button("OK") { model.message = "OK clicked" }
///     Button("Cancel") { model.message = "Cancel clicked" }
///     Text("→ \(model.message)").foreground(.gray)
/// }
/// ```
public struct Button: TerminalView {
    /// The text drawn inside the `[ ]` chrome; empty for a view label.
    public let label: String
    /// Runs on Enter, Space, or a click while the button is focused.
    public let action: () -> Void

    /// The button's semantic role, or `nil` for an ordinary action.
    ///
    /// Destructive buttons use the theme's error colour. Cancel buttons do
    /// not bind Escape; that key belongs to the enclosing presentation.
    public let role: ButtonRole?

    private let labelView: (any TerminalView)?

    /// Read at body-eval time. When false (a `.disabled()` ancestor
    /// has run), the label paints in `.gray` so users see the button
    /// is non-interactive. Pairs with the behavioral half of
    /// `.disabled()` (handler gating + focus skip).
    @TerminalEnvironment(\.isEnabled) var isEnabled
    @TerminalEnvironment(\.theme) private var theme

    /// Creates a button.
    ///
    /// - Parameters:
    ///   - label: Text drawn inside the `[ ]` chrome.
    ///   - action: Called when the focused button is activated.
    public init(_ label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
        self.role = nil
        self.labelView = nil
    }

    /// Creates a text button with a semantic role.
    ///
    /// Destructive actions use the theme's error colour while enabled.
    /// A cancel role does not install an Escape shortcut.
    public init(_ label: String, role: ButtonRole?, action: @escaping () -> Void) {
        self.label = label
        self.action = action
        self.role = role
        self.labelView = nil
    }

    /// Creates a button with a view label inside `[ ... ]` brackets.
    ///
    /// A multiline label keeps its natural height, with both brackets on
    /// the top row. The text-only ``label`` property is empty.
    public init<Label: TerminalView>(
        action: @escaping () -> Void,
        @TerminalViewBuilder label: () -> Label
    ) {
        self.init(role: nil, action: action, label: label)
    }

    /// Creates a view-label button with a semantic role.
    ///
    /// Multiline labels keep their natural height, with brackets on the top
    /// row. Destructive actions use the theme's error colour while enabled;
    /// cancel actions do not bind Escape. The text-only ``label`` is empty.
    public init<Label: TerminalView>(
        role: ButtonRole?,
        action: @escaping () -> Void,
        @TerminalViewBuilder label: () -> Label
    ) {
        self.label = ""
        self.action = action
        self.role = role
        self.labelView = label()
    }

    @_documentation(visibility: internal)
    public var body: some TerminalView {
        let theme = theme
        return bracketedLabel
            .labelForeground(enabled: isEnabled, theme: theme,
                             accent: role == .destructive ? theme.error : nil)
            .focusable()
            .onKeyPress { event in
                // `.activate` is synthesized by FocusEngine when the
                // user clicks a focused Button (no .onClick handler);
                // treat it identically to Enter / Space so click-to-
                // fire keeps working without misinterpreting clicks
                // on text-input siblings as newline keypresses.
                if event.key == .enter
                    || event.key == .character(" ")
                    || event.key == .activate
                {
                    action()
                    return .handled
                }
                return .ignored
            }
    }

    @TerminalViewBuilder
    private var bracketedLabel: some TerminalView {
        if let labelView {
            HStack(alignment: .top, spacing: 0) {
                Text("[ ")
                _TabContentRelay(view: labelView)
                Text(" ]")
            }
        } else {
            Text("[ \(label) ]")
        }
    }
}
