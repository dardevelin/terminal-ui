#!/usr/bin/env python3
"""Subset the docs' fallback fonts to the characters their recordings need.

The docs' pictures are drawn with the bundled JetBrains Mono and
``--missing-glyph fail``, so every character a committed log under
``assets/recordings/`` draws must be a ``GlyphGeometry`` shape or in a
bundled font. JetBrains Mono has no CJK and no emoji; this writes
``tools/fonts/Noto/``, a subset of two Noto fonts holding exactly the
characters the logs draw that JetBrains Mono lacks and no shape draws
(``terminalui.glyph_coverage`` says which), with their licences and a
README of sources and hashes:

- **Noto Sans SC**, for text: the Storybook Text page shows 中文, "Chinese",
  and Simplified Chinese is the region that word names. Its ideographs are
  the same in the other regions' faces.
- **Noto Emoji**, the monochrome one, for symbols: the builtin engine draws
  outlines as coverage in the cell's colour, and Noto Color Emoji is
  bitmaps or COLR layers it does not read.

A symbol (Unicode general category S) goes to the emoji face when it has
it, anything else to the CJK face; each character to one face, so the
subsets never overlap and the order the renders name them in decides
nothing.

Both sources are Google Fonts' variable TrueType (``glyf``) builds, pinned
by commit and SHA-256. The builtin engine (``TrueTypeFont``) reads ``glyf``
outlines, refuses CFF and ignores ``gvar``, so a variable font would draw
its default instance — Noto Sans SC's is Thin. Each is therefore subset,
then instanced at Regular (``wght`` 400) by fontTools' instancer, with no
layout tables (the engine does not shape), no hinting (it does not hint)
and no glyph names. fontTools is pinned by version and wheel hash and runs
in a virtualenv under ``.build-fonts/`` (gitignored), never the system
Python's; ``head``'s timestamp is kept, so the same sources give the same
bytes on every run.

Run::

    python3 tools/scripts/subset_fonts.py [LOG ...]

Extra logs, such as a fresh recording not yet under ``assets/recordings/``,
are read beside the committed ones. Downloads go to
``.build-fonts/sources/`` and are checked against their pins.
"""

from __future__ import annotations

import hashlib
import shutil
import subprocess
import sys
import unicodedata
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Mapping

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui import glyph_coverage  # noqa: E402

WORK = glyph_coverage.REPO_ROOT / ".build-fonts"
VENV = WORK / "venv"
DOWNLOADS = WORK / "sources"
# The pure-Python wheel: the same code on every system, no compiled
# accelerators whose builds might differ.
FONTTOOLS = "fonttools==4.69.1 --hash=sha256:20e9dfac71694d9eeae48bb53c877bdf43b914794d69a769940728a1929cc835"
GOOGLE_FONTS_COMMIT = "a85815a42757630ce188fdad368c2dfc444d4773"
GOOGLE_FONTS = f"https://raw.githubusercontent.com/google/fonts/{GOOGLE_FONTS_COMMIT}"
# OS/2's usWeightClass for Regular (OpenType spec, "OS/2 — usWeightClass").
REGULAR_WEIGHT = 400
INTERNAL_SUBSET = "--subset-one"


@dataclass(frozen=True)
class Source:
    """A font the docs' fallbacks are subset from."""
    family: str
    version: str
    directory: str
    file: str
    sha256: str
    licence_sha256: str
    copyright: str
    output: Path
    licence: Path
    # Unicode general-category classes this face is asked first for.
    preferred_for: str

    @property
    def url(self) -> str:
        return f"{GOOGLE_FONTS}/ofl/{self.directory}/{self.file.replace('[', '%5B').replace(']', '%5D')}"

    @property
    def licence_url(self) -> str:
        return f"{GOOGLE_FONTS}/ofl/{self.directory}/OFL.txt"


