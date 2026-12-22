"""Which characters a recording draws that no bundled font and no shape covers.

The docs' pictures are drawn by swtui's builtin engine with ``--font bundled
--missing-glyph fail`` and the fallback fonts under ``tools/fonts/Noto/``:
a cell is drawn as a ``GlyphGeometry`` shape, else from the first font that
has its glyph, else the render stops. This says the same, from the committed
logs and the font files alone — no build, no fontTools — so a recording
that draws a character nothing covers is named before it is drawn, with
what to run: ``tools/scripts/subset_fonts.py``, which subsets the fallback
fonts to every character the committed logs need.

It mirrors three pieces of Swift, and refuses to guess when one changes
shape: the ``cmap`` subtable ``CharacterMap`` reads, the spellings
``UnshapedCluster`` draws a cluster as, and the code points
``GlyphGeometry.shapeScalar`` draws as shapes, read from its source.
"""

from __future__ import annotations

import json
import re
import struct
import unicodedata
from functools import lru_cache
from pathlib import Path
from typing import Iterable, Optional, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
FONTS = REPO_ROOT / "tools" / "fonts"
# The face every style falls back to (`FontStyle.faces`): the bundled
# family's other faces map the same characters.
PRIMARY_FONT = FONTS / "JetBrainsMono" / "JetBrainsMono-Regular.ttf"
NOTO = FONTS / "Noto"
# Written by subset_fonts.py, each subset to characters the others lack.
FALLBACK_FONTS = (NOTO / "NotoSansSC-Subset.ttf", NOTO / "NotoEmoji-Subset.ttf")
LOGS = REPO_ROOT / "assets" / "recordings"
GLYPH_GEOMETRY = REPO_ROOT / "Sources" / "TerminalUIRecording" / "GlyphGeometry.swift"
SUBSET_COMMAND = "tools/scripts/subset_fonts.py"

# MARK: - Fonts

# OpenType's table directory: sfntVersion and numTables, then 16-byte
# records of tag, checksum, offset and length (OpenType spec, "Organization
# of an OpenType Font").
_TABLE_COUNT_OFFSET = 4
_TABLE_RECORDS_OFFSET = 12
_TABLE_RECORD_SIZE = 16
# cmap's encoding records, ranked as CharacterMap ranks them: the fullest
# map wins. (platform, encoding, format): Windows full repertoire, Unicode
# full repertoire, Windows BMP, the Unicode BMP-only encodings.
_CMAP_RANKS = {(3, 10, 12): 0, (0, 4, 12): 1, (3, 1, 4): 2, **{(0, encoding, 4): 3 for encoding in range(4)}}
_NOTDEF = 0


@lru_cache(maxsize=None)
def character_map(path: Path) -> frozenset[int]:
    """The code points `path`'s font maps to a glyph, read from the one
    ``cmap`` subtable the builtin engine reads."""
    data = Path(path).read_bytes()
    tables = {}
    for index in range(struct.unpack_from(">H", data, _TABLE_COUNT_OFFSET)[0]):
        record = _TABLE_RECORDS_OFFSET + index * _TABLE_RECORD_SIZE
        tag = data[record:record + 4].decode("latin-1")
        tables[tag] = struct.unpack_from(">I", data, record + 8)[0]
    if "cmap" not in tables:
        raise SystemExit(f"{path}: no cmap table")
    cmap = tables["cmap"]
    candidates = []
    for index in range(struct.unpack_from(">H", data, cmap + 2)[0]):
        platform, encoding, offset = struct.unpack_from(">HHI", data, cmap + 4 + index * 8)
        subtable_format = struct.unpack_from(">H", data, cmap + offset)[0]
        rank = _CMAP_RANKS.get((platform, encoding, subtable_format))
        if rank is not None:
            candidates.append((rank, cmap + offset, subtable_format))
    if not candidates:
        raise SystemExit(f"{path}: no Unicode cmap subtable of format 4 or 12")
    _, start, subtable_format = min(candidates)
    return frozenset(_format12(data, start) if subtable_format == 12 else _format4(data, start))


def _format12(data: bytes, start: int) -> Iterable[int]:
    """Segmented coverage: groups of start, end and start glyph."""
    for group in range(struct.unpack_from(">I", data, start + 12)[0]):
        first, last, glyph = struct.unpack_from(">III", data, start + 16 + group * 12)
        yield from (code for code in range(first, last + 1) if glyph + code - first != _NOTDEF)


