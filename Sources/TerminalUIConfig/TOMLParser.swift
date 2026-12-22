import Foundation

/// A TOML-subset parser: `[section]` headers, `key = value` pairs whose key
/// is bare or quoted and whose value is a string, a bool, an integer or a
/// single-line list of strings, and `#` comments. No nested tables,
/// multiline strings or datetimes. Every config it writes is valid TOML.
public enum TOMLParser {

    // MARK: - Parse

    /// Parse a TOML string into `[section: [key: value]]`, each value as
    /// its text: what ``document(_:)`` reads, less the line numbers, the
    /// problems and the lists. Top-level keys (before any section header)
    /// use the empty string as section name.
    public static func parse(_ contents: String) -> [String: [String: String]] {
        var sections: [String: [String: String]] = [:]
        for entry in document(contents).entries {
            let value: String
            switch entry.value {
            case .string(let text): value = text
            case .bool(let flag): value = String(flag)
            case .integer(let number): value = String(number)
            case .strings: continue
            }
            sections[entry.section, default: [:]][entry.key] = value
        }
        return sections
    }

    // MARK: - Write

    /// Serialize sections back to a TOML string.
    /// Sections and keys are written in sorted order for deterministic output.
    public static func write(_ sections: [String: [String: String]]) -> String {
        var output = ""

        let sortedSections = sections.keys.sorted()
        for (index, section) in sortedSections.enumerated() {
            guard let pairs = sections[section], !pairs.isEmpty else { continue }

            if index > 0 { output += "\n" }

            if !section.isEmpty {
                output += "[\(section)]\n"
            }

            for key in pairs.keys.sorted() {
                if let value = pairs[key] {
                    output += "\(entry(key, value))\n"
                }
            }
        }

        return output
    }

    // MARK: - Value formatting

    /// `key = value` as a line of a file.
    private static func entry(_ key: String, _ value: String) -> String {
        "\(isBareKey(key) ? key : basicString(key)) = \(formatValue(value))"
    }

    private static func isBareKey(_ key: String) -> Bool {
        !key.isEmpty && key.allSatisfy(\.isBareKeyCharacter)
    }

    /// Format a value for TOML output.
    /// Bools and integers are written bare. Everything else is quoted, a
    /// number not written as TOML writes one (`007`) included.
    private static func formatValue(_ value: String) -> String {
        if value == "true" || value == "false" || Int(value).map(String.init) == value {
            return value
        }
        return basicString(value)
    }

    /// TOML § String: a basic string, with the characters it may not hold
    /// as they are escaped.
    private static func basicString(_ text: String) -> String {
        var string = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": string += "\\\""
            case "\\": string += "\\\\"
            case "\n": string += "\\n"
            case "\t": string += "\\t"
            case "\r": string += "\\r"
            case _ where scalar.properties.generalCategory == .control:
                let code = String(scalar.value, radix: 16, uppercase: true)
                string += "\\u" + String(repeating: "0", count: 4 - code.count) + code
            default: string.unicodeScalars.append(scalar)
            }
        }
        return string + "\""
    }
}

// MARK: - Editing

/// Why a file was not edited.
package struct TOMLEditError: Error, Equatable, CustomStringConvertible {
    package let description: String

    package init(_ description: String) {
        self.description = description
    }
}

extension TOMLParser {
    /// `contents` with `key` in `[section]` set to `value`, and every other
    /// byte as it was: the value is replaced where it stands, or a line
    /// added after the section's last, or the section after the file's.
    /// Where the key is given twice, the last is changed, which is the one
    /// `parse` reads. A line for the key that cannot be read is an error: it
    /// may be the first of several, which writing over it would strand.
    package static func setting(_ value: String, forKey key: String, inSection section: String,
                                of contents: String) throws(TOMLEditError) -> String {
        guard section.isEmpty || isBareKey(section) else {
            throw TOMLEditError("a section's name is letters, digits, `_` and `-`, not `\(section)`")
        }
        let lines = lines(of: contents)
        if let line = try entries(for: key, inSection: section, in: lines).last {
            return contents.replacingCharacters(in: line.value, with: formatValue(value))
        }

        let newline = lines.first.map(\.ending).flatMap { $0.isEmpty ? nil : String($0) } ?? "\n"
        var added = entry(key, value) + newline
        var place = section.isEmpty ? contents.startIndex : contents.endIndex
        if let last = lines.last(where: { $0.section == section && $0.content != .nothing }) {
            place = last.end
        } else if !section.isEmpty {
            added = (contents.isEmpty ? "" : newline) + "[\(section)]" + newline + added
        }
        if place == contents.endIndex, let last = lines.last, last.ending.isEmpty {
            added = newline + added
        }
        return contents.replacingCharacters(in: place..<place, with: added)
    }