NOTO_SANS_SC, NOTO_EMOJI = glyph_coverage.FALLBACK_FONTS
SOURCES = (
    Source("Noto Sans SC", "2.004", "notosanssc", "NotoSansSC[wght].ttf",
           "a3041811a78c361b1de50f953c805e0244951c21c5bd412f7232ef0d899af0da",
           "1c05c68c34f9708415aada51f17e1b0092d2cea709bf4a94cd38114f9e73d7d9",
           "Copyright 2014-2021 Adobe (http://www.adobe.com/), with Reserved Font Name 'Source'",
           NOTO_SANS_SC, glyph_coverage.NOTO / "OFL-NotoSansSC.txt", preferred_for="LMNPZC"),
    Source("Noto Emoji", "3.002", "notoemoji", "NotoEmoji[wght].ttf",
           "de6c18832938afc99caf132b39d6a30a19bac7f2e812e28db2535b4608d27551",
           "500bb1ccf43df7bbb522112f9133a52b16e1c35e809632f5d8609b179152de5b",
           "Copyright 2013 Google LLC",
           NOTO_EMOJI, glyph_coverage.NOTO / "OFL-NotoEmoji.txt", preferred_for="S"),
)

# MARK: - What the logs need


def committed_logs() -> list[Path]:
    return sorted(glyph_coverage.LOGS.glob("*.tuirec"))


def needed_spellings(logs: Iterable[Path]) -> set[tuple[int, ...]]:
    """For each cluster the logs draw that JetBrains Mono and the shapes do
    not, the spelling the builtin engine tries first."""
    missing = glyph_coverage.uncovered(logs, fonts=[glyph_coverage.character_map(glyph_coverage.PRIMARY_FONT)])
    return {glyph_coverage.spellings(cluster)[0] for cluster in missing}


def assign(spellings: Iterable[tuple[int, ...]], maps: Mapping[Source, frozenset[int]]) -> dict[Source, set[int]]:
    """The code points each source is subset to: each spelling whole from
    the first source that has all of it, those preferred for its first
    scalar's category first."""
    assigned: dict[Source, set[int]] = {source: set() for source in SOURCES}
    for spelling in sorted(spellings):
        category = unicodedata.category(chr(spelling[0]))[0]
        ordered = sorted(SOURCES, key=lambda source: category not in source.preferred_for)
        source = next((source for source in ordered if all(code in maps[source] for code in spelling)), None)
        if source is None:
            named = " ".join(f"U+{code:04X}" for code in spelling)
            raise SystemExit(f"no source font has {''.join(map(chr, spelling))} ({named}): add one that does to "
                             f"SOURCES in {glyph_coverage.SUBSET_COMMAND}, or draw it as a shape in GlyphGeometry")
        assigned[source].update(spelling)
    return assigned


# MARK: - Sources and fontTools


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fetched(url: str, name: str, expected: str) -> Path:
    """`url`, downloaded once into DOWNLOADS and held to its pin."""
    path = DOWNLOADS / name
    if not path.exists() or sha256(path) != expected:
        DOWNLOADS.mkdir(parents=True, exist_ok=True)
        partial = path.with_suffix(path.suffix + ".partial")
        with urllib.request.urlopen(url) as response, partial.open("wb") as file:
            shutil.copyfileobj(response, file)
        if sha256(partial) != expected:
            raise SystemExit(f"{url}: SHA-256 {sha256(partial)}, pinned {expected}")
        partial.replace(path)
    return path


def venv_python() -> Path:
    """The virtualenv's Python, with the pinned fontTools installed."""
    python = VENV / "bin" / "python"
    if not python.exists():
        subprocess.run([sys.executable, "-m", "venv", str(VENV)], check=True)
    requirements = WORK / "requirements.txt"
    requirements.write_text(FONTTOOLS + "\n", encoding="utf-8")
    subprocess.run([str(python), "-m", "pip", "install", "--quiet", "--disable-pip-version-check",
                    "--require-hashes", "--only-binary=:all:", "--no-deps", "-r", str(requirements)], check=True)
    return python


def subset_one(source: Path, output: Path, weight: int, code_points: list[int]) -> None:
    """Runs in the virtualenv: `source` subset to `code_points`, instanced
    at `weight`, written to `output` with the source's timestamp."""
    from fontTools import subset
    from fontTools.ttLib import TTFont
    from fontTools.varLib import instancer

    font = TTFont(str(source), recalcTimestamp=False)
    options = subset.Options()
    options.layout_features = []
    options.hinting = False
    options.glyph_names = False
    options.notdef_outline = True
    # Every name record, so the instancer can rename the default instance
    # (Noto Sans SC's is "Thin") from STAT; English only, the default.
    options.name_IDs = ["*"]
    options.drop_tables += ["BASE", "GDEF", "GPOS", "GSUB", "vhea", "vmtx", "VVAR", "gasp"]
    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=code_points)
    subsetter.subset(font)
    instancer.instantiateVariableFont(font, {"wght": weight}, inplace=True, updateFontNames=True)
    if "STAT" in font:
        del font["STAT"]
    font.save(str(output))


