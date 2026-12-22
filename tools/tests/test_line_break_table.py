#!/usr/bin/env python3
"""The committed line-breaking table is what its generator makes of the UCD.

``LineBreaking`` breaks lines by the class of each code point, from a table
generated from LineBreak.txt. LineBreakingTests.swift holds the engine and
the table to Unicode's own cases; this holds the generator to the rules it
applies itself — LB1's resolutions, the defaults of code points no file
lists, the properties beside the class — and the table to being sorted,
merged and of the version the width table is.

Run::

    python3 tools/tests/test_line_break_table.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import bisect
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS / "scripts"))
sys.path.insert(0, str(TOOLS))

import generate_line_break_table as generator  # noqa: E402
import generate_width_table as widths  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402

VERSION, TABLE = generator.parse_table(generator.TABLE.read_text(encoding="utf-8"))
FLAG_MASK = (1 << generator.START_SHIFT) - 1
CLASS_MASK = (1 << generator.CLASS_BITS) - 1

LINE_BREAK = """\
# LineBreak-99.1.0.txt
0041..0042     ; AL # L&     [2] LATIN CAPITAL LETTER A..LATIN CAPITAL LETTER B
00A7           ; AI # Po         SECTION SIGN
00AB           ; QU # Pi         LEFT-POINTING DOUBLE ANGLE QUOTATION MARK
00BB           ; QU # Pf         RIGHT-POINTING DOUBLE ANGLE QUOTATION MARK
0E01           ; SA # Lo         THAI CHARACTER KO KAI
0E31           ; SA # Mn         THAI CHARACTER MAI HAN-AKAT
3041           ; CJ # Lo         HIRAGANA LETTER SMALL A
"""
EAST_ASIAN_WIDTH = """\
# EastAsianWidth-99.1.0.txt
3041           ; W  # Lo         HIRAGANA LETTER SMALL A
"""
EMOJI = """\
# Version: 99.1
1F02C..1F02F  ; Extended_Pictographic# E0.0   [4]    <reserved-1F02C>..<reserved-1F02F>
"""


def lookup(table: list[int], code: int) -> tuple[str, int]:
    """The class and flags a table gives a code point."""
    word = table[bisect.bisect_right(table, code << generator.START_SHIFT | FLAG_MASK) - 1] & FLAG_MASK
    return generator.CLASSES[word & CLASS_MASK], word & ~CLASS_MASK


def rule_lb1_is_resolved() -> None:
    _, table = generator.parse(LINE_BREAK, EAST_ASIAN_WIDTH, EMOJI)
    for code, expected in ((0x41, "AL"), (0xA7, "AL"), (0xE01, "AL"), (0xE31, "CM"), (0x3041, "NS"), (0x5, "AL")):
        assert lookup(table, code)[0] == expected, f"U+{code:04X} is {lookup(table, code)[0]}, not {expected}"


def unlisted_code_points_take_their_blocks_default() -> None:
    _, table = generator.parse(LINE_BREAK, EAST_ASIAN_WIDTH, EMOJI)
    for code, expected in ((0x4E00, "ID"), (0x20C5, "PR"), (0x1F02C, "ID"), (0x1F8FF, "AL"), (0x1FFFD, "ID")):
        assert lookup(table, code)[0] == expected, f"U+{code:04X} is {lookup(table, code)[0]}, not {expected}"


def properties_sit_beside_the_class() -> None:
    _, table = generator.parse(LINE_BREAK, EAST_ASIAN_WIDTH, EMOJI)
    assert lookup(table, 0xAB) == ("QU", generator.INITIAL_QUOTE)
    assert lookup(table, 0xBB) == ("QU", generator.FINAL_QUOTE)
    assert lookup(table, 0x3041) == ("NS", generator.EAST_ASIAN)
    assert lookup(table, 0x1F02C) == ("ID", generator.UNASSIGNED_PICTOGRAPH)


def files_of_two_versions_are_refused() -> None:
    try:
        generator.parse(LINE_BREAK, EAST_ASIAN_WIDTH.replace("99.1.0", "98.0.0"), EMOJI)
    except ValueError:
        return
    raise AssertionError("an EastAsianWidth.txt of another version was taken")


def the_committed_table_is_sorted_merged_and_whole() -> None:
    starts = [word >> generator.START_SHIFT for word in TABLE]
    assert starts[0] == 0 and starts == sorted(set(starts)), "the runs are not in order from U+0000"
    for before, after in zip(TABLE, TABLE[1:]):
        assert before & FLAG_MASK != after & FLAG_MASK, f"U+{after >> generator.START_SHIFT:04X} repeats its run"


def the_committed_table_is_the_width_tables_version() -> None:
    width_version, _ = widths.parse_table(widths.TABLE.read_text(encoding="utf-8"))
    assert VERSION == width_version, f"line breaking is Unicode {VERSION}, widths {width_version}"


def the_table_renders_as_committed() -> None:
    assert generator.render(VERSION, TABLE) == generator.TABLE.read_text(encoding="utf-8"), "edited by hand"


CASES = [
    ("rule LB1 is resolved", rule_lb1_is_resolved),
    ("unlisted code points take their block's default", unlisted_code_points_take_their_blocks_default),
    ("properties sit beside the class", properties_sit_beside_the_class),
    ("files of two versions are refused", files_of_two_versions_are_refused),
    ("the committed table is sorted merged and whole", the_committed_table_is_sorted_merged_and_whole),
    ("the committed table is the width table's version", the_committed_table_is_the_width_tables_version),
    ("the table renders as committed", the_table_renders_as_committed),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
