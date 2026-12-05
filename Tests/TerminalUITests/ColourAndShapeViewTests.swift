import Testing
@testable import TerminalUI

// A colour is a view that fills what it is offered, and a shape is a view
// drawn through a canvas: filled on half cells, stroked in braille dots, or
// outlined in box-drawing glyphs where its edges lie on cell boundaries.
// These tests read the cells the views leave.

private let red = Color.rgb(200, 0, 0)
private let blue = Color.rgb(0, 0, 200)

/// A theme whose text colour is one a background can show.
private struct InkTheme: Theme {
    var foreground: Color = .rgb(30, 160, 90)
}

/// Every cell of row `y` whose background is `colour`, as a string of `#`
/// and `.`.
private func painted(_ buffer: CellBuffer, row y: Int, _ colour: Color) -> String {
    String((0..<buffer.width).map { buffer[$0, y].style.background == colour ? "#" : "." })
}

@Suite("A colour as a view")
@MainActor
struct ColourViewTests {

    @Test func aColourFillsEveryCellItIsOffered() {
        let buffer = renderedBuffer(blue, width: 4, height: 2)
        #expect(painted(buffer, row: 0, blue) == "####")
        #expect(painted(buffer, row: 1, blue) == "####")
        #expect(buffer.rowTexts == ["", ""], "a fill draws no glyphs")
    }

    @Test func aNamedColourFillsAsTheCellsBackground() {
        let buffer = renderedBuffer(Color.red, width: 3, height: 1)
        #expect(painted(buffer, row: 0, .red) == "###")
    }

    @Test func aColourTakesWhatAVerticalStackLeaves() {
        let buffer = renderedBuffer(VStack {
            Text("top")
            blue
            Text("end")
        }, width: 5, height: 4)
        #expect(buffer.rowTexts == ["top", "", "", "end"])
        #expect(painted(buffer, row: 0, blue) == ".....")
        #expect(painted(buffer, row: 1, blue) == "#####")
        #expect(painted(buffer, row: 2, blue) == "#####")
        #expect(painted(buffer, row: 3, blue) == ".....")
    }

    @Test func aFrameThatStatesOnlyAHeightLeavesTheWidthToWhatItHolds() {
        let buffer = renderedBuffer(HStack {
            Text("ab")
            blue.frame(height: 1)
        }, width: 6, height: 2)
        #expect(painted(buffer, row: 0, blue) == "..####")
        #expect(painted(buffer, row: 1, blue) == "......")
    }

    @Test func aFrameThatStatesOnlyAWidthLeavesTheHeightToWhatItHolds() {
        let buffer = renderedBuffer(VStack {
            Text("top")
            blue.frame(width: 2)
        }, width: 5, height: 3)
        #expect(painted(buffer, row: 0, blue) == ".....")
        #expect(painted(buffer, row: 1, blue) == "##...")
        #expect(painted(buffer, row: 2, blue) == "##...")
    }

    @Test func aColourTakesWhatAHorizontalStackLeaves() {
        let buffer = renderedBuffer(HStack {
            Text("ab")
            blue
        }, width: 6, height: 2)
        #expect(painted(buffer, row: 0, blue) == "..####")
        #expect(painted(buffer, row: 1, blue) == "..####")
    }

    @Test func twoColoursShareTheSpaceBetweenThem() {
        let buffer = renderedBuffer(HStack {
            red
            blue
        }, width: 6, height: 1)
        #expect(painted(buffer, row: 0, red) == "###...")
        #expect(painted(buffer, row: 0, blue) == "...###")
    }

    @Test func aColourUnderTextInAZStackShowsAroundIt() {
        let buffer = renderedBuffer(ZStack {
            blue
            Text("hi")
        }, width: 4, height: 2)
        #expect(buffer.rowTexts == ["hi", ""])
        #expect(painted(buffer, row: 0, blue).hasSuffix("##"))
        #expect(painted(buffer, row: 1, blue) == "####")
    }