# MARK: - The README


def readme(assigned: Mapping[Source, set[int]]) -> str:
    """tools/fonts/Noto/README.md, from what was written."""
    sources = "\n".join(
        f"- **{source.family}** {source.version}, `{source.output.name}`: "
        f"{' '.join(chr(code) for code in sorted(assigned[source]))}. From "
        f"[google/fonts](https://github.com/google/fonts) at commit `{GOOGLE_FONTS_COMMIT}`, "
        f"`ofl/{source.directory}/{source.file}` (SHA-256 `{source.sha256}`) and its `OFL.txt`, "
        f"here [`{source.licence.name}`]({source.licence.name}). {source.copyright}."
        for source in SOURCES)
    files = [path for source in SOURCES for path in (source.output, source.licence)]
    rows = "\n".join(f"| `{path.name}` | {path.stat().st_size} | `{sha256(path)}` |" for path in files)
    fonttools = FONTTOOLS.split()[0].split("==")[1]
    return f"""# Noto subsets

Two subsets of Noto fonts, the docs' pictures' fallback fonts: swtui's
builtin engine draws, from these, the characters the committed recordings
under `assets/recordings/` show that JetBrains Mono lacks and
`GlyphGeometry` draws no shape for. `tools/scripts/record_media.py` names
them with `--fallback-font` in every render.

{sources}

Licence: SIL Open Font License, Version 1.1. A subset is a Modified
Version under the licence; neither uses a Reserved Font Name (Noto Sans
SC's is "Source"). The fonts are used only by developer tooling, to draw
documentation pictures reproducibly on any system; they are part of no
library product. Pictures drawn with them carry no obligation.

## How they are made

```bash
python3 tools/scripts/subset_fonts.py
```

It reads every committed log, works out the characters above, downloads
each source into `.build-fonts/sources/` and checks its SHA-256, and runs
fontTools {fonttools} (the pure-Python wheel, pinned by hash, in a
virtualenv under `.build-fonts/`): each source is subset to its characters
with no layout tables, no hinting and no glyph names, then instanced at
Regular (`wght` {REGULAR_WEIGHT}) — the builtin engine reads `glyf` outlines
but not `gvar`, and Noto Sans SC's default instance is Thin. A symbol
(general category S) goes to Noto Emoji when it has it, anything else to
Noto Sans SC, so no character is in both. The same logs give the same
bytes; a recording that draws a character no font here has fails its
render and `tools/tests/test_glyph_coverage.py` until this is run again.

| File | Bytes | SHA-256 |
|------|------:|---------|
{rows}

`tools/tests/test_bundled_font.py` checks every file against this table,
and that nothing else is here.
"""


def main(arguments: list[str]) -> int:
    if arguments[:1] == [INTERNAL_SUBSET]:
        source, output, weight, *code_points = arguments[1:]
        subset_one(Path(source), Path(output), int(weight), [int(code) for code in code_points])
        return 0
    logs = committed_logs() + [Path(argument).resolve() for argument in arguments]
    sources = {source: fetched(source.url, source.file, source.sha256) for source in SOURCES}
    maps = {source: glyph_coverage.character_map(path) for source, path in sources.items()}
    assigned = assign(needed_spellings(logs), maps)
    python = venv_python()
    glyph_coverage.NOTO.mkdir(parents=True, exist_ok=True)
    for source in SOURCES:
        # -I: no PYTHONPATH, user site or script directory, so the
        # fontTools imported is the virtualenv's pinned one.
        subprocess.run([str(python), "-I", str(Path(__file__).resolve()), INTERNAL_SUBSET, str(sources[source]),
                        str(source.output), str(REGULAR_WEIGHT), *map(str, sorted(assigned[source]))], check=True)
        shutil.copyfile(fetched(source.licence_url, f"{source.directory}-OFL.txt", source.licence_sha256),
                        source.licence)
        print(f"{source.output.relative_to(glyph_coverage.REPO_ROOT)}: {source.output.stat().st_size} bytes, "
              f"{' '.join(chr(code) for code in sorted(assigned[source]))}")
    (glyph_coverage.NOTO / "README.md").write_text(readme(assigned), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
