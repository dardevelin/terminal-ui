/// Chooses the colour table for pictures of terminal screens — a GIF's
/// global table, or one frame's local table — from the pixels they show.
///
/// A screen's pixels are few colours, solid, and the anti-aliased edges
/// between them: each edge pixel is a foreground over a background at some
/// coverage (``BlendedPixel``). So the table is built from those, not from
/// colours alone:
///
/// - every solid colour, and both ends of every edge's ramp, are the exact
///   colours, and the table holds each of them exactly;
/// - an edge's coverage is shaded in ``coverageLevels`` steps from its
///   background to its foreground, so the ends of every ramp are the exact
///   terminal colours and the steps between them are blends of the two;
/// - while the steps overflow the table, the ramp of the least-used pair of
///   colours loses steps — every level, then every third, every fifth, then
///   its ends only, each set inside the one before — and then the next
///   least-used pair's;
/// - only when the exact colours alone overflow it do colours change: the
///   least-used map to the nearest kept one by `coordinates`, a perceptual
///   space the caller gives (the recording renderer gives Oklab), and the
///   result lists them, for a warning.
///
/// A colour glyph's pixels (an emoji's, ``BlendedPixel/isPicture``) are no
/// terminal colour: they share up to ``pictureSlots`` entries of their own,
/// chosen by median cut (Heckbert, 1982), and are drawn as the nearest of
/// those. The terminal's colours get the rest of the table, as above.
///
/// No dithering: a screen's flat fields stay flat. Every tie is broken by
/// colour value, so a table is the same on every system.
package struct IndexedPaletteBuilder: Sendable {
    /// The most entries a table gives colour glyphs.
    package static let pictureSlots = 32

    /// Coverage in 16 steps, 0 to 15, step `L` covering `L · 17` of 255.
    package static let coverageLevels = 16
    private static let topLevel = coverageLevels - 1
    private static let coveragePerLevel = Int(UInt8.max) / topLevel
    /// The steps a ramp keeps: every level, every third, every fifth, then
    /// its ends. 15 is 3 · 5, so each set holds the next and both ends.
    static let rampStrides = [1, 3, 5, 15]

    /// A pair of colours an edge blends between.
    struct Pair: Hashable, Comparable, Sendable {
        let foreground: RGBA
        let background: RGBA

        static func < (lhs: Pair, rhs: Pair) -> Bool {
            (lhs.foreground.packed, lhs.background.packed) < (rhs.foreground.packed, rhs.background.packed)
        }

        func colour(level: Int) -> RGBA {
            switch level {
            case 0: background
            case IndexedPaletteBuilder.topLevel: foreground
            default: BlendedPixel.blend(foreground, over: background, coverage: level * IndexedPaletteBuilder.coveragePerLevel)
            }
        }
    }

    private var solids: [RGBA: Int] = [:]
    /// Each pair's edge pixels by coverage level.
    private var ramps: [Pair: [Int]] = [:]
    /// Colour glyphs' pixels, by colour.
    private var pictures: [RGBA: Int] = [:]

    package init() {}

    package mutating func add(_ pixel: BlendedPixel, count: Int = 1) {
        if pixel.isPicture {
            pictures[pixel.foreground, default: 0] += count
            return
        }
        if pixel.isSolid {
            solids[pixel.foreground, default: 0] += count
            return
        }
        let pair = Pair(foreground: pixel.foreground, background: pixel.background)
        ramps[pair, default: [Int](repeating: 0, count: Self.coverageLevels)][Self.level(pixel.coverage)] += count
    }

    /// Coverage to the nearest level, a half rounded up.
    static func level(_ coverage: UInt8) -> Int {
        (Int(coverage) * topLevel + Int(UInt8.max) / 2) / Int(UInt8.max)
    }

    /// `level` moved to the nearest one a ramp of `stride` keeps.
    static func quantised(_ level: Int, stride: Int) -> Int {
        (2 * level + stride) / (2 * stride) * stride
    }

    /// The colours the table must hold unchanged: every solid one, and the
    /// two ends of every ramp.
    package var exactColours: Set<RGBA> {
        Set(solids.keys).union(ramps.keys.flatMap { [$0.foreground, $0.background] })
    }

    package var isEmpty: Bool { solids.isEmpty && ramps.isEmpty && pictures.isEmpty }

    /// Whether a table of `capacity` holds every exact colour and every
    /// picture colour as it is.
    package func fitsExactly(capacity: Int) -> Bool {
        pictures.count <= Self.pictureSlots && exactColours.count + pictures.count <= capacity
    }

    /// The entries the picture colours get from a table of `capacity`.
    private func pictureEntries(capacity: Int) -> Int {
        pictures.isEmpty ? 0 : min(Self.pictureSlots, pictures.count, capacity - 1)
    }

    /// The table, at most `capacity` colours, and one more at index 0 that
    /// draws nothing when `reservingTransparency`. `coordinates` places a
    /// colour in a perceptual space, for a colour the table cannot hold.
    package func build(capacity: Int, reservingTransparency: Bool,
                       coordinates: (RGBA) -> (Int, Int, Int)) -> IndexedPalette {
        precondition(capacity >= 1 && capacity + (reservingTransparency ? 1 : 0) <= IndexedImage.maximumPaletteCount,
                     "a table of \(capacity) colours")
        let exact = exactColours
        var strides: [Pair: Int] = [:]
        var standIns: [RGBA: RGBA] = [:]
        var approximations: [IndexedPalette.Approximation] = []
        var kept: Set<RGBA>
        let pictureEntries = pictureEntries(capacity: capacity)
        let textCapacity = capacity - pictureEntries
        if exact.count <= textCapacity {
            (strides, kept) = reducedRamps(exact: exact, capacity: textCapacity)
        } else {
            for pair in ramps.keys { strides[pair] = Self.rampStrides.last }
            (kept, standIns, approximations) = nearestStandIns(capacity: textCapacity, coordinates: coordinates)
        }
        let pictureStandIns = Self.medianCut(pictures, into: pictureEntries)
        kept.formUnion(pictureStandIns.values)
        var colours = kept.sorted { $0.packed < $1.packed }
        if reservingTransparency { colours.insert(.transparent, at: 0) }
        if colours.isEmpty { colours = [.transparent] }
        return IndexedPalette(colours: colours, transparentIndex: reservingTransparency ? 0 : nil,
                              approximations: approximations, strides: strides, standIns: standIns,
                              pictureStandIns: pictureStandIns)
    }

    /// Each colour shown as the mean of its box, after `colours` are cut
    /// into at most `boxes` boxes: the box whose widest channel spans most
    /// is split at the median of the pixels along it, until there are
    /// enough or no box holds two colours.
    static func medianCut(_ colours: [RGBA: Int], into boxes: Int) -> [RGBA: RGBA] {
        typealias Entry = (colour: RGBA, count: Int)
        func channels(_ colour: RGBA) -> [Int] { [Int(colour.red), Int(colour.green), Int(colour.blue)] }
        /// The widest channel of a box and how far it spans.
        func widest(_ box: [Entry]) -> (channel: Int, span: Int) {
            (0..<3).map { channel in
                let values = box.map { channels($0.colour)[channel] }
                return (channel, (values.max() ?? 0) - (values.min() ?? 0))
            }.max { ($0.span, $1.channel) < ($1.span, $0.channel) } ?? (0, 0)
        }
        guard boxes > 0, !colours.isEmpty else { return [:] }
        var cut: [[Entry]] = [colours.map { ($0.key, $0.value) }.sorted { $0.colour.packed < $1.colour.packed }]
        while cut.count < boxes {
            let spans = cut.map(widest)
            guard let index = spans.indices.filter({ spans[$0].span > 0 })
                .max(by: { (spans[$0].span, $1) < (spans[$1].span, $0) }) else { break }
            let channel = spans[index].channel
            let box = cut[index].sorted {
                (channels($0.colour)[channel], $0.colour.packed) < (channels($1.colour)[channel], $1.colour.packed)
            }
            let total = box.reduce(0) { $0 + $1.count }
            var running = 0
            var split = 1
            for (position, entry) in box.enumerated() {
                running += entry.count
                if 2 * running >= total { split = position + 1; break }
            }
            split = min(max(split, 1), box.count - 1)
            cut[index] = Array(box[..<split])
            cut.append(Array(box[split...]))
        }
        var standIns: [RGBA: RGBA] = [:]
        for box in cut {
            let total = box.reduce(0) { $0 + $1.count }
            let sums = box.reduce(into: [0, 0, 0]) { sums, entry in
                for (channel, value) in channels(entry.colour).enumerated() { sums[channel] += value * entry.count }
            }
            let mean = RGBA(UInt8((sums[0] + total / 2) / total), UInt8((sums[1] + total / 2) / total),
                            UInt8((sums[2] + total / 2) / total))
            for entry in box { standIns[entry.colour] = mean }
        }
        return standIns
    }

    /// Every pair's ramp at the most steps that let the table fit: the
    /// least-used pair's ramp cut first, step by step to its ends, then the
    /// next. A ramp's ends are exact colours, so they always fit.
    private func reducedRamps(exact: Set<RGBA>, capacity: Int) -> (strides: [Pair: Int], colours: Set<RGBA>) {
        var strideIndex: [Pair: Int] = [:]
        // How many contributions hold each colour in the table; an exact
        // colour has one of its own that never goes.
        var holders: [RGBA: Int] = [:]
        for colour in exact { holders[colour] = 1 }
        func steps(_ pair: Pair, stride: Int) -> Set<RGBA> {
            guard let counts = ramps[pair] else { return [] }
            return Set(counts.indices.filter { counts[$0] > 0 }
                .map { Self.quantised($0, stride: stride) }
                .filter { $0 != 0 && $0 != Self.topLevel }
                .map { pair.colour(level: $0) })
        }
        for pair in ramps.keys {
            strideIndex[pair] = 0
            for colour in steps(pair, stride: Self.rampStrides[0]) { holders[colour, default: 0] += 1 }
        }
        let leastUsedFirst = ramps.map { (pair: $0.key, use: $0.value[1..<Self.topLevel].reduce(0, +)) }
            .sorted { ($0.use, $0.pair) < ($1.use, $1.pair) }
            .map(\.pair)
        var next = leastUsedFirst.makeIterator()
        var current = next.next()
        while holders.count > capacity, let pair = current {
            let index = strideIndex[pair] ?? 0
            guard index + 1 < Self.rampStrides.count else {
                current = next.next()
                continue
            }
            for colour in steps(pair, stride: Self.rampStrides[index]) {
                holders[colour, default: 0] -= 1
                if holders[colour] == 0 { holders[colour] = nil }
            }
            strideIndex[pair] = index + 1
            for colour in steps(pair, stride: Self.rampStrides[index + 1]) { holders[colour, default: 0] += 1 }
        }
        return (strideIndex.mapValues { Self.rampStrides[$0] }, Set(holders.keys))
    }

    /// With every ramp cut to its ends, the `capacity` most-used colours
    /// kept and every other one shown as the kept colour nearest it.
    private func nearestStandIns(capacity: Int, coordinates: (RGBA) -> (Int, Int, Int))
        -> (kept: Set<RGBA>, standIns: [RGBA: RGBA], approximations: [IndexedPalette.Approximation]) {
        var use = solids
        let endsOnly = Self.rampStrides[Self.rampStrides.count - 1]
        for (pair, counts) in ramps {
            for (level, count) in counts.enumerated() where count > 0 {
                use[pair.colour(level: Self.quantised(level, stride: endsOnly)), default: 0] += count
            }
            // An end no pixel rounds to is still one of the exact colours.
            use[pair.foreground, default: 0] += 0
            use[pair.background, default: 0] += 0
        }
        let ranked = use.sorted { ($1.value, $0.key.packed) < ($0.value, $1.key.packed) }
        let kept = ranked.prefix(capacity).map(\.key)
        let keptPlaces = kept.map { (colour: $0, place: coordinates($0)) }
        var standIns: [RGBA: RGBA] = [:]
        var approximations: [IndexedPalette.Approximation] = []
        for (colour, pixels) in ranked.dropFirst(capacity) {
            let place = coordinates(colour)
            // The first nearest in the ranking: the most-used wins a tie.
            var best = keptPlaces[0]
            var bestDistance = Int.max
            for candidate in keptPlaces {
                let distance = Self.squaredDistance(place, candidate.place)
                if distance < bestDistance { (best, bestDistance) = (candidate, distance) }
            }
            standIns[colour] = best.colour
            approximations.append(.init(colour: colour, standIn: best.colour, pixels: pixels))
        }
        return (Set(kept), standIns, approximations)
    }

    private static func squaredDistance(_ first: (Int, Int, Int), _ second: (Int, Int, Int)) -> Int {
        let (dx, dy, dz) = (first.0 - second.0, first.1 - second.1, first.2 - second.2)
        return dx * dx + dy * dy + dz * dz
    }
}

