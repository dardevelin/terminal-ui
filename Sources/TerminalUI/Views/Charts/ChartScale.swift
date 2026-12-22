/// The scale a chart draws its values against, and the one rule every chart
/// keeps for a value the scale does not hold: past an end it is drawn at
/// that end, infinity included, and NaN, which is nowhere on it, is not
/// drawn. A chart turns the positions it gives into cell and dot counts,
/// which `Int(_:)` can only take from a number that is finite and in range.
struct ChartScale {
    private let low: Double
    private let high: Double

    /// A scale from `low` to `high`; an end that is nil, or not a finite
    /// number, is the least or the greatest finite one of `values`, or
    /// `0...1` when there are none.
    init(_ values: some Collection<Double>, low: Double? = nil, high: Double? = nil) {
        let finite = values.lazy.filter(\.isFinite)
        self.low = low.flatMap { $0.isFinite ? $0 : nil } ?? finite.min() ?? 0
        self.high = high.flatMap { $0.isFinite ? $0 : nil } ?? finite.max() ?? 1
    }

    /// Where `value` is drawn, from 0 at the low end to 1 at the high one,
    /// or nil when it is NaN. A scale with no room between its ends draws
    /// its own value at the low end.
    func position(of value: Double) -> Double? {
        guard !value.isNaN else { return nil }
        // Halved, so that ends as far apart as doubles go have a finite
        // distance between them.
        let range = high / 2 - low / 2
        let position = range > 0 ? (value / 2 - low / 2) / range : value - low
        return min(1, max(0, position))
    }
}
