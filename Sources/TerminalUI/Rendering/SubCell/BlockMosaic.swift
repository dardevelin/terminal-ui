/// The block characters a picture's cells are drawn with: how many parts a
/// cell is divided into, each in one of the cell's two colours.
///
/// More parts keep more of a picture's shape. Which a terminal can show
/// depends on the terminal: a character it does not draw itself comes from a
/// font, and few fonts have the finer ones. The runtime finds the finest the
/// terminal is known to draw (``TerminalCapabilities/blockMosaic``) and puts
/// it in the environment, where ``EnvironmentValues/blockMosaic`` can be
/// read, or set for a subtree.
public enum BlockMosaic: String, Sendable, Hashable, CaseIterable {
    /// Two parts, one above the other: `▀` (U+2580), which every terminal
    /// draws.
    case halves
    /// Six parts, two across and three down (U+1FB00–1FB3B, Unicode 13).
    case sextants
    /// Eight parts, two across and four down (U+1CD00–1CDE5, Unicode 16).
    case octants
}

/// The colours of a cell's eight samples, two across and four down, in
/// linear light: what a ``BlockMosaic`` is fitted to.
package struct CellSamples: Sendable {
    package static let columns = 2
    package static let rows = 4
    package static let count = columns * rows

    /// A channel's values, indexed `row * columns + column`.
    package var red = SIMD8<Float>.zero
    package var green = SIMD8<Float>.zero
    package var blue = SIMD8<Float>.zero

    package init() {}

    @inline(__always)
    package subscript(index: Int) -> SIMD3<Float> {
        get { SIMD3(red[index], green[index], blue[index]) }
        set {
            red[index] = newValue.x
            green[index] = newValue.y
            blue[index] = newValue.z
        }
    }

    /// How much of the light the eye sees each channel carries (Rec. ITU-R
    /// BT.709).
    private static let luminanceShares = SIMD3<Float>(0.2126, 0.7152, 0.0722)

    /// A sample as differences between colours are judged: the square root
    /// of its light, close to the steps an eye sees as even, with each
    /// channel counting by its share of luminance.
    @inline(__always)
    package func perceived(_ index: Int) -> SIMD3<Float> {
        (self[index] * Self.luminanceShares).squareRoot()
    }

    /// The samples as six, two across and three down, in the first six
    /// places: each part of a cell in thirds covers one of its quarters
    /// whole and a third of another, or two thirds of two.
    fileprivate var inThirds: CellSamples {
        var thirds = CellSamples()
        for column in 0..<Self.columns {
            let quarters = (0..<Self.rows).lazy.map { self[$0 * Self.columns + column] }
            thirds[column] = quarters[0] * 0.75 + quarters[1] * 0.25
            thirds[Self.columns + column] = (quarters[1] + quarters[2]) * 0.5
            thirds[2 * Self.columns + column] = quarters[2] * 0.25 + quarters[3] * 0.75
        }
        return thirds
    }
}

/// A cell as a mosaic draws it.
package struct MosaicCell: Equatable, Sendable {
    package var character: Character
    /// Nil where the cell is one colour, its background.
    package var foreground: Color?
    package var background: Color
}

// MARK: - Glyphs

extension BlockMosaic {
    /// How many parts a cell has.
    package var parts: Int {
        switch self {
        case .halves: 2
        case .sextants: 6
        case .octants: 8
        }
    }

    /// The mask of a cell filled whole. A part's bit is its place counted
    /// across and then down, the lowest first — one less than its number in
    /// a character's Unicode name (BLOCK OCTANT-13).
    package var fullMask: Int { 1 << parts - 1 }

    /// The character that fills the parts in `mask`, or nil for the six
    /// octants terminals came to later than to the rest (kitty 0.40 drew all
    /// but the corners). Each one's opposite, its colours swapped, is the
    /// same picture.
    package func scalar(for mask: Int) -> Unicode.Scalar? {
        let value: UInt32
        switch self {
        case .halves: value = Self.halfScalars[mask]
        case .sextants: value = Self.sextantScalars[mask]
        case .octants: value = Self.octantScalars[mask]
        }
        return value == Self.unusable ? nil : Unicode.Scalar(value)
    }

    private static let unusable: UInt32 = 0
    private static let halfScalars: [UInt32] = [0x20, 0x2580, 0x2584, 0x2588]

