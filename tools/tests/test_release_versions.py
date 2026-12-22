#!/usr/bin/env python3
"""Every page that names the current release names the changelog's latest.

A release changes a version in several places by hand. The site's landing
page went on announcing 2.9 through six later releases, its install line
beside it already right, and a merge once left its markers in the changelog
the release notes are taken from.

Run::

    python3 tools/tests/test_release_versions.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui.cases import run_cases  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
CHANGELOG = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
LANDING = (ROOT / ".github" / "pages" / "index.html").read_text(encoding="utf-8")
INSTALL_PAGES = (ROOT / "README.md", ROOT / ".github" / "pages" / "index.html",
                 ROOT / "Sources" / "TerminalUI" / "TerminalUI.docc" / "Articles" / "GettingStarted.md")

HEADING = re.search(r"^## (\[(\d+\.\d+\.\d+)\].*)$", CHANGELOG, re.MULTILINE)
assert HEADING, "the changelog lists no release"
LATEST = HEADING[2]


def github_anchor(heading: str) -> str:
    """The fragment GitHub gives a heading: lowercased, punctuation dropped,
    each space a hyphen."""
    return re.sub(r"[^\w\- ]", "", heading.lower()).replace(" ", "-")


def every_install_line_names_the_latest_release() -> None:
    for page in INSTALL_PAGES:
        versions = re.findall(r'dardevelin/terminal-ui(?:\.git)?", from: "([\d.]+)"', page.read_text(encoding="utf-8"))
        assert versions, f"{page.name} has no install line"
        assert set(versions) == {LATEST}, f"{page.name} installs {versions}; the latest release is {LATEST}"


def the_landing_page_announces_the_latest_release() -> None:
    pill = re.search(r'<span class="pill">([\d.]+)</span>', LANDING)
    assert pill and pill[1] == LATEST.rsplit(".", 1)[0], f"it announces {pill and pill[1]}, not {LATEST}"
    anchor = github_anchor(HEADING[1])
    assert f'CHANGELOG.md#{anchor}"' in LANDING, f"What's new does not link to #{anchor}"


def no_merge_marker_is_left_in_the_changelog() -> None:
    left = [number for number, line in enumerate(CHANGELOG.splitlines(), start=1)
            if re.match(r"(<{7}|\|{7}|>{7})( |$)|={7}$", line)]
    assert not left, f"merge markers on lines {left}"


CASES: list[tuple[str, Callable[[], None]]] = [
    ("every install line names the latest release", every_install_line_names_the_latest_release),
    ("the landing page announces the latest release", the_landing_page_announces_the_latest_release),
    ("no merge marker is left in the changelog", no_merge_marker_is_left_in_the_changelog),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