    @Test func aColourBehindAViewFillsItsFrame() {
        // The view is drawn over its background, so the colour shows in
        // the cells it leaves unwritten: the padding's.
        let buffer = renderedBuffer(VStack {
            Text("hi").padding(.vertical, 1).backgroundView { blue }
            Text("end")
        }, width: 5, height: 5)
        #expect(buffer.rowTexts == ["", "hi", "", "end", ""])
        #expect(painted(buffer, row: 0, blue) == "#####")
        #expect(painted(buffer, row: 2, blue) == "#####")
        #expect(painted(buffer, row: 3, blue) == ".....")
    }

    @Test func aColourGivenAFrameFillsOnlyIt() {
        let buffer = renderedBuffer(VStack {
            blue.frame(width: 2, height: 1)
            Spacer()
        }, width: 5, height: 3)
        #expect(painted(buffer, row: 0, blue) == "##...")
        #expect(painted(buffer, row: 1, blue) == ".....")
    }
}

@Suite("Colour modifiers resolve as before")
@MainActor
struct ColourModifierOverloadTests {

    // Each binding states the type the call had before a colour was a view:
    // the line compiles only while the same overload is chosen.

    @Test func backgroundTakesAColourAsItsFill() {
        let view: ModifiedView<Text, BackgroundModifier> = Text("ab").background(.red)
        #expect(view.modifier.color == .red)
        let buffer = renderedBuffer(view, width: 2, height: 1)
        #expect(painted(buffer, row: 0, .red) == "##")
        #expect(buffer.rowTexts == ["ab"])
    }

    @Test func backgroundTakesAColourValue() {
        let view: ModifiedView<Text, BackgroundModifier> = Text("ab").background(blue)
        #expect(view.modifier.color == blue)
    }

    @Test func foregroundTakesAColourAsTheTextColour() {
        let view: ModifiedView<Text, ForegroundModifier> = Text("ab").foreground(.red)
        #expect(view.modifier.color == .red)
        let buffer = renderedBuffer(view, width: 2, height: 1)
        #expect(buffer[0, 0].style.foreground == .red)
        #expect(buffer[0, 0].style.background == nil)
    }

    @Test func borderTakesAColourForItsFrame() {
        let stated: ModifiedView<Text, BorderModifier> = Text("ab").border(.heavy, color: .red)
        let defaulted: ModifiedView<Text, BorderModifier> = Text("ab").border(color: blue)
        #expect(stated.modifier.color == .red)
        #expect(defaulted.modifier.color == blue)
        let buffer = renderedBuffer(stated, width: 4, height: 3)
        #expect(buffer.rowTexts == ["┏━━┓", "┃ab┃", "┗━━┛"])
        #expect(buffer[0, 0].style.foreground == .red)
    }

    @Test func aColourIsStillAValue() {
        let colours: [Color] = [.red, .rgb(1, 2, 3), .default]
        #expect(colours.contains(.red))
        #expect(Color.red.nominalRGB != nil)
    }
}

@Suite("Shapes as views")
@MainActor
struct ShapeViewTests {

    @Test func aFilledRectangleFillsItsFrame() {
        let buffer = renderedBuffer(Rectangle().fill(red), width: 3, height: 2)
        #expect(painted(buffer, row: 0, red) == "###")
        #expect(painted(buffer, row: 1, red) == "###")
    }

    @Test func aShapeOnItsOwnIsFilledWithTheForeground() {
        let buffer = renderedBuffer(Rectangle().foreground(red), width: 3, height: 1)
        #expect(painted(buffer, row: 0, red) == "###")
    }

    @Test func aShapeWithNoForegroundTakesTheThemes() {
        let buffer = renderedBuffer(Rectangle(), width: 3, height: 1, theme: InkTheme())
        #expect(painted(buffer, row: 0, InkTheme().foreground) == "###")
    }

    @Test func theTerminalsOwnTextColourFillsAsFullBlocks() {
        // The stock theme's foreground is the terminal's own, which no
        // background can show: the fill is drawn as glyphs in it instead.
        let buffer = renderedBuffer(Rectangle(), width: 3, height: 1)
        #expect(buffer.rowTexts == ["███"])
        #expect(buffer[0, 0].style.background == nil)
    }