    /// Symbols for Legacy Computing lists the sextants in the order of their
    /// masks (https://www.unicode.org/charts/PDF/U1FB00.pdf), passing over
    /// the four Unicode already had.
    private static let sextantScalars = scalars(count: 64, from: 0x1FB00, elsewhere: [
        0b00_0000: 0x20, 0b01_0101: 0x258C, 0b10_1010: 0x2590, 0b11_1111: 0x2588,
    ])

    /// Its Supplement lists the octants likewise
    /// (https://www.unicode.org/charts/PDF/U1CC00.pdf), passing over 26:
    /// the quadrants, halves and quarters of Block Elements, the upper
    /// quarter and three quarters of Symbols for Legacy Computing, and six
    /// in other places, which are not used.
    private static let octantScalars = scalars(count: 256, from: 0x1CD00, elsewhere: [
        0b0000_0000: 0x20, 0b1111_1111: 0x2588,
        0b0000_1111: 0x2580, 0b1111_0000: 0x2584, 0b0101_0101: 0x258C, 0b1010_1010: 0x2590,
        0b0000_0101: 0x2598, 0b0000_1010: 0x259D, 0b0101_0000: 0x2596, 0b1010_0000: 0x2597,
        0b1010_0101: 0x259A, 0b0101_1010: 0x259E, 0b0101_1111: 0x259B, 0b1010_1111: 0x259C,
        0b1111_0101: 0x2599, 0b1111_1010: 0x259F,
        0b1100_0000: 0x2582, 0b1111_1100: 0x2586, 0b0000_0011: 0x1FB82, 0b0011_1111: 0x1FB85,
        // The middle quarters (U+1FBE6–1FBE7) and the corners
        // (U+1CEA0–1CEAB).
        0b0001_0100: unusable, 0b0010_1000: unusable,
        0b0000_0001: unusable, 0b0000_0010: unusable, 0b0100_0000: unusable, 0b1000_0000: unusable,
    ])

    private static func scalars(count: Int, from first: UInt32, elsewhere: [Int: UInt32]) -> [UInt32] {
        var next = first
        return (0..<count).map { mask in
            if let value = elsewhere[mask] { return value }
            defer { next += 1 }
            return next
        }
    }

    /// Of a pattern and its opposite, the one drawn, so a picture that holds
    /// still keeps its characters: the one that fills the upper left, unless
    /// it has no character.
    private func drawn(_ mask: Int) -> (scalar: Unicode.Scalar, isSwapped: Bool) {
        let opposite = fullMask ^ mask
        let (first, second) = mask & 1 == 1 ? (mask, opposite) : (opposite, mask)
        if let scalar = scalar(for: first) { return (scalar, first != mask) }
        return (scalar(for: second) ?? " ", second != mask)
    }
}

// MARK: - Fitting

extension BlockMosaic {
    /// The character and two colours that come closest to `samples`.
    package func fit(_ samples: CellSamples) -> MosaicCell {
        let values: CellSamples
        let mask: Int
        switch self {
        case .halves:
            values = samples
            mask = 0b0000_1111
        case .sextants:
            values = samples.inThirds
            mask = split(values)
        case .octants:
            values = samples
            mask = split(values)
        }
        var inside = SIMD3<Float>.zero, outside = SIMD3<Float>.zero
        var insideCount: Float = 0
        let count = self == .sextants ? parts : CellSamples.count
        for index in 0..<count {
            if mask >> index & 1 == 1 {
                inside += values[index]
                insideCount += 1
            } else {
                outside += values[index]
            }
        }
        let outsideCount = Float(count) - insideCount
        guard insideCount > 0, outsideCount > 0 else {
            return MosaicCell(character: " ", foreground: nil, background: LinearLight.colour((inside + outside) / Float(count)))
        }
        let filled = LinearLight.colour(inside / insideCount), bare = LinearLight.colour(outside / outsideCount)
        guard filled != bare else { return MosaicCell(character: " ", foreground: nil, background: filled) }
        guard self != .halves else { return MosaicCell(character: "\u{2580}", foreground: filled, background: bare) }
        let glyph = drawn(mask)
        return MosaicCell(character: Character(glyph.scalar), foreground: glyph.isSwapped ? bare : filled,
                          background: glyph.isSwapped ? filled : bare)
    }

