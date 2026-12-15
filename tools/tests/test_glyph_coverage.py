#!/usr/bin/env python3
"""Every character a committed recording draws has a bundled font or a shape.

The docs' pictures are drawn with ``--missing-glyph fail``: a glyph that
neither ``GlyphGeometry`` draws as a shape nor a bundled font has stops the
render. ``tools/terminalui/glyph_coverage.py`` says, without building
anything, which characters a log draws that nothing bundled covers — what
``subset_fonts.py`` subsets the fallback fonts to, and what a new
recording is checked against before it is drawn.

Run::

    python3 tools/tests/test_glyph_coverage.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import re
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui import glyph_coverage  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
FONT_GLYPHS = ROOT / "tools" / "font-glyphs.txt"
# `U+2500..U+257F ─..╿ shape …` or `U+00B7 · font …`.
GLYPH_ENTRY = re.compile(r"^U\+([0-9A-F]{4,6})(?:\.\.U\+([0-9A-F]{4,6}))? \S+ (shape|font) ", re.MULTILINE)


def listed(kind: str) -> set[int]:
    code_points: set[int] = set()
    for first, last, entry_kind in GLYPH_ENTRY.findall(FONT_GLYPHS.read_text(encoding="utf-8")):
        if entry_kind == kind:
            code_points.update(range(int(first, 16), int(last or first, 16) + 1))
    return code_points


def the_character_map_is_the_fonts_own() -> None:
    mapped = glyph_coverage.character_map(glyph_coverage.PRIMARY_FONT)
    assert {ord(character) for character in "Az09 é…→"} <= mapped, "JetBrains Mono maps ASCII and its Latin"
    assert ord("中") not in mapped and ord("🙂") not in mapped, "JetBrains Mono has no CJK and no emoji"


def the_shapes_are_glyph_geometrys() -> None:
    shapes = glyph_coverage.shape_code_points()
    assert {0x2500, 0x257F, 0x2580, 0x259F, 0x2800, 0x28FF, 0x25FC, 0x2611, 0x271A} <= shapes, "the blocks and chrome"
    assert 0x24FF not in shapes and 0x2900 not in shapes and ord("✓") not in shapes
    # GlyphGeometryTests holds font-glyphs.txt's entries to the geometry;
    # what is read here must agree with them.
    assert listed("shape") <= shapes, f"not read as shapes: {sorted(map(hex, listed('shape') - shapes))}"
    assert not listed("font") & shapes, f"read as shapes: {sorted(map(hex, listed('font') & shapes))}"


def a_geometry_it_cannot_read_is_refused() -> None:
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "GlyphGeometry.swift"
        source.write_text("package enum GlyphGeometry {}\n", encoding="utf-8")
        try:
            glyph_coverage.shape_code_points(source)
        except SystemExit as refusal:
            assert "GlyphGeometry.swift" in str(refusal), refusal
        else:
            raise AssertionError("a geometry with no blocks and no chrome was read as no shapes")


def text_is_split_into_the_clusters_a_cell_holds() -> None:
    assert glyph_coverage.clusters("ab") == ["a", "b"]
    assert glyph_coverage.clusters("café ") == ["c", "a", "f", "é", " "]
    assert glyph_coverage.clusters("中 文") == ["中", " ", "文"]
    assert glyph_coverage.clusters("👍🏽!") == ["👍🏽", "!"], "a skin tone is its emoji's"
    assert glyph_coverage.clusters("❤️") == ["❤️"], "a variation selector is its base's"
    assert glyph_coverage.clusters("👩‍💻x") == ["👩‍💻", "x"], "a joined sequence is one"
    assert glyph_coverage.clusters("🇵🇹🇫") == ["🇵🇹", "🇫"], "regional indicators pair"


def a_cluster_is_drawn_as_the_builtin_engine_spells_it() -> None:
    # UnshapedCluster: the composition, then as written; anything that is
    # not a base and its marks is its first scalar.
    assert glyph_coverage.spellings("a") == [(ord("a"),)]
    assert glyph_coverage.spellings("é") == [(0xE9,), (ord("e"), 0x301)]
    assert glyph_coverage.spellings("👍🏽") == [(0x1F44D,)]
    assert glyph_coverage.spellings("❤️") == [(0x2764,)]


def a_cluster_is_covered_by_a_shape_or_one_font_whole() -> None:
    shapes = frozenset({0x2500})
    latin, cjk = frozenset({ord("e"), 0x301}), frozenset({ord("中")})
    assert glyph_coverage.drawable("─", [latin], shapes)
    assert glyph_coverage.drawable("é", [latin], shapes), "as written, when the font lacks é"
    assert glyph_coverage.drawable("中", [latin, cjk], shapes)
    assert not glyph_coverage.drawable("─́", [latin], shapes), "a cluster of several scalars is not a shape"
    assert not glyph_coverage.drawable("中́", [latin, cjk], shapes), "a cluster comes from one font"


def recording(text: str) -> str:
    return ('{"tuirec":1,"cols":8,"rows":1,"cursor":"hidden","app":"X","env":{}}\n'
            '{"style":0,"fg":null,"bg":null}\n'
            f'{{"t":0,"frame":1,"rows":[[0,[[0,"{text}"]]]]}}\n'
            '{"t":5,"mark":"preview"}\n{"t":9,"end":1,"frames":1,"marks":1}\n')


def a_log_is_read_for_the_clusters_it_draws() -> None:
    with tempfile.TemporaryDirectory() as scratch:
        log = Path(scratch) / "x.tuirec"
        log.write_text(recording("a\\u00e9 한 ─"), encoding="utf-8")
        assert glyph_coverage.drawn_clusters(log) == {"a", "é", " ", "한", "─"}


def what_no_bundled_font_or_shape_covers_is_named_with_its_logs() -> None:
    with tempfile.TemporaryDirectory() as scratch:
        log = Path(scratch) / "korean.tuirec"
        log.write_text(recording("ok 한 ─"), encoding="utf-8")
        missing = glyph_coverage.uncovered([log])
        assert missing == {"한": ["korean.tuirec"]}, missing
        try:
            glyph_coverage.check([log])
        except SystemExit as refusal:
            message = str(refusal)
            assert "korean.tuirec" in message and "한" in message and "U+D55C" in message, message
            assert "run tools/scripts/subset_fonts.py" in message, message
        else:
            raise AssertionError("a log drawing a character no bundled font has was let through")


def every_committed_log_is_covered() -> None:
    glyph_coverage.check(sorted(glyph_coverage.LOGS.glob("*.tuirec")))


CASES = [
    ("the character map is the font's own", the_character_map_is_the_fonts_own),
    ("the shapes are GlyphGeometry's", the_shapes_are_glyph_geometrys),
    ("a geometry it cannot read is refused", a_geometry_it_cannot_read_is_refused),
    ("text is split into the clusters a cell holds", text_is_split_into_the_clusters_a_cell_holds),
    ("a cluster is drawn as the builtin engine spells it", a_cluster_is_drawn_as_the_builtin_engine_spells_it),
    ("a cluster is covered by a shape, or by one font whole", a_cluster_is_covered_by_a_shape_or_one_font_whole),
    ("a log is read for the clusters it draws", a_log_is_read_for_the_clusters_it_draws),
    ("what no bundled font or shape covers is named, with its logs",
     what_no_bundled_font_or_shape_covers_is_named_with_its_logs),
    ("every committed log is covered by a bundled font or a shape", every_committed_log_is_covered),
]

if __name__ == "__main__":
    sys.exit(run_cases(CASES))
