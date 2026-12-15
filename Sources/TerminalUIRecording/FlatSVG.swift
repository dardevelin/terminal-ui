import TerminalUIRaster

/// A picture made only of filled shapes, read from the small part of SVG
/// that says them, and drawn into pixels by ``CoverageRasterizer``.
///
/// It exists for the project's logo, `assets/logo.svg`, which the tutorial's
/// chapter cards carry: drawn here in integers, the fox is the same pixels
/// on every system, with no SVG library to install. What it reads is what
/// the logo is written in:
///
/// - `<svg viewBox="minX minY width height">`, its size in user units;
/// - `<rect>` (with `rx`, its corners quarter circles), `<circle>` and
///   `<polygon>`, painted in document order, each later one over those
///   before;
/// - a fill as `fill="#rrggbb"` (or `#rgb`), or as a `class` that a
///   `<style>` rule `.name { fill: #rrggbb; }` colours;
/// - `<g transform="translate(x, y)">` moving what it holds; `<defs>`;
///   comments.
///
/// Anything else — a path, a stroke, another transform, a gradient, a
/// colour by name, text — is refused, naming it: a logo changed past this
/// subset fails its render instead of drawing as something else.
package struct FlatSVG: Sendable {
    /// One filled shape: a closed contour of quadratic splines, as a glyph
    /// outline holds them, in thousandths of a user unit from the view
    /// box's corner.
    package struct Shape: Sendable {
        package var contour: [OutlinePoint]
        package var fill: RGBA
    }

    /// Thousandths of a user unit: the precision coordinates are read to.
    static let unitsPerUserUnit = 1_000

    package let shapes: [Shape]
    /// The view box's size in thousandths of a user unit.
    let viewBoxWidth: Int
    let viewBoxHeight: Int

    /// The view box's width in user units, rounded.
    package var width: Int { roundedDivision(viewBoxWidth, Self.unitsPerUserUnit) }
    /// The view box's height in user units, rounded.
    package var height: Int { roundedDivision(viewBoxHeight, Self.unitsPerUserUnit) }

    package init(parsing text: String) throws(FlatSVGError) {
        var reader = FlatSVGReader(text)
        try reader.read()
        guard let viewBox = reader.viewBox else { throw FlatSVGError("an <svg> with a viewBox, the picture's size") }
        shapes = reader.shapes
        viewBoxWidth = viewBox.width
        viewBoxHeight = viewBox.height
    }

    /// The picture `width` pixels wide and as high as its view box's shape
    /// makes it, on a transparent canvas: each shape's coverage composited
    /// over what is drawn before it.
    package func rasterize(width: Int) -> PixelCanvas {
        precondition(width > 0, "a picture is at least a pixel wide")
        let height = max(1, roundedDivision(width * viewBoxHeight, viewBoxWidth))
        var canvas = PixelCanvas(width: width, height: height)
        for shape in shapes {
            let outline = GlyphOutline(contours: [shape.contour.map { point in
                OutlinePoint(roundedDivision(point.x * CoverageRasterizer.one * width, viewBoxWidth),
                             roundedDivision(point.y * CoverageRasterizer.one * width, viewBoxWidth),
                             onCurve: point.isOnCurve)
            }])
            canvas.composite(shape.fill, coverage: CoverageRasterizer.rasterize(outline))
        }
        return canvas
    }
}

/// What a ``FlatSVG`` could not read, and where.
package struct FlatSVGError: Error, CustomStringConvertible {
    package let description: String

    init(_ needed: String) {
        description = needed
    }

    static func unsupported(_ what: String) -> FlatSVGError {
        FlatSVGError("\(what) is not part of the SVG this draws: it fills rects, circles and polygons,"
            + " coloured by fill=\"#rrggbb\" or a class a <style> colours, moved by <g transform=\"translate(…)\">")
    }
}

/// Reads the document a tag at a time, keeping the view box, the classes'
/// colours and the shapes as it goes.
private struct FlatSVGReader {
    private let characters: [Character]
    private var position = 0
    /// Each open element's name, and its offset from the view box's corner.
    private var open: [(name: String, x: Int, y: Int)] = []
    private var classes: [String: RGBA] = [:]
    private(set) var viewBox: (x: Int, y: Int, width: Int, height: Int)?
    private(set) var shapes: [FlatSVG.Shape] = []

