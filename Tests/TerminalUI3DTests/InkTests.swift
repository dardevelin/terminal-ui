import Foundation
import Testing
@testable import TerminalUI
@testable import TerminalUI3D

// How bright a cell of characters or dots comes out: its ink's share of the
// cell in the ink's colour, the rest the ground's, added up in linear light.

/// The dark theme's ground and the light one's, and a surface to shade.
private let dark = DarkTestTheme()
private let light = LightTestTheme()

private func luminance(_ colour: Color?) -> Double {
    guard let rgb = colour?.nominalRGB else { return 0 }
    return 0.2126 * Double(LinearLight.fromByte[Int(rgb.red)]) + 0.7152 * Double(LinearLight.fromByte[Int(rgb.green)])
        + 0.0722 * Double(LinearLight.fromByte[Int(rgb.blue)])
}

/// A plate wide enough to fill the view, lit evenly at `tone`.
private func plate(tone: Double, theme: any Theme) -> Scene3D {
    var scene = Scene3D(camera: Camera3D(position: Vector3(0, 0, 3)), background: theme.background)
    scene.lights = [.ambient(tone)]
    scene.add(.box(width: 40, height: 40, depth: 0.1), materials: [Material(theme.accent, specular: 0)])
    return scene
}

@Suite("Ink and dots carry the shade's light")
@MainActor
struct InkTests {

    @Test func theStatedInkIsTheBundledFonts() throws {
        let characters = (0x20...0x7E).map { Character(Unicode.Scalar($0)!) }
        for (character, drawn) in zip(characters, try BundledInk.parts(of: characters)) {
            let stated = try #require(CharacterInk.share(of: character))
            let whole = drawn.reduce(0, +) / Float(drawn.count)
            #expect(abs(stated - whole) < 0.002, "\(character) \(stated), drawn \(whole)")
            // Its own ink finds it: every part is stated as it is drawn.
            var ink = SIMD8<Float>.zero
            for part in drawn.indices { ink[part] = drawn[part] }
            #expect(CharacterInk.nearest(to: ink).character == character)
        }
    }

    @Test func aShapeFindsTheCharacterDrawnLikeIt() {
        let ink: Float = 0.3
        func nearest(_ parts: Set<Int>) -> Character {
            var wanted = SIMD8<Float>.zero
            for part in parts { wanted[part] = ink }
            return CharacterInk.nearest(to: wanted).character
        }
        #expect(nearest([]) == " ")
        #expect(["_", ",", "."].contains(nearest([6, 7])), "along the bottom: \(nearest([6, 7]))")
        #expect(["\"", "'", "^", "`"].contains(nearest([0, 1])), "along the top: \(nearest([0, 1]))")
        #expect(["/", "J", "j"].contains(nearest([1, 3, 4, 6])), "rising: \(nearest([1, 3, 4, 6]))")
        #expect(["\\", "L", "\u{5C}"].contains(nearest([0, 2, 5, 7])), "falling: \(nearest([0, 2, 5, 7]))")
    }

    @Test(arguments: [CharacterRamp.standard, .detailed, .blocks])
    func eachPresetRampGetsFullerAtEveryStep(ramp: CharacterRamp) throws {
        let inks = try ramp.characters.map { try #require(CharacterInk.share(of: $0)) }
        #expect(inks == inks.sorted(), "\(String(ramp.characters))")
        #expect(inks.first == 0)
    }

    @Test func aRampOutOfOrderIsStillDrawnByItsInk() {
        let ramp = CharacterRamp(" @.")
        #expect(ramp.characters == [" ", "@", "."], "as it was given")
        #expect(ramp.step(forShare: 0.05).character == "." && ramp.step(forShare: 1).character == "@")
    }

    @Test func aRampOfCharactersOfUnknownInkStepsEvenly() {
        let ramp = CharacterRamp(" \u{2801}\u{2803}\u{2807}\u{283F}")
        #expect([0.2, 0.5, 0.75, 1].map { ramp.step(forShare: $0).character }
                == ["\u{2801}", "\u{2803}", "\u{2807}", "\u{283F}"])
    }

