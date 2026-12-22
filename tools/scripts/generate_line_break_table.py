#!/usr/bin/env python3
"""Write the line-breaking class table ``LineBreaking`` reads.

Where a line may break is UAX #14's to say, and it says it by the class
each code point has in LineBreak.txt. The table is made from that file, not
picked by hand, and names the version it came from.

Rule LB1's resolutions are made here, so the engine sees none of the
classes it replaces: AI, SG and XX are AL, CJ is NS, and SA is CM for a
nonspacing or spacing mark and AL for the rest. Beside its class each code
point carries what the rules ask of it: whether it is East Asian (East Asian
Width F, W or H: LB19a, LB30), an initial or final quotation mark
(General_Category Pi, Pf: LB15a, LB15b, LB19), and whether it is an
unassigned Extended_Pictographic (LB30b).

Run with copies of the three files, all of one version, from
https://www.unicode.org/Public/<version>/ucd/ (LineBreak.txt,
EastAsianWidth.txt) and its emoji/ (emoji-data.txt) — the build fetches
nothing::

    python3 tools/scripts/generate_line_break_table.py LineBreak.txt \\
        EastAsianWidth.txt emoji-data.txt
    python3 tools/scripts/generate_line_break_table.py LineBreak.txt \\
        EastAsianWidth.txt emoji-data.txt --check

``--check`` writes nothing and exits 1 when the committed table differs
from what the files make.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TABLE = ROOT / "Sources" / "TerminalUI" / "Layout" / "LineBreakTable.swift"
CODE_POINTS = 0x110000

# The raw values of `LineBreaking.Class`, in its order.
CLASSES = ("AL", "AK", "AP", "AS", "B2", "BA", "BB", "BK", "CB", "CL", "CM", "CP", "CR", "EB", "EM",
           "EX", "GL", "H2", "H3", "HH", "HL", "HY", "ID", "IN", "IS", "JL", "JT", "JV", "LF", "NL",
           "NS", "NU", "OP", "PO", "PR", "QU", "RI", "SP", "SY", "VF", "VI", "WJ", "ZW", "ZWJ")
CLASS_BITS = 6
EAST_ASIAN, INITIAL_QUOTE, FINAL_QUOTE, UNASSIGNED_PICTOGRAPH = (1 << (CLASS_BITS + bit) for bit in range(4))
START_SHIFT = CLASS_BITS + 4

# The @missing lines of extracted/DerivedLineBreak.txt: the unassigned code
# points of these ranges are ID, and of the currency block PR, where every
# other unlisted one is XX. LineBreak.txt's header says the same in prose
# but for U+1F800..1F8FF, which it counts as ID and LineBreakTest.txt as XX.
DEFAULT_ID = ((0x3400, 0x4DBF), (0x4E00, 0x9FFF), (0xF900, 0xFAFF), (0x1F000, 0x1F7FF),
              (0x1F900, 0x1FAFF), (0x1FC00, 0x1FFFD), (0x20000, 0x2FFFD), (0x30000, 0x3FFFD))
DEFAULT_PR = ((0x20A0, 0x20CF),)
# EastAsianWidth.txt's header: the same for W.
DEFAULT_WIDE = ((0x3400, 0x4DBF), (0x4E00, 0x9FFF), (0xF900, 0xFAFF), (0x20000, 0x2FFFD), (0x30000, 0x3FFFD))

VERSION = re.compile(r"LineBreak-(\d+\.\d+\.\d+)\.txt")
DATA_LINE = re.compile(r"^([0-9A-F]{4,6})(?:\.\.([0-9A-F]{4,6}))?\s*;\s*(\w+)\s*#\s*(\S+)")
TABLE_ENTRY = re.compile(r"0x([0-9A-F]{8})")


def data(text: str) -> list[tuple[int, int, str, str]]:
    """A UCD file's lines: first and last code point, value, and the first
    word of the comment, which is the General_Category in two of them."""
    found = []
    for line in text.splitlines():
        match = DATA_LINE.match(line)
        if match:
            first = int(match.group(1), 16)
            found.append((first, int(match.group(2) or match.group(1), 16), match.group(3), match.group(4)))
    return found


def resolve(value: str, category: str) -> str:
    """Rule LB1."""
    if value in ("AI", "SG", "XX"):
        return "AL"
    if value == "CJ":
        return "NS"
    if value == "SA":
        return "CM" if category in ("Mn", "Mc") else "AL"
    return value


def parse(line_break: str, east_asian_width: str, emoji: str) -> tuple[str, list[int]]:
    """The version, and the table: one word a run, its first code point over
    its flags over its class."""
    version = VERSION.search(line_break)
    if version is None:
        raise ValueError("no 'LineBreak-<version>.txt' line: not a LineBreak.txt")
    for name, text in (("EastAsianWidth", east_asian_width), ("emoji", emoji)):
        # emoji-data.txt names only the first two numbers of its version.
        if version.group(1) not in text and version.group(1).rsplit(".", 1)[0] not in text:
            raise ValueError(f"the {name} file is not of version {version.group(1)}")
    number = {name: index for index, name in enumerate(CLASSES)}
    values = [number["AL"]] * CODE_POINTS
    assigned = bytearray(CODE_POINTS)
    for ranges, name in ((DEFAULT_ID, "ID"), (DEFAULT_PR, "PR")):
        for first, last in ranges:
            values[first:last + 1] = [number[name]] * (last - first + 1)
    for first, last, value, category in data(line_break):
        word = number[resolve(value, category)]
        word |= {"Pi": INITIAL_QUOTE, "Pf": FINAL_QUOTE}.get(category, 0)
        for code in range(first, last + 1):
            values[code] = word
            assigned[code] = category != "Cn"
    wide = bytearray(CODE_POINTS)
    for first, last in DEFAULT_WIDE:
        wide[first:last + 1] = b"\1" * (last - first + 1)
    for first, last, value, _ in data(east_asian_width):
        wide[first:last + 1] = (b"\1" if value in ("F", "W", "H") else b"\0") * (last - first + 1)
    for code in range(CODE_POINTS):
        if wide[code]:
            values[code] |= EAST_ASIAN
    for first, last, value, _ in data(emoji):
        if value == "Extended_Pictographic":
            for code in range(first, last + 1):
                if not assigned[code]:
                    values[code] |= UNASSIGNED_PICTOGRAPH
    return version.group(1), [code << START_SHIFT | values[code] for code in range(CODE_POINTS)
                              if code == 0 or values[code] != values[code - 1]]


def render(version: str, table: list[int]) -> str:
    rows = [", ".join(f"0x{entry:08X}" for entry in table[index:index + 9]) for index in range(0, len(table), 9)]
    entries = ",\n        ".join(rows)
    return f"""\