    private static let attributes: [String: Set<String>] = [
        "svg": ["xmlns", "viewBox", "width", "height", "version"],
        "defs": [], "style": ["type"], "g": ["transform"],
        "rect": ["x", "y", "width", "height", "rx", "ry", "class", "fill"],
        "circle": ["cx", "cy", "r", "class", "fill"],
        "polygon": ["points", "class", "fill"],
    ]
    private static let containers: Set = ["svg", "defs", "g"]

    init(_ text: String) {
        characters = Array(text)
    }

    mutating func read() throws(FlatSVGError) {
        while position < characters.count {
            if characters[position] != "<" {
                let start = position
                while position < characters.count, characters[position] != "<" { position += 1 }
                let text = String(characters[start..<position])
                if open.last?.name == "style" {
                    try readStyle(text)
                } else if !text.allSatisfy(\.isWhitespace) {
                    throw FlatSVGError.unsupported("text (\(text.trimmingWhitespace()))")
                }
                continue
            }
            if skip("<!--", to: "-->") || skip("<?", to: "?>") { continue }
            if starts(with: "<!") { throw FlatSVGError.unsupported("a <!…> declaration") }
            try readTag()
        }
        if let unclosed = open.last { throw FlatSVGError("a closing </\(unclosed.name)>") }
    }

    // MARK: - Tags

    private mutating func readTag() throws(FlatSVGError) {
        position += 1
        let closing = take("/")
        let name = readName()
        var attributes: [String: String] = [:]
        while true {
            skipWhitespace()
            guard position < characters.count else { throw FlatSVGError("a > to end <\(name)>") }
            if take(">") { break }
            if starts(with: "/>") {
                position += 2
                try start(name, attributes: attributes, selfClosing: true)
                return
            }
            let attribute = readName()
            guard !attribute.isEmpty else { throw FlatSVGError("an attribute in <\(name)>, not \(characters[position])") }
            skipWhitespace()
            guard take("=") else { throw FlatSVGError("a value for \(attribute) in <\(name)>") }
            skipWhitespace()
            let quote: Character = take("\"") ? "\"" : take("'") ? "'" : " "
            guard quote != " " else { throw FlatSVGError("a quoted value for \(attribute) in <\(name)>") }
            let valueStart = position
            while position < characters.count, characters[position] != quote { position += 1 }
            guard position < characters.count else { throw FlatSVGError("the end of \(attribute)'s value in <\(name)>") }
            attributes[attribute] = String(characters[valueStart..<position])
            position += 1
        }
        if closing {
            guard open.last?.name == name else { throw FlatSVGError("</\(open.last?.name ?? "")>, not </\(name)>") }
            open.removeLast()
        } else {
            try start(name, attributes: attributes, selfClosing: false)
        }
    }