    /// `contents` without the lines that give `key` in `[section]`, and
    /// every other byte as it was. A line for the key that cannot be read
    /// is an error, as in ``setting(_:forKey:inSection:of:)``.
    package static func removing(_ key: String, fromSection section: String,
                                 of contents: String) throws(TOMLEditError) -> String {
        var kept = ""
        var rest = contents[...]
        for line in try entries(for: key, inSection: section, in: lines(of: contents)) {
            kept += rest[..<line.start]
            rest = rest[line.end...]
        }
        return kept + rest
    }

    /// The lines that give `key` in `section`, each with its value's place.
    private static func entries(for key: String, inSection section: String, in lines: [Line])
        throws(TOMLEditError) -> [(start: String.Index, value: Range<String.Index>, end: String.Index)] {
        var found: [(start: String.Index, value: Range<String.Index>, end: String.Index)] = []
        for (index, line) in lines.enumerated() where line.section == section {
            switch line.content {
            case .entry(key, _, let range):
                found.append((line.text.startIndex, range, line.end))
            case .unreadable(let message, key: key):
                throw TOMLEditError("line \(index + 1): \(message)")
            default:
                continue
            }
        }
        return found
    }
}

// MARK: - Document

/// A TOML file read line by line: every entry with the line it came from,
/// and a problem for every line that could not be read, so a file a person
/// wrote can be loaded as far as it is right and its mistakes pointed at.
///
/// The subset `TOMLParser.parse` reads, and more: quoted keys (`"ctrl+k"`
/// is not a bare key), single-line arrays of strings, comments after a
/// value. TOML v1.0.0: basic strings and their escapes (§ String), bare and
/// quoted keys (§ Keys), integers, booleans and arrays (§ Array).
public struct TOMLDocument: Sendable, Equatable {
    /// One `key = value` line.
    public struct Entry: Sendable, Equatable {
        /// The `[section]` above it; empty before the first.
        public let section: String
        public let key: String
        public let value: TOMLValue
        /// 1-based.
        public let line: Int

        public init(section: String, key: String, value: TOMLValue, line: Int) {
            self.section = section
            self.key = key
            self.value = value
            self.line = line
        }
    }

    /// A line that could not be read.
    public struct Problem: Sendable, Equatable, CustomStringConvertible {
        /// 1-based.
        public let line: Int
        public let message: String
        /// The `[section]` it is in, as an entry's; nil under a header that
        /// could not be read, and for a problem found by what reads the
        /// document rather than in reading it.
        public let section: String?

        public init(line: Int, message: String, section: String? = nil) {
            self.line = line
            self.message = message
            self.section = section
        }

        public var description: String { "line \(line): \(message)" }
    }

    public var entries: [Entry] = []
    public var problems: [Problem] = []
}

/// A value in a ``TOMLDocument``.
public enum TOMLValue: Sendable, Equatable {
    case string(String)
    case strings([String])
    case bool(Bool)
    case integer(Int)
}

extension TOMLParser {
    /// Reads `contents` as far as it can; see ``TOMLDocument``. What is
    /// under a header that cannot be read is left out: which section it is
    /// in is not known, and the header is a problem already.
    public static func document(_ contents: String) -> TOMLDocument {
        var document = TOMLDocument()
        for (index, line) in lines(of: contents).enumerated() {
            switch line.content {
            case .nothing, .header:
                continue
            case .entry(let key, let value, _):
                guard let section = line.section else { continue }
                document.entries.append(.init(section: section, key: key, value: value, line: index + 1))
            case .unreadable(let message, _):
                document.problems.append(.init(line: index + 1, message: message, section: line.section))
            }
        }
        return document
    }

    /// A line of a document, and what it says.
    private struct Line {
        enum Content: Equatable {
            /// Blank, or only a comment.
            case nothing
            case header
            /// The value, and where it is written.
            case entry(String, TOMLValue, Range<String.Index>)
            /// Why, and the key when that much could be read.
            case unreadable(String, key: String?)
        }

        let text: Substring
        /// The newline after it, LF or CRLF; empty at the end of the file.
        let ending: Substring
        /// The section it is in, a header in its own; nil when the header
        /// above it, or its own, could not be read.
        let section: String?
        let content: Content

        var end: String.Index { ending.endIndex }
    }

    private static func lines(of contents: String) -> [Line] {
        var lines: [Line] = []
        var section: String? = ""
        var rest = contents[...]
        // Some editors start a UTF-8 file with a byte order mark.
        if rest.first == "\u{FEFF}" { rest.removeFirst() }
        while !rest.isEmpty {
            // CRLF is one Character, equal to neither of its halves.
            let newline = rest.firstIndex { $0 == "\n" || $0 == "\r\n" } ?? rest.endIndex
            let next = newline == rest.endIndex ? newline : rest.index(after: newline)
            let text = rest[..<newline]
            let content = content(of: text, section: &section)
            lines.append(Line(text: text, ending: rest[newline..<next], section: section, content: content))
            rest = rest[next...]
        }
        return lines
    }

