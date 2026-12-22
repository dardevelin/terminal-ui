#!/usr/bin/env python3
"""`swtui record render --format png|gif` takes its settings from the flags
and from `[render]` in `.terminalui/terminalui.toml`, a flag winning.

It renders the hand-written logs the Swift tests use
(``Tests/TerminalUIRecordingTests/Fixtures``), from a project directory of
its own, so the settings file is the case's:

1. `[render]` sets the font size and padding a PNG is drawn at, and a flag
   on the command line wins over it.
2. `missing_glyph = "fail"` refuses a picture with a glyph no font given
   has, naming its code point and frame; `--missing-glyph box` draws it,
   warned.
3. A key `[render]` does not take, or a line in it the parser cannot read
   (a bare decimal), is an error naming its line.
4. `--font system`, the default, draws in the system's font through the
   system engine, which `--engine builtin` refuses; `--engine system` draws
   the bundled font too; `--font PATH` draws with that file, and a missing
   one is named.
5. A PNG is a still: without `--at` or `--frame` it is refused.
6. `--png-colours indexed` writes an indexed PNG, smaller than the exact
   one; an unknown value is refused.
7. `--card` frames the still on a transparent canvas, the logo given with
   `--logo` in its corner; it is for a PNG, `--logo` needs it, and a logo
   outside the SVG it reads is refused by name.
8. Under `--missing-glyph system` the system font cascade is asked for
   what the fonts given lack, and a glyph it has no more of either is
   named as missing from every font, the system's included.

Run::

    swift build && python3 tools/scripts/test_record_render.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui import images  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402
from terminalui.runner import build_dir_path  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
SWTUI_BIN = build_dir_path() / "swtui"
FIXTURES = REPO_ROOT / "Tests" / "TerminalUIRecordingTests" / "Fixtures"
BUNDLED_REGULAR = REPO_ROOT / "tools" / "fonts" / "JetBrainsMono" / "JetBrainsMono-Regular.ttf"
LOGO = REPO_ROOT / "assets" / "logo.svg"
# A card's margin all round, and the logo's width, at scale 1.
CARD_INSET, LOGO_WIDTH = 36, 48

# The `styles` log is 16 × 2 cells; a JetBrains Mono cell is 0.6 × 1.2 of
# the font's size.
STYLES_COLUMNS, STYLES_ROWS = 16, 2

# Where each case's project directory goes; removed when the script ends.
SCRATCH = tempfile.TemporaryDirectory(prefix="terminalui-render-")


def render(project: Path, log: str, *args: str) -> tuple[subprocess.CompletedProcess, Path]:
    """`swtui record render` of fixture `log` from `project`, into it."""
    output = project / "picture"
    if output.exists():
        output.unlink()
    result = subprocess.run([str(SWTUI_BIN), "record", "render", str(FIXTURES / f"{log}.tuirec"), *args,
                             "-o", str(output)], cwd=str(project), capture_output=True, text=True,
                            check=False, timeout=60)
    return result, output


def project_with(settings: str) -> Path:
    """A project directory whose `.terminalui/terminalui.toml` is `settings`."""
    project = Path(tempfile.mkdtemp(dir=SCRATCH.name))
    (project / ".terminalui").mkdir()
    (project / ".terminalui" / "terminalui.toml").write_text(settings)
    return project


def png_size(path: Path) -> tuple[int, int]:
    _, pixels, _ = images.decode_png(path.read_bytes())
    return len(pixels[0]), len(pixels)


def the_settings_file_sets_the_size_and_a_flag_wins() -> None:
    # The bundled font's cell, 0.6 of the size: a system font's may differ.
    project = project_with("[render]\nfont_size = 30\npadding = 0\nline_height = \"1.2\"\nfont = \"bundled\"\n")
    result, output = render(project, "styles", "--format", "png", "--at", "styled")
    assert result.returncode == 0, result.stderr
    assert png_size(output) == (STYLES_COLUMNS * 18, STYLES_ROWS * 36), png_size(output)
    result, output = render(project, "styles", "--format", "png", "--at", "styled", "--font-size", "15")
    assert result.returncode == 0, result.stderr
    assert png_size(output) == (STYLES_COLUMNS * 9, STYLES_ROWS * 18), png_size(output)


def a_settings_file_with_crlf_line_endings_is_read() -> None:
    project = project_with("[render]\r\nfont_size = 30\r\npadding = 0\r\nfont = \"bundled\"\r\n")
    result, output = render(project, "styles", "--format", "png", "--at", "styled")
    assert result.returncode == 0, result.stderr
    assert png_size(output) == (STYLES_COLUMNS * 18, STYLES_ROWS * 36), png_size(output)


def a_missing_glyph_fails_or_is_a_box_as_asked() -> None:
    # The bundled font has no CJK, and with it neither policy asks the
    # system's cascade, which on a Mac would draw them.
    project = project_with("[render]\nmissing_glyph = \"fail\"\nfont = \"bundled\"\n")
    result, output = render(project, "wide", "--format", "png", "--at", "cjk")
    assert result.returncode != 0, "a missing glyph under fail rendered"
    assert not output.exists(), "a refused picture was written"
    assert "U+754C 界 in frame 1" in result.stderr and "U+9762" in result.stderr, result.stderr
    result, output = render(project, "wide", "--format", "png", "--at", "cjk", "--missing-glyph", "box")
    assert result.returncode == 0, result.stderr
    assert "drawn as boxes" in result.stderr and "U+754C" in result.stderr, result.stderr
    assert output.exists()


def the_cascade_is_asked_under_missing_glyph_system() -> None:
    project = project_with("")
    result, output = render(project, "wide", "--format", "png", "--at", "cjk", "--font", "bundled",
                            "--missing-glyph", "system")
    assert result.returncode == 0, result.stderr
    assert output.exists()
    # A Mac's cascade has CJK and draws it without a word; the swift:6.2
    # image's DejaVu has none, and the warning says the cascade was asked.
    if "U+754C" in result.stderr:
        assert "not even the system font cascade" in result.stderr, result.stderr
    assert "could not be asked" not in result.stderr, result.stderr
    ascii_only, _ = render(project, "styles", "--format", "png", "--at", "styled", "--font", "bundled",
                           "--missing-glyph", "system")
    assert ascii_only.returncode == 0 and "drawn as boxes" not in ascii_only.stderr, ascii_only.stderr


def an_unknown_key_or_an_unreadable_line_names_its_line() -> None:
    result, _ = render(project_with("[render]\nfont_size = 15\nfont_colour = \"red\"\n"),
                       "styles", "--format", "png", "--at", "styled")
    assert result.returncode != 0 and "line 3" in result.stderr and "font_colour" in result.stderr, result.stderr
    result, _ = render(project_with("[trace]\nenabled = true\n\n[render]\nline_height = 1.2\n"),
                       "styles", "--format", "png", "--at", "styled")
    assert result.returncode != 0 and "line 5" in result.stderr, result.stderr


def the_system_font_is_the_default_and_a_font_file_is_used() -> None:
    project = project_with("")
    result, output = render(project, "styles", "--format", "png", "--at", "styled")
    assert result.returncode == 0, result.stderr
    by_default = output.read_bytes()
    result, output = render(project, "styles", "--format", "png", "--at", "styled", "--font", "system")
    assert result.returncode == 0, result.stderr
    assert output.read_bytes() == by_default, "the default is not --font system"
    result, output = render(project, "styles", "--format", "png", "--at", "styled", "--font", "bundled")
    assert result.returncode == 0, result.stderr
    assert output.read_bytes() != by_default, "the system font drew what the bundled font draws"
    bundled_size = png_size(output)
    result, output = render(project, "styles", "--format", "png", "--at", "styled", "--font", "bundled",
                            "--engine", "system")
    assert result.returncode == 0, result.stderr
    assert png_size(output) == bundled_size, "the system engine laid the bundled font out on another grid"
    result, _ = render(project, "styles", "--format", "png", "--at", "styled", "--engine", "builtin")
    assert result.returncode != 0 and "--engine builtin" in result.stderr and "--font bundled" in result.stderr, \
        result.stderr
    result, _ = render(project, "styles", "--format", "png", "--at", "styled", "--engine", "neither")
    assert result.returncode != 0 and "auto, builtin, system" in result.stderr, result.stderr
    result, output = render(project, "styles", "--format", "gif", "--font", str(BUNDLED_REGULAR))
    assert result.returncode == 0, result.stderr
    assert output.read_bytes()[:6] == b"GIF89a"
    result, _ = render(project, "styles", "--format", "png", "--at", "styled", "--font", str(project / "none.ttf"))
    assert result.returncode != 0 and "none.ttf" in result.stderr, result.stderr


def a_png_without_a_moment_is_refused() -> None:
    result, _ = render(project_with(""), "styles", "--format", "png")
    assert result.returncode != 0 and "--at" in result.stderr, result.stderr


def indexed_colours_make_a_smaller_indexed_png() -> None:
    project = project_with("")
    result, output = render(project, "styles", "--format", "png", "--at", "styled")
    assert result.returncode == 0, result.stderr
    exact = output.read_bytes()
    result, output = render(project, "styles", "--format", "png", "--at", "styled", "--png-colours", "indexed")
    assert result.returncode == 0, result.stderr
    indexed = output.read_bytes()
    assert b"PLTE" in indexed and b"PLTE" not in exact, "the indexed still has no table, or the exact one has"
    assert len(indexed) < len(exact), (len(indexed), len(exact))
    result, _ = render(project, "styles", "--format", "png", "--at", "styled", "--png-colours", "some")
    assert result.returncode != 0 and "exact or indexed" in result.stderr, result.stderr


def a_card_frames_the_still_with_the_logo_in_its_corner() -> None:
    project = project_with("")
    result, output = render(project, "styles", "--format", "png", "--at", "styled", "--font-size", "15",
                            "--card", "--logo", str(LOGO))
    assert result.returncode == 0, result.stderr
    _, pixels, _ = images.decode_png(output.read_bytes())
    width, height = STYLES_COLUMNS * 9 + 24, STYLES_ROWS * 18 + 24
    assert (len(pixels[0]), len(pixels)) == (width + 2 * CARD_INSET, height + 2 * CARD_INSET)
    assert pixels[-1][-1][3] == 0, "the margin is transparent"
    assert pixels[CARD_INSET + height // 2][CARD_INSET + width // 2][3] == 255, "the picture is opaque"
    assert pixels[1][2 + LOGO_WIDTH // 2] == (0x0A, 0x0A, 0x0A, 255), "the fox's ground"


def a_card_is_a_png_and_a_logo_needs_one() -> None:
    project = project_with("")
    result, _ = render(project, "styles", "--format", "gif", "--card")
    assert result.returncode != 0 and "--card" in result.stderr, result.stderr
    result, _ = render(project, "styles", "--format", "png", "--at", "styled", "--logo", str(LOGO))
    assert result.returncode != 0 and "--card" in result.stderr, result.stderr
    drawn = project / "drawn.svg"
    drawn.write_text('<svg viewBox="0 0 4 4"><path d="M0 0h4v4z" fill="#ff0000"/></svg>')
    result, output = render(project, "styles", "--format", "png", "--at", "styled", "--card", "--logo", str(drawn))
    assert result.returncode != 0 and "<path>" in result.stderr and not output.exists(), result.stderr


CASES: list[tuple[str, Callable[[], None]]] = [
    ("[render] sets the size, and a flag wins", the_settings_file_sets_the_size_and_a_flag_wins),
    ("a settings file with CRLF line endings is read", a_settings_file_with_crlf_line_endings_is_read),
    ("a missing glyph fails or is a box, as asked", a_missing_glyph_fails_or_is_a_box_as_asked),
    ("an unknown key or an unreadable line names its line", an_unknown_key_or_an_unreadable_line_names_its_line),
    ("--font system is the default, and a font file is used", the_system_font_is_the_default_and_a_font_file_is_used),
    ("a PNG without --at or --frame is refused", a_png_without_a_moment_is_refused),
    ("--png-colours indexed makes a smaller, indexed PNG", indexed_colours_make_a_smaller_indexed_png),
    ("--card frames the still, with the logo in its corner", a_card_frames_the_still_with_the_logo_in_its_corner),
    ("--card is for a PNG, and --logo needs it", a_card_is_a_png_and_a_logo_needs_one),
    ("--missing-glyph system asks the cascade", the_cascade_is_asked_under_missing_glyph_system),
]


if __name__ == "__main__":
    with SCRATCH:
        code = run_cases(CASES)
    sys.exit(code)