    private mutating func start(_ name: String, attributes: [String: String], selfClosing: Bool) throws(FlatSVGError) {
        guard let allowed = Self.attributes[name] else { throw FlatSVGError.unsupported("<\(name)>") }
        if let stray = attributes.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw FlatSVGError.unsupported("\(stray) on <\(name)>")
        }
        guard (name == "svg") == open.isEmpty else {
            throw FlatSVGError(name == "svg" ? "one <svg>, not one inside another" : "<\(name)> inside an <svg>")
        }
        if !Self.containers.contains(name), name != "style", !selfClosing {
            throw FlatSVGError("<\(name)/> to hold nothing")
        }
        let (x, y) = (open.last?.x ?? 0, open.last?.y ?? 0)
        switch name {
        case "svg":
            guard let text = attributes["viewBox"] else { throw FlatSVGError("an <svg> with a viewBox, the picture's size") }
            let numbers = try Self.numbers(text, in: "viewBox")
            guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else {
                throw FlatSVGError("a viewBox of four numbers, its width and height above 0, not \(text)")
            }
            viewBox = (numbers[0], numbers[1], numbers[2], numbers[3])
            if !selfClosing { open.append((name, -numbers[0], -numbers[1])) }
        case "g":
            var offset = (x: 0, y: 0)
            if let transform = attributes["transform"] { offset = try Self.translation(transform) }
            if !selfClosing { open.append((name, x + offset.x, y + offset.y)) }
        case "defs", "style":
            if !selfClosing { open.append((name, x, y)) }
        case "rect":
            let (left, top) = (x + (try number(attributes, "x") ?? 0), y + (try number(attributes, "y") ?? 0))
            guard let width = try number(attributes, "width"), let height = try number(attributes, "height"),
                  width > 0, height > 0 else { throw FlatSVGError("a <rect> with a width and a height above 0") }
            let (horizontal, vertical) = (try number(attributes, "rx"), try number(attributes, "ry"))
            if let horizontal, let vertical, horizontal != vertical {
                throw FlatSVGError.unsupported("a <rect> with elliptical corners (rx \(horizontal) ≠ ry \(vertical))")
            }
            let radius = horizontal ?? vertical ?? 0
            shapes.append(FlatSVG.Shape(contour: FigureOutline.roundedRectangle(
                left: left, top: top, right: left + width, bottom: top + height, radius: radius),
                fill: try fill(attributes, of: name)))
        case "circle":
            guard let radius = try number(attributes, "r"), radius > 0 else { throw FlatSVGError("a <circle> with an r above 0") }
            shapes.append(FlatSVG.Shape(contour: FigureOutline.circle(
                centreX: x + (try number(attributes, "cx") ?? 0), centreY: y + (try number(attributes, "cy") ?? 0),
                radius: radius), fill: try fill(attributes, of: name)))
        case "polygon":
            let numbers = try Self.numbers(attributes["points"] ?? "", in: "points")
            guard numbers.count >= 6, numbers.count.isMultiple(of: 2) else {
                throw FlatSVGError("a <polygon> of at least three x,y points")
            }
            let contour = stride(from: 0, to: numbers.count, by: 2).map { OutlinePoint(x + numbers[$0], y + numbers[$0 + 1]) }
            shapes.append(FlatSVG.Shape(contour: contour, fill: try fill(attributes, of: name)))
        default:
            preconditionFailure("every element with attributes is drawn")
        }
    }

    private func fill(_ attributes: [String: String], of element: String) throws(FlatSVGError) -> RGBA {
        if let text = attributes["fill"] { return try Self.colour(text) }
        guard let name = attributes["class"] else { throw FlatSVGError("a <\(element)> with no fill: give it a fill or a class") }
        guard let colour = classes[name] else { throw FlatSVGError("a <style> rule for the class \(name)") }
        return colour
    }

    private func number(_ attributes: [String: String], _ name: String) throws(FlatSVGError) -> Int? {
        guard let text = attributes[name] else { return nil }
        let numbers = try Self.numbers(text, in: name)
        guard numbers.count == 1 else { throw FlatSVGError("one number for \(name), not \(text)") }
        return numbers[0]
    }

    // MARK: - Style

    /// Rules `.name { fill: #rrggbb; }`, each class's colour.
    private mutating func readStyle(_ css: String) throws(FlatSVGError) {
        var rest = Substring(css)
        while let open = rest.firstIndex(of: "{") {
            let selector = rest[..<open].trimmingWhitespace()
            guard let close = rest[open...].firstIndex(of: "}") else { throw FlatSVGError("a } to end the rule \(selector)") }
            guard selector.hasPrefix("."), selector.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            else { throw FlatSVGError.unsupported("the selector \(selector)") }
            for declaration in rest[rest.index(after: open)..<close].split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingWhitespace() }
                guard !(parts.count == 1 && parts[0].isEmpty) else { continue }
                guard parts.count == 2, parts[0] == "fill" else {
                    throw FlatSVGError.unsupported("\(parts[0]) in the rule \(selector)")
                }
                classes[String(selector.dropFirst())] = try Self.colour(parts[1])
            }
            rest = rest[rest.index(after: close)...]
        }
        guard rest.allSatisfy(\.isWhitespace) else { throw FlatSVGError.unsupported("the style \(rest.trimmingWhitespace())") }
    }

    // MARK: - Values

    /// `#rrggbb` or `#rgb`, opaque.
    static func colour(_ text: String) throws(FlatSVGError) -> RGBA {
        let hex = text.trimmingWhitespace()
        guard hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16), [4, 7].contains(hex.count) else {
            throw FlatSVGError.unsupported("the colour \(hex)")
        }
        if hex.count == 4 {
            func channel(_ shift: UInt32) -> UInt8 { UInt8(truncatingIfNeeded: (value >> shift & 0xF) * 0x11) }
            return RGBA(channel(8), channel(4), channel(0))
        }
        return RGBA(UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8),
                    UInt8(truncatingIfNeeded: value))
    }

    /// `translate(x)`, `translate(x y)` or `translate(x, y)`.
    static func translation(_ text: String) throws(FlatSVGError) -> (x: Int, y: Int) {
        let trimmed = text.trimmingWhitespace()
        guard trimmed.hasPrefix("translate("), trimmed.hasSuffix(")") else {
            throw FlatSVGError.unsupported("the transform \(trimmed)")
        }
        let numbers = try numbers(String(trimmed.dropFirst("translate(".count).dropLast()), in: "translate")
        guard (1...2).contains(numbers.count) else { throw FlatSVGError("translate of one or two numbers, not \(trimmed)") }
        return (numbers[0], numbers.count == 2 ? numbers[1] : 0)
    }

    /// Numbers apart by whitespace or commas, each in thousandths of a
    /// user unit, rounded half up; no exponents.
    static func numbers(_ text: String, in name: String) throws(FlatSVGError) -> [Int] {
        var result: [Int] = []
        for word in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            guard let value = thousandths(word) else { throw FlatSVGError("a number for \(name), not \(word)") }
            result.append(value)
        }
        return result
    }

    private static func thousandths(_ word: Substring) -> Int? {
        var digits = word
        let negative = digits.first == "-"
        if negative || digits.first == "+" { digits = digits.dropFirst() }
        let parts = digits.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = parts.first, parts.count <= 2, !(whole.isEmpty && (parts.count == 1 || parts[1].isEmpty)),
              whole.allSatisfy(\.isASCIIDigit), parts.count == 1 || parts[1].allSatisfy(\.isASCIIDigit),
              whole.count < 12 else { return nil }
        var value = (Int(whole) ?? 0) * FlatSVG.unitsPerUserUnit
        if parts.count == 2 {
            // The first three decimals, then the fourth rounds.
            let fraction = Array(parts[1]) + Array(repeating: Character("0"), count: 4)
            let first = fraction[0..<3].reduce(0) { $0 * 10 + ($1.wholeNumberValue ?? 0) }
            value += first + ((fraction[3].wholeNumberValue ?? 0) >= 5 ? 1 : 0)
        }
        return negative ? -value : value
    }

    // MARK: - Characters

    private mutating func readName() -> String {
        let start = position
        while position < characters.count,
              characters[position].isLetter || characters[position].isNumber || ":-_.".contains(characters[position]) {
            position += 1
        }
        return String(characters[start..<position])
    }

    private func starts(with prefix: String) -> Bool {
        var index = position
        for character in prefix {
            guard index < characters.count, characters[index] == character else { return false }
            index += 1
        }
        return true
    }

    private mutating func take(_ character: Character) -> Bool {
        guard position < characters.count, characters[position] == character else { return false }
        position += 1
        return true
    }

    /// Past `opening` and up to the end of `closing`, if the text is there.
    private mutating func skip(_ opening: String, to closing: String) -> Bool {
        guard starts(with: opening) else { return false }
        position += opening.count
        while position < characters.count, !starts(with: closing) { position += 1 }
        position = min(characters.count, position + closing.count)
        return true
    }

    private mutating func skipWhitespace() {
        while position < characters.count, characters[position].isWhitespace { position += 1 }
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

private extension StringProtocol {
    func trimmingWhitespace() -> String {
        String(drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
    }
}