    /// The light a plate gives off, above or below its ground, as a share of
    /// what the same plate gives as an image: the same share at every tone
    /// is an even response.
    private func exposure(_ shading: ShadingStyle, tone: Double, theme: any Theme,
                          inkOf: (Character) -> Double) -> Double {
        let size = 32
        func mean(_ style: ShadingStyle, _ light: (Cell) -> Double) -> Double {
            let buffer = renderedBuffer(SceneView(plate(tone: tone, theme: theme), shading: style),
                                        width: size, height: size, theme: theme)
            var total = 0.0
            for y in 8..<24 { for x in 8..<24 { total += light(buffer[x, y]) } }
            return total / 256
        }
        let ground = luminance(theme.background)
        let image = mean(.image()) { luminance($0.style.background) }
        let drawn = mean(shading) { cell in
            let ink = cell.character == " " ? 0 : inkOf(cell.character)
            return ink * luminance(cell.style.foreground) + (1 - ink) * ground
        }
        return (drawn - ground) / (image - ground)
    }

    private static let tones = [0.15, 0.3, 0.45, 0.6, 0.8, 1]

    @Test(arguments: [CharacterRamp.standard, .detailed, .blocks])
    func aRampShadesEvenlyFromDarkToLit(ramp: CharacterRamp) throws {
        let fullest = Double(try #require(CharacterInk.share(of: ramp.characters.last!)))
        for tone in Self.tones {
            let share = exposure(.characterRamp(ramp).outlines(false), tone: tone, theme: dark) {
                Double(CharacterInk.share(of: $0) ?? 0)
            }
            #expect(abs(share / fullest - 1) < 0.08, "tone \(tone): \(share) of the light, not \(fullest)")
        }
    }

    /// Whatever character a cell's light picks, its colour makes up the
    /// rest, up to the brightest a colour can be.
    @Test func asciiShadesEvenlyFromDarkToLit() {
        let fullest = Double(CharacterInk.fullest)
        for tone in Self.tones {
            let share = exposure(.ascii, tone: tone, theme: dark) { Double(CharacterInk.share(of: $0) ?? 0) }
            #expect(abs(share / fullest - 1) < 0.12, "tone \(tone): \(share) of the light, not \(fullest)")
        }
    }

    @Test func ditheredDotsShadeEvenlyFromDarkToLit() {
        // Over a light ground a saturated ink cannot always be dark enough
        // without changing hue, and keeps its hue.
        for (theme, tolerance) in [(dark as any Theme, 0.1), (light, 0.2)] {
            for tone in Self.tones {
                // As a share of the cell's eight dots, whatever a dot covers.
                let share = exposure(.braille().outlines(false), tone: tone, theme: theme) {
                    Double(($0.unicodeScalars.first!.value - 0x2800).nonzeroBitCount) / 8
                }
                #expect(abs(share - 1) < tolerance, "tone \(tone) over \(theme.background): \(share)")
            }
        }
    }

    @Test(arguments: [ShadingStyle.characterRamp(), .ascii, .braille()])
    func inkKeepsTheSurfacesHueOnALightGround(shading: ShadingStyle) throws {
        func hue(_ colour: Color?) throws -> Double {
            let rgb = try #require(colour?.nominalRGB)
            let lab = Color.oklab(red: rgb.red, green: rgb.green, blue: rgb.blue)
            return atan2(lab.blueYellow, lab.greenRed)
        }
        for surface in [light.accent, light.primary] {
            var scene = plate(tone: 0.8, theme: light)
            scene.models[0].materials = [Material(surface, specular: 0)]
            let buffer = renderedBuffer(SceneView(scene, shading: shading.outlines(false)),
                                        width: 32, height: 32, theme: light)
            #expect(abs(try hue(buffer[16, 16].style.foreground) - hue(surface)) < 0.15)
        }
    }

    @Test func hazeFadesTheInkOnEitherGround() throws {
        for theme: any Theme in [dark, light] {
            func contrast(fog density: Double) throws -> Double {
                var scene = plate(tone: 0.5, theme: theme)
                scene.fog = Fog3D(start: 0, end: 0.1, density: density)
                let buffer = renderedBuffer(SceneView(scene, shading: .braille().outlines(false)),
                                            width: 32, height: 32, theme: theme)
                return abs(luminance(buffer[16, 16].style.foreground) - luminance(theme.background))
            }
            #expect(try contrast(fog: 0.8) < contrast(fog: 0) * 0.7, "over \(theme.background)")
        }
    }

    @Test func ditheringRunsAcrossNeighbouringCells() {
        let buffer = renderedBuffer(SceneView(plate(tone: 0.3, theme: dark), shading: .braille().outlines(false)),
                                    width: 32, height: 32, theme: dark)
        let patterns = Set((8..<16).flatMap { x in (8..<16).map { y in buffer[x, y].character } })
        #expect(patterns.count > 1, "one pattern repeated in every cell bands into nine levels")
    }
}
