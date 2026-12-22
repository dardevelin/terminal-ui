import TerminalUI

/// Characters from emptiest to fullest, which a shaded cell is drawn with
/// by how much light it needs.
///
/// A character is chosen by how much of its cell its ink covers, counted in
/// JetBrains Mono, not by its place in the ramp: the steps of a ramp are far
/// from even, and `:` is fuller than `-` though it looks the slighter. So a
/// ramp of ASCII characters and block shades (`░▒▓█`) may be given in any
/// order. With any other character in it, whose ink is not known, a ramp is
/// taken to fill evenly from its first character to its last.
public struct CharacterRamp: Sendable, Equatable {
    /// The characters, as they were given. Each takes one column.
    public let characters: [Character]
    /// The characters with their ink, emptiest first.
    private let steps: [Step]

    /// A character and the share of its cell its ink covers.
    struct Step: Sendable, Equatable {
        let character: Character
        let ink: Float
    }

    /// A ramp of `characters`, emptiest first. A character that does not
    /// take exactly one column — a wide one, a control — is left out, since
    /// a cell holds one column; fewer than two left stand for the standard
    /// ramp.
    public init(_ characters: String) {
        let usable = characters.filter { $0.displayWidth == 1 }
        let kept = usable.count >= 2 ? Array(usable) : Array(Self.standardCharacters)
        self.characters = kept
        let known = kept.compactMap { character in
            CharacterInk.share(of: character).map { Step(character: character, ink: $0) }
        }
        let steps = known.count == kept.count
            ? known.sorted { $0.ink < $1.ink }
            : kept.enumerated().map { Step(character: $1, ink: Float($0) / Float(kept.count - 1)) }
        // One that covers nothing draws nothing: it stands for no shade.
        let inked = steps.filter { $0.ink > 0 }
        self.steps = inked.isEmpty ? steps : inked
    }

    /// The ink of the fullest character: what a cell fully lit is drawn with.
    var fullestInk: Float { steps[steps.count - 1].ink }

    /// The character for a cell that needs `share` of the fullest one's ink,
    /// 0 to 1: the emptiest with that much, which its colour can be dimmed
    /// to match where one with less could not be brightened.
    @inline(__always)
    func step(forShare share: Float) -> Step {
        let needed = share * fullestInk
        return steps.first { $0.ink >= needed } ?? steps[steps.count - 1]
    }

    private static let standardCharacters = " .-:=+*#%@"

    /// ` .-:=+*#%@` — the ten characters of the classic spinning ASCII
    /// donut, in the order their ink fills a cell.
    public static let standard = CharacterRamp(standardCharacters)
    /// Seventy steps (the characters of Paul Bourke, "Character
    /// representation of grey scale images", 1997, by their ink): finer
    /// shading where cells are many.
    public static let detailed = CharacterRamp(
        " `.-',_:;~\"^!+><|r?\\/LJl*v)(cYxzu][ti{fn}1IjoZChkaXwUqdpbm#O0%8&QBM$W@")
    /// Five steps of block shading, ` ░▒▓█`.
    public static let blocks = CharacterRamp(" \u{2591}\u{2592}\u{2593}\u{2588}")
}


