import TerminalUI

/// A colour's linear light: red, green and blue, 0 to 1.
typealias Light = SIMD3<Float>

extension Light {
    init(packed: UInt32) {
        self.init(LinearLight.fromByte[Int(packed >> 16 & 0xFF)], LinearLight.fromByte[Int(packed >> 8 & 0xFF)],
                  LinearLight.fromByte[Int(packed & 0xFF)])
    }

    /// The nearest colour a terminal can be told.
    var colour: Color { .rgb(LinearLight.byte(x), LinearLight.byte(y), LinearLight.byte(z)) }
}

/// Shading by ink: a character or a pattern of dots covers part of a cell,
/// and the eye adds the ink's light to the bare ground's around it.
///
/// Each shade is split between the two things a cell can vary. The ink's
/// share of the cell is how much of the surface's own light the shade has,
/// so density alone draws the form, in any colour depth; and the ink's
/// colour is then what makes that much of it add up to the shade. Drawing
/// the ink in the shade itself as well would darken every cell twice.
///
/// Even the fullest character leaves most of its cell bare, so a drawing in
/// ink is the scene at a lower exposure — every cell the same share of the
/// way from the ground to its shade.
enum InkShade {
    /// How much each channel counts toward brightness (Rec. ITU-R BT.709).
    private static let brightness = Light(0.2126, 0.7152, 0.0722)

    /// How far `shade` lies from `ground`, 0 to 1, along the way to the most
    /// ink could be asked for: to `lit`, the surface fully lit, where the
    /// shade is the lighter, and to `unlit` where it is the darker — both as
    /// deep in the fog as the shade, so haze pales the ink, not thins it.
    static func share(of shade: Light, lit: Light, unlit: Light, ground: Light) -> Float {
        let difference = shade - ground
        let magnitude = difference.replacing(with: -difference, where: difference .< 0)
        // A highlight is past fully lit: it is as far as ink goes.
        let reach = (pointwiseMax(lit, shade) - ground)
            .replacing(with: ground - pointwiseMin(unlit, shade), where: difference .< 0)
        let most = (reach * brightness).sum()
        return most > 0 ? min(1, (magnitude * brightness).sum() / most) : 0
    }

    /// The colour in which ink over `ground` gives off, on average over the
    /// cell, `difference` more light than the ground, when it covers
    /// `coverage` of what a full cell of it would.
    ///
    /// Ink darker than its ground goes no further than black in any channel:
    /// past that, only the others would darken, and an orange over white
    /// would come out red. It is then a little lighter than the shade asks,
    /// in the shade's hue.
    static func ink(difference: Light, coverage: Float, ground: Light) -> Color {
        var scale = 1 / coverage
        if (difference * brightness).sum() < 0 {
            let furthest = (-difference / pointwiseMax(ground, Light(repeating: .leastNormalMagnitude))).max()
            scale = min(scale, 1 / furthest)
        }
        return (ground + difference * scale).colour
    }
}
