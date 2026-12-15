#!/usr/bin/env python3
"""The bundled fonts are the files their READMEs pin, and nothing else.

``tools/fonts/JetBrainsMono/`` holds JetBrains Mono's four TrueType files
and its licence, which the builtin rasterizer's goldens and the docs'
pictures are drawn from; ``tools/fonts/Noto/`` holds the two Noto subsets
``subset_fonts.py`` writes for the characters JetBrains Mono lacks, and
their licences. Each README pins its files' SHA-256; this checks the files
against that table, that each directory holds exactly those files and the
README, that every font is a static TrueType font the builtin engine
reads, and that NOTICE still names each font and its licence.

Run::

    python3 tools/tests/test_bundled_font.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import hashlib
import re
import struct
import sys
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui.cases import run_cases  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
FONTS = ROOT / "tools" / "fonts"
ROW = re.compile(r"^\| `(?P<name>[^`]+)` \| (?P<size>\d+) \| `(?P<sha>[0-9a-f]{64})` \|$")
# sfnt version 1.0 (OpenType "Font file"): a TrueType font, not CFF.
TRUETYPE_SIGNATURE = b"\x00\x01\x00\x00"
# A variable font's tables (OpenType "Font Variations Overview"): the
# builtin engine ignores them and would draw the default instance.
VARIATION_TABLES = {"fvar", "gvar", "avar", "HVAR", "MVAR", "STAT"}
# The fonts the docs' fallbacks may take, all together: far under JetBrains
# Mono's 1.1 MB, and a fiftieth of Noto Sans SC's 17 MB alone.
NOTO_BUDGET = 64_000


@dataclass(frozen=True)
class Bundle:
    directory: str
    # Each licence file and the copyright line it opens with.
    licences: dict[str, str]
    fonts: tuple[str, ...]
    notice: tuple[str, ...]

    @property
    def path(self) -> Path:
        return FONTS / self.directory

    @property
    def files(self) -> set[str]:
        return set(self.fonts) | set(self.licences)


BUNDLES = (
    Bundle("JetBrainsMono", {"OFL.txt": "Copyright 2020 The JetBrains Mono Project Authors"},
           ("JetBrainsMono-Regular.ttf", "JetBrainsMono-Bold.ttf", "JetBrainsMono-Italic.ttf",
            "JetBrainsMono-BoldItalic.ttf"),
           ("JetBrains Mono", "Copyright 2020 The JetBrains Mono Project Authors", "tools/fonts/JetBrainsMono/OFL.txt")),
    Bundle("Noto", {"OFL-NotoSansSC.txt": "Copyright 2014-2021 Adobe (http://www.adobe.com/), with Reserved Font "
                                          "Name 'Source'",
                    "OFL-NotoEmoji.txt": "Copyright 2013 Google LLC"},
           ("NotoSansSC-Subset.ttf", "NotoEmoji-Subset.ttf"),
           ("Noto Sans SC", "Noto Emoji", "Copyright 2014-2021 Adobe", "Copyright 2013 Google LLC",
            "tools/fonts/Noto/OFL-NotoSansSC.txt", "tools/fonts/Noto/OFL-NotoEmoji.txt")),
)


def pinned(bundle: Bundle) -> dict[str, tuple[int, str]]:
    rows = {}
    for line in (bundle.path / "README.md").read_text(encoding="utf-8").splitlines():
        match = ROW.match(line)
        if match:
            rows[match["name"]] = (int(match["size"]), match["sha"])
    return rows


def table_tags(data: bytes) -> set[str]:
    """The tags of an sfnt's table directory (OpenType "Organization of an
    OpenType Font": numTables at 4, 16-byte records from 12)."""
    count = struct.unpack_from(">H", data, 4)[0]
    return {data[12 + index * 16:16 + index * 16].decode("latin-1") for index in range(count)}


def test_every_file_is_pinned() -> None:
    for bundle in BUNDLES:
        rows = pinned(bundle)
        assert set(rows) == bundle.files, f"{bundle.directory}'s README pins {sorted(rows)}"


def test_hashes_match() -> None:
    for bundle in BUNDLES:
        for name, (size, sha) in pinned(bundle).items():
            data = (bundle.path / name).read_bytes()
            assert len(data) == size, f"{name}: {len(data)} bytes, pinned {size}"
            assert hashlib.sha256(data).hexdigest() == sha, f"{name}: SHA-256 differs from the README"


def test_nothing_else_is_bundled() -> None:
    assert {path.name for path in FONTS.iterdir() if not path.name.startswith(".")} == \
        {bundle.directory for bundle in BUNDLES}
    for bundle in BUNDLES:
        present = {path.name for path in bundle.path.iterdir() if not path.name.startswith(".")}
        assert present == bundle.files | {"README.md"}, f"unexpected: {sorted(present - bundle.files)}"


def test_fonts_are_static_truetype() -> None:
    for bundle in BUNDLES:
        for name in bundle.fonts:
            data = (bundle.path / name).read_bytes()
            assert data[:4] == TRUETYPE_SIGNATURE, f"{name} is not a TrueType font"
            assert "glyf" in table_tags(data), f"{name} has no glyf outlines"
            assert not table_tags(data) & VARIATION_TABLES, f"{name} is a variable font"


def test_the_fallbacks_are_small() -> None:
    noto = next(bundle for bundle in BUNDLES if bundle.directory == "Noto")
    size = sum((noto.path / name).stat().st_size for name in noto.fonts)
    assert size <= NOTO_BUDGET, f"the Noto subsets take {size} bytes"


def test_licences_name_the_copyright_holders() -> None:
    for bundle in BUNDLES:
        for name, holder in bundle.licences.items():
            licence = (bundle.path / name).read_text(encoding="utf-8")
            assert licence.startswith(holder), licence[:80]
            assert "SIL OPEN FONT LICENSE Version 1.1" in licence


def test_notice_names_the_fonts() -> None:
    notice = (ROOT / "NOTICE").read_text(encoding="utf-8")
    for bundle in BUNDLES:
        for needle in ("SIL Open Font License, Version 1.1", *bundle.notice):
            assert needle in notice, f"NOTICE does not mention {needle!r}"


CASES = [
    ("each README pins every bundled file", test_every_file_is_pinned),
    ("each file's size and SHA-256 are the pinned ones", test_hashes_match),
    ("each directory holds only the pinned files and the README", test_nothing_else_is_bundled),
    ("each font file is static TrueType", test_fonts_are_static_truetype),
    ("the fallback subsets are small", test_the_fallbacks_are_small),
    ("each licence is the OFL, with the font's copyright", test_licences_name_the_copyright_holders),
    ("NOTICE names each font, its copyright and licence", test_notice_names_the_fonts),
]

if __name__ == "__main__":
    sys.exit(run_cases(CASES))
