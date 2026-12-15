import Foundation
import Testing
import TerminalUIRaster
@testable import TerminalUIRecording

// A chapter's card: its preview, corners rounded, inset on a transparent
// canvas, with the fox in the top-left corner.

private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
private let logoFile = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("assets/logo.svg")

private func theLogo() throws -> FlatSVG {
    try FlatSVG(parsing: String(contentsOf: logoFile, encoding: .utf8))
}

private let screenColour = RGBA(30, 30, 46)

private func screen(width: Int = 200, height: Int = 120) -> PixelCanvas {
    PixelCanvas(width: width, height: height, fill: screenColour)
}

@Suite("A chapter's card")
struct CardLayoutTests {
    @Test(arguments: [1, 2])
    func theCardIsThePictureWithAMarginAllRound(scale: Int) {
        let card = CardLayout(scale: scale).card(of: screen(width: 200 * scale, height: 120 * scale), logo: nil)
        #expect(card.width == (200 + 2 * CardLayout.inset) * scale)
        #expect(card.height == (120 + 2 * CardLayout.inset) * scale)
    }

    @Test(arguments: [1, 2])
    func thePicturesCornersAreRoundedAndItsEdgesKept(scale: Int) {
        let card = CardLayout(scale: scale).card(of: screen(width: 200 * scale, height: 120 * scale), logo: nil)
        let inset = CardLayout.inset * scale
        let (right, bottom) = (inset + 200 * scale - 1, inset + 120 * scale - 1)
        for (x, y) in [(inset, inset), (right, inset), (inset, bottom), (right, bottom)] {
            #expect(card[x, y] == .transparent, "the corner at (\(x), \(y))")
        }
        for (x, y) in [(inset + 100 * scale, inset), (inset, inset + 60 * scale), (right, inset + 60 * scale),
                       (inset + 100 * scale, bottom)] {
            #expect(card[x, y] == screenColour, "the edge at (\(x), \(y))")
        }
        #expect(card[inset - 1, inset + 60 * scale] == .transparent)
        #expect(card[card.width - 1, card.height - 1] == .transparent)
    }

    @Test(arguments: [1, 2])
    func theFoxSitsInTheTopLeftCorner(scale: Int) throws {
        let card = CardLayout(scale: scale).card(of: screen(width: 200 * scale, height: 120 * scale),
                                                 logo: try theLogo())
        let (left, top) = (CardLayout.logoOffset.x * scale, CardLayout.logoOffset.y * scale)
        let width = CardLayout.logoWidth * scale
        // The logo's dark ground, at the middle of its top edge.
        #expect(card[left + width / 2, top + 1] == RGBA(0x0A, 0x0A, 0x0A))
        // 400 × 576 drawn 48 wide is 69 high.
        #expect(card[left + width / 2, top + 69 * scale - 2].alpha == .max)
        #expect(card[left + width / 2, top + 69 * scale + 1] == .transparent)
        #expect(card[left + width + 1, top + 4 * scale] == .transparent)
    }

    @Test(arguments: [1, 2])
    func aCardRendersToItsGolden(scale: Int) throws {
        let card = CardLayout(scale: scale).card(of: screen(width: 200 * scale, height: 120 * scale),
                                                 logo: try theLogo())
        let bytes = CardLayout.png(card)
        let name = scale == 1 ? "card.png" : "card@2x.png"
        let url = fixtures.appendingPathComponent(name)
        if ProcessInfo.processInfo.environment["TERMINALUI_UPDATE_GOLDENS"] == "1" {
            try Data(bytes).write(to: url)
            return
        }
        #expect(bytes == (try [UInt8](Data(contentsOf: url))), "\(name)")
    }
}