    @Test func aStatedFillWinsOverTheForegroundAroundIt() {
        let buffer = renderedBuffer(Rectangle().fill(blue).foreground(red), width: 2, height: 1)
        #expect(painted(buffer, row: 0, blue) == "##")
    }

    @Test func aForegroundAroundAStackReachesTheShapesInIt() {
        let buffer = renderedBuffer(VStack {
            Rectangle()
            Text("x")
        }.foreground(red), width: 2, height: 2)
        #expect(painted(buffer, row: 0, red) == "##")
        #expect(buffer[0, 1].style.foreground == red)
    }

    @Test func aStrokedRectangleIsOutlinedInsideItsFrame() {
        let buffer = renderedBuffer(Rectangle().stroke(red), width: 4, height: 3)
        #expect(buffer.rowTexts == ["┌──┐", "│  │", "└──┘"])
        #expect(buffer[0, 0].style.foreground == red)
        #expect(buffer[1, 1].style.background == nil, "the inside is left as it was")
    }

    @Test func aStrokeTakesTheForegroundWhenItStatesNoColour() {
        let buffer = renderedBuffer(Rectangle().stroke().foreground(blue), width: 3, height: 2)
        #expect(buffer[0, 0].character == "┌")
        #expect(buffer[0, 0].style.foreground == blue)
    }

    @Test func aRectanglesOutlineTakesABorderStyle() {
        let buffer = renderedBuffer(Rectangle().stroke(red, style: .double), width: 3, height: 3)
        #expect(buffer.rowTexts == ["╔═╗", "║ ║", "╚═╝"])
    }

    @Test func aRectangleOneRowTallIsALine() {
        let buffer = renderedBuffer(Rectangle().stroke(), width: 3, height: 1)
        #expect(buffer.rowTexts == ["───"])
    }

    @Test func aStrokedRoundedRectangleHasRoundedCorners() {
        let buffer = renderedBuffer(RoundedRectangle(cornerRadius: 1).stroke(), width: 4, height: 3)
        #expect(buffer.rowTexts == ["╭──╮", "│  │", "╰──╯"])
    }

    @Test func aRoundedRectangleWithNoRadiusIsOutlinedSquare() {
        let buffer = renderedBuffer(RoundedRectangle(cornerRadius: 0).stroke(), width: 3, height: 2)
        #expect(buffer.rowTexts == ["┌─┐", "└─┘"])
    }

    @Test func aFilledRoundedRectangleCutsItsCornersInHalfCells() {
        // A radius of one row is two columns across, as a cell is about
        // twice as tall as it is wide: the corner cell keeps its lower half.
        let buffer = renderedBuffer(RoundedRectangle(cornerRadius: 1).fill(red), width: 6, height: 3)
        #expect(buffer[0, 0].character == "▄")
        #expect(buffer[0, 0].style.foreground == red)
        #expect(buffer[5, 0].character == "▄")
        #expect(buffer[0, 2].character == "▀")
        #expect(painted(buffer, row: 1, red) == "######")
        #expect(buffer[2, 0].style.background == red)
    }

    @Test func aCircleIsAsWideAsItIsTall() {
        // Twenty columns by five rows: the circle is ten columns across,
        // five rows tall, centred.
        let buffer = renderedBuffer(Circle().fill(red), width: 20, height: 5)
        #expect(painted(buffer, row: 2, red) == ".....##########.....")
        #expect(buffer[10, 0].style.background == red || buffer[10, 0].style.foreground == red)
        #expect(buffer[5, 0].style.background != red, "the corner is outside the circle")
    }

    @Test func anEllipseFillsItsFrameWithoutTheCorners() {
        let buffer = renderedBuffer(Ellipse().fill(red), width: 12, height: 4)
        #expect(painted(buffer, row: 1, red).dropFirst().dropLast() == "##########")
        #expect(buffer[0, 0].style.background != red)
        #expect(buffer[0, 0].character == " ", "nothing is drawn in the corner")
    }

