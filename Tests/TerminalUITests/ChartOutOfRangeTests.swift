import Testing
@testable import TerminalUI

// A chart is handed measurements, and measurements go wrong: a rate over no
// time is NaN, a delta is negative, a pinned scale is exceeded. Each chart
// turned such a value into a cell or a dot index with `Int(_:)`, which traps
// on NaN and infinity, or into a negative count, which traps too. A value
// off the scale is now drawn at the scale's nearer end, and NaN is not drawn.

@Suite("Charts draw values off their scale")
@MainActor
struct ChartOutOfRangeTests {

    // MARK: - BarChart

    private func bars(_ values: [Double], max: Double? = nil) -> [String] {
        BarChart(items: values.map { .init(label: "x", value: $0) }, barWidth: 4, maxValue: max)
            .renderChart().split(separator: "\n").map(String.init)
    }

    @Test("A negative bar is empty and keeps its value")
    func negativeBar() {
        #expect(bars([5, -3, -2500]) == ["x ████ 5", "x      -3", "x      -2.5K"])
    }

    @Test("Bars of nothing but negative values are empty")
    func onlyNegativeBars() {
        #expect(bars([-1, -2]) == ["x      -1", "x      -2"])
    }

    @Test("A bar past a pinned scale fills its width and no more")
    func barPastTheScale() {
        #expect(bars([20, 5, 1e300], max: 10).map { String($0.prefix(7)) } == ["x ████ ", "x ██   ", "x ████ "])
    }

    @Test("NaN and infinity do not scale the other bars")
    func nonFiniteBars() {
        #expect(bars([.nan, .infinity, -.infinity, 8])
                == ["x      nan", "x ████ inf", "x      -inf", "x ████ 8"])
    }

    @Test("A scale pinned to NaN is the data's own")
    func nonFiniteScale() {
        #expect(bars([4, 2], max: .nan) == ["x ████ 4", "x ██   2"])
    }

    // MARK: - Sparkline

    private func sparkline(_ data: [Double], min: Double? = nil, max: Double? = nil, filled: Bool = false) -> String {
        Sparkline(data: data, width: 4, height: 1, min: min, max: max, filled: filled).renderSparkline()
    }

    @Test("A NaN sample is a gap in the line")
    func gapInTheLine() {
        #expect(sparkline([1, .nan, 2]) == "⡀⠀⠀⠈")
    }

    @Test("A series of NaN is a blank chart")
    func nothingToPlot() {
        #expect(sparkline([.nan, .nan]) == "⠀⠀⠀⠀")
        #expect(sparkline([.nan, .nan], filled: true) == "⠀⠀⠀⠀")
    }

    @Test("Samples off the scale follow its edge")
    func samplesOffTheScale() {
        #expect(sparkline([-5, 5, 50], min: 0, max: 10) == sparkline([0, 5, 10], min: 0, max: 10))
        #expect(sparkline([-5, 5, 50], min: 0, max: 10, filled: true)
                == sparkline([0, 5, 10], min: 0, max: 10, filled: true))
        #expect(sparkline([-.infinity, 0, 10, .infinity]) == sparkline([0, 0, 10, 10]))
    }

    @Test("Samples as far apart as doubles go are still plotted")
    func widestRange() {
        let greatest = Double.greatestFiniteMagnitude
        #expect(sparkline([-greatest, 0, greatest]) == sparkline([-1, 0, 1]))
    }

    // MARK: - HeatMap

    @Test("Cells off the scale take its ends, and NaN is blank")
    func cellsOffTheScale() {
        let data: [[Double]] = [[-1, 0.5, 9], [-.infinity, .nan, .infinity]]
        #expect(HeatMap(data: data, cellStyle: .shade, min: 0, max: 1).renderPlain() == " ▒█\n  █")
        #expect(HeatMap(data: data, cellStyle: .block, min: 0, max: 1).renderPlain() == " ██\n  █")
    }

    @Test("A NaN cell has no colour, and leaves the scale to the rest")
    func nanCells() {
        let spans = HeatMap(data: [[.nan, 0, 4]], cellStyle: .shade).renderSpans()
        #expect(spans == [TextSpan(" "), TextSpan(" ", foreground: .ansi256(232)),
                          TextSpan("█", foreground: .ansi256(46))])
    }

    // MARK: - BrailleCanvas

    @Test("A curve through a point that is not a number draws nothing")
    func curveThroughNaN() {
        var canvas = BrailleCanvas(width: 4, height: 2)
        let blank = canvas.render()
        canvas.quadraticBezier(x0: 0, y0: 0, cx: .nan, cy: 4, x1: 7, y1: 7)
        canvas.cubicBezier(x0: 0, y0: 0, cx0: 1, cy0: 1, cx1: 2, cy1: .infinity, x1: 7, y1: 7)
        #expect(canvas.render() == blank)
    }

    @Test("A curve that leaves for a far point draws the part on the canvas")
    func curveToAFarPoint() {
        var canvas = BrailleCanvas(width: 4, height: 1)
        canvas.quadraticBezier(x0: 0, y0: 0, cx: 1e200, cy: 0, x1: 1e300, y1: 0)
        #expect(canvas.render() == "⠉⠉⠉⠉")
        canvas.cubicBezier(x0: 0, y0: 3, cx0: 1e200, cy0: 3, cx1: 1e200, cy1: 3, x1: 1e300, y1: 3)
        #expect(canvas.render() == "⣉⣉⣉⣉")
    }
}
