#!/usr/bin/env python3
"""The fallback fonts are subset to what the recordings need, from pinned
sources, by a pinned fontTools.

``tools/scripts/subset_fonts.py`` works out which characters the committed
logs draw that JetBrains Mono lacks and no shape draws, gives each to one
Noto source, and writes the subsets. This holds its choices — not
fontTools, which the gate does not install — and that the committed
subsets are what it would write from the committed logs.

Run::

    python3 tools/tests/test_subset_fonts.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import subset_fonts  # noqa: E402
from terminalui import glyph_coverage  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402

COMMIT = re.compile(r"^[0-9a-f]{40}$")
SHA256 = re.compile(r"^[0-9a-f]{64}$")


def the_docs_need_the_text_pages_wide_characters_and_emoji() -> None:
    needed = subset_fonts.needed_spellings(sorted(glyph_coverage.LOGS.glob("*.tuirec")))
    assert needed == {(ord("中"),), (ord("文"),), (ord("🙂"),), (ord("⭐"),)}, needed


def a_symbol_comes_from_the_emoji_face_and_text_from_the_cjk_face() -> None:
    cjk, emoji = subset_fonts.SOURCES
    both = frozenset({ord("中"), ord("★"), ord("⭐")})
    maps = {cjk: both, emoji: both}
    assigned = subset_fonts.assign({(ord("中"),), (ord("⭐"),)}, maps)
    assert assigned == {cjk: {ord("中")}, emoji: {ord("⭐")}}, assigned
    # Each face's own when the other lacks it.
    assigned = subset_fonts.assign({(ord("⭐"),)}, {cjk: both, emoji: frozenset()})
    assert assigned == {cjk: {ord("⭐")}, emoji: set()}, assigned


def a_cluster_comes_from_one_face_whole() -> None:
    cjk, emoji = subset_fonts.SOURCES
    maps = {cjk: frozenset({ord("中")}), emoji: frozenset({ord("中"), 0x301})}
    assigned = subset_fonts.assign({(ord("中"), 0x301)}, maps)
    assert assigned == {cjk: set(), emoji: {ord("中"), 0x301}}, assigned


def a_character_no_source_has_is_refused() -> None:
    cjk, emoji = subset_fonts.SOURCES
    try:
        subset_fonts.assign({(0xD55C,)}, {cjk: frozenset(), emoji: frozenset()})
    except SystemExit as refusal:
        assert "U+D55C" in str(refusal) and "SOURCES" in str(refusal), refusal
    else:
        raise AssertionError("a character no source has was given to none")


def every_source_and_fonttools_are_pinned() -> None:
    assert COMMIT.match(subset_fonts.GOOGLE_FONTS_COMMIT), subset_fonts.GOOGLE_FONTS_COMMIT
    for source in subset_fonts.SOURCES:
        assert SHA256.match(source.sha256) and SHA256.match(source.licence_sha256), source
        assert subset_fonts.GOOGLE_FONTS_COMMIT in source.url and source.url.endswith(".ttf"), source.url
        assert source.licence_url.endswith("/OFL.txt"), source.licence_url
    assert re.fullmatch(r"fonttools==\d+\.\d+\.\d+ --hash=sha256:[0-9a-f]{64}", subset_fonts.FONTTOOLS), \
        subset_fonts.FONTTOOLS
    assert tuple(source.output for source in subset_fonts.SOURCES) == glyph_coverage.FALLBACK_FONTS


def the_venv_and_downloads_stay_in_a_gitignored_build_directory() -> None:
    work = subset_fonts.WORK.relative_to(glyph_coverage.REPO_ROOT)
    assert work.parts[0].startswith(".build-"), work
    assert "**/.build-*/" in (glyph_coverage.REPO_ROOT / ".gitignore").read_text().splitlines()


def the_committed_subsets_are_what_the_committed_logs_need() -> None:
    logs = sorted(glyph_coverage.LOGS.glob("*.tuirec"))
    maps = {source: glyph_coverage.character_map(source.output) for source in subset_fonts.SOURCES}
    needed = {code for spelling in subset_fonts.needed_spellings(logs) for code in spelling}
    assert set().union(*maps.values()) == needed, f"stale subsets: run {glyph_coverage.SUBSET_COMMAND}"
    cjk, emoji = subset_fonts.SOURCES
    assert maps[cjk] == {ord("中"), ord("文")} and maps[emoji] == {ord("🙂"), ord("⭐")}, maps


CASES = [
    ("the docs need the Text page's wide characters and emoji",
     the_docs_need_the_text_pages_wide_characters_and_emoji),
    ("a symbol comes from the emoji face, text from the CJK face",
     a_symbol_comes_from_the_emoji_face_and_text_from_the_cjk_face),
    ("a cluster comes from one face whole", a_cluster_comes_from_one_face_whole),
    ("a character no source has is refused", a_character_no_source_has_is_refused),
    ("every source, and fontTools, is pinned", every_source_and_fonttools_are_pinned),
    ("the venv and downloads stay in a gitignored build directory",
     the_venv_and_downloads_stay_in_a_gitignored_build_directory),
    ("the committed subsets are what the committed logs need", the_committed_subsets_are_what_the_committed_logs_need),
]

if __name__ == "__main__":
    sys.exit(run_cases(CASES))