    @Test func aCapsuleRoundsItsShortEnds() {
        let buffer = renderedBuffer(Capsule().fill(red), width: 12, height: 2)
        #expect(buffer[0, 0].character == "▄")
        #expect(buffer[0, 1].character == "▀")
        #expect(buffer[6, 0].style.background == red)
        #expect(buffer[6, 1].style.background == red)
    }

    @Test func aStrokedCircleIsDrawnInBrailleInsideItsFrame() {
        let buffer = renderedBuffer(Circle().stroke(red), width: 10, height: 5)
        let middle = buffer[0, 2]
        #expect((0x2800...0x28FF).contains(middle.character.unicodeScalars.first!.value),
                "the leftmost column holds the outline")
        #expect(middle.style.foreground == red)
        #expect(buffer[5, 2].character == " ", "the inside is left as it was")
        #expect(buffer[9, 2].character != " ", "the rightmost column holds the outline too")
    }

    @Test func aShapeOfYourOwnIsFilledFromItsPath() {
        let buffer = renderedBuffer(Wedge().fill(red), width: 4, height: 2)
        #expect(painted(buffer, row: 1, red).hasPrefix("##"))
        #expect(buffer[3, 0].style.background != red)
        #expect(buffer[3, 0].character == " ", "above the slope is left as it was")
    }

    @Test func aShapeOfYourOwnStrokesInBraille() {
        let buffer = renderedBuffer(Wedge().stroke(red), width: 4, height: 2)
        #expect((0x2800...0x28FF).contains(buffer[0, 1].character.unicodeScalars.first!.value))
    }

    @Test func aCanvasDrawsAgainWhenTheForegroundAroundItChanges() {
        let graph = AttributeGraph()
        let rect = Rect(x: 0, y: 0, width: 2, height: 1)
        graph.update(from: Rectangle())
        Layout.measureAndPlace(graph: graph.root!, in: rect)
        var buffer = CellBuffer(width: 2, height: 1)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(
            style: Style(foreground: red, background: nil, bold: false, italic: false, underline: false),
            rect: rect))
        #expect(painted(buffer, row: 0, red) == "##")
        buffer = CellBuffer(width: 2, height: 1)
        GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(
            style: Style(foreground: blue, background: nil, bold: false, italic: false, underline: false),
            rect: rect))
        #expect(painted(buffer, row: 0, blue) == "##")
    }
}

@Suite("Rounded rectangle paths")
struct RoundedRectPathTests {

    @Test func aRoundedRectIsBoundedByItsRect() {
        let path = Path(roundedRect: CanvasRect(x: 1, y: 2, width: 8, height: 4),
                        cornerSize: CanvasSize(width: 2, height: 1))
        #expect(path.boundingRect == CanvasRect(x: 1, y: 2, width: 8, height: 4))
    }

    @Test func noCornerIsARect() {
        var rounded = Path()
        rounded.addRoundedRect(in: CanvasRect(x: 0, y: 0, width: 4, height: 2), cornerSize: .zero)
        #expect(rounded == Path(CanvasRect(x: 0, y: 0, width: 4, height: 2)))
    }

    @Test func aCornerLargerThanHalfTheRectIsClampedToIt() {
        let path = Path(roundedRect: CanvasRect(x: 0, y: 0, width: 4, height: 2),
                        cornerSize: CanvasSize(width: 10, height: 10))
        #expect(path.boundingRect == CanvasRect(x: 0, y: 0, width: 4, height: 2))
    }
}

/// A right triangle with its right angle at the bottom-left corner.
private struct Wedge: Shape {
    func path(in rect: CanvasRect) -> Path {
        Path { path in
            path.addLines([CanvasPoint(x: rect.x, y: rect.y),
                           CanvasPoint(x: rect.x + rect.width, y: rect.y + rect.height),
                           CanvasPoint(x: rect.x, y: rect.y + rect.height)])
            path.closeSubpath()
        }
    }
}