    /// The parts of a cell to fill, for the least squared error when each
    /// side is drawn in its mean; 0 where the cell is one colour.
    ///
    /// The best two groups lie either side of a plane, and nearly always of
    /// one across the axis the colours vary most along. So the parts are
    /// ordered along it, and only the splits of that order tried: seven for
    /// an octant, not the 127 there are.
    package func split(_ samples: CellSamples) -> Int {
        let count = parts
        var mean = SIMD3<Float>.zero
        for index in 0..<count { mean += samples.perceived(index) }
        mean /= Float(count)

        var xx: Float = 0, yy: Float = 0, zz: Float = 0, xy: Float = 0, xz: Float = 0, yz: Float = 0
        for index in 0..<count {
            let off = samples.perceived(index) - mean
            xx += off.x * off.x
            yy += off.y * off.y
            zz += off.z * off.z
            xy += off.x * off.y
            xz += off.x * off.z
            yz += off.y * off.z
        }
        guard xx + yy + zz > Self.leastSpread else { return 0 }

        // Power iteration from the channel that varies most: the largest
        // axis stands out after a few steps, and where two are as large
        // either will do.
        let columns = (SIMD3(xx, xy, xz), SIMD3(xy, yy, yz), SIMD3(xz, yz, zz))
        var axis = xx >= yy && xx >= zz ? columns.0 : yy >= zz ? columns.1 : columns.2
        for _ in 0..<Self.powerSteps {
            axis = columns.0 * axis.x + columns.1 * axis.y + columns.2 * axis.z
            axis /= (axis * axis).sum().squareRoot()
        }

        var along = SIMD8<Float>.zero
        var order = SIMD8<Int32>.zero
        for index in 0..<count {
            let place = ((samples.perceived(index) - mean) * axis).sum()
            var slot = index
            while slot > 0, along[slot - 1] < place {
                along[slot] = along[slot - 1]
                order[slot] = order[slot - 1]
                slot -= 1
            }
            along[slot] = place
            order[slot] = Int32(index)
        }

        var filled = 0, best = 0
        var bestGain: Float = 0
        var sum = SIMD3<Float>.zero
        for taken in 1..<count {
            let index = Int(order[taken - 1])
            filled |= 1 << index
            sum += samples.perceived(index) - mean
            // What the split takes off the error. The other side's
            // differences from the mean add up to as much, the other way.
            let gain = (sum * sum).sum() * (1 / Float(taken) + 1 / Float(count - taken))
            if gain > bestGain {
                bestGain = gain
                best = filled
            }
        }
        return best
    }

    /// The spread below which a cell is one colour: every sample within
    /// about half a step of a byte.
    private static let leastSpread: Float = 1e-6
    private static let powerSteps = 4

    // MARK: Over an unknown ground

    /// The character for a shape that covers the samples in `covered`, over
    /// a ground whose colour no program knows, so that only the shape can be
    /// coloured. Where blocks cannot show it, braille dots do, one a sample.
    package func silhouette(covering covered: Int) -> Character {
        let mask: Int?
        switch self {
        case .halves: mask = nil
        case .sextants: mask = Self.thirds(covering: covered)
        case .octants: mask = covered
        }
        if let mask, mask != 0, let scalar = scalar(for: mask) { return Character(scalar) }
        var dots: UInt8 = 0
        for index in 0..<CellSamples.count where covered >> index & 1 == 1 { dots |= Self.brailleBits[index] }
        return BrailleDots(rawValue: dots).character
    }

    /// The sixths of a cell at least half covered.
    private static func thirds(covering covered: Int) -> Int {
        var samples = CellSamples()
        for index in 0..<CellSamples.count where covered >> index & 1 == 1 { samples.red[index] = 1 }
        let shares = samples.inThirds.red
        return (0..<BlockMosaic.sextants.parts).reduce(0) { $0 | (shares[$1] >= 0.5 ? 1 << $1 : 0) }
    }

    /// The braille dot at each sample's place: 1 4 / 2 5 / 3 6 / 7 8.
    private static let brailleBits: [UInt8] = [0x01, 0x08, 0x02, 0x10, 0x04, 0x20, 0x40, 0x80]
}