def _format4(data: bytes, start: int) -> Iterable[int]:
    """Segment mapping to delta values: parallel arrays of end codes, start
    codes, deltas and range offsets, an offset counted from its own place."""
    segments = struct.unpack_from(">H", data, start + 6)[0] // 2
    ends = start + 14
    starts = ends + segments * 2 + 2
    deltas = starts + segments * 2
    range_offsets = deltas + segments * 2
    for segment in range(segments):
        last, first = (struct.unpack_from(">H", data, array + segment * 2)[0] for array in (ends, starts))
        delta = struct.unpack_from(">h", data, deltas + segment * 2)[0]
        range_offset_at = range_offsets + segment * 2
        range_offset = struct.unpack_from(">H", data, range_offset_at)[0]
        for code in range(first, last + 1):
            if code == 0xFFFF:
                continue
            if range_offset == 0:
                glyph = (code + delta) & 0xFFFF
            else:
                glyph = struct.unpack_from(">H", data, range_offset_at + range_offset + (code - first) * 2)[0]
                glyph = (glyph + delta) & 0xFFFF if glyph != _NOTDEF else _NOTDEF
            if glyph != _NOTDEF:
                yield code


def bundled_character_maps() -> list[frozenset[int]]:
    """The bundled fonts' maps, in the order the docs' renders ask them."""
    return [character_map(path) for path in (PRIMARY_FONT, *FALLBACK_FONTS)]


# MARK: - Shapes

_BLOCKS = ("boxDrawing", "blockElements", "braille", "sextants", "octants")
_BLOCK = re.compile(r"package static let (\w+): ClosedRange<UInt32> = 0x([0-9A-Fa-f]+)\.\.\.0x([0-9A-Fa-f]+)")
# What `shapeScalar` asks: the blocks, two quarters, then the chrome's table. Any
# other test there is a shape this does not know how to read.
_SHAPE_TEST = ("boxDrawing.contains(value) || blockElements.contains(value) || braille.contains(value)\n"
               "            || sextants.contains(value) || octants.contains(value) || upperQuarters.contains(value)\n"
               "            || Chrome.shapes[value] != nil")
_QUARTERS = re.compile(r"static let upperQuarters: Set<UInt32> = \[0x([0-9A-Fa-f]+), 0x([0-9A-Fa-f]+)\]")
_CHROME_TABLE = re.compile(r"static let shapes: \[UInt32: GlyphShape\] = \[\n(.*?)\n    \]\n", re.DOTALL)
_CHROME_KEY = re.compile(r"^\s+0x([0-9A-Fa-f]+):", re.MULTILINE)


@lru_cache(maxsize=None)
def shape_code_points(source: Path = GLYPH_GEOMETRY) -> frozenset[int]:
    """Every code point ``GlyphGeometry`` draws as a shape, read from its
    source: the blocks, the two quarters and the chrome's table."""
    text = Path(source).read_text(encoding="utf-8")
    blocks = {name: range(int(first, 16), int(last, 16) + 1) for name, first, last in _BLOCK.findall(text)}
    chrome = _CHROME_TABLE.search(text)
    quarters = _QUARTERS.search(text)
    if set(blocks) != set(_BLOCKS) or _SHAPE_TEST not in text or chrome is None or quarters is None:
        raise SystemExit(f"{source}: cannot read which characters it draws as shapes; glyph_coverage.py reads the "
                         f"ranges {', '.join(_BLOCKS)}, upperQuarters and Chrome.shapes, as shapeScalar tests them: update it")
    code_points = {code for block in blocks.values() for code in block}
    code_points.update(int(quarter, 16) for quarter in quarters.groups())
    code_points.update(int(key, 16) for key in _CHROME_KEY.findall(chrome.group(1)))
    return frozenset(code_points)


# MARK: - Clusters

_ZERO_WIDTH_JOINER = 0x200D
_EMOJI_MODIFIERS = range(0x1F3FB, 0x1F400)
_TAGS = range(0xE0020, 0xE0080)
_REGIONAL_INDICATORS = range(0x1F1E6, 0x1F200)
# Combining marks (Mn) that are default ignorable (DerivedCoreProperties.txt,
# Default_Ignorable_Code_Point): they draw nothing, as UnshapedCluster says.
_IGNORABLE_MARKS = (range(0x034F, 0x0350), range(0x17B4, 0x17B6), range(0x180B, 0x180E), range(0x180F, 0x1810),
                    range(0xFE00, 0xFE10), range(0xE0100, 0xE01F0))