/// How a ``SceneView`` turns its rendered scene into cells.
///
/// The scene is always rendered at braille resolution, eight samples to a
/// cell, and each style resolves those samples differently:
///
/// - ``image(_:)``, the default: an image. Each cell is the block character
///   and two colours nearest its eight samples' lit colours, mixed in linear
///   light, in the environment's `blockMosaic`: octants, sextants or half
///   blocks, the finest the terminal is known to draw. Where the shape's
///   edge crosses a cell, the part it leaves bare is the background's — or,
///   over a terminal ground no program can know, the cell keeps the edge's
///   shape in one colour, in braille dots where the blocks cannot show it.
///   `.image(.dots)` draws braille dots throughout.
/// - ``characterRamp(_:)``: a character per cell from a ramp, its ink the
///   share of the surface's own light the cell has, in the colour that
///   makes that much ink add up to the shade — the classic spinning donut,
///   legible in any colour depth.
/// - ``ascii``: a character per cell from all of printable ASCII, the one
///   whose ink lies most as the cell's light does, so edges and slopes are
///   drawn in characters that follow them; coloured as a ramp's are.
/// - ``halfBlock``: two true-colour pixels per cell, each the average of
///   its four samples' colours in linear light, the part the shape leaves
///   bare mixed toward the background — anti-aliased wherever the
///   background is a colour the renderer knows.
/// - ``braille(_:)``: eight dots per cell — dithered by brightness, the
///   plain silhouette, or the edges only.
/// - ``hybrid(_:)``: the shaded colour as the cell's background, with a
///   ramp or edge character over it in a colour pushed away from it: the
///   most contrast a cell can carry.
///
/// Outlines mark the silhouette and the creases — where depth or the
/// surface's direction jumps between neighbouring samples. The character
/// styles draw them with edge characters (`|` `-` `_` `/` `\`), dithered
/// braille sets every dot along them, and the image styles darken the
/// creases. The character and braille styles draw them by default; the
/// image styles leave form to the light.
///
/// ```swift
/// SceneView(scene)                       // .image()
/// SceneView(scene, shading: .hybrid())
/// SceneView(scene, shading: .characterRamp(.detailed).outlines(false))
/// ```
public struct ShadingStyle: Sendable, Equatable {
    /// How an image fills the cells the shape covers.
    public enum ImageFill: Sendable, Equatable {
        /// Solid: two colours a cell, in the environment's blocks; dots
        /// only at an edge over a ground no program can know.
        case solid
        /// Braille dots throughout, a dot for each sample covered, in the
        /// mean of their colours, on whatever lies beneath the view.
        case dots
    }

    /// What a braille cell's dots show.
    public enum BrailleFill: Sendable, Equatable {
        /// Dots dithered by brightness: shading in dot density.
        case dithered
        /// Every covered dot: the silhouette.
        case silhouette
        /// The outline and creases only: a drawing in lines.
        case edges
    }

    enum Kind: Sendable, Equatable {
        case image(ImageFill)
        case characterRamp(CharacterRamp)
        case ascii
        case halfBlock
        case braille(BrailleFill)
        case hybrid(CharacterRamp)
    }

    let kind: Kind
    /// Whether silhouettes and creases are drawn.
    private(set) var drawsOutlines = true

    /// An image: two colours a cell in the terminal's finest blocks, or with
    /// ``ImageFill/dots``, braille dots in it. The default.
    public static func image(_ fill: ImageFill = .solid) -> ShadingStyle {
        ShadingStyle(kind: .image(fill), drawsOutlines: false)
    }

    /// A ramp character per cell, its ink and colour adding up to the shade.
    public static func characterRamp(_ ramp: CharacterRamp = .standard) -> ShadingStyle {
        ShadingStyle(kind: .characterRamp(ramp))
    }

    /// The ASCII character per cell whose ink is most like the cell's light,
    /// in how much there is of it and where.
    public static let ascii = ShadingStyle(kind: .ascii, drawsOutlines: false)

    /// Two shaded true-colour pixels per cell.
    public static let halfBlock = ShadingStyle(kind: .halfBlock, drawsOutlines: false)

    /// Eight dots per cell, showing `fill`.
    public static func braille(_ fill: BrailleFill = .dithered) -> ShadingStyle {
        ShadingStyle(kind: .braille(fill))
    }

    /// A shaded background with a ramp or edge character over it.
    public static func hybrid(_ ramp: CharacterRamp = .standard) -> ShadingStyle {
        ShadingStyle(kind: .hybrid(ramp))
    }

    /// This style, drawing outlines or not.
    public func outlines(_ enabled: Bool) -> ShadingStyle {
        var style = self
        style.drawsOutlines = enabled
        return style
    }

    /// Whether the samples' edges are needed: for outlines, and for the
    /// braille style that draws nothing else. A braille silhouette sets
    /// every dot an outline could.
    var needsEdges: Bool {
        switch kind {
        case .braille(.edges): true
        case .braille(.silhouette): false
        default: drawsOutlines
        }
    }
}
