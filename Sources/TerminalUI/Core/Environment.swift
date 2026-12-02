/// Advisory color depth, exposed via `@TerminalEnvironment(\.colorSupport)`.
///
/// Defaults to `.trueColor`; the runtime does not detect or update it.
/// The renderer ignores this value: named colors use ANSI palette escapes,
/// `.ansi256` uses indexed escapes, and `.rgb` uses 24-bit truecolor escapes.
/// Apps may set it and branch on it to choose their own colors. TerminalInk's
/// separate `ColorCapability` controls downgrading for styled-string output.
public enum ColorSupport: Sendable {
    /// Monochrome — no color escapes expected to render.
    case none
    /// The 8 basic ANSI colors.
    case basic
    /// The 256-color ANSI palette.
    case ansi256
    /// 24-bit RGB ("truecolor"). The default assumption.
    case trueColor
}