def _extends(code: int) -> bool:
    """Whether `code` joins the cluster before it (UAX #29's Extend,
    SpacingMark and ZWJ)."""
    return (unicodedata.category(chr(code)) in ("Mn", "Me", "Mc") or code == _ZERO_WIDTH_JOINER
            or code in _EMOJI_MODIFIERS or code in _TAGS)


def clusters(text: str) -> list[str]:
    """`text` split into the clusters a terminal cell holds: UAX #29's
    rules for what a recording carries — marks, joiners and what they join,
    skin tones, tags and regional-indicator pairs."""
    found: list[str] = []
    joined = False
    for character in text:
        code = ord(character)
        pairs = (found and code in _REGIONAL_INDICATORS and len(found[-1]) == 1
                 and ord(found[-1]) in _REGIONAL_INDICATORS)
        if found and (joined or _extends(code) or pairs):
            found[-1] += character
        else:
            found.append(character)
        joined = code == _ZERO_WIDTH_JOINER
    return found


def _is_combining_mark(code: int) -> bool:
    return (unicodedata.category(chr(code)) in ("Mn", "Me")
            and not any(code in ignorable for ignorable in _IGNORABLE_MARKS))


def _is_base_and_marks(spelling: Sequence[int]) -> bool:
    return all(_is_combining_mark(code) for code in spelling[1:])


def spellings(cluster: str) -> list[tuple[int, ...]]:
    """The scalars the builtin engine may draw `cluster` as, best first
    (``UnshapedCluster.spellings``): one scalar as itself; a base and its
    marks composed, then as written; anything else its first scalar."""
    written = tuple(ord(character) for character in cluster)
    if len(written) <= 1:
        return [written] if written else []
    composed = tuple(ord(character) for character in unicodedata.normalize("NFC", cluster))
    found: list[tuple[int, ...]] = []
    for spelling in (composed, written):
        if _is_base_and_marks(spelling) and spelling not in found:
            found.append(spelling)
    if not _is_base_and_marks(written):
        found.append(written[:1])
    return found


def is_shape(cluster: str, shapes: frozenset[int]) -> bool:
    """A cluster of one scalar that ``GlyphGeometry`` draws."""
    return len(cluster) == 1 and ord(cluster) in shapes


def drawable(cluster: str, fonts: Sequence[frozenset[int]], shapes: frozenset[int]) -> bool:
    """Whether a shape, or one of `fonts` whole, draws `cluster`."""
    return is_shape(cluster, shapes) or any(
        all(code in font for code in spelling) for font in fonts for spelling in spellings(cluster))


# MARK: - Logs

def drawn_clusters(log: Path) -> set[str]:
    """Every cluster a ``.tuirec`` log's frames draw."""
    found: set[str] = set()
    with Path(log).open(encoding="utf-8") as lines:
        for line in lines:
            entry = json.loads(line)
            if "frame" not in entry:
                continue
            for _row, runs in entry["rows"]:
                for _style, text in runs:
                    found.update(clusters(text))
    return found


def uncovered(logs: Iterable[Path], fonts: Optional[Sequence[frozenset[int]]] = None,
              shapes: Optional[frozenset[int]] = None) -> dict[str, list[str]]:
    """Each cluster the logs draw that no shape and none of `fonts` (the
    bundled fonts, by default) draws, with the names of the logs that draw
    it."""
    fonts = bundled_character_maps() if fonts is None else fonts
    shapes = shape_code_points() if shapes is None else shapes
    missing: dict[str, list[str]] = {}
    for log in logs:
        for cluster in sorted(drawn_clusters(log)):
            if not drawable(cluster, fonts, shapes):
                missing.setdefault(cluster, []).append(Path(log).name)
    return missing


def describe(cluster: str) -> str:
    return f"{cluster} ({' '.join(f'U+{ord(character):04X}' for character in cluster)})"


def check(logs: Iterable[Path]) -> None:
    """Refuses, naming each, any cluster the logs draw that no bundled font
    and no shape covers."""
    missing = uncovered(logs)
    if missing:
        named = "; ".join(f"{describe(cluster)} in {', '.join(names)}" for cluster, names in sorted(missing.items()))
        raise SystemExit(f"no bundled font has, and GlyphGeometry draws no shape for: {named}. Draw it as a shape "
                         f"in GlyphGeometry, or run {SUBSET_COMMAND} (naming any log not yet under "
                         f"assets/recordings/) to subset the fallback fonts to it")
