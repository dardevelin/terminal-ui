#!/usr/bin/env python3
"""`swtui enable | disable | set | bind` change one key of the settings file.

The file is the developer's, with their comments, their `[render]` fonts and
sections swtui knows nothing of. Each command used to read what it
understood of the file and write that back, so everything else was gone, a
file with CRLF line endings was read as empty and written over, and a write
that failed still printed success:

1. The key asked for changes, and every other byte stays.
2. What cannot be done — a file that cannot be written, or is not UTF-8, or
   a line that cannot be read — fails, saying why, and leaves the file.
3. A value the setting cannot take is refused.
4. With no file, one is made from the defaults, the key set in it.

Run::

    swift build && python3 tools/scripts/test_swtui_config.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui.cases import run_cases  # noqa: E402
from terminalui.runner import build_dir_path  # noqa: E402

SWTUI_BIN = build_dir_path() / "swtui"

# Where each case's project directory goes; removed when the script ends.
SCRATCH = tempfile.TemporaryDirectory(prefix="terminalui-config-")

SETTINGS = b"""\
# what this project draws with
[trace]
enabled = false   # noisy
frame_limit = 100

[render]
fallback_fonts = ["a.ttf", "b.ttf"]
line_height = "1.2"

[ours]
note = "kept"
"""


def project_with(settings: bytes) -> Path:
    project = Path(tempfile.mkdtemp(dir=SCRATCH.name))
    (project / ".terminalui").mkdir()
    settings_file(project).write_bytes(settings)
    return project


def settings_file(project: Path) -> Path:
    return project / ".terminalui" / "terminalui.toml"


def swtui(project: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run([str(SWTUI_BIN), *args], cwd=str(project), capture_output=True, text=True,
                          check=False, timeout=30)


def changes(settings: bytes, *args: str) -> bytes:
    """The settings file after `swtui <args>`, which must succeed."""
    project = project_with(settings)
    result = swtui(project, *args)
    assert result.returncode == 0, f"swtui {' '.join(args)}: rc={result.returncode} {result.stderr!r}"
    return settings_file(project).read_bytes()


def only_the_key_asked_for_changes() -> None:
    for args, before, after in [
        (["enable", "trace"], b"enabled = false ", b"enabled = true "),
        (["set", "frame_limit", "7"], b"frame_limit = 100", b"frame_limit = 7"),
        (["set", "ours.note", 'a "quoted" \\ one'], b'"kept"', b'"a \\"quoted\\" \\\\ one"'),
        (["bind", "toggle_inspector", "F5"], b'note = "kept"\n',
         b'note = "kept"\n\n[keybindings]\ntoggle_inspector = "F5"\n'),
        (["set", "frame_limit", "0"], b"frame_limit = 100\n", b""),
    ]:
        changed = changes(SETTINGS, *args)
        assert changed == SETTINGS.replace(before, after), f"{args}: {changed.decode()}"


def crlf_line_endings_are_read_and_kept() -> None:
    settings = SETTINGS.replace(b"\n", b"\r\n")
    changed = changes(settings, "enable", "trace")
    assert changed == settings.replace(b"enabled = false", b"enabled = true"), changed
    status = swtui(project_with(settings), "status")
    assert "frame_limit = 100" in status.stdout, status.stdout


def a_byte_order_mark_is_read_past_and_kept() -> None:
    settings = b"\xef\xbb\xbf[trace]\r\nenabled = false\r\n"
    assert changes(settings, "enable", "trace") == settings.replace(b"false", b"true")


def with_no_file_one_is_made_from_the_defaults() -> None:
    project = Path(tempfile.mkdtemp(dir=SCRATCH.name))
    assert swtui(project, "init").returncode == 0
    defaults = settings_file(project).read_bytes()
    fresh = Path(tempfile.mkdtemp(dir=SCRATCH.name))
    result = swtui(fresh, "enable", "capture")
    assert result.returncode == 0, result.stderr
    assert settings_file(fresh).read_bytes() == defaults.replace(
        b"[capture]\nenabled = false", b"[capture]\nenabled = true")


def refused(project: Path, *args: str) -> str:
    """What `swtui <args>` says as it fails, the settings file untouched."""
    path = settings_file(project)
    before = path.read_bytes() if path.exists() else None
    result = swtui(project, *args)
    assert result.returncode != 0, f"swtui {' '.join(args)} succeeded: {result.stdout!r}"
    assert (path.read_bytes() if path.exists() else None) == before, "the file changed"
    return result.stderr


def a_write_that_fails_is_reported() -> None:
    # A file where the settings directory goes: no directory can be made
    # there, whoever runs this (root writes past a read-only mode).
    project = Path(tempfile.mkdtemp(dir=SCRATCH.name))
    (project / ".terminalui").write_text("in the way")
    for args in (["init"], ["enable", "trace"], ["set", "frame_limit", "0"], ["bind", "toggle_inspector", "F5"]):
        result = swtui(project, *args)
        assert result.returncode != 0 and "terminalui.toml" in result.stderr, (args, result)


def a_file_it_cannot_read_is_left_alone() -> None:
    message = refused(project_with(b'[ours]\nnote = "\xff"\n'), "enable", "trace")
    assert "UTF-8" in message, message
    message = refused(project_with(b"[render]\nfallback_fonts = [\n  \"a.ttf\",\n]\n"),
                      "set", "render.fallback_fonts", "b.ttf")
    assert "line 2" in message, message


def a_value_the_setting_cannot_take_is_refused() -> None:
    # The app reads such a value as the default, and says nothing.
    for args, expected in [
        (["set", "frame_limit", "abc"], "whole number"),
        (["set", "trace.frame_limit", "-5"], "whole number"),
        (["set", "use_tmp", "maybe"], "true or false"),
        (["set", "socket.enabled", "yes"], "true or false"),
        (["set", "keybindings.toggle_inspector", "ctrl+nothing"], "key"),
    ]:
        message = refused(project_with(SETTINGS), *args)
        assert expected in message, (args, message)


def a_limit_of_none_is_removed_however_it_is_named() -> None:
    changed = changes(SETTINGS, "set", "trace.frame_limit", "0")
    assert changed == SETTINGS.replace(b"frame_limit = 100\n", b""), changed.decode()


def a_linked_file_is_changed_where_it_is() -> None:
    project = project_with(b"")
    real = project / "dotfiles.toml"
    real.write_bytes(SETTINGS)
    settings_file(project).unlink()
    os.symlink(real, settings_file(project))
    assert swtui(project, "enable", "trace").returncode == 0
    assert settings_file(project).is_symlink(), "the link was replaced by a file"
    assert b"enabled = true " in real.read_bytes()


def help_names_every_format_record_renders() -> None:
    project = Path(tempfile.mkdtemp(dir=SCRATCH.name))
    for args in (["help"], ["record"]):
        result = swtui(project, *args)
        assert "cast|svg|png|gif" in result.stdout + result.stderr, (args, result)


CASES: list[tuple[str, Callable[[], None]]] = [
    ("only the key asked for changes", only_the_key_asked_for_changes),
    ("CRLF line endings are read, and kept", crlf_line_endings_are_read_and_kept),
    ("a byte order mark is read past, and kept", a_byte_order_mark_is_read_past_and_kept),
    ("with no file, one is made from the defaults", with_no_file_one_is_made_from_the_defaults),
    ("a write that fails is reported", a_write_that_fails_is_reported),
    ("a file it cannot read is left alone", a_file_it_cannot_read_is_left_alone),
    ("a value the setting cannot take is refused", a_value_the_setting_cannot_take_is_refused),
    ("a limit of none is removed, however it is named", a_limit_of_none_is_removed_however_it_is_named),
    ("a linked file is changed where it is", a_linked_file_is_changed_where_it_is),
    ("help names every format record renders", help_names_every_format_record_renders),
]


if __name__ == "__main__":
    with SCRATCH:
        code = run_cases(CASES)
    sys.exit(code)
