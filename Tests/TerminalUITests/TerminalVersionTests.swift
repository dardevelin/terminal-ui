import Testing
@testable import TerminalUI

private let reply = "\u{1B}P>|kitty(0.40.0)\u{1B}\\"

@Suite("Asking the terminal its version")
struct TerminalVersionTests {

    // MARK: Who is asked

    @Test(arguments: [
        (["TERM": "xterm-kitty"], true),
        (["TERM": "foot"], true),
        (["TERM": "xterm-ghostty"], true),
        (["TERM": "xterm-256color"], true),
        (["TERM": "xterm-256color", "TERM_PROGRAM": "herdr"], true),
        // Its version is in the environment.
        (["TERM": "xterm-ghostty", "TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.2.0"], false),
        (["TERM": "xterm-256color", "VTE_VERSION": "7800"], false),
        // Known to draw none of them.
        (["TERM": "xterm-256color", "TERM_PROGRAM": "Apple_Terminal"], false),
        (["TERM": "xterm-256color", "TERM_PROGRAM": "iTerm.app"], false),
        // The multiplexer would answer for itself.
        (["TERM": "tmux-256color", "TMUX": "/tmp/x"], false),
        (["TERM": "xterm-256color", "TERM_PROGRAM": "tmux"], false),
        (["TERM": "screen"], false),
        // No xterm, so no promise that it passes over what it does not know.
        (["TERM": "linux"], false), (["TERM": "dumb"], false), ([:], false),
        (["TERM": "xterm-kitty", "TERMINALUI_BLOCKS": "sextants"], false),
    ])
    func onlyATerminalTheEnvironmentLeavesInDoubtIsAsked(environment: [String: String], asked: Bool) {
        #expect(TerminalCapabilities.detect(environment: environment).asksTerminalVersion == asked)
    }

    // MARK: What the answer says

    @Test(arguments: [
        ("kitty(0.40.0)", BlockMosaic.octants), ("kitty(0.39.1)", .sextants), ("kitty(0.18.3)", .halves),
        ("foot(1.20.0)", .octants), ("foot(1.19.0-5-gabc)", .sextants), ("foot(1.6.4)", .halves),
        ("ghostty 1.1.1", .octants), ("ghostty 1.1.0", .sextants),
        ("WezTerm 20240203-110809-5046fc22", .sextants), ("WezTerm 20250301-010101-abcdef12", .octants),
        ("VTE(7800)", .octants), ("VTE(7600)", .sextants),
    ])
    func aKnownTerminalsAnswerSettlesItsBlocks(version: String, mosaic: BlockMosaic) {
        let capabilities = TerminalCapabilities.detect(environment: ["TERM": "xterm-256color"])
        capabilities.take(terminalVersion: version)
        #expect(capabilities.blockMosaic == mosaic)
        #expect(capabilities.detectionLog.last?.probe == "blocks/XTVERSION")
        #expect(!capabilities.asksTerminalVersion)
    }

    @Test(arguments: ["XTerm(390)", "tmux 3.5", "", "(", "herdr 0.9.5"])
    func anUnknownAnswerChangesNothing(version: String) {
        let capabilities = TerminalCapabilities.detect(environment: ["TERM": "xterm-kitty"])
        capabilities.take(terminalVersion: version)
        #expect(capabilities.blockMosaic == .sextants)
    }

    // MARK: Telling the answer from keys

    @Test func theAnswerIsTakenOutOfTheKeysAroundIt() throws {
        let terminal = try SelfPipe()
        defer { terminal.close() }
        terminal.send("a" + reply + "b")
        var source = StdinByteSource(input: terminal.read, buffered: true, awaitsVersionReply: true)
        #expect(source.takeVersionReply() == nil)
        #expect(key(&source) == "a")
        #expect(source.takeVersionReply() == "kitty(0.40.0)")
        #expect(key(&source) == "b")
        #expect(source.bytesConsumed == reply.utf8.count + 2)
    }

    /// The key before it leaves the answer's first piece read ahead, and
    /// the rest comes in another read.
    @Test(arguments: 1..<17)
    func anAnswerInTwoPiecesIsStillOne(split: Int) throws {
        let terminal = try SelfPipe()
        defer { terminal.close() }
        let bytes = Array(reply.utf8)
        terminal.send("a" + String(decoding: bytes[..<split], as: UTF8.self))
        var source = StdinByteSource(input: terminal.read, buffered: true, awaitsVersionReply: true)
        #expect(key(&source) == "a")
        terminal.send(String(decoding: bytes[split...], as: UTF8.self) + "b")
        #expect(source.takeVersionReply() == "kitty(0.40.0)")
        #expect(key(&source) == "b")
    }

    /// Alt with a capital P begins as the answer does.
    @Test func altShiftPIsStillAKey() throws {
        let terminal = try SelfPipe()
        defer { terminal.close() }
        terminal.send("\u{1B}P")
        var source = StdinByteSource(input: terminal.read, buffered: true, awaitsVersionReply: true)
        #expect(source.takeVersionReply() == nil)
        #expect(key(&source) == "alt+P")
    }

    @Test func anAnswerThatNeverEndsIsLetGo() throws {
        let terminal = try SelfPipe()
        defer { terminal.close() }
        terminal.send("\u{1B}P>|" + String(repeating: "x", count: 2000))
        var source = StdinByteSource(input: terminal.read, buffered: true, awaitsVersionReply: true)
        #expect(source.takeVersionReply() == "")
    }

    private func key(_ source: inout StdinByteSource) -> String? {
        guard case .key(let key) = InputParser.readEvent(from: &source),
              case .character(let character) = key.key else { return nil }
        return key.modifiers == .alt ? "alt+\(character)" : String(character)
    }
}