/// A colour table and how each pixel a builder was given maps into it.
package struct IndexedPalette: Sendable {
    /// A colour the table could not hold, and the one shown in its place.
    package struct Approximation: Equatable, Sendable {
        package var colour: RGBA
        package var standIn: RGBA
        /// The pixels that showed it.
        package var pixels: Int
    }

    package let colours: [RGBA]
    package let transparentIndex: UInt8?
    /// Empty when every exact colour is in the table as it is.
    package let approximations: [Approximation]
    let strides: [IndexedPaletteBuilder.Pair: Int]
    let standIns: [RGBA: RGBA]
    /// What each colour glyph's colour is shown as: its median-cut box's
    /// mean. Apart from `standIns`, so a picture colour that is also a
    /// terminal colour moves only the picture's pixels.
    let pictureStandIns: [RGBA: RGBA]
    private let indexOf: [RGBA: UInt8]

    init(colours: [RGBA], transparentIndex: UInt8?, approximations: [Approximation],
         strides: [IndexedPaletteBuilder.Pair: Int], standIns: [RGBA: RGBA], pictureStandIns: [RGBA: RGBA] = [:]) {
        self.colours = colours
        self.transparentIndex = transparentIndex
        self.approximations = approximations
        self.strides = strides
        self.standIns = standIns
        self.pictureStandIns = pictureStandIns
        var indexOf: [RGBA: UInt8] = [:]
        for (index, colour) in colours.enumerated() where UInt8(index) != transparentIndex {
            indexOf[colour] = UInt8(index)
        }
        self.indexOf = indexOf
    }

    /// The colour the table shows for `pixel`: a picture's, its box's mean;
    /// a terminal colour's, its edge on the steps its ramp kept, then any
    /// stand-in.
    package func shown(_ pixel: BlendedPixel) -> RGBA {
        if pixel.isPicture { return pictureStandIns[pixel.foreground] ?? pixel.foreground }
        var colour = pixel.foreground
        if !pixel.isSolid {
            let pair = IndexedPaletteBuilder.Pair(foreground: pixel.foreground, background: pixel.background)
            let stride = strides[pair] ?? IndexedPaletteBuilder.rampStrides[0]
            colour = pair.colour(level: IndexedPaletteBuilder.quantised(IndexedPaletteBuilder.level(pixel.coverage),
                                                                         stride: stride))
        }
        return standIns[colour] ?? colour
    }

    /// The index of the colour shown for `pixel`, one of those the table
    /// was built from.
    package func index(of pixel: BlendedPixel) -> UInt8 {
        let colour = shown(pixel)
        guard let index = indexOf[colour] else {
            preconditionFailure("\(colour) is not in the table: the pixel was not among those it was built from")
        }
        return index
    }
}

extension RGBA {
    /// Red, green, blue and alpha in one number, red highest: the order
    /// colours are sorted and tied in.
    var packed: UInt32 {
        UInt32(red) << 24 | UInt32(green) << 16 | UInt32(blue) << 8 | UInt32(alpha)
    }
}