// Generated by tools/scripts/generate_line_break_table.py from
// LineBreak-{version}.txt, EastAsianWidth.txt and emoji-data.txt (Unicode
// {version}, UAX #14). Do not edit: regenerate from the files, which that
// script's docstring says where to get.

extension LineBreaking {{
    /// Every code point's class and properties, in runs that share them:
    /// each word is the run's first code point above ``Properties``' bits,
    /// in order, for ``properties(of:)`` to binary-search.
    static let runs: [UInt32] = [
        {entries}
    ]
}}
"""


def parse_table(source: str) -> tuple[str, list[int]]:
    """The version and words a rendered table holds — for the tests."""
    version = VERSION.search(source)
    if version is None:
        raise ValueError("the table names no LineBreak-<version>.txt")
    return version.group(1), [int(word, 16) for word in TABLE_ENTRY.findall(source)]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("line_break", type=Path, help="a copy of LineBreak.txt")
    parser.add_argument("east_asian_width", type=Path, help="a copy of EastAsianWidth.txt")
    parser.add_argument("emoji_data", type=Path, help="a copy of emoji-data.txt")
    parser.add_argument("--output", type=Path, default=TABLE, help="the Swift file to write")
    parser.add_argument("--check", action="store_true",
                        help="write nothing; exit 1 if the output differs from what the files make")
    args = parser.parse_args(argv)
    version, table = parse(*(path.read_text(encoding="utf-8")
                             for path in (args.line_break, args.east_asian_width, args.emoji_data)))
    source = render(version, table)
    if args.check:
        current = args.output.read_text(encoding="utf-8") if args.output.exists() else ""
        if current != source:
            print(f"{args.output} is not what LineBreak-{version}.txt makes: regenerate it", file=sys.stderr)
            return 1
        print(f"{args.output} matches LineBreak-{version}.txt ({len(table)} runs)")
        return 0
    args.output.write_text(source, encoding="utf-8")
    print(f"wrote {args.output}: {len(table)} runs from LineBreak-{version}.txt")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