    /// What `text` says; a header changes `section`.
    private static func content(of text: Substring, section: inout String?) -> Line.Content {
        var scanner = LineScanner(text)
        var readKey: String?
        scanner.skipWhitespace()
        guard !scanner.atEndOrComment else { return .nothing }
        do throws(LineError) {
            let content: Line.Content
            if scanner.consume("[") {
                section = nil
                section = try scanner.sectionName()
                content = .header
            } else {
                let key = try scanner.key()
                readKey = key
                scanner.skipWhitespace()
                guard scanner.consume("=") else { throw LineError("expected `=` after the key") }
                scanner.skipWhitespace()
                let start = scanner.index
                let value = try scanner.value()
                content = .entry(key, value, start..<scanner.index)
            }
            scanner.skipWhitespace()
            guard scanner.atEndOrComment else { throw LineError("unexpected text after the value") }
            return content
        } catch {
            return .unreadable(error.message, key: readKey)
        }
    }
}

extension Character {
    /// TOML § Keys: A-Z a-z 0-9 _ -.
    fileprivate var isBareKeyCharacter: Bool {
        isASCII && (isLetter || isNumber || self == "_" || self == "-")
    }
}

private struct LineError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// One line of a TOML document, read left to right.
private struct LineScanner {
    private let line: Substring
    private let characters: [Character]
    private var position = 0

    init(_ line: Substring) {
        self.line = line
        characters = Array(line)
    }

    /// Where in the document it has read to.
    var index: String.Index {
        line.index(line.startIndex, offsetBy: position)
    }

    private var current: Character? {
        position < characters.count ? characters[position] : nil
    }

    var atEndOrComment: Bool {
        current == nil || current == "#"
    }

    mutating func skipWhitespace() {
        while current == " " || current == "\t" { position += 1 }
    }

    mutating func consume(_ character: Character) -> Bool {
        guard current == character else { return false }
        position += 1
        return true
    }

    mutating func sectionName() throws(LineError) -> String {
        skipWhitespace()
        let name = bareKey()
        skipWhitespace()
        guard !name.isEmpty, consume("]") else { throw LineError("a section is `[name]`") }
        return name
    }

    mutating func key() throws(LineError) -> String {
        if current == "\"" { return try basicString() }
        let key = bareKey()
        guard !key.isEmpty else {
            throw LineError("a key is letters, digits, `_` and `-`, or a quoted string such as \"ctrl+k\"")
        }
        return key
    }

    private mutating func bareKey() -> String {
        let start = position
        while let character = current, character.isBareKeyCharacter { position += 1 }
        return String(characters[start..<position])
    }

    mutating func value() throws(LineError) -> TOMLValue {
        switch current {
        case "\"":
            return .string(try basicString())
        case "[":
            position += 1
            return .strings(try stringArray())
        default:
            let start = position
            while let character = current, !character.isWhitespace, character != "#" { position += 1 }
            let word = String(characters[start..<position])
            if word == "true" { return .bool(true) }
            if word == "false" { return .bool(false) }
            if let integer = Int(word.replacingOccurrences(of: "_", with: "")) { return .integer(integer) }
            throw LineError("a value is a quoted string, a list of them in `[ ]`, true, false or a number")
        }
    }

    /// The rest of `[ "a", "b" ]`, after the `[`. A trailing comma is allowed.
    private mutating func stringArray() throws(LineError) -> [String] {
        var strings: [String] = []
        while true {
            skipWhitespace()
            if consume("]") { return strings }
            guard current == "\"" else { throw LineError("a list holds quoted strings, as [\"submit\", \"insertNewline\"]") }
            strings.append(try basicString())
            skipWhitespace()
            if consume(",") { continue }
            guard consume("]") else { throw LineError("a list ends with `]`") }
            return strings
        }
    }

    /// TOML § String, basic strings: `"…"` with backslash escapes.
    private mutating func basicString() throws(LineError) -> String {
        position += 1
        var string = ""
        while let character = current {
            position += 1
            switch character {
            case "\"":
                return string
            case "\\":
                string.append(try escape())
            default:
                string.append(character)
            }
        }
        throw LineError("a string is missing its closing `\"`")
    }

    private mutating func escape() throws(LineError) -> Character {
        guard let character = current else { throw LineError("a string is missing its closing `\"`") }
        position += 1
        switch character {
        case "\"": return "\""
        case "\\": return "\\"
        case "n": return "\n"
        case "t": return "\t"
        case "r": return "\r"
        case "b": return "\u{08}"
        case "f": return "\u{0C}"
        case "u", "U":
            let digits = character == "u" ? 4 : 8
            guard position + digits <= characters.count,
                  let code = UInt32(String(characters[position..<position + digits]), radix: 16),
                  let scalar = Unicode.Scalar(code) else {
                throw LineError("`\\\(character)` takes \(digits) hexadecimal digits")
            }
            position += digits
            return Character(scalar)
        default:
            throw LineError("`\\\(character)` is not an escape TOML knows")
        }
    }
}
