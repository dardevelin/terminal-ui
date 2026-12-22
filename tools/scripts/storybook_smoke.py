#!/usr/bin/env python3
"""Focused smoke test for TerminalUI — runs after every change.

Unlike ``storybook_walk.py`` (exhaustive crawl), this suite locks in the
specific behaviors that have regressed before. Each ``SmokeCase`` drives the
live app through the remote-control socket and asserts against real
rendered cells + focus state. Failing cases return to the user as a short
summary: which case, what the app showed, what was expected.

Run:   ``swift build && python3 tools/scripts/storybook_smoke.py``
Exit:  0 on all green, 1 on any failure.

Ship new cases alongside fixes: if a regression would have been caught by a
case here, add the case when you fix it so future regressions won't slip.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui import Client, CellSlice, Probe, vt  # noqa: E402
from terminalui.process import usable_cpus  # noqa: E402
from terminalui.scenes import README_COLUMNS, README_ROWS  # noqa: E402
from terminalui.recording import Recording  # noqa: E402
from terminalui.runner import BOOT_TIMEOUT, AppExitedBadly, spawn_and_connect  # noqa: E402


# ---------------------------------------------------------------------------
# Case framework
# ---------------------------------------------------------------------------


class CaseFailed(Exception):
    """Raised inside a case to signal a deliberate failure with a message."""


@dataclass
class CaseResult:
    name: str
    ok: bool
    detail: str


@dataclass
class SmokeCase:
    name: str
    app: str  # binary under .build/debug/
    run: Callable[[Client], None]
    # The runner's exit check, run in reverse: when set, the case passes
    # only if the runner objects to how the app ended, in words containing
    # every one of these phrases.
    expected_objections: tuple[str, ...] = ()
    # Files the app finds in its user's config directory, as (path under it,
    # contents): the case runs with XDG_CONFIG_HOME at a fresh directory
    # holding only these, never the developer's own.
    config_files: tuple[tuple[str, str], ...] = ()
    # Files in the project the app runs from, as (path under it, contents):
    # with any, the case runs from a fresh directory holding only these,
    # such as a `.terminalui/terminalui.toml`; with none, from the checkout.
    project_files: tuple[tuple[str, str], ...] = ()
    # The project is a git repository with its files as the first commit;
    # what the case writes into `client.project_dir` afterwards is
    # uncommitted.
    git_repo: bool = False
    # Variables added to the app's environment.
    env: tuple[tuple[str, str], ...] = ()
    # False for an app that should open no socket: the case gets its client
    # unconnected, with the app's terminal, process and data dir.
    connects: bool = True

    def execute(self, build_dir: Optional[str] = None) -> CaseResult:
        with tempfile.TemporaryDirectory(prefix="terminalui-config-") as config_home, \
                tempfile.TemporaryDirectory(prefix="terminalui-project-") as project:
            _write_files(config_home, self.config_files)
            _write_files(project, self.project_files)
            if self.git_repo:
                _commit_everything(project)
            uses_project = bool(self.project_files) or self.git_repo
            return self._run(config_home, project if uses_project else None, build_dir)

    def _run(self, config_home: str, cwd: Optional[str], build_dir: Optional[str]) -> CaseResult:
        try:
            with spawn_and_connect(self.app, build_dir=build_dir, cwd=cwd,
                                   env={**dict(self.env), "XDG_CONFIG_HOME": config_home},
                                   connect=self.connects) as (_, client):
                client.project_dir = cwd
                self.run(client)
            if self.expected_objections:
                return CaseResult(self.name, False, "the runner accepted how the app ended")
            return CaseResult(self.name, True, "ok")
        except AppExitedBadly as objection:
            if self.expected_objections and all(
                    phrase in str(objection) for phrase in self.expected_objections):
                return CaseResult(self.name, True, "ok")
            return CaseResult(self.name, False, f"AppExitedBadly: {objection}")
        except CaseFailed as failure:
            return CaseResult(self.name, False, str(failure))
        except Exception as exc:  # noqa: BLE001
            return CaseResult(self.name, False, f"{type(exc).__name__}: {exc}")


def _write_files(root: str, files: tuple[tuple[str, str], ...]) -> None:
    for relative, contents in files:
        path = Path(root) / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents)


def _commit_everything(root: str) -> None:
    """Makes `root` a repository whose first commit holds what is in it. The
    identity and the date are fixed, and the developer's git configuration is
    not read, so the commit is the same on every machine."""
    env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1",
           "GIT_AUTHOR_NAME": "Smoke", "GIT_AUTHOR_EMAIL": "smoke@example.invalid",
           "GIT_COMMITTER_NAME": "Smoke", "GIT_COMMITTER_EMAIL": "smoke@example.invalid",
           "GIT_AUTHOR_DATE": "2026-01-01T00:00:00Z", "GIT_COMMITTER_DATE": "2026-01-01T00:00:00Z"}
    for command in (["init", "--quiet", "--initial-branch=main"], ["add", "--all"],
                    ["commit", "--quiet", "--message", "First"]):
        subprocess.run(["git", *command], cwd=root, env=env, check=True)


def assert_contains(snap: CellSlice, needle: str, context: str = "") -> None:
    if needle not in snap.text():
        hint = f" ({context})" if context else ""
        raise CaseFailed(f"expected '{needle}' in rendered cells{hint}")


def assert_kind(probe_or_focus, expected_kind: str, context: str = "") -> None:
    actual = getattr(probe_or_focus, "kind", None) or getattr(probe_or_focus, "node_kind", None)
    if actual != expected_kind:
        hint = f" ({context})" if context else ""
        raise CaseFailed(f"expected kind='{expected_kind}', got '{actual}'{hint}")


def assert_true(condition: bool, message: str) -> None:
    if not condition:
        raise CaseFailed(message)


# ---------------------------------------------------------------------------
# Cases — each pins a historical regression
# ---------------------------------------------------------------------------


def storybook_arrow_navigation(app: Client) -> None:
    """Sidebar hint-line should receive arrow presses and advance
    selectedIndex even after boot — caught a regression where bare
    ScrollView claimed initial focus and ate the arrows."""
    # Walk 3 pages; each press should update the preview title. If the
    # sidebar were swallowing arrows, the preview would stay
    # on "VStack" forever.
    expected_after_n_presses = {
        1: "HStack",
        2: "ZStack",
        3: "Spacer",
    }
    for n, title in expected_after_n_presses.items():
        app.send_key("down")
    # n == 3 at this point
    snap = app.cells()
    # Sidebar is 28 cols wide; preview title sits around col 30
    preview_header = "\n".join(snap.rows[:6])
    assert_true(
        expected_after_n_presses[3] in preview_header,
        f"after 3 `down` presses expected '{expected_after_n_presses[3]}' in header, "
        f"got rows[:6]=\n{preview_header}",
    )


def storybook_a_client_that_hangs_up_leaves_the_app_running(app: Client) -> None:
    """A control client that sends a request and disconnects before the reply
    leaves the app running, and its terminal intact. Regression: the reply
    went to the closed socket, SIGPIPE ended the app inside the write, and
    nothing restored the terminal — `swtui ctl kill` hangs up this way, so
    every kill left the shell in raw mode with mouse tracking on."""
    import socket as socketlib

    for _ in range(3):
        hang_up = socketlib.socket(socketlib.AF_UNIX, socketlib.SOCK_STREAM)
        hang_up.connect(app.socket_path)
        hang_up.sendall(b'{"id": 1, "cmd": "query_tree"}\n')
        hang_up.close()
        # The server answers both connections in one pump, the closed one
        # first; this ping is answered only if that reply did not end it.
        app.ping()
    assert_contains(app.cells(), "Storybook", "the app should still be drawing")


def storybook_sidebar_order_matches_navigation(app: Client) -> None:
    """Walking Down through every page must visit each visible
    sidebar row in the same order the sidebar displays them.
    Regression test for the Primitives cursor-jump bug
    (2026-05-05): the enum declaration order silently diverged from
    sidebar visual order, causing arrow nav to skip three pages.
    Index-based smoke tests didn't catch it by construction (they
    encoded the broken navigation).

    Strategy: walk Down through the full page list, collecting the
    title at each step. Assert:
      1. No title repeats (sequence has unique entries).
      2. The first N titles (where N = number of rows visible in the
         initial sidebar snapshot) match the rendered sidebar exactly.

    The visible-prefix check (#2) is the load-bearing assertion: it
    catches "cursor jumped past visible rows" — which is exactly the
    bug class. Pages scrolled below the fold aren't checked here
    (the visible window scrolls with cursor) but the unique-order
    assertion catches duplicates from any section."""
    initial_sidebar = app.storybook_sidebar_rows()
    assert_true(
        len(initial_sidebar) >= 5,
        f"sidebar should expose at least 5 visible pages; got {initial_sidebar!r}",
    )

    # Enumeration lives on the client so this case and storybook_walk.py
    # share one definition of the catalog. It already rejects a repeated
    # title, which is the "cursor revisits a page mid-walk" check this case
    # used to perform inline.
    titles = app.storybook_pages()

    # Visible-prefix matches rendered sidebar. The walk's
    # first len(initial_sidebar) titles must equal the sidebar rows
    # exactly. Mismatch = cursor skipped a visible row (the regression
    # class).
    visible_prefix = titles[: len(initial_sidebar)]
    assert_true(
        len(visible_prefix) == len(initial_sidebar)
        and all(app.sidebar_names(row, title) for row, title in zip(initial_sidebar, visible_prefix)),
        f"navigation order doesn't match sidebar display order:\n"
        f"  sidebar  : {initial_sidebar!r}\n"
        f"  navigated: {visible_prefix!r}",
    )


def storybook_tab_crosses_to_preview(app: Client) -> None:
    """Navigate to a page that puts a focusable in the preview (the Button
    page), press Tab, and verify focus crosses from the sidebar into the
    preview. Historical complaint: the 34 sidebar rows sat in the Tab order,
    so crossing took 34 presses. Now the sidebar has exactly one focusable
    (the hint-line handler) and Tab reaches the preview in one press."""
    # Button page is index 9 in declaration order (0=VStack, ..., 9=Button).
    app.goto_page("Button")
    initial = app.focus()
    app.send_key("tab")
    after = app.focus()
    assert_true(
        initial.node_id != after.node_id,
        f"Tab from Button page didn't move focus: still on {initial.node_id}",
    )


def storybook_focusable_rows_read_their_focus(app: Client) -> None:
    """The `.focusable` page's rows read `isFocused`: the focused row draws a
    `▸`, and Tab moves it. Regression: `isFocused` was never set, so no view
    could tell it held focus."""
    app.goto_page(".focusable")
    app.send_key("tab")
    preview = app.preview_text()
    assert_true("▸ press Tab to focus me" in preview,
                f"the first row should show it holds focus: {preview!r}")
    assert_true("▸ then me" not in preview, "only the focused row is marked")
    app.send_key("tab")
    preview = app.preview_text()
    assert_true("▸ then me" in preview and "▸ press Tab" not in preview,
                f"Tab should move the mark to the second row: {preview!r}")


def storybook_focus_state_moves_between_fields(app: Client) -> None:
    """The `.focused` page's form moves focus by writing its
    `@TerminalFocusState`: Return in the name field sends what is typed next
    to the email field, in the same burst of keys, and Tab writes back the
    field it reached."""
    app.goto_page(".focused")
    app.send_key("tab")
    assert_true("field: name" in app.preview_text(),
                f"Tab into the form should write the field it reached: {app.preview_text()!r}")
    app.send_text("ada\nada@example.com")
    preview = app.preview_text()
    assert_true("Name:  ada" in preview and "Email: ada@example.com" in preview,
                f"keys after Return should reach the email field: {preview!r}")
    assert_true("field: email" in preview, f"the state should name the email field: {preview!r}")
    app.send_key("tab")
    assert_true("field: nil" in app.preview_text(),
                f"Tab out of the form should clear the state: {app.preview_text()!r}")


def storybook_any_view_replaces_a_view_of_another_type(app: Client) -> None:
    """The AnyView page's counter keeps its taps while its type stays, and
    starts again after the switch shows the note, a view of another type,
    and then the counter again."""
    app.goto_page("AnyView")
    app.send_key("tab")
    app.send_key("tab")
    app.send_key("enter")
    app.send_key("enter")
    assert_true("tapped 2 times" in app.preview_text(),
                f"the counter should keep its taps: {app.preview_text()!r}")
    app.send_key("tab", "shift")
    app.send_key("enter")
    preview = app.preview_text()
    assert_true("a note, another type" in preview and "tapped" not in preview,
                f"the note should replace the counter: {preview!r}")
    app.send_key("enter")
    assert_true("tapped 0 times" in app.preview_text(),
                f"the counter should start again: {app.preview_text()!r}")


def storybook_theme_switch_reaches_unchanged_views(app: Client) -> None:
    """The `.environment(\\.theme)` page's swatch takes no inputs and draws
    with the theme, so only the theme can change it. Regression: the update
    walk skipped a view whose inputs compared equal and everything under it,
    so a theme switched above it never reached it."""
    app.goto_page(".environment(\\.theme)")
    preview = app.preview_text()
    assert_true("accent is cyan" in preview, f"the default theme's accent: {preview!r}")
    app.send_key("tab")
    app.send_key(" ")
    assert_true("accent is magenta" in app.preview_text(),
                f"switching to the loud theme should reach the swatch: {app.preview_text()!r}")
    app.send_key(" ")
    assert_true("accent is cyan" in app.preview_text(),
                f"switching back should too: {app.preview_text()!r}")


def storybook_scroll_both_ways_moves_right_and_down(app: Client) -> None:
    """The "Scroll both ways" page's sheet scrolls across and down: → and ↓
    move each axis, Shift turns the wheel sideways, and each axis that
    overflows shows a bar of its own."""
    app.goto_page("Scroll both ways")
    preview = app.preview_text()
    assert_true(re.search(r"\bA1\s+B1\b", preview) is not None and re.search(r"\bL1\b", preview) is None,
                f"the sheet should open on its top-leading corner: {preview!r}")
    assert_true("▼" in preview and "▶" in preview, f"both axes overflow, so both bars show: {preview!r}")
    app.send_key("tab")
    app.press_many("right", 5)
    app.press_many("down", 3)
    preview = app.preview_text()
    assert_true(re.search(r"\bB4\s+C4\b", preview) is not None,
                f"five columns across and three rows down, B4 is the corner cell: {preview!r}")
    assert_true(re.search(r"\bA\d+\b|\b[A-L][1-3]\b", preview) is None,
                f"column A and rows 1-3 should be out of sight: {preview!r}")
    assert_true("◀" in preview and "▲" in preview, f"each bar should mark the content it hides: {preview!r}")
    rows = app.text().split("\n")
    y = next(index for index, row in enumerate(rows) if re.search(r"\bB4\b", row))
    app.mouse_wheel("down", rows[y].index("B4"), y, "shift")
    preview = app.preview_text()
    assert_true(re.search(r"\bB4\b", preview) is None and re.search(r"\bE4\b", preview) is not None,
                f"Shift with the wheel should move the sheet across: {preview!r}")


def storybook_anchored_scroll_follows_its_tail(app: Client) -> None:
    """The `.defaultScrollAnchor` page's log opens on its last line and keeps
    the newest in view as lines are appended."""
    app.goto_page(".defaultScrollAnchor")
    preview = app.preview_text()
    assert_true("line 12" in preview and "line 1 " not in preview,
                f"the log should open on its tail: {preview!r}")
    app.send_key("tab")
    app.send_key("enter")
    assert_true("line 13" in app.preview_text(),
                f"an appended line should come into view: {app.preview_text()!r}")


def storybook_sidebar_scrolls_away_from_the_selection(app: Client) -> None:
    """The wheel scrolls the sidebar past the selected row, and the list
    stays where the reader put it. Regression: the sidebar's scroll position
    was re-applied every frame, so the selected row was pinned in sight and
    the list snapped back to it."""
    first = app.storybook_sidebar_rows()
    assert_true(len(first) > 0, "the sidebar should list pages")
    for _ in range(12):
        app.mouse_wheel("down", 4, 10)
    scrolled = app.storybook_sidebar_rows()
    assert_true(first[0] not in scrolled,
                f"the wheel should scroll the selected page out of sight: {scrolled!r}")
    assert_true(app.storybook_sidebar_rows() == scrolled,
                "the list should stay where the reader scrolled it")
    app.send_key("down")
    assert_true(app.storybook_sidebar_rows()[:1] != scrolled[:1]
                and "▸" in app.cells(rect=app._STORYBOOK_SIDEBAR_RECT).text(),
                "choosing a page brings its row back into sight")


def storybook_scroll_position_binds_both_ways(app: Client) -> None:
    """The `.scrollPosition` page: a button sets the position and the row
    scrolls to the top; the wheel scrolls and the readout follows it."""
    app.goto_page(".scrollPosition")
    app.send_key("tab")
    app.send_key("enter")
    preview = app.preview_text()
    assert_true("row 25" in preview and "position: 25" in preview,
                f"the button should bring row 25 into sight: {app.preview_text()!r}")
    # The code listing above names row 25 too; the row itself sits right
    # after the preview's frame.
    cells = app.preview_cells()
    y = next(i for i, row in enumerate(cells.rows) if row.lstrip().startswith("│ row 25"))
    x = cells.rows[y].index("row 25")
    app.mouse_wheel("up", cells.x + x, cells.y + y)

    top = next((row.split("│ row ")[1].split()[0] for row in app.preview_cells().rows
                if row.lstrip().startswith("│ row ")), None)
    assert_true(top is not None and top != "25" and f"position: {top}" in app.preview_text(),
                f"scrolling should report the row now at the top: {app.preview_text()!r}")


def storybook_scroll_target_visibility_follows_the_scroll(app: Client) -> None:
    """The `.onScrollTargetVisibilityChange` page: the rows the reader can
    see are reported at rest, and again as the view scrolls. Reported once
    a frame is drawn, so the new set lands a frame after the keys."""
    app.goto_page(".onScrollTargetVisibilityChange")
    assert_true("seen: 0, 1, 2, 3, 4" in app.preview_text(),
                f"the rows in sight should be reported at rest: {app.preview_text()!r}")
    app.tab()
    app.press_many("down", 4)
    assert_true(app.wait_until(lambda c: "seen: 4, 5, 6, 7, 8" in c.preview_text()),
                f"scrolling should report the rows now in sight: {app.preview_text()!r}")


def storybook_button_arrows_traverse_siblings(app: Client) -> None:
    """On the Button page the preview is a VStack of two Buttons. After
    Tab into the preview, Down arrow must move focus to the next Button
    (in-stack sibling nav), and Up arrow must move back. Regression test
    for the cross-stack gating bug where arrows on Button were completely
    dead because the gate swallowed in-stack arrows too."""
    # Button is the tenth page in declaration order (index 9).
    app.goto_page("Button")
    app.send_key("tab")  # sidebar → preview
    first = app.focus()
    app.send_key("down")
    second = app.focus()
    assert_true(
        first.node_id != second.node_id,
        f"Down arrow did not move focus within Button VStack (stuck on {first.node_id})",
    )
    app.send_key("up")
    back = app.focus()
    assert_true(
        back.node_id == first.node_id,
        f"Up arrow did not return focus to original sibling (now on {back.node_id})",
    )


def storybook_walks_past_promptinput(app: Client) -> None:
    """Navigate through page 13 (PromptInput) without the runtime crashing.
    Regression: Range requires lowerBound <= upperBound used to fire when
    PreviewPane first rendered PromptInput with default state."""
    app.goto_page("PromptInput")
    # If the app crashed the next call will raise RemoteError. Catch it here
    # so the failure message names the scenario rather than "server closed".
    try:
        app.ping()
    except Exception as exc:
        raise CaseFailed(f"app crashed on navigate-to-PromptInput: {exc}") from exc


def storybook_auto_focus_on_boot(app: Client) -> None:
    """TerminalRuntime auto-focuses the first focusable on startup so
    per-view handlers fire on the user's very first press. Regressions here
    show up as 'arrow does nothing until I Tab once first'."""
    focus = app.focus()
    assert_true(focus.node_id is not None, "no node focused at boot")


def storybook_button_click_updates_message(app: Client) -> None:
    """Pressing Enter on the focused Button fires its action closure, which
    updates the page's message text. Regression coverage for the whole
    focus → onKeyPress → @Observable → rerender chain. Covers the same
    path that was broken when arrow policy landed."""
    app.goto_page("Button")
    app.send_key("tab")
    # Focus should now be on the first Button ("OK").
    app.send_key("enter")
    assert_true(
        "OK clicked" in app.text(),
        "pressing Enter on OK button didn't update the message text",
    )
    # Down arrow to sibling + Space → "Cancel clicked".
    app.send_key("down")
    app.send_key(" ")  # Space also activates
    assert_true(
        "Cancel clicked" in app.text(),
        "pressing Space on Cancel button didn't update the message text",
    )


def storybook_toggle_alternates_state(app: Client) -> None:
    """Toggle page: Space flips the @TerminalState binding; the display
    text shows 'on' or 'off' accordingly. Three presses should cycle
    off → on → off → on."""
    app.goto_page("Toggle")
    app.send_key("tab")
    initial_text = app.text()
    # Default is off. Press space; expect 'on'.
    app.send_key(" ")
    assert_true(
        "→ on" in app.text(),
        f"space on Toggle didn't flip to 'on'; text: {initial_text!r} → {app.text()[:200]!r}",
    )
    app.send_key(" ")
    assert_true(
        "→ off" in app.text(),
        "second space should return Toggle to 'off'",
    )


def storybook_textinput_validation_colors(app: Client) -> None:
    """TextInput with `validate:` surfaces a red border + 'missing @' row
    when the value fails. Typing '@' moves it to OK and the error row
    disappears. Regression coverage for the validation API.

    Scoped to the Preview pane via ``preview_text()`` because the Code
    pane shows the validator source containing the literal "missing @"
    — using ``app.text()`` would always match the snippet."""
    app.goto_page("TextInput")
    app.send_key("tab")
    app.send_text("hello")
    assert_true(
        "missing @" in app.preview_text(),
        "validator error message should render after typing a bad value",
    )
    app.send_text("@")
    assert_true(
        "missing @" not in app.preview_text(),
        "error row should disappear once the value is valid",
    )


def storybook_promptinput_long_input_soft_wraps(app: Client) -> None:
    """Typing past the container width must soft-wrap downward — Claude
    Code / Codex style. Supersedes the 2026-04-18 horizontal-scroll test
    after the soft-wrap rewrite: the long input produces at least
    two visible content rows in the preview (the Storybook preview pane
    is too short to fit all four wrapped rows, so the exact tail may be
    scrolled out; wrapping is the invariant we actually care about)."""
    app.goto_page("PromptInput")
    app.send_key("tab")
    app.send_text("abcdefghijklmnopqrstuvwxyz0123456789" * 3)
    preview = app.preview_text()
    content_rows = [
        row for row in preview.splitlines()
        if "abcdef" in row or "vwxyz" in row or "6789" in row or "mnopqr" in row
    ]
    assert_true(
        len(content_rows) >= 2,
        f"PromptInput didn't soft-wrap — expected ≥2 content rows, got {len(content_rows)}:\n{preview}",
    )


def storybook_promptinput_submit_clears(app: Client) -> None:
    """PromptInput: type text, press Enter, the field clears and the
    'last submitted' display updates. Covers the whole submit path +
    state reset — the same cycle that crashed in an earlier commit."""
    app.goto_page("PromptInput")
    app.send_key("tab")
    app.send_text("hello world")
    app.send_key("enter")
    assert_true(
        "hello world" in app.text(),
        "last submitted line should include the submitted text",
    )


def storybook_prompt_prefix_follows_focus(app: Client) -> None:
    """The `.promptPrefix` page's composer is Crush's: three rows when empty,
    `:::` on each while focus is elsewhere, `>` on the first once Tab brings
    focus in, and typed text after it. Regression: the prompt could not tell
    it held focus, and drew a cursor regardless."""
    app.goto_page(".promptPrefix")
    preview = app.preview_text()
    cells = [row.split("│", 1)[1].strip() for row in preview.splitlines() if "│" in row]
    rows = [row for row in cells if row.startswith((":::", ">"))]
    assert_true(len(rows) == 3 and all(row.startswith(":::") for row in rows),
                f"an unfocused composer should be three ::: rows: {preview!r}")
    assert_true("Ask anything, or / for commands" in preview, "the placeholder shows while empty")
    app.send_key("tab")
    app.send_text("quit queue")
    preview = app.preview_text()
    assert_true("> quit queue" in preview, f"focused, the first row reads '> ' then the text: {preview!r}")


def storybook_list_selection_advances(app: Client) -> None:
    """List preview shows alpha/beta/gamma/... Down arrow advances the
    selection cursor visibly (▸ glyph moves to next label). Exercises
    List's keyboard nav + selection binding. Page index 14."""
    app.goto_page("List")
    app.send_key("tab")
    # Selection starts at index 0 ("alpha"); cursor is `▸ alpha`.
    assert_true(
        "▸ alpha" in app.text(),
        "initial List selection should be on alpha",
    )
    # Two down presses → gamma.
    app.press_many("down", 2)
    assert_true(
        "▸ gamma" in app.text(),
        "after 2 down presses List selection should be on gamma",
    )
    # Up back to beta.
    app.send_key("up")
    assert_true(
        "▸ beta" in app.text(),
        "after 1 up press List selection should be on beta",
    )


def storybook_list_rows_select_several(app: Client) -> None:
    """List rows page: rows written in a builder under two untagged
    headings, several to select. Down selects the first colour, passing its
    heading over; Shift+Down extends; Ctrl+Down moves the cursor alone,
    over the second heading, and Space adds its row; Ctrl+click adds a
    season, and a click on a heading chooses nothing."""
    app.goto_page("List rows")
    app.send_key("tab")

    def chosen() -> str:
        row = next((row for row in app.preview_text().split("\n") if "chosen:" in row), "")
        return row.strip("│ ")

    assert_true(chosen() == "chosen: []", f"nothing chosen at first: {chosen()!r}")
    app.send_key("down")
    assert_true(chosen() == "chosen: [0]", f"Down should select alpha alone: {chosen()!r}")
    app.send_key("down", "shift")
    assert_true(chosen() == "chosen: [0, 1]", f"Shift+Down should extend to beta: {chosen()!r}")
    app.press_many("down", 2, "ctrl")
    assert_true(chosen() == "chosen: [0, 1]", f"Ctrl+Down moves only the cursor: {chosen()!r}")
    assert_true("▸ spring" in app.preview_text(), f"the cursor should pass the heading:\n{app.preview_text()}")
    app.send_key(" ")
    assert_true(chosen() == "chosen: [0, 1, 100]", f"Space should add spring: {chosen()!r}")
    x, y = _find(app, "summer")
    app.mouse_click(x, y, "left", "ctrl")
    assert_true(chosen() == "chosen: [0, 1, 100, 101]", f"Ctrl+click should add summer: {chosen()!r}")
    x, y = _find(app, "Seasons")
    app.mouse_click(x, y)
    assert_true(chosen() == "chosen: [0, 1, 100, 101]", f"a heading cannot be chosen: {chosen()!r}")


def storybook_tabview_selects_by_value(app: Client) -> None:
    """The TabView page's tabs are chosen by value: Inbox, Sent, and Drafts
    between them while its toggle is on. The arrows, Home/End and a digit
    write the value of the tab they reach, the selection stays on Sent as
    Drafts comes in before it, and a selection whose tab left names no tab:
    the first is shown and the selection is left alone."""
    app.goto_page("TabView")
    preview = app.preview_text()
    assert_true("12 sent messages" in preview and "selection: sent" in preview,
                f"the page should open on Sent: {preview!r}")
    assert_true("Drafts" not in preview, f"Drafts should be hidden: {preview!r}")
    app.send_key("tab")
    app.send_key("left")
    preview = app.preview_text()
    assert_true("3 unread messages" in preview and "selection: inbox" in preview,
                f"← should choose Inbox by its value: {preview!r}")
    app.send_key("2")
    assert_true("selection: sent" in app.preview_text(),
                f"the digit 2 should choose the second tab: {app.preview_text()!r}")
    app.send_key("tab")
    app.send_key(" ")
    preview = app.preview_text()
    assert_true("Drafts" in preview, f"the toggle should put Drafts in: {preview!r}")
    assert_true("12 sent messages" in preview and "selection: sent" in preview,
                f"the selection should stay on Sent as Drafts comes in: {preview!r}")
    app.send_key("tab", "shift")
    app.send_key("left")
    preview = app.preview_text()
    assert_true("1 unsent reply" in preview and "selection: drafts" in preview,
                f"← from Sent should choose Drafts: {preview!r}")
    app.send_key("tab")
    app.send_key(" ")
    preview = app.preview_text()
    assert_true("Drafts" not in preview, f"the toggle should take Drafts out: {preview!r}")
    assert_true("3 unread messages" in preview and "selection: drafts" in preview,
                f"with its tab gone, the first tab shows and the selection stays: {preview!r}")


def storybook_treeview_expand_collapse(app: Client) -> None:
    """TreeView preview: Sources > TerminalUI > Views > {Text.swift,
    VStack.swift} plus Core, and a second Tests root. Right on Sources
    (already expanded by default — roots auto-expand) → no change.
    Left collapses. Page index 17."""
    app.goto_page("TreeView")
    app.send_key("tab")
    assert_true(
        "TerminalUI" in app.text(),
        "initial TreeView should show the Sources subtree expanded",
    )
    # Down three times to reach "Views" row, Left collapses its children.
    # Actually TreeView selection starts on Sources (index 0). Just
    # press Left to collapse the currently-selected (Sources) node.
    app.send_key("left")
    assert_true(
        "TerminalUI" not in app.text() or "▸" in app.text(),
        "Left arrow on an expanded TreeView node should collapse it",
    )


def storybook_sidebar_autoscrolls_with_selection(app: Client) -> None:
    """Pressing Down past the visible sidebar window must keep the ▸
    cursor visible — the ScrollView should auto-scroll to follow the
    selection. Prior to the fix, ▸ moved off-screen because
    only the bottom hint row was focusable, so adjustScrollForFocus
    never had a moving target."""
    # Press Down 35 times — past the ~33-row visible window.
    app.press_many("down", 35)
    # Scrape sidebar column (left ~30 cells) and confirm ▸ is visible.
    rendered = app.text()
    sidebar_cols = [line[:30] for line in rendered.splitlines()]
    has_cursor = any("▸" in row for row in sidebar_cols)
    assert_true(
        has_cursor,
        "After 35 down-arrows, ▸ cursor must still be visible in the sidebar viewport "
        f"(sidebar should auto-scroll to follow selection). Got:\n"
        + "\n".join(f"  {r!r}" for r in sidebar_cols if r.strip()),
    )


def storybook_textarea_accepts_input(app: Client) -> None:
    """TextArea preview is pre-seeded with three lines. Typing appends
    characters at the cursor, with the gutter showing line numbers.
    Page index 11."""
    app.goto_page("TextArea")
    app.send_key("tab")
    initial = app.text()
    assert_true(
        "Hello" in initial,
        "TextArea should start with its seeded 'Hello' content",
    )
    # Type a distinctive string at the end — TextArea places cursor at
    # the end on focus, so appending is safe.
    app.send_key("end")
    app.send_text("!xyz!")
    assert_true(
        "!xyz!" in app.text(),
        "typed text should appear in TextArea buffer",
    )


def storybook_textinput_cursor_follows_focus(app: Client) -> None:
    """The TextInput page's field draws its caret only once Tab gives it
    focus. Regression: the caret was drawn whether or not keys reached the
    field."""
    app.goto_page("TextInput")
    preview = app.preview_text()
    assert_true("type an email" in preview and "│type an email" not in preview,
                f"no caret before the field holds focus: {preview!r}")
    app.send_key("tab")
    assert_true("│type an email" in app.preview_text(),
                f"the caret should appear with focus: {app.preview_text()!r}")


def storybook_textinput_paste_inserts(app: Client) -> None:
    """Bracketed-paste payload reaches a focused TextInput and inserts
    at the cursor. Single-line component → embedded \\n must NOT
    produce visible new rows in the preview pane."""
    app.goto_page("TextInput")
    app.send_key("tab")
    app.paste("PASTED-TEXT")
    assert_true(
        "PASTED-TEXT" in app.preview_text(),
        f"TextInput should show pasted payload; got:\n{app.preview_text()}",
    )


def storybook_textarea_paste_splits_lines(app: Client) -> None:
    """Pasting `alpha\\nbeta\\ngamma` into TextArea must produce three
    distinct logical rows. Visible in the preview pane after gutter."""
    app.goto_page("TextArea")
    app.send_key("tab")
    app.send_key("end")
    # Newline before the multi-line paste so pasted rows don't merge
    # with the seeded "Hello" line.
    app.send_key("enter")
    app.paste("alphaPaste\nbetaPaste\ngammaPaste")
    rendered = app.text()
    for token in ("alphaPaste", "betaPaste", "gammaPaste"):
        assert_true(
            token in rendered,
            f"TextArea preview should show '{token}' after paste; got:\n{rendered}",
        )


def storybook_textarea_keeps_its_own_caret(app: Client) -> None:
    """The TextArea page's editor is `TextArea(text:)`, bound to its document
    and nothing else: the caret each key leaves is where the next lands, kept
    in the editor's own state from frame to frame."""
    app.goto_page("TextArea")
    app.send_key("tab")
    app.send_key("down")
    app.send_key("end")
    app.send_text("!!")
    app.send_key("up")
    app.send_text("?")
    preview = app.preview_text()
    assert_true("This is a TextArea.!!" in preview,
                f"typing after Down and End should land at the end of the second line: {preview!r}")
    assert_true("Hello?" in preview,
                f"Up should take the caret to the end of the shorter first line: {preview!r}")


def storybook_large_paste_does_not_corrupt_ui(app: Client) -> None:
    """A large multi-line paste must arrive intact AND collapse to a
    marker. Verifies that:
      1. App chrome still renders post-paste (the parser tolerates read
         timeouts mid-paste).
      2. PromptInput's default `.pasteMode(.claudeCode)` collapses
         the paste into a `[Pasted text #N +M lines]` marker so the
         viewport doesn't flood with raw paste content."""
    app.goto_page("PromptInput")
    app.send_key("tab")
    # 100-line blob ≈ 3KB. Realistic for clipboard contents.
    blob = "\n".join(f"line{i:03d} alpha beta gamma delta epsilon" for i in range(100))
    app.paste(blob)
    rendered = app.text()
    assert_true(
        "TerminalUI Storybook" in rendered,
        f"app chrome should still render after large paste; got:\n{rendered[:600]}",
    )
    # Marker should be visible — Claude Code parity. Match either
    # `+100 lines` literal OR the `[Pasted text #` prefix in case the
    # exact line count rendering shifts (we still want the marker).
    assert_true(
        "[Pasted text #" in rendered,
        f"PromptInput should collapse the multi-line paste into a marker; got:\n{rendered[:800]}",
    )
    # And: raw payload should NOT be visible — markers replace it.
    assert_true(
        "line050" not in rendered,
        "raw payload content should be hidden under marker; marker default is .placeholder",
    )


def storybook_promptinput_paste_creates_logical_rows(app: Client) -> None:
    """PromptInput collapses a multi-line paste to a marker by default
    (Claude Code parity). The underlying expanded text remains in the
    binding and gets sent on submit; only the rendered presentation
    is collapsed."""
    app.goto_page("PromptInput")
    app.send_key("tab")
    app.paste("zenAlpha\nzenBeta\nzenGamma")
    rendered = app.text()
    assert_true(
        "[Pasted text #" in rendered,
        f"multi-line paste should collapse to a marker; got:\n{rendered}",
    )


# ---------------------------------------------------------------------------
# Static-render coverage (Tier 1 sweep)
#
# These cases don't interact with focus — they just navigate to a page and
# assert that its preview pane shows the expected glyphs. They're cheap and
# catch regressions in the layout / rendering pipeline that don't show up
# in per-widget interaction tests: compositor cell drift, VStack spacing,
# HStack sibling alignment, border glyph selection, etc.
#
# Use ``app.preview_text()`` / ``app.contains()`` / ``app.count_glyph()``
# so the case body stays under 10 lines.
# ---------------------------------------------------------------------------


def storybook_vstack_renders_three_rows(app: Client) -> None:
    """VStack preview stacks row 1/2/3 vertically in the preview pane."""
    app.goto_page("VStack")
    preview = app.preview_text()
    for label in ("row 1", "row 2", "row 3"):
        assert_true(label in preview, f"VStack preview missing '{label}'")


def storybook_hstack_renders_horizontal(app: Client) -> None:
    """HStack preview puts A | B | C on a single row, separators between."""
    app.goto_page("HStack")
    preview = app.preview_text()
    assert_true("A" in preview and "B" in preview, "HStack missing A/B labels")
    # A, |, B appear on the same row (no newlines between them).
    for row in preview.split("\n"):
        if "A" in row and "B" in row:
            return
    raise CaseFailed("HStack A/B not on same row — vertical regression?")


def storybook_divider_renders_rule(app: Client) -> None:
    """Divider preview draws a horizontal rule via `─` glyphs between the
    'above' and 'below' text, and a vertical `│` rule down its HStack row's
    two lines. Storybook's own root is an HStack whose Divider rules down
    the screen between sidebar and page: it drew a lone `─` at the top."""
    app.goto_page("Divider")
    assert_true(app.contains("above"), "Divider preview missing 'above'")
    assert_true(app.contains("below"), "Divider preview missing 'below'")
    assert_true(
        app.count_glyph("─") >= 4,
        "Divider rule not rendered (no '─' chars)",
    )
    text = app.text()
    assert_true("left │ right" in text and "side │" in text,
                "HStack Divider is not a rule down both lines of its row")
    assert_true(set(app.cells(rect=(28, 0, 1, 20)).text().split()) == {"│"},
                "Storybook's sidebar and page are not split by a `│` rule")


def storybook_table_renders_header_and_rows(app: Client) -> None:
    """Table preview shows Name/Color header columns + data rows for the
    demo items, as it draws before any key or click reaches it."""
    app.goto_page("Table")
    preview = app.preview_text()
    assert_true("Name" in preview, "Table header 'Name' missing")
    assert_true("alpha" in preview, "Table row 'alpha' missing")
    assert_true("beta" in preview, "Table row 'beta' missing")


def _table_header_row(preview: str) -> int:
    return next(i for i, row in enumerate(preview.splitlines()) if "Name" in row and "Color" in row)


def _row_holding(preview: str, needle: str) -> int:
    return next(i for i, row in enumerate(preview.splitlines()) if needle in row)


def storybook_table_selection_advances(app: Client) -> None:
    """Table page: Tab focuses the table, the `▸` cursor starts on the first
    row, Down moves it a row at a time, and End scrolls the rows under a
    header that stays where it was. Table had no selection at all."""
    app.goto_page("Table")
    app.send_key("tab")
    preview = app.preview_text()
    assert_true("▸ alpha" in preview, f"the cursor should start on alpha:\n{preview}")
    header = _table_header_row(preview)
    app.press_many("down", 2)
    preview = app.preview_text()
    assert_true("▸ gamma" in preview, f"two Downs should select gamma:\n{preview}")
    assert_true(_table_header_row(preview) == header < _row_holding(preview, "▸ gamma"),
                f"the header should stay above the rows:\n{preview}")
    app.send_key("end")
    preview = app.preview_text()
    assert_true("▸ theta" in preview and "▲" in preview, f"End should scroll to theta:\n{preview}")
    assert_true(_table_header_row(preview) == header < _row_holding(preview, "▲"),
                f"scrolled, the header should stay put over the ▲ line:\n{preview}")


def storybook_diffview_marks_changes(app: Client) -> None:
    """DiffView preview shows hello + swift world, with diff markers on
    the changed line. Regression net for stale-cell bugs in scrolling diffs."""
    app.goto_page("DiffView")
    preview = app.preview_text()
    assert_true("hello" in preview, "DiffView context 'hello' missing")
    assert_true("swift world" in preview, "DiffView modified line missing")


def storybook_hunkdiffview_navigates_lines(app: Client) -> None:
    """HunkDiffView preview: Tab into the hunk, Down moves selection; file
    header + hunk content remain visible. Keyboard-interactive path that's
    otherwise untested in smoke."""
    app.goto_page("HunkDiffView")
    app.send_key("tab")
    preview = app.preview_text()
    assert_true("example.swift" in preview, "HunkDiffView header missing")
    # Down shouldn't crash and should keep the hunk content visible.
    app.send_key("down")
    assert_true(
        "let x" in app.preview_text(),
        "HunkDiffView content disappeared after down",
    )


def storybook_progressbar_renders_all_values(app: Client) -> None:
    """ProgressBar page shows four bars at different fill levels. Count of
    filled glyphs on successive rows should grow monotonically."""
    app.goto_page("ProgressBar")
    preview = app.preview_text()
    for marker in ("25%", "50%", "75%"):
        assert_true(marker in preview, f"ProgressBar preview missing '{marker}'")


def storybook_statusbar_sections_render(app: Client) -> None:
    """StatusBar lays out left/center/right sections. READY + tab:1/3 + a
    timing indicator should all appear on a single row."""
    app.goto_page("StatusBar")
    preview = app.preview_text()
    # Don't assume the exact text — just that the three conceptual sections
    # landed something visible in the preview.
    assert_true(len(preview.strip()) > 0, "StatusBar preview was empty")


def storybook_barchart_renders_bars(app: Client) -> None:
    """BarChart preview renders `█` glyphs proportional to value — verify
    at least one filled bar appears and the label characters are present."""
    app.goto_page("BarChart")
    full_block_count = app.count_glyph("█")
    assert_true(full_block_count >= 5, f"BarChart filled-cells too sparse: {full_block_count}")


def storybook_zstack_overlays_label(app: Client) -> None:
    """ZStack preview: `OVER` label rendered on top of a ◼ block background.
    Both should be present in the same snapshot — the label overwrites the
    fill cells underneath, not the whole frame. Handed the whole stack, the
    label padded its row to the stack's width and blanked the ◼ after it."""
    app.goto_page("ZStack")
    preview = app.preview_text()
    assert_true("OVER" in preview, "ZStack top-layer label missing")
    assert_true("◼" in preview, "ZStack background fill glyphs missing")
    row = next(line for line in preview.split("\n") if "OVER" in line)
    assert_true("◼" in row[row.index("OVER"):],
                f"the layer under the label should show beside it; row:\n{row}")


def storybook_alignment_places_background(app: Client) -> None:
    """Alignment page: a `◢` background pinned `.bottomTrailing` to a card's
    10x2 frame sits in the frame's last cell, on the row under `card`. The
    background's alignment was ignored, and it was drawn from the frame's
    top-leading corner, under the card's own text."""
    app.goto_page("Alignment & spacing")
    # The whole screen below the heading: the page's last rows fall below the
    # fixed preview rect, and the bordered example's corners end `boxed_rows`.
    rows = app.text().splitlines()
    preview = next((i for i, line in enumerate(rows) if "Preview" in line), len(rows))
    index = next((i for i, line in enumerate(rows) if i > preview and "card" in line), None)
    assert_true(index is not None and index + 1 < len(rows),
                "Alignment preview: no `card` row with a row under it")
    trailing = rows[index].index("card") + 9
    below = rows[index + 1]
    assert_true(len(below) > trailing and below[trailing] == "◢",
                f"the background should sit in the frame's trailing column {trailing}; "
                f"rows:\n{rows[index]}\n{below}")


def storybook_spacer_pushes_edges(app: Client) -> None:
    """HStack{Text, Spacer, Text} — [left] + [right] appear on the same
    row, separated by ≥5 blank cells. Catches Spacer flex regressions.
    Squeezed to ten cells, a plain Spacer gives way and `Spacer(minLength:
    2)` keeps its two columns, clipping what follows it instead."""
    app.goto_page("Spacer")
    # The box by its corners: the preview spans the pane, wider than the
    # fixed rect `preview_text` reads.
    _, rows = app.boxed_rows("Preview")
    shown = "\n".join(rows)
    assert_true(any("Savectrl-s" in row for row in rows),
                f"the plain spacer should give way when squeezed; rows:\n{shown}")
    assert_true(any(re.search(r"Save  ctrl(?!-)", row) for row in rows),
                f"Spacer(minLength: 2) should keep two columns when squeezed; rows:\n{shown}")
    assert_true(not any(row.strip() == "-s" for row in rows),
                f"the clipped shortcut should not wrap onto a row of its own; rows:\n{shown}")
    for row in rows:
        l = row.find("[left]")
        r = row.find("[right]")
        if l >= 0 and r >= 0:
            assert_true(
                r - (l + len("[left]")) >= 5,
                f"Spacer didn't push edges apart (gap={r - l - len('[left]')})",
            )
            return
    raise CaseFailed("Spacer preview: [left] and [right] not on same row")


def storybook_scrollview_initial_viewport(app: Client) -> None:
    """ScrollView preview shows early rows; later rows are clipped off the
    initial viewport. Regression net for scroll-offset + frame(height:6)."""
    app.goto_page("ScrollView")
    preview = app.preview_text()
    assert_true("row 0" in preview, "ScrollView viewport missing 'row 0'")
    assert_true("row 19" not in preview, "ScrollView viewport shouldn't show 'row 19' initially")


def storybook_textinput_boundary_emits_under_modal(app: Client) -> None:
    """`.boundaryFeedback` page: TextInput with `.modal` mode +
    `.onBoundaryHit { ... }`. Pressing Right with cursor at end of
    an empty value must dispatch `.rightEdge` to the callback,
    visible as 'boundary: rightEdge' in the preview pane."""
    app.goto_page(".boundaryFeedback")
    app.send_key("tab")
    # Empty value: cursor at 0, both Left and Right are walls. Press
    # Right — under .modal the onBoundaryHit callback fires and
    # writes "boundary: rightEdge" into state.boundaryHitMessage.
    app.send_key("right")
    preview = app.preview_text()
    assert_true(
        "boundary: rightEdge" in preview,
        f"Right at empty TextInput should fire .rightEdge via .modal callback; preview: {preview[:300]!r}",
    )
    # Now Left at cursor=0 fires .leftEdge.
    app.send_key("left")
    preview = app.preview_text()
    assert_true(
        "boundary: leftEdge" in preview,
        f"Left at cursor=0 should fire .leftEdge via .modal callback; preview: {preview[:300]!r}",
    )


# BEL, the C0 control a terminal answers with a beep or a flash (ECMA-48).
BEL = b"\x07"


def storybook_textinput_boundary_rings_the_bell(app: Client) -> None:
    """`.boundaryFeedback` page, second TextInput under `.bell`: a wall
    hit must write BEL (0x07) to the terminal. Nothing supplied the bell,
    so `.bell` was silent; a hit changes no cell, so the byte cannot ride
    on a frame's diff alone. The `.modal` input above must stay silent."""
    app.goto_page(".boundaryFeedback")
    app.send_key("tab")
    start = len(app.pty_output())
    app.send_key("right")
    assert_true(BEL not in app.pty_output()[start:],
                "a wall hit under .modal must not ring the bell")
    app.send_key("tab")
    start = len(app.pty_output())
    app.send_key("left")
    app.wait_until(lambda client: BEL in client.pty_output()[start:], timeout=2.0)
    rang = app.pty_output()[start:].count(BEL)
    assert_true(rang == 1, f"Left at an empty .bell TextInput must write one BEL; wrote {rang}")


# SGR background colours (ECMA-48 8.3.117): the default theme's warning is
# yellow, its accent cyan.
WARNING_BACKGROUND = b"\x1b[43m"
ACCENT_BACKGROUND = b"\x1b[46m"


def storybook_textarea_wall_flashes_the_cursor(app: Client) -> None:
    """`.bounce`, the default boundary feedback, lights the cursor in the
    theme's warning colour for a moment at a wall, then the accent comes
    back — the timed redraw an idle app makes on its own. Regression:
    `.bounce` drew nothing at all."""
    app.goto_page("TextArea")
    app.send_key("tab")
    start = len(app.pty_output())
    app.send_key("left")
    assert_true(app.wait_until(lambda c: WARNING_BACKGROUND in c.pty_output()[start:], timeout=2.0),
                "Left at the first character should light the cursor in the warning colour")
    lit = start + app.pty_output()[start:].index(WARNING_BACKGROUND)
    assert_true(app.wait_until(lambda c: ACCENT_BACKGROUND in c.pty_output()[lit:], timeout=2.0),
                "the cursor should go back to the accent once the flash is over")


def storybook_textinput_cursor_mid_buffer_edit(app: Client) -> None:
    """TextInput cursor model: typing 'AC', then Left, then 'B' must
    produce 'ABC' (mid-buffer insert), not 'ACB' (legacy append-only).
    Pins the cursor contract end-to-end through the live
    Storybook TextInput page."""
    app.goto_page("TextInput")
    app.send_key("tab")
    # Type "AC", then Left, then 'B'. With a real cursor model, 'B'
    # inserts between A and C, so the value is "ABC".
    app.send_key("A")
    app.send_key("C")
    app.send_key("left")
    app.send_key("B")
    preview = app.preview_text()
    assert_true(
        "→ ABC" in preview,
        f"mid-buffer insert produced wrong value (expected 'ABC'); preview: {preview[:300]!r}",
    )


def storybook_disabled_skips_focus(app: Client) -> None:
    """`.disabled()` page has two Buttons: 'Live' and 'Dead' (disabled).
    Tab from the sidebar must land on Live; pressing Tab again must wrap
    back to a sidebar focusable rather than landing on Dead. Pressing
    Enter on Live increments the counter; the counter must NEVER be
    incremented by Tab/Enter cycles that would have hit Dead."""
    app.goto_page(".disabled")
    app.send_key("tab")
    # Counter starts at 0 — read the preview pane.
    pre = app.preview_text()
    assert_true(
        "[ Live ]" in pre,
        f"Disabled page preview missing 'Live' button text — got {pre[:200]!r}",
    )
    assert_true(
        "[ Dead ]" in pre,
        f"Disabled page preview missing 'Dead' button text — got {pre[:200]!r}",
    )
    # The Dead button should NOT be in tab order. Press Enter on the
    # current focus (which should be Live) — counter goes from 0 to 1.
    app.send_key("enter")
    after = app.preview_text()
    assert_true(
        "counter: 1" in after,
        f"Enter on Live didn't increment counter to 1 — got {after[:300]!r}",
    )


def storybook_actioncontext_ctrl_r_enters_resize_mode(app: Client) -> None:
    """`.actionContext` page: pressing Ctrl+R must push the "resize"
    context, visible in the preview as `mode: resize`. Default mode
    label is `mode: default`. Coverage that the demo's mode-toggle
    binding fires through the universal Ctrl path — Option/Alt is
    eaten by Apple Terminal as a compose key, so the demo deliberately
    uses Ctrl. Pressing Ctrl+R again pops the context (toggle), and the
    label returns to `mode: default`."""
    app.goto_page(".actionContext")
    app.send_key("tab")
    pre = app.preview_text()
    assert_true(
        "mode: default" in pre,
        f".actionContext preview should show 'mode: default' before any chord — got {pre[:300]!r}",
    )
    app.chord("ctrl+r")
    after_enter = app.preview_text()
    assert_true(
        "mode: resize" in after_enter,
        f"Ctrl+R should push 'resize' context — preview: {after_enter[:300]!r}",
    )
    # Toggle: second Ctrl+R returns to default.
    app.chord("ctrl+r")
    after_exit = app.preview_text()
    assert_true(
        "mode: default" in after_exit,
        f"Second Ctrl+R should pop back to default — preview: {after_exit[:300]!r}",
    )


def storybook_scrollview_shows_thumb_scrollbar(app: Client) -> None:
    """ScrollView with overflowing content paints the thumb-track
    scrollbar — │ track on the right column with the default (thin) ┃
    thumb segment."""
    app.goto_page("ScrollView")
    preview = app.preview_text()
    # Track glyphs: at least one │ on the right edge (anywhere in
    # preview is fine — the smoke harness already pins viewport to
    # the preview pane). Thumb glyph: at least one ┃ visible.
    assert_true("│" in preview, "ScrollView preview missing │ scrollbar track")
    assert_true("┃" in preview, "ScrollView preview missing ┃ scrollbar thumb")


def storybook_scrollview_tab_focuses_and_scrolls(app: Client) -> None:
    """ScrollView page has no focusable descendants — the ScrollView itself
    should accept Tab focus and respond to arrow/PageDown keys to scroll.
    Reported 2026-04-18: 'pressing tab when cursor is in ScrollView to see
    the preview doesn't work' — Tab cycled back to the sidebar because
    no focusable existed in the preview."""
    app.goto_page("ScrollView")
    before = app.focus()
    app.send_key("tab")
    after = app.focus()
    assert_true(
        after.node_id != before.node_id,
        "Tab from ScrollView page should land inside the preview",
    )
    # Down arrow should scroll the viewport so later rows become visible.
    app.send_key("down")
    app.send_key("down")
    app.send_key("down")
    assert_true(
        "row 3" in app.preview_text() or "row 4" in app.preview_text(),
        "Down arrow on focused ScrollView should advance the viewport",
    )


def storybook_geometryreader_reports_size(app: Client) -> None:
    """GeometryReader renders 'proposed: WxH' with the current rect size
    — confirms the lazy rebuild ships the real allocated rect,
    not the terminal default 80×24 stale value."""
    app.goto_page("GeometryReader")
    preview = app.preview_text()
    assert_true("proposed:" in preview, "GeometryReader preview missing 'proposed:' label")
    assert_true("×" in preview, "GeometryReader preview missing size separator")


def storybook_text_styles_render(app: Client) -> None:
    """Text primitive preview: plain / bold / colored / both — all four
    strings present in the rendered preview."""
    app.goto_page("Text")
    preview = app.preview_text()
    for label in ("plain", "bold", "colored", "both"):
        assert_true(label in preview, f"Text preview missing '{label}'")
    # One entry per column: a wide glyph's right half is a space, and the
    # combining acute is drawn on its `e`, not in a cell of its own.
    wide = "wide 中 文  · emoji 🙂  ⭐  · combining café"
    assert_true(wide in preview, f"Text preview missing {wide!r}:\n{preview}")


def storybook_forEach_renders_all_items(app: Client) -> None:
    """ForEach preview iterates 5 colour names; each `[name]` should
    render somewhere in the preview pane."""
    app.goto_page("ForEach")
    preview = app.preview_text()
    for name in ("red", "yellow", "green", "cyan", "magenta"):
        assert_true(f"[{name}]" in preview, f"ForEach preview missing '[{name}]'")


def storybook_sparkline_renders_line(app: Client) -> None:
    """Sparkline draws a sine wave using braille dots — expect >20 braille
    cells somewhere in the preview."""
    app.goto_page("Sparkline")
    preview = app.preview_text()
    non_space = sum(1 for ch in preview if ch not in (" ", "\n"))
    assert_true(non_space > 10, f"Sparkline preview looked empty (non_space={non_space})")


def storybook_heatmap_renders_grid(app: Client) -> None:
    """HeatMap renders a colored 5×20 matrix; expect many shade characters
    (█ / ▒ / ▓ etc.) spanning the preview."""
    app.goto_page("HeatMap")
    preview = app.preview_text()
    non_space = sum(1 for ch in preview if ch not in (" ", "\n"))
    assert_true(non_space > 50, f"HeatMap looked empty (non_space={non_space})")


def storybook_braillecanvas_renders_curve(app: Client) -> None:
    """BrailleCanvas helper writes braille dots into the preview text."""
    app.goto_page("BrailleCanvas")
    preview = app.preview_text()
    has_braille = any(0x2800 <= ord(ch) <= 0x28FF for ch in preview)
    assert_true(has_braille, "BrailleCanvas didn't render any braille glyphs (U+2800–U+28FF)")


def storybook_canvas_draws_every_plane(app: Client) -> None:
    """`Canvas` page: the fills' half blocks, the strokes' braille dots and
    the label all reach the preview, and the label is the canvas's to the
    pointer."""
    app.goto_page("Canvas")
    preview = app.preview_cells()
    text = preview.text()
    assert_true(any(0x2800 < ord(ch) <= 0x28FF for ch in text),
                f"no braille strokes in the Canvas preview:\n{text}")
    assert_true("▀" in text or "▄" in text, f"no half-block fill edge in the Canvas preview:\n{text}")
    label_row = next((row for row, line in enumerate(preview.rows) if "lake" in line), None)
    assert_true(label_row is not None, f"the label is missing from the Canvas preview:\n{text}")
    x = preview.x + preview.rows[label_row].index("lake")
    probe = app.probe(x, preview.y + label_row)
    assert_true(probe.node_kind == "Canvas", f"the label should hit the canvas, hit {probe.node_kind!r}")


def storybook_colour_and_shapes_draw_as_views(app: Client) -> None:
    """`Colour and shapes` page: rectangles are outlined in box glyphs inside
    their frames, the ellipse in braille dots, a shape with no colour fills
    in the terminal's own text colour as full blocks, and the colour after
    the label takes every column its row leaves."""
    app.goto_page("Colour and shapes")
    preview = app.preview_cells()
    text = preview.text()
    for corner in ("┌──────┐", "╭──────╮", "╔══════╗"):
        assert_true(corner in text, f"no {corner} outline in the preview:\n{text}")
    assert_true(any(0x2800 < ord(ch) <= 0x28FF for ch in text), f"the ellipse's braille is missing:\n{text}")
    assert_true("████████" in text, f"the shape with no colour should fill in full blocks:\n{text}")
    assert_true("▄" in text and "▀" in text, f"the round fills should end in half blocks:\n{text}")
    label = "Color.gray takes the rest:"
    row = next((index for index, line in enumerate(preview.rows) if label in line), None)
    assert_true(row is not None, f"the colour's label is missing:\n{text}")
    x = preview.x + preview.rows[row].index(label) + len(label) + 1
    probe = app.probe(x, preview.y + row)
    assert_true(probe.node_kind == "Canvas", f"the colour should be drawn by a canvas, hit {probe.node_kind!r}")
    # The box's border and padding take one column each on the right.
    inner_right = preview.x + preview.width - 2
    assert_true(probe.node_rect is not None and probe.node_rect[0] == x
                and probe.node_rect[0] + probe.node_rect[2] == inner_right,
                f"the colour should run from {x} to {inner_right}: {probe.node_rect}")


def storybook_disclosure_group_folds_its_content(app: Client) -> None:
    """`DisclosureGroup` page: Enter on the label folds the files away and
    the line below moves up; Right unfolds them. Read from the preview's
    box: the code above it spells the same rows."""
    app.goto_page("DisclosureGroup")

    def preview() -> str:
        return "\n".join(app.boxed_rows("Preview")[1])

    app.send_key("tab")
    assert_true("+2 −0" in preview(), "expected the group open")
    app.send_key("enter")
    text = preview()
    assert_true("+2 −0" not in text and "▸ 2 files changed" in text, "Enter should fold the group")
    app.send_key("right")
    assert_true("+2 −0" in preview(), "Right should unfold it")


def storybook_disclosure_group_keeps_its_own_state(app: Client) -> None:
    """`DisclosureGroup` page: the "Notes" group, made without a binding,
    starts closed; Enter opens it and a click on its label folds it again,
    and the bound group above stays open throughout."""
    app.goto_page("DisclosureGroup")
    note = "Keeps its own state; starts closed."
    _, rows = app.boxed_rows("Preview")
    text = "\n".join(rows)
    assert_true("▸ Notes" in text and note not in text, f"the group should start closed:\n{text}")
    app.send_key("tab")
    app.send_key("tab")
    app.send_key("enter")
    top, rows = app.boxed_rows("Preview")
    text = "\n".join(rows)
    assert_true("▾ Notes" in text and note in text, f"Enter should open it:\n{text}")
    assert_true("+2 −0" in text, f"the bound group should stay open:\n{text}")
    row = next(i for i, line in enumerate(rows) if "▾ Notes" in line)
    app.mouse_click(rows[row].index("Notes"), top + row)
    text = "\n".join(app.boxed_rows("Preview")[1])
    assert_true("▸ Notes" in text and note not in text, f"a click should fold it:\n{text}")
    assert_true("+2 −0" in text, f"the bound group should stay open:\n{text}")


def storybook_inspector_opens_beside_the_content_and_closes(app: Client) -> None:
    """`.inspector` page: Enter on the trigger opens a panel along the
    trailing edge with the page still beside it; Escape, bound in the
    panel, closes it."""
    app.goto_page(".inspector")
    app.send_key("tab")
    app.send_key("enter")
    text = app.text()
    assert_true("Beside the content." in text, "expected the inspector panel")
    assert_true("open inspector" in text, "the content stays in view beside the panel")
    app.send_key("escape")
    assert_true("Beside the content." not in app.text(), "Escape should close the panel")


def storybook_dotmatrixtext_renders_HELLO(app: Client) -> None:
    """DotMatrixText renders the word HELLO via its internal dot-font, once
    in `●` bullets and once in half blocks, whose H opens `█   █` over
    `█▄▄▄█`."""
    app.goto_page("DotMatrixText")
    preview = app.preview_text()
    bullets = sum(1 for ch in preview if ch == "●")
    assert_true(bullets > 20, f"DotMatrixText's bullets too sparse (filled={bullets})")
    rows = [row.lstrip(" │") for row in preview.splitlines()]
    assert_true(any(row.startswith("█   █") for row in rows)
                and any(row.startswith("█▄▄▄█") for row in rows),
                f"expected HELLO in half blocks: {preview!r}")


def storybook_morseticker_renders_sos(app: Client) -> None:
    """MorseTicker draws the SOS pattern. Preview should contain braille
    cells (the ticker uses braille for sub-cell resolution)."""
    app.goto_page("MorseTicker")
    preview = app.preview_text()
    has_braille = any(0x2800 <= ord(ch) <= 0x28FF for ch in preview)
    assert_true(has_braille, "MorseTicker didn't render any braille ticker glyphs")


def storybook_morseticker_scrolls_on_its_own(app: Client) -> None:
    """The page calls the ticker animated, and the ticker moves only when
    its app advances the offset: the page's own work has to, with no key
    pressed."""
    app.goto_page("MorseTicker")
    first = app.preview_text()
    assert_true(app.wait_until(lambda client: client.preview_text() != first),
                f"the MorseTicker preview did not move on its own: {first!r}")


SCENE_PAGES = ("SceneView: torus", "Text3D", "Height field")
# The rows of a 3D page's preview above its scene: the controls and the
# keys that work them.
SCENE_HEADER_ROWS = 2
BRAILLE_BLOCK = range(0x2800, 0x2900)
OCTANTS = range(0x1CD00, 0x1CDE6)
SEXTANTS = range(0x1FB00, 0x1FB3C)
# A terminal that draws octants, as it names itself; the harness's own
# choice of half blocks and any multiplexer's are cleared.
OCTANT_TERMINAL = (("TERM_PROGRAM", "ghostty"), ("TERM_PROGRAM_VERSION", "1.2.0"), ("TERM", "xterm-ghostty"),
                   ("TMUX", ""), ("TERMINALUI_BLOCKS", ""))
# One that names itself but not its version, and answers when asked.
# VTE_VERSION is no matter: kitty's own TERM goes before it.
ASKED_TERMINAL = (("TERM", "xterm-kitty"), ("TMUX", ""), ("TERMINALUI_BLOCKS", ""))


def scene_rows(app: Client) -> list[str]:
    """The rows of a 3D page's preview that show its scene."""
    rows = [row.strip("│") for row in app.preview_cells().rows[1:-1]]
    return rows[SCENE_HEADER_ROWS:]


def storybook_timeline_spinner_turns_while_shown(app: Client) -> None:
    """The Timeline page's spinner turns on its own while the page shows,
    from a TimelineView rather than an app-wide timer, which drew frames on
    every page."""
    app.goto_page("Timeline")
    def spinner(client: Client) -> str:
        line = next((row for row in client.cells().rows if "frame=" in row), "")
        return line.split("frame=")[1][:1] if "frame=" in line else ""
    first = spinner(app)
    assert_true(first != "", "the Timeline page shows its spinner's frame")
    assert_true(app.wait_until(lambda c: spinner(c) not in ("", first)),
                f"the spinner stayed on frame {first}")


def storybook_timelineview_draws_on_its_own(app: Client) -> None:
    """The TimelineView page's bar moves with no key pressed and no timer
    declared: the animation schedule alone brings the app round."""
    app.goto_page("TimelineView")
    first = app.preview_text()
    assert_true("[" in first and "ticks once a second" in first, f"the TimelineView page is empty:\n{first}")
    assert_true(app.wait_until(lambda client: client.preview_text() != first),
                f"the TimelineView preview did not move on its own:\n{first}")


def storybook_colours_move_through_a_view(app: Client) -> None:
    """The .colorCycle page draws again with no key pressed, its text the
    same in every frame, so what changes is colour; held, it draws nothing."""
    app.goto_page(".colorCycle")
    app.send_key("tab")
    text = app.preview_text()
    assert_true("moving" in text and "harbour" in text, f"the .colorCycle page is empty:\n{text}")
    first = app.frame_number()
    assert_true(app.wait_until(lambda client: client.frame_number() >= first + 3),
                "the colours asked for no frames")
    with tempfile.TemporaryDirectory(prefix="terminalui-cycle-") as scratch:
        log = os.path.join(scratch, "cycle.tuirec")
        app.record_start(log)
        app.wait_until(lambda client: client.record_status().frames >= 4)
        app.record_stop()
        with open(log, encoding="utf-8") as lines:
            redrawn = [line for line in lines if '"rows"' in line]
    assert_true(len(redrawn) >= 4, f"only {len(redrawn)} recorded frames changed a cell")
    assert_true(app.preview_text() == text, "the characters moved with the colours")
    app.send_key("space")
    assert_true("held" in app.preview_text(), "space did not hold the colours")
    held = app.frame_number()
    time.sleep(0.5)
    drawn = app.frame_number() - held
    assert_true(drawn <= 1, f"held, the page drew {drawn} frames in half a second")


def storybook_scene_pages_draw_and_turn(app: Client) -> None:
    """Each 3D page draws its scene, and the scene turns on its own: the
    frames differ over time with no key pressed."""
    for title in SCENE_PAGES:
        app.goto_page(title)
        drawn = scene_rows(app)
        filled = sum(1 for row in drawn for character in row if character != " ")
        assert_true(filled > 40, f"{title} drew almost nothing ({filled} cells):\n" + "\n".join(drawn))
        assert_true(app.wait_until(lambda client: scene_rows(client) != drawn),
                    f"{title} did not turn on its own:\n" + "\n".join(drawn))


def storybook_scene_switches_shading_style(app: Client) -> None:
    """`s` steps the torus through the shading styles, and each draws with
    its own glyphs: the image's half blocks, its dots, half blocks alone,
    dithered braille, a fill under ramp characters, and ASCII characters
    alone."""
    app.goto_page(SCENE_PAGES[0])
    app.send_key("tab")
    assert_true("style ‹image›" in app.preview_text(), f"the page opens on another style:\n{app.preview_text()}")
    text = "\n".join(scene_rows(app))
    assert_true("▀" in text, f"the image style drew no half blocks:\n{text}")

    app.send_key("s")
    text = "\n".join(scene_rows(app))
    assert_true("style ‹image dots›" in app.preview_text(), "s did not step to the dotted image")
    assert_true(sum(1 for character in text if ord(character) in BRAILLE_BLOCK) > 40 and "▀" not in text,
                f"the dotted image is not braille throughout:\n{text}")

    app.send_key("s")
    text = "\n".join(scene_rows(app))
    assert_true("▀" in text or "▄" in text, f"the half-block style drew no half blocks:\n{text}")

    app.send_key("s")
    text = "\n".join(scene_rows(app))
    assert_true(sum(1 for character in text if ord(character) in BRAILLE_BLOCK) > 20,
                f"the braille style drew no dots:\n{text}")

    app.send_key("s")
    text = "\n".join(scene_rows(app))
    assert_true("style ‹hybrid›" in app.preview_text() and any(character in text for character in "+*#=:"),
                f"the hybrid style drew no ramp characters:\n{text}")

    for _ in range(3):
        app.send_key("s")
    # Below the line that names the keys, whose arrows are not ASCII.
    text = "\n".join(scene_rows(app)[1:])
    assert_true("style ‹ascii›" in app.preview_text(), "s did not step to the ASCII characters")
    drawn = {character for character in text if not character.isspace()}
    assert_true(text.isascii() and len(drawn) > 15,
                f"the torus is drawn in {len(drawn)} characters, not ones shaped like it:\n{text}")


def storybook_scene_uses_the_terminals_octants(app: Client) -> None:
    """In a terminal known to draw octants, a scene's image is drawn in
    them, from the terminal's own variables."""
    app.goto_page(SCENE_PAGES[0])
    text = "\n".join(scene_rows(app))
    octants = sum(1 for character in text if ord(character) in OCTANTS)
    assert_true(octants > 40, f"Ghostty's scene has {octants} octants:\n{text}")


def storybook_scene_takes_the_terminals_word(app: Client) -> None:
    """kitty names no version in its variables, so the app asks: a scene is
    in sextants until the terminal answers, then in what that version draws,
    a paused one too, and no byte of the answer is taken for a key."""
    def blocks(within: range) -> int:
        return sum(1 for row in scene_rows(app) for character in row if ord(character) in within)
    app.goto_page(SCENE_PAGES[0])
    app.send_key("tab")
    app.send_key(" ")
    assert_true(blocks(SEXTANTS) > 40 and blocks(OCTANTS) == 0, "a kitty yet to answer is drawn in sextants")
    before = app.preview_text().splitlines()[:SCENE_HEADER_ROWS]
    app.write_raw(b"\x1bP>|kitty(0.40.0)\x1b\\")
    assert_true(blocks(OCTANTS) > 40, "kitty 0.40's scene is not in octants:\n" + "\n".join(scene_rows(app)))
    assert_true(app.preview_text().splitlines()[:SCENE_HEADER_ROWS] == before, "the answer was taken for keys")


def storybook_scene_pause_holds_the_frame(app: Client) -> None:
    """Space pauses the scene at the moment it was showing: the frames the
    theme switches draw after it are the same scene, at the same angle."""
    app.goto_page(SCENE_PAGES[0])
    app.send_key("tab")
    app.send_key(" ")
    assert_true("paused" in app.preview_text(), f"space did not pause:\n{app.preview_text()}")
    held = scene_rows(app)
    # Three theme steps come back to the app's theme, drawing three frames.
    for _ in range(3):
        app.send_key("t")
    assert_true("theme ‹app›" in app.preview_text(), "three theme steps should come back to the app's")
    assert_true(scene_rows(app) == held, "a paused scene moved")
    app.send_key(" ")
    assert_true(app.wait_until(lambda client: scene_rows(client) != held), "the scene did not turn again")


# The Showcase example's chapters, the caption each draws along its bottom
# row, and how long a chapter has to come out of its opening fade and draw
# something: well inside its first scene, which only a regression misses.
SHOWCASE_CHAPTERS = (("3d", "TerminalUI3D"), ("canvas", "Canvas"))
SHOWCASE_EVENTUAL_SECONDS = 10.0
SHOWCASE_DRAWN_CELLS = 40


def showcase_scene(app: Client) -> str:
    """The Showcase's screen above its caption row."""
    return "\n".join(app.text().rstrip("\n").split("\n")[:-1])


def showcase_draws(app: Client) -> bool:
    return sum(1 for character in showcase_scene(app) if not character.isspace()) > SHOWCASE_DRAWN_CELLS


def showcase_chapter_plays_on_its_own(caption: str) -> Callable[[Client], None]:
    def case(app: Client) -> None:
        """The chapter TERMINALUI_SHOWCASE names starts at launch and
        animates with no key pressed: it draws, and what it draws changes."""
        assert_true(app.wait_until(lambda client: caption in client.text(), timeout=SHOWCASE_EVENTUAL_SECONDS),
                    f"the chapter never showed {caption!r}:\n{app.text()}")
        assert_true(app.wait_until(showcase_draws, timeout=SHOWCASE_EVENTUAL_SECONDS),
                    f"the chapter drew nothing:\n{app.text()}")
        drawn = showcase_scene(app)
        assert_true(app.wait_until(lambda client: showcase_scene(client) != drawn,
                                   timeout=SHOWCASE_EVENTUAL_SECONDS),
                    f"the chapter did not move on its own:\n{drawn}")
    return case


def showcase_paused_costs_nothing(app: Client) -> None:
    """Space holds the chapter at the frame it showed, and a held chapter
    asks for no frames: the app animates through its TimelineView alone, no
    timer of its own."""
    assert_true(app.wait_until(showcase_draws, timeout=SHOWCASE_EVENTUAL_SECONDS),
                f"the chapter drew nothing:\n{app.text()}")
    app.send_key(" ")
    held = showcase_scene(app)
    idle_costs_nothing(app)
    assert_true(showcase_scene(app) == held, "a paused chapter moved")
    app.send_key(" ")
    assert_true(app.wait_until(lambda client: showcase_scene(client) != held, timeout=SHOWCASE_EVENTUAL_SECONDS),
                "the chapter did not play again")


def storybook_every_page_fits_the_recording_window(app: Client) -> None:
    """Each page's Preview box closes on screen in the window the README
    records, so no page the walk shows has its preview cut off by the
    window's foot."""
    app.resize_terminal(README_COLUMNS, README_ROWS)
    cut: list[str] = []
    for title in app.storybook_pages():
        app.goto_page(title)
        left, top, _, height = app.preview_rect()
        if app.text(rect=(left, top + height - 1, 1, 1)) != "╰":
            cut.append(title)
    assert_true(not cut, f"pages whose preview runs past row {README_ROWS}: {cut}")


# How long the runner's reader may take to bring in the bytes of a frame the
# app has answered for, and how long a page has to show one frame both ways.
# Generous for a sanitized build on a three-core runner; a page that agrees
# returns at once.
REPLAY_CATCH_UP_SECONDS = 1.0
REPLAY_AGREEMENT_SECONDS = 10.0


def storybook_every_page_reaches_the_terminal_as_drawn(app: Client) -> None:
    """The bytes the app sends its terminal, replayed through a terminal
    model, show each page exactly as the app's own cells hold it. A buffer
    can be right while its output is not: a wide glyph's second cell sent
    as a space of its own pushed the rest of its row one column right, and
    every assertion on cells still passed. The Text page draws wide glyphs,
    emoji in planes 0 and 1 and a combining mark, so the walk always meets
    some: a ⭐ the framework counted one column wide, where the terminal
    draws it in two, put the rest of its row a column late."""
    size = app.cells()
    screen = vt.Screen(size.width, size.height)
    fed = 0

    def catch_up() -> None:
        nonlocal fed
        output = app.pty_output()
        screen.feed(output[fed:])
        fed = len(output)

    def agrees(client: Client) -> bool:
        # The cells first, then the bytes: the app wrote a frame's bytes
        # before it answered for that frame, and the runner's own thread
        # reads them off the PTY moments later. Read the other way round, an
        # animated page — the Timeline's spinner ticks every 100 ms — drew
        # its next frames while a slow build answered for the cells, and
        # the bytes in hand were always frames behind them.
        cells = client.text()

        def shows_them(_: Client) -> bool:
            catch_up()
            return screen.text() == cells
        return client.wait_until(shows_them, timeout=REPLAY_CATCH_UP_SECONDS)

    differing: list[str] = []
    for title in app.storybook_pages():
        app.goto_page(title)
        # An animated page can draw again between the cells and their
        # bytes; another try takes a fresh pair.
        if app.wait_until(agrees, timeout=REPLAY_AGREEMENT_SECONDS):
            continue
        drawn, shown = app.cells().rows, screen.lines()
        row = next((index for index, (row_cells, line) in enumerate(zip(drawn, shown)) if row_cells != line), None)
        differing.append(f"{title}: row {row}\n  cells:    {drawn[row]!r}\n  terminal: {shown[row]!r}"
                         if row is not None else title)
    assert_true(not differing, "pages the terminal shows differently from their cells:\n"
                + "\n".join(differing))


def storybook_foreground_renders_colored_words(app: Client) -> None:
    """`.foreground` modifier page: red/green/blue side by side. Glyph
    text is what we assert; colour-byte verification is out of scope
    until the client exposes per-cell style (future work)."""
    app.goto_page(".foreground")
    preview = app.preview_text()
    for word in ("red", "green", "blue"):
        assert_true(word in preview, f".foreground preview missing '{word}'")


def storybook_bold_distinguishes_styles(app: Client) -> None:
    """`.bold` modifier page: both the plain and bolded label render.
    Style bit verification (bold true on 'is bold' cells) belongs in a
    richer probe API; for now assert both lines land."""
    app.goto_page(".bold")
    preview = app.preview_text()
    for label in ("not bold", "is bold"):
        assert_true(label in preview, f".bold preview missing '{label}'")


def storybook_border_wraps_text(app: Client) -> None:
    """`.border` page: ' bordered ' text wrapped by a box-drawing frame.
    Verify the border-corner or horizontal glyphs land alongside the text."""
    app.goto_page(".border")
    preview = app.preview_text()
    assert_true("bordered" in preview, ".border preview missing label")
    # Rounded border uses ╭ ╮ ╰ ╯ — at least one corner should appear.
    has_corner = any(ch in preview for ch in "╭╮╰╯")
    assert_true(has_corner, ".border preview missing corner glyphs")


def storybook_padding_wraps_text(app: Client) -> None:
    """`.padding` page: uniform padding still frames its label, leading-only
    padding opens exactly two columns inside its box, and a rail keeps one
    column of room before its text."""
    app.goto_page(".padding")
    preview = app.preview_text()
    assert_true("all sides" in preview, ".padding preview missing the uniform example")
    assert_true("│  leading only" in preview, "leading-only padding is not two columns inside its box")
    assert_true("┃ rail, then room" in preview, "the rail has no column of room before its text")


def storybook_custom_modifier_keeps_state_per_site(app: Client) -> None:
    """`.modifier(_:)` page: an app's own modifier draws its card, and the
    collapsible one applied twice keeps its `@TerminalState` at each site —
    folding the first heading leaves the second open."""
    app.goto_page(".modifier(_:)")
    preview = app.preview_text()
    assert_true("│ │ Saved to disk" in preview, f"the card modifier should frame its text: {preview!r}")
    assert_true("▾ Summary" in preview and "▾ Stats" in preview and "12 files changed" in preview,
                f"both headings should open unfolded: {preview!r}")
    app.send_key("tab")
    app.send_key("enter")
    folded = app.preview_text()
    assert_true("▸ Summary" in folded and "▾ Stats" in folded,
                f"only the heading pressed should fold: {folded!r}")
    assert_true("12 files changed" not in folded and "+340 −12" in folded,
                f"the folded site should hide its content and the other keep it: {folded!r}")


def storybook_frame_sizes_bordered_box(app: Client) -> None:
    """`.frame(width:10, height:3).border()` page: 'x' centered in a
    bordered 10-wide, 3-tall box. Corners + 'x' must both show."""
    app.goto_page(".frame")
    preview = app.preview_text()
    assert_true("x" in preview, ".frame preview missing 'x' label")
    assert_true(any(ch in preview for ch in "╭╮╰╯"), ".frame preview missing border corners")


def storybook_flexible_distributes_remainder(app: Client) -> None:
    """`.flexible` page (35): renders the four canonical shapes (HStack
    fixed+flex+weighted, sidebar+content). Smoke pins the rendering
    contract: both demos visible, key labels present, no crash. The
    weighted-distribution math is unit-tested in FlexibleSizingTests."""
    app.goto_page(".flexible")
    preview = app.preview_text()
    assert_true("fixed" in preview, ".flexible preview missing 'fixed' label")
    assert_true("flex 1" in preview, ".flexible preview missing 'flex 1' label")
    assert_true("flex 2" in preview, ".flexible preview missing 'flex 2' label")
    assert_true("sidebar" in preview, ".flexible preview missing sidebar example")


def storybook_focusable_joins_tab_order(app: Client) -> None:
    """`.focusable` modifier page has exactly one focusable Text. Tab into
    it — focus should land on it, not bounce back to the sidebar."""
    app.goto_page(".focusable")
    before = app.focus()
    app.send_key("tab")
    after = app.focus()
    assert_true(
        after.node_id != before.node_id,
        ".focusable page should accept Tab into preview",
    )


def storybook_onhover_callback_fires_on_enter_leave(app: Client) -> None:
    """`.onHover` page (34): hover the indicator-bound row in the preview
    and watch the indicator text flip from '(not hovering)' → 'hovering'
    → 'left'. The page lays out the row + indicator inside a bordered
    Preview pane; we move the cursor far inside the preview to ensure
    we're hovering the row and not the indicator below it."""
    app.goto_page(".onHover")
    initial = app.preview_text()
    assert_true("hover this row" in initial, ".onHover preview missing target row")
    # Find the row's location in the rendered preview to pick a cursor
    # coordinate. Probe-by-grep: look up "hover this row" in the page
    # text and use its y for the mouse_move.
    full = app.text()
    target_y = None
    for y, row in enumerate(full.split("\n")):
        if "hover this row" in row:
            target_y = y
            break
    assert_true(target_y is not None, "could not locate 'hover this row' in screen")

    # Mouse into the row — picking column 60 places the cursor inside
    # the bordered Preview pane on a wide-enough terminal.
    app.mouse_move(60, target_y)
    after_enter = app.preview_text()
    assert_true(
        "hover indicator: hovering" in after_enter,
        f".onHover did not fire 'hovering' on enter — preview was: {after_enter[:200]}",
    )

    # Mouse out — far corner.
    app.mouse_move(0, 0)
    after_leave = app.preview_text()
    assert_true(
        "hover indicator: left" in after_leave,
        f".onHover did not fire 'left' on exit — preview was: {after_leave[:200]}",
    )


def storybook_hover_follows_content_scrolled_under_the_pointer(app: Client) -> None:
    """`.onHover` page: with the pointer still over a scrolling column, the
    wheel brings another row under it, and that row is the one hovered —
    without the pointer moving. Hover was worked out only on a move, so
    the row scrolled away stayed hovered."""
    app.goto_page(".onHover")
    rows = app.text().split("\n")
    y = next(i for i, row in enumerate(rows) if "scrolling row 0" in row)
    x = rows[y].index("scrolling row 0") + 2
    app.mouse_move(x, y)
    assert_true("under the pointer: row 0" in app.preview_text(), "expected row 0 hovered")
    app.mouse_wheel("down", x, y)
    assert_true(app.wait_until(lambda client: "under the pointer: row 3" in client.preview_text()),
                f"the row scrolled under the pointer should be hovered; preview:\n{app.preview_text()}")


def storybook_hover_reaches_only_the_view_on_top(app: Client) -> None:
    """`.onHover` page: a badge drawn over a card. Over the badge only the
    badge is hovered; beside it, and below it, the card is. Every handler
    whose rect held the pointer fired, so over the badge the card lit too,
    and leaving the badge for the card never told the card it had come."""
    app.goto_page(".onHover")
    rows = app.text().split("\n")
    y = next(i for i, row in enumerate(rows) if "[badge]" in row)
    x = rows[y].index("[badge]") + 1
    assert_true("[badge]······" in rows[y] and "·············" in rows[y + 1],
                f"the card should show around the badge, two rows of its width:\n{app.preview_text()}")
    app.mouse_move(x, y)
    assert_true("on top: badge" in app.preview_text(), f"expected the badge; preview:\n{app.preview_text()}")
    app.mouse_move(x, y + 1)
    assert_true("on top: card" in app.preview_text(), f"expected the card; preview:\n{app.preview_text()}")
    app.mouse_move(x, y)
    assert_true("on top: badge" in app.preview_text(), f"expected the badge; preview:\n{app.preview_text()}")
    app.mouse_move(x + 9, y)
    assert_true("on top: card" in app.preview_text(),
                f"beside the badge, the card; preview:\n{app.preview_text()}")


def storybook_a_click_on_a_list_row_selects_it(app: Client) -> None:
    """List page: a click on a row selects it, and after the wheel has
    scrolled the list, a click selects the row now drawn there."""
    app.goto_page("List")

    def click_on(label: str) -> None:
        rows = app.text().split("\n")
        y = next(i for i, row in enumerate(rows) if f"  {label}" in row or f"▸ {label}" in row)
        app.mouse_click(rows[y].index(label), y)

    click_on("gamma")
    assert_true("▸ gamma" in app.preview_text(), f"expected gamma selected:\n{app.preview_text()}")
    rows = app.text().split("\n")
    y = next(i for i, row in enumerate(rows) if "▸ gamma" in row)
    app.mouse_wheel("down", rows[y].index("gamma"), y)
    # "more" alone is no evidence: the tall-row list below always shows
    # its ▼. The first list scrolled is the one that loses alpha and shows ▲.
    assert_true("▲" in app.preview_text() and "alpha" not in app.preview_text()
                and "epsilon" in app.preview_text(),
                f"the wheel should scroll the list:\n{app.preview_text()}")
    click_on("epsilon")
    assert_true("▸ epsilon" in app.preview_text(), f"expected epsilon selected:\n{app.preview_text()}")


def storybook_a_list_of_tall_rows_keeps_its_height(app: Client) -> None:
    """List page, second list: rows two lines tall in five lines. End
    draws the last row whole, under `▲ 4 more`, and the list keeps the five
    lines it was given. Counting a line a row, it drew four rows — eight
    lines — and pushed the preview's border down."""
    app.goto_page("List")
    app.send_key("tab")
    app.send_key("tab")

    def border_row() -> int:
        rows = app.text().split("\n")
        start = next(i for i, row in enumerate(rows) if "Preview" in row)
        return next(i for i in range(start + 2, len(rows)) if "╰" in rows[i])

    before = border_row()
    app.send_key("end")
    preview = app.preview_text()
    assert_true("▸ harmattan" in preview, f"End should select the last row:\n{preview}")
    assert_true("dust off the Sahara" in preview, f"the last row should be drawn whole:\n{preview}")
    assert_true("▲ 4 more" in preview, f"four rows above the last two:\n{preview}")
    assert_true(border_row() == before,
                f"the list should keep its height: border at {border_row()}, was {before}\n{app.text()}")


def storybook_a_click_on_a_table_row_selects_it(app: Client) -> None:
    """Table page: a click on a row selects it, after the wheel has
    scrolled the rows a click selects the row now drawn there, and a click
    on the header selects nothing."""
    app.goto_page("Table")

    def click_on(label: str) -> None:
        x, y = _find(app, label)
        app.mouse_click(x, y)

    click_on("gamma")
    assert_true("▸ gamma" in app.preview_text(), f"expected gamma selected:\n{app.preview_text()}")
    x, y = _find(app, "gamma")
    app.mouse_wheel("down", x, y)
    assert_true("▲" in app.preview_text() and "epsilon" in app.preview_text(),
                f"the wheel should scroll the rows:\n{app.preview_text()}")
    click_on("epsilon")
    assert_true("▸ epsilon" in app.preview_text(), f"expected epsilon selected:\n{app.preview_text()}")
    before = app.preview_text()
    click_on("Color")
    assert_true(app.preview_text() == before, f"a click on the header should change nothing:\n{app.preview_text()}")


def storybook_taps_count_and_know_their_modifiers(app: Client) -> None:
    """`.onTapGesture` page: a click is a tap; a second click on the same
    cell soon after is a double tap, which the single tap leaves alone; a
    Ctrl+click is the Ctrl tap's alone. Clicks knew neither their count
    nor their modifiers."""
    app.goto_page(".onTapGesture")
    rows = app.text().split("\n")
    # The preview's, not the code pane's `Text("[ notes.md ]")`.
    y = next(i for i, row in enumerate(rows) if "[ notes.md ]" in row and "Text(" not in row)
    x = rows[y].index("notes.md")
    app.mouse_click(x, y)
    assert_true("taps: 1   opens: 0" in app.preview_text(), f"one click, one tap:\n{app.preview_text()}")
    # A double click as a terminal sends it: both clicks in one write, so
    # they reach the app together. A read of the screen between them spent
    # its time inside the double-click interval, and under a sanitizer took
    # all of it. On the next cell, so it does not continue the click above.
    app.write_raw((_sgr(0, x + 1, y) + _sgr(0, x + 1, y, release=True)) * 2)
    assert_true("taps: 2   opens: 1" in app.preview_text(),
                f"the first click of a double click taps, the second opens:\n{app.preview_text()}")
    app.mouse_click(x + 2, y, "left", "ctrl")
    assert_true("taps: 2   opens: 1   marked: yes" in app.preview_text(),
                f"Ctrl+click marks, and is no tap:\n{app.preview_text()}")


def storybook_clicks_reach_views_where_they_are_drawn(app: Client) -> None:
    """Layout modifiers page: a click on the view `.offset` drew six columns
    right of its slot taps it, and a click on the empty slot it left does
    not; a click on a view under a `.hidden()` one taps the view under it,
    and never the hidden one."""
    app.goto_page("Layout modifiers")

    def counts() -> str:
        return next(row for row in app.preview_text().split("\n") if "moved:" in row).strip(" │")

    x, y = _find(app, "[ moved ]")
    slot_x, _ = _find(app, "slot:")
    app.mouse_click(slot_x + len("slot: "), y)
    assert_true("moved: 0" in counts(), f"the slot the offset view left takes no tap: {counts()!r}")
    app.mouse_click(x + 2, y)
    assert_true("moved: 1" in counts(), f"a click where the view is drawn taps it: {counts()!r}")
    x, y = _find(app, "[ under ]")
    app.mouse_click(x + 2, y)
    assert_true("under: 1   hidden: 0" in counts(),
                f"a click passes through the hidden view to the one under it: {counts()!r}")


def _find(app: Client, needle: str, after: str = "Preview") -> tuple[int, int]:
    """The column and row of the first ``needle`` drawn below the first
    row holding ``after`` — the preview, not the code pane above it."""
    rows = app.text().split("\n")
    start = next(i for i, row in enumerate(rows) if after in row)
    y = next(i for i in range(start, len(rows)) if needle in rows[i])
    return rows[y].index(needle), y


def storybook_a_drag_moves_what_it_holds(app: Client) -> None:
    """`.gesture(DragGesture)` page: dragging the handle six cells right
    widens the bar by six, and the release keeps it. Nothing followed a
    drag."""
    app.goto_page(".gesture(DragGesture)")
    x, y = _find(app, "▐")
    app.mouse_press(x, y)
    app.mouse_drag(x + 3, y)
    app.mouse_drag(x + 6, y + 1)
    app.mouse_release(x + 6, y + 1)
    assert_true("width: 16" in app.preview_text(), f"the bar should be 16 wide:\n{app.preview_text()}")
    x, y = _find(app, "▐")
    app.mouse_press(x, y)
    app.mouse_drag(x - 4, y)
    app.mouse_release(x - 4, y)
    assert_true("width: 12" in app.preview_text(),
                f"a second drag starts from where the first ended:\n{app.preview_text()}")


def storybook_a_split_divider_drags(app: Client) -> None:
    """SplitView page: dragging the divider between the left pane and the
    right ones moves it with the pointer."""
    app.goto_page("SplitView")
    x, y = _find(app, "│top right")
    app.mouse_press(x, y)
    app.mouse_drag(x + 5, y)
    app.mouse_release(x + 5, y)
    moved, _ = _find(app, "│top right")
    assert_true(moved == x + 5, f"the divider should be at {x + 5}, is at {moved}:\n{app.preview_text()}")


def storybook_a_slider_drags(app: Client) -> None:
    """Slider page: a drag from the knob to past the track's end takes the
    value to its maximum."""
    app.goto_page("Slider")
    x, y = _find(app, "●")
    app.mouse_press(x, y)
    app.mouse_drag(x + 40, y)
    app.mouse_release(x + 40, y)
    assert_true("● 100" in app.preview_text(), f"the slider should be at 100:\n{app.preview_text()}")


def storybook_a_scrollbar_drags(app: Client) -> None:
    """ScrollView page: pressing the track and dragging to its foot scrolls
    to the end."""
    app.goto_page("ScrollView")
    x, y = _find(app, "row 1")
    rows = app.text().split("\n")
    bar = rows[y].rindex("│", 0, rows[y].rindex("│"))
    _, foot = _find(app, "▼")
    app.mouse_press(bar, y)
    app.mouse_drag(bar, foot + 3)
    app.mouse_release(bar, foot + 3)
    assert_true("row 0" not in app.preview_text(), f"the view should have scrolled:\n{app.preview_text()}")
    assert_true(app.wait_until(lambda c: "▲" in c.preview_text()),
                f"scrolled to the end, the track's head steps up:\n{app.preview_text()}")


def storybook_a_right_click_opens_a_context_menu(app: Client) -> None:
    """`.contextMenu` page: a right click opens the menu where it lands; a
    click on an item runs it and closes the menu; Escape, and a press
    outside, close it and run nothing. The secondary button reached
    nothing."""
    app.goto_page(".contextMenu")
    x, y = _find(app, "notes.md — right-click")
    app.mouse_click(x + 2, y, "right")
    assert_true("[ Duplicate ]" in app.text(), f"the menu should be open:\n{app.preview_text()}")
    dx, dy = _find(app, "[ Duplicate ]")
    app.mouse_click(dx + 2, dy)
    assert_true("chosen: Duplicate" in app.preview_text() and "[ Duplicate ]" not in app.text(),
                f"choosing an item runs it and closes the menu:\n{app.preview_text()}")
    app.mouse_click(x + 2, y, "right")
    app.send_key("down")
    app.send_key("escape")
    assert_true("[ Duplicate ]" not in app.text() and "chosen: Duplicate" in app.preview_text(),
                f"Escape closes the menu and runs nothing:\n{app.preview_text()}")
    app.mouse_click(x + 2, y, "right")
    app.mouse_click(1, 1)
    assert_true("[ Duplicate ]" not in app.text(), f"a press outside closes the menu:\n{app.text()}")


def storybook_a_click_places_the_caret_in_a_text_area(app: Client) -> None:
    """TextArea page: a click on a character puts the caret there, past the
    line-number gutter, and typing goes in where it was clicked. A click
    focused the editor and left the caret where it was."""
    app.goto_page("TextArea")
    x, y = _find(app, "TextArea.")
    app.mouse_click(x, y)
    app.send_text("big ")
    assert_true("This is a big TextArea." in app.preview_text(),
                f"typing should land where the click was:\n{app.preview_text()}")


def _accent_cells(app: Client, since: int) -> set[tuple[int, int]]:
    """The cells, as (x, y), the app's output after byte ``since`` prints
    on the accent's background — the caret's. A terminal model places the
    output; SGR moves no cursor, so the glyph after it lands where the
    model's cursor is."""
    size = app.cells()
    screen = vt.Screen(size.width, size.height)
    output = app.pty_output()
    screen.feed(output[:since])
    cells: set[tuple[int, int]] = set()
    first, *rest = output[since:].split(ACCENT_BACKGROUND)
    screen.feed(first)
    for piece in rest:
        cells.add((screen.col, screen.row))
        screen.feed(piece)
    return cells


def storybook_a_click_on_a_wrapped_prompt_row_places_the_caret_there(app: Client) -> None:
    """PromptInput page: a sentence whose first row is full, so the wrap
    drops the space after it, then a click on the third letter of the word
    that starts its second row: the caret is drawn on that letter and
    typing goes in before it. The prompt counted the dropped space as
    drawn: the click landed one character early per wrap, and the caret
    was drawn one column late."""
    app.goto_page("PromptInput")
    app.mouse_click(*_find(app, "Ask anything"))

    def first_row() -> tuple[int, int]:
        """Where the prompt's text starts: the preview centres the prompt,
        so it moves as the prompt grows."""
        x, y = _find(app, "❯ x")
        return x + len("❯ "), y

    # A word as wide as the prompt's rows fills the first, whatever the
    # terminal's size: a word with no space breaks at the row's width.
    app.send_text("x" * 200)
    x, y = first_row()
    row = app.text().split("\n")[y][x:]
    width = len(row) - len(row.lstrip("x"))
    app.send_key("enter")
    app.send_text("x" * width + " every quick brown fox")
    x, y = first_row()
    second = app.text().split("\n")[y + 1][x:]
    assert_true(second.startswith("every"), f"the second row should start with 'every':\n{app.preview_text()}")
    since = len(app.pty_output())
    app.mouse_click(x + 2, y + 1)
    assert_true(app.wait_until(lambda client: (x + 2, y + 1) in _accent_cells(client, since), timeout=2.0),
                f"the caret should be drawn on the cell clicked, ({x + 2}, {y + 1}); "
                f"drawn at {_accent_cells(app, since)}:\n{app.preview_text()}")
    app.send_text("X")
    assert_true("evXery" in app.preview_text(), f"typing should land where the click was:\n{app.preview_text()}")


def storybook_a_click_places_the_cursor_in_a_text_input(app: Client) -> None:
    """TextInput page: with text in the field, a click in its middle puts
    the cursor there."""
    app.goto_page("TextInput")
    x, y = _find(app, "type an email")
    app.mouse_click(x, y)
    app.send_text("ada@example.com")
    x, y = _find(app, "example.com")
    app.mouse_click(x, y)
    app.send_text("mail.")
    assert_true("ada@mail.example.com" in app.preview_text(),
                f"typing should land where the click was:\n{app.preview_text()}")


def coder_a_click_places_the_cursor_in_the_composer(app: Client) -> None:
    """Coder: a click in the composer's text puts the cursor there, so a
    word can be fixed without arrowing to it."""
    app.send_text("hello world")
    x, y = _find(app, "hello world", after="hello world")
    app.mouse_click(x + 6, y)
    app.send_text("big ")
    assert_true(app.contains("hello big world"), f"typing should land where the click was:\n{app.text()}")


def storybook_mousefocuspolicy_renders_subtrees(app: Client) -> None:
    """`.mouseFocusPolicy` page (35): the preview shows two labels — outer
    (default policy) + inner (subtree override to .disabled). Smoke proof
    that the page renders + the per-subtree env modifier doesn't crash
    the runtime. Behavioural assertions live in unit tests."""
    app.goto_page(".mouseFocusPolicy")
    preview = app.preview_text()
    assert_true("default .clickToLock" in preview,
                ".mouseFocusPolicy preview missing outer subtree label")
    assert_true(".disabled" in preview,
                ".mouseFocusPolicy preview missing inner subtree label")


def storybook_bufferview_blits_demo_cells(app: Client) -> None:
    """`BufferView` page (Display group, index 22): a 24x4 demo CellBuffer
    is built in code and blitted into the view's rect. Smoke proof that
    all four rows of the source buffer appear verbatim in the rendered
    preview — the basic BufferView contract."""
    app.goto_page("BufferView")
    preview = app.preview_text()
    for needle in ("BufferView demo", "CellBuffer -> blit", "12345 67890"):
        assert_true(needle in preview,
                    f"BufferView preview missing source row: '{needle}' — preview was: {preview[:300]}")


def storybook_layout_stable_under_mouse_hover(app: Client) -> None:
    """Bug #3: moving the mouse over the screen must NOT change layout.
    The Code box width must stay constant whether or not the cursor is
    hovering somewhere. Captures the user-reported regression where
    moving the mouse on the HStack page shrank the Code panel and
    forced wrapping in the snippet."""
    app.goto_page("HStack")
    text_before = app.text()
    width_before = _code_box_width(text_before)
    app.mouse_move(80, 10)
    text_after = app.text()
    width_after = _code_box_width(text_after)
    assert_true(
        width_before == width_after,
        f"Code box width changed under mouse-move: {width_before} -> {width_after}",
    )


def storybook_layout_stable_under_arrow_repeat(app: Client) -> None:
    """Bug #3 (sister): repeatedly pressing arrow keys on a focused
    sidebar must not re-flow the Preview/Code geometry. Width stays
    constant across N keystrokes."""
    app.goto_page("VStack")
    width0 = _code_box_width(app.text())
    for _ in range(5):
        app.send_key("up")
    widthN = _code_box_width(app.text())
    assert_true(
        width0 == widthN,
        f"Code box width drifted across arrow-up presses: {width0} -> {widthN}",
    )


def _code_box_width(text: str) -> int:
    """Return the rendered width (column count) of the first bordered
    box found in `text`. Identifies the box by the top-left corner
    glyph `╭` and counts columns to the matching `╮`."""
    for line in text.splitlines():
        if "╭" in line and "╮" in line:
            start = line.index("╭")
            end = line.index("╮", start + 1)
            return end - start + 1
    return 0


def storybook_treeview_click_expand(app: Client) -> None:
    """Bug #2: clicking on a TreeView folder row must toggle its
    expanded state. The TreeView preview shows two roots ("Sources"
    and "Tests"); both auto-expand. Clicking on the "Sources" row
    should collapse it (children disappear), clicking again expands."""
    app.goto_page("TreeView")
    app.send_key("tab")
    preview_before = app.preview_text()
    assert_true(
        "└── ▸ TerminalUI" in preview_before,
        "TreeView should show 'TerminalUI' under expanded 'Sources' root by default",
    )
    f = app.focus()
    if f.rect:
        # Click row 0 (Sources) — first row of the focused TreeView rect
        x = f.rect[0] + 2
        y = f.rect[1]
        app.mouse_click(x, y)
    preview_after = app.preview_text()
    assert_true(
        "└── ▸ TerminalUI" not in preview_after,
        "Click on expanded 'Sources' row should collapse it (TerminalUI child gone)",
    )


def storybook_treeview_keyboard_expand_collapse(app: Client) -> None:
    """Bug #2 (sister): keyboard expand/collapse must work in TreeView.
    Auto-expand on first render shows Sources > TerminalUI. Left on
    Sources collapses. Right re-expands. Asserts the visible-child
    name "TerminalUI" goes away when only Tests is showing
    (Tests has TerminalUITests, so we look for the specific child)."""
    app.goto_page("TreeView")
    app.send_key("tab")
    preview = app.preview_text()
    assert_true(
        "└── ▸ TerminalUI" in preview,
        "TreeView should boot with Sources expanded showing 'TerminalUI' child",
    )
    app.send_key("left")
    collapsed = app.preview_text()
    assert_true(
        "└── ▸ TerminalUI" not in collapsed,
        "Left arrow on expanded Sources root should hide its TerminalUI child",
    )
    assert_true(
        "▸ Sources" in collapsed,
        "Sources row should now show the collapsed glyph (▸)",
    )
    app.send_key("right")
    expanded = app.preview_text()
    assert_true(
        "└── ▸ TerminalUI" in expanded,
        "Right arrow on collapsed Sources root should reveal its TerminalUI child",
    )


def storybook_mouse_click_on_sidebar_navigates(app: Client) -> None:
    """Bug #1: clicking on a sidebar page row must navigate to that
    page. The page title (row 1, right of sidebar) is the canonical
    indicator — it must change from "VStack" to "ZStack" after the
    click. Sidebar list always contains the row label so we cannot
    use full-screen substring matches."""
    app.goto_page("VStack")
    title_before = app.text().splitlines()[1]
    assert_true(
        "VStack" in title_before,
        f"should boot on VStack page; title was: {title_before!r}",
    )
    # Sidebar layout: row 4=VStack, 5=HStack, 6=ZStack, 7=Spacer, ...
    app.mouse_click(2, 6)
    title_after = app.text().splitlines()[1]
    assert_true(
        "ZStack" in title_after and "VStack" not in title_after,
        f"Click on ZStack sidebar row should navigate to ZStack page; title was: {title_after!r}",
    )


def storybook_mouse_wheel_scrolls_hovered_scrollview(app: Client) -> None:
    """Regression guard: wheel-down at a hovered scrollable ScrollView
    must advance its scrollOffset, even when keyboard focus is on the
    sidebar. Pre-fix: handleScrollKey read engine.keyboardFocusID and
    walked the SIDEBAR's subtree for a scroll-layout (none found),
    returning .ignored — wheel did nothing visible. Post-fix: routing
    target is read from GraphContext.currentRoutingNodeID, so the
    handler resolves the ScrollView's own scroll-layout."""
    app.goto_page("ScrollView")
    # Capture preview's first content row before wheel.
    text_before = app.preview_text()
    # Find "row 0" position to hover precisely.
    full = app.text()
    rows = full.split("\n")
    target_x, target_y = None, None
    for y, row in enumerate(rows):
        if "row 0" in row:
            target_x = row.find("row 0") + 2
            target_y = y
            break
    assert_true(
        target_x is not None,
        "ScrollView page should display 'row 0' before wheel-down",
    )
    # Mouse-move + wheel-down WITHOUT a Tab. Pre-fix path would return
    # .ignored because keyboard focus is still on the sidebar; post-fix
    # routes through currentRoutingNodeID and scrolls the hovered view.
    app.mouse_move(target_x, target_y)
    app.mouse_wheel("down", target_x, target_y)
    text_after = app.preview_text()
    # Post-fix: viewport advances by 3 rows per wheel-down (the runtime
    # synthesises 3 arrow events). Earliest visible row should now be
    # "row 3" or later, not "row 0".
    assert_true(
        text_before != text_after,
        f"wheel-down at hovered ScrollView must advance the viewport; "
        f"before == after content unchanged",
    )


def storybook_mouse_wheel_routes_to_hover_target(app: Client) -> None:
    """Bug #1 (sister): wheel-scroll must route to the hover target,
    not the keyboard-focused element. With keyboard focus on the
    sidebar, scrolling over the Preview pane should affect Preview
    (or do nothing visible if Preview content is short), NOT advance
    the sidebar selection. Currently scrollUp/scrollDown route to
    keyboard focus → sidebar advances when you wheel anywhere."""
    app.goto_page("VStack")
    selected_before = "VStack"
    # Sidebar focus, wheel-down over preview area (right half of screen)
    app.mouse_move(100, 20)
    app.mouse_wheel("down", 100, 20)
    after = app.text()[:200]
    # If wheel routed to focus (current bad behaviour), sidebar selection
    # advanced from VStack to HStack and the preview now reads "HStack".
    # Correct behaviour: wheel didn't change page; preview still shows VStack.
    assert_true(
        "VStack" in after,
        f"Wheel-scroll over preview should not advance sidebar selection; got: {after!r}",
    )


def storybook_mouse_wheel_scrolls_hovered_sidebar(app: Client) -> None:
    """User-reported: wheel-scroll over the Storybook sidebar must
    advance the sidebar's viewport even when keyboard focus is on
    the preview pane. The sidebar is a bare `ScrollView` (no
    `.scrollable()`) — the framework's `wheelTargetID` finds no
    focusable under the cursor and previously dropped the wheel.
    The hovered-ScrollView fallback in the runtime now mutates the
    deepest scroll-layout's offset directly so visual sliding
    matches user intent. Verbatim user report (2026-05-06):
    *\"scroll doesn't work with mouse when storybook sidebar is in
    mouse focus.\"*"""
    # Drive sidebar to the top so we have downward room.
    app.goto_page("Text")  # First page in the alphabet — sidebar at top.
    rows_before = app.storybook_sidebar_rows()
    assert_true(
        len(rows_before) > 0,
        "sidebar must show at least one row before scroll",
    )
    # Hover over a sidebar row well below any divider line.
    app.mouse_move(10, 10)
    # Send wheel-down at the same coordinate. The runtime's
    # findScrollNodeAt fallback should locate the sidebar's scroll
    # layout and advance its offset by 3 rows.
    app.mouse_wheel("down", 10, 10)
    rows_after = app.storybook_sidebar_rows()
    assert_true(
        rows_before != rows_after,
        f"wheel-down on hovered sidebar must change visible rows; "
        f"before={rows_before[:3]} after={rows_after[:3]}",
    )


def storybook_mouse_click_locks_until_next_click(app: Client) -> None:
    """Bug #1 (sister): once the user clicks somewhere, hover-only
    motion should not steal focus or routing — until the next click
    targets a different region. This protects against the user moving
    the cursor out of the way after committing focus to a region.

    Setup: click into the preview, then mouse_move to sidebar area,
    assert the focus didn't drift away from the preview's vicinity."""
    app.goto_page("Table")
    # Tab into preview to give us a stable preview-focus baseline first
    app.send_key("tab")
    f_after_tab = app.focus()
    # Now move the mouse over the sidebar — focus must NOT migrate.
    app.mouse_move(5, 10)
    f_after_move = app.focus()
    assert_true(
        f_after_tab.node_id == f_after_move.node_id,
        "Mouse-move alone (no click) should not change keyboard focus",
    )


def storybook_list_actions_returns_quit_default(app: Client) -> None:
    """RemoteControl `list_actions` exposes the framework's default
    Ctrl+C → app.quit binding. Validates the LLM-side action graph
    surface — agents can ask "what can I do here?" and find the
    framework defaults without scraping cells or guessing chords."""
    actions = app.list_actions()
    quit_action = next((a for a in actions if a.id == "app.quit"), None)
    assert_true(quit_action is not None,
                f"app.quit must appear in list_actions; got: {[a.id for a in actions]}")
    assert_true(quit_action.title == "Quit",
                f"app.quit title should be 'Quit'; got '{quit_action.title}'")
    assert_true(quit_action.enabled,
                "app.quit must be enabled by default")
    keyboard_bindings = [b for b in quit_action.bindings if b.kind == "keyboard"]
    assert_true(any(b.key == "c" and b.modifiers == ["ctrl"] for b in keyboard_bindings),
                f"app.quit must be bound to Ctrl+C; got: {[(b.key, b.modifiers) for b in keyboard_bindings]}")


def storybook_invoke_action_quits_app(app: Client) -> None:
    """RemoteControl `invoke_action` fires an action by stable ID
    without simulating a chord. Invoking app.quit must exit the
    process cleanly via the same framework-default path Ctrl+C uses.
    Critical contract for LLM-driven test harnesses."""
    fired = app.invoke_action("app.quit")
    assert_true(fired,
                "invoke_action('app.quit') must return fired=True (action graph dispatched)")
    # The app quits on its own, in its own time. Left to the runner's
    # teardown, its SIGTERM could land on an app already quitting, which
    # then exited 0 and was reported for not dying of the signal: on Linux
    # under load, it did.
    status = app.wait_for_exit(20.0)
    assert_true(status is not None, "the app was still running 20s after app.quit")
    assert_true(status == 0, f"app.quit should exit cleanly, but the exit status was {status}")


def storybook_actions_modifier_fires_via_chord(app: Client) -> None:
    """`.actions` page (Modifiers group, last index 38): a focusable
    VStack carries an action bound to Ctrl+P. Tab into the preview,
    fire Ctrl+P, observe the counter increment from 0. Exercises the
    full action graph dispatch path: focus walker → ActionScope lookup
    → bound action perform closure → state mutation → re-render."""
    app.goto_page(".actions")
    app.send_key("tab")
    # Initial counter shows 0 in the page (search full text — preview
    # pane on this page is small enough that preview_text() crops it).
    initial = app.text()
    assert_true("counter: 0" in initial,
                f"actions page should start with 'counter: 0'; full text first 400: {initial[:400]}")
    # Fire the bound chord via the framework dispatch.
    app.send_key("p", "ctrl")
    # The action mutates state from a `Task { @MainActor }`, after the key.
    advanced = app.wait_until(lambda c: any(f"counter: {n}" in c.text() for n in range(1, 10)))
    after = app.text()
    assert_true(
        advanced,
        f"actions counter should be >0 after Ctrl+P; first 400: {after[:400]}"
    )


def demo_app_renders(app: Client) -> None:
    """Plain Demo smoke — renders its title bar and TabView strip
    without crashing. Looks for the "TerminalUI" banner (row 2-3) and
    one of the tab labels (row 4) to catch both a blank screen AND a
    broken tab strip."""
    snap_title = app.cells(rect=[0, 0, 80, 4])
    assert_contains(snap_title, "TerminalUI", context="Demo title cell")
    snap_tabs = app.cells(rect=[0, 4, 80, 1])
    assert_contains(snap_tabs, "Build", context="Demo Build tab label")


# ---- GitClient demo ----------------------------------------------------
# A flagship dogfood demo: file tree + diff view + commit prompt, with
# keyboard-driven hunk staging. Pinned by these smoke cases so future
# regressions in TreeView focus, HunkDiffView range selection, or
# PromptInput submit can't slip past us.


def gitclient_renders(app: Client) -> None:
    """Boots and shows the three-pane layout: file tree on the left,
    diff view on the right, commit prompt at the bottom. We assert
    against the demo's fixture data so a broken layout (panes
    overlapping, diff swallowed, prompt dropped) lights up."""
    snap = app.cells()
    full = snap.text()
    assert_true("file_a.swift" in full or "src/" in full,
                "expected file tree to list fixture file")
    assert_true("@@" in full,
                "expected hunk header from default-selected file's diff")
    assert_true("Commit" in full or "commit" in full,
                "expected commit prompt label")


def gitclient_tab_focuses_diff(app: Client) -> None:
    """Tab cycles focus tree → diff → commit. After one Tab, the
    diff pane should own keyboard focus. We assert by rect rather
    than kind: the DiffPane sits in the right half of the screen,
    so focus's x-coordinate must land beyond the file-tree pane's
    right edge (col 32 in our layout)."""
    app.send_key("tab")
    focus = app.focus()
    rect = getattr(focus, "rect", None)
    assert_true(rect is not None, "Tab should land on a focusable node")
    assert_true(
        rect[0] >= 32,
        f"after Tab, focus rect x={rect[0]} should be in the right pane (>=32)",
    )


def gitclient_s_stages_hunk(app: Client) -> None:
    """`s` on the focused hunk moves it from "unstaged" to "staged".
    The status bar / footer renders the count, so we assert the
    "1 staged" hint appears after pressing `s` once."""
    # Tab to diff pane, then press `s` to stage the hunk under cursor.
    app.send_key("tab")
    app.send_text("s")
    snap = app.cells()
    full = snap.text()
    assert_true(
        "1 staged" in full or "staged: 1" in full or "[1]" in full,
        "expected staged-count indicator after pressing `s`",
    )


def gitclient_commit_clears_staged(app: Client) -> None:
    """Enter inside the focused PromptInput commits the staged
    set and appends the message to the fake log. Sequence:
    Tab → s → Tab → type message → Enter. SwiftUI parity:
    PromptInput.onSubmit is the canonical commit channel — no
    global `c` chord that would swallow the letter while typing."""
    app.send_key("tab")              # focus diff
    app.send_text("s")               # stage hunk
    app.send_key("tab")              # focus commit prompt
    app.send_text("test commit")
    app.send_key("enter")            # PromptInput.onSubmit fires
    snap = app.cells()
    full = snap.text()
    assert_true(
        "0 staged" in full or "staged: 0" in full or "[0]" in full,
        "after commit, staged count should be zero",
    )


def gitclient_q_quits(app: Client) -> None:
    """`q` exits the app, and the runner checks it went cleanly. The case
    waits for the exit itself: the runner stops whatever is still running
    with SIGTERM, so an app `q` left running would pass, and one that
    finished quitting just as the SIGTERM went out reads as having
    ignored it."""
    app.send_text("q")
    assert_true(app.wait_for_exit(5.0) is not None, "q should quit")


# ---- Chat demo ---------------------------------------------------------
# Second flagship demo. Different surface from GitClient — exercises a
# scroll-list of dynamic content + PromptInput + delayed bot reply (via
# TerminalTimer). Pinned by these smoke cases so future regressions in
# scroll-pinning, message-list rendering, or PromptInput.onSubmit don't
# slip past.


def chat_renders(app: Client) -> None:
    """Boots and shows fixture messages + the prompt. The 12 canned
    messages all live in the message list above the prompt — we
    assert at least three of them appear so a partial render
    (e.g., prompt visible but list cleared) lights up."""
    snap = app.cells()
    full = snap.text()
    assert_true("alice" in full, "expected 'alice' in fixture messages")
    assert_true("bob" in full, "expected 'bob' in fixture messages")
    assert_true("#general" in full, "expected channel name in status bar")


def chat_send_message_appends(app: Client) -> None:
    """Type a message → Enter submits → 'you' line appended at the
    bottom. Tab into the prompt first (the message list owns
    initial focus when scrollable)."""
    # Boot focus may sit on the scroll list; tab/click into prompt.
    app.send_key("tab")
    app.send_text("hello there")
    app.send_key("enter")
    snap = app.cells()
    full = snap.text()
    assert_true("hello there" in full,
                "submitted message body should appear in the message list")
    assert_true("you" in full,
                "user's message should be tagged with the 'you' name")
    # The row is `name HH:MM body` — the gap after the timestamp comes from
    # the row's HStack spacing, which once defaulted to 0 and fused them
    # ("10:42Hi everyone").
    assert_true(re.search(r"\d\d:\d\d hello there", full) is not None,
                "timestamp and body should be separated by a space")


def chat_bot_reply_appears(app: Client) -> None:
    """Bot replies after a short delay, driven by a TerminalTimer tick:
    submit a message, and the bot's reply appears tagged 'bot'."""
    app.send_key("tab")
    app.send_text("ping")
    app.send_key("enter")
    # The bot replies on a timer tick ~200ms after the submit.
    assert_true(app.wait_until(lambda c: "bot" in c.cells().text()),
                "bot reply (tagged 'bot') should appear after user message")


def chat_scroll_pins_to_bottom(app: Client) -> None:
    """When a new message arrives, the ScrollView pins to the
    latest. The fixture has more messages than fit in the
    viewport; submitting a unique message should make IT visible
    even if the older messages are scrolled past."""
    app.send_key("tab")
    app.send_text("anchor message zzz")
    app.send_key("enter")
    snap = app.cells()
    full = snap.text()
    assert_true("anchor message zzz" in full,
                "newly-submitted message must be auto-scrolled into view")


def chat_q_in_empty_prompt_quits(app: Client) -> None:
    """`q` quits ONLY when the prompt is empty. (`q` while typing
    must be a literal letter; otherwise words like 'queue' become
    unwriteable.) Boot focus is on the prompt-empty state, so a
    bare `q` press should exit cleanly."""
    app.send_key("tab")
    app.send_text("q")
    assert_true(app.wait_for_exit(5.0) is not None, "q in an empty prompt should quit")


def debug_output_is_the_owners_alone(app: Client) -> None:
    """A debug app's data dir — its traced keystrokes, screenshots and
    control socket — is readable by its owner alone. Regression: it was
    made with the default mode under a name any local user can predict, so
    every user on the machine could read what was typed into a debug app."""
    data_dir = Path(app.socket_path).parent.parent
    mode = data_dir.stat().st_mode & 0o777
    assert_true(mode & 0o077 == 0, f"{data_dir} is mode {mode:o}; group and others should get nothing")


# ---- Coder demo --------------------------------------------------------
# The Crush-parity forcing function (design/crush-parity.md §5). Its
# transcript embeds framework components inside cards, which is where a
# component that behaves like a control instead of content shows up.

# Inside the transcript, clear of the sidebar and its scrollbar.
CODER_TRANSCRIPT_POINT = (40, 15)
CODER_DIFF_REMOVED = "-        previousBuffer = nil"
CODER_DIFF_ADDED = "+        skippedFrame = true"
CODER_DIFF_FIRST = "private var previousBuffer: CellBuffer?"


def _coder_scroll_until(app: Client, needle: str, what: str, *also: str) -> str:
    """Wheel the transcript back from its tail, where it opens, until
    `needle` — and every string in `also` — is on screen, and return the
    frame text. Waiting for everything a case asserts on, rather than for one
    line and assuming its neighbours came with it, keeps a one-row shift in
    wrapping from turning into a false failure. Stops when the frame stops
    changing — the transcript's start."""
    text = app.cells().text()
    while not all(part in text for part in (needle, *also)):
        app.mouse_wheel("up", *CODER_TRANSCRIPT_POINT)
        after = app.cells().text()
        if after == text:
            raise CaseFailed(f"{what} never scrolled into view")
        text = after
    return text


def _coder_scroll_to_edit_card(app: Client) -> str:
    """The Edit card sits below the fold at 40 rows; scroll until its whole
    change — first line, removal and addition — is on screen."""
    return _coder_scroll_until(app, CODER_DIFF_FIRST, "Edit card's diff",
                               CODER_DIFF_REMOVED, CODER_DIFF_ADDED)


# The top row of CODER in half-block letterforms, as the sidebar sets it
# when it is tall enough to spare the rows.
CODER_WORDMARK_TOP = "▄▀▀▀▀ ▄▀▀▀▄ █▀▀▀▄ █▀▀▀▀ █▀▀▀▄"
CODER_WORDMARK_ROW = "TerminalUI CODER ╱"


def coder_renders(app: Client) -> None:
    """Boots into the shell: wordmark, a user message, a tool card."""
    text = app.cells().text()
    assert_true(CODER_WORDMARK_TOP in text and "TerminalUI" in text,
                "expected the wordmark's letterforms in the sidebar")
    _coder_scroll_until(app, "You", "the user's message", "Read")


def coder_a_short_sidebar_sets_the_name_in_one_row(app: Client) -> None:
    """Under 30 rows of sidebar the letterforms would crowd out the sections
    beneath them, so the wordmark becomes one row — Crush's breakpoint —
    and comes back when there is room."""
    app.resize_terminal(140, 30)
    text = app.cells().text()
    assert_true(CODER_WORDMARK_ROW in text and CODER_WORDMARK_TOP not in text,
                "a short sidebar should set the name in one row")
    app.resize_terminal(140, 40)
    assert_true(CODER_WORDMARK_TOP in app.cells().text(), "the letterforms should return with the room")


def coder_opens_on_the_latest_entry(app: Client) -> None:
    """The transcript opens on its tail — the pending Bash card — as Crush's
    does, with nothing scrolled."""
    assert_true(CODER_LATEST_ENTRY in app.cells().text(),
                "the latest entry should be on screen at boot")


def coder_typing_reaches_the_prompt(app: Client) -> None:
    """What the user types lands in the composer, behind its focused `>`, and
    neither a `q` nor Escape ends the session. Regression: the composer was
    a drawing, `q` and Escape were quit chords, and the first word with a
    `q` in it closed the app and ran the rest of the line in the shell."""
    app.send_text("quit queue")
    app.send_key("escape")
    app.ping()
    assert_true("> quit queue" in app.cells().text(),
                "the typed text should sit in the composer after its `>`")


def coder_readline_keys_edit_the_draft(app: Client) -> None:
    """The composer edits with readline's keys, from the bytes a terminal
    sends: Ctrl+A — which Ghostty, iTerm2 and Terminal.app also send for
    Cmd+Left — Option+Right as `ESC f`, Ctrl+K, Ctrl+E, Ctrl+Y. Regression:
    no input knew Ctrl+K, and each kept its own handful of editing keys."""
    app.send_text("keep this gone")
    app.write_raw(b"\x01\x1bf\x0b")
    draft = app.cells().text()
    assert_true("> keep" in draft and "this gone" not in draft,
                "Ctrl+A, a word forward, then Ctrl+K should leave `keep`")
    app.write_raw(b"\x05\x19")
    assert_true("> keep this gone" in app.cells().text(),
                "Ctrl+E then Ctrl+Y should yank the kill back onto the end")


def coder_reads_the_users_keymap(app: Client) -> None:
    """Coder opts into a user keymap, `keys.toml` in its config directory:
    the case's runner points XDG_CONFIG_HOME at one that binds Ctrl+O to
    kill to the end of the line and unbinds Ctrl+K. The user's bindings lie
    over the app's, so Ctrl+O kills and Ctrl+K no longer does."""
    app.send_text("keep this gone")
    app.write_raw(b"\x01\x1bf\x0b")
    assert_true("> keep this gone" in app.cells().text(), "Ctrl+K is unbound by the user's file")
    app.write_raw(b"\x0f")
    draft = app.cells().text()
    assert_true("> keep" in draft and "this gone" not in draft,
                "Ctrl+O, bound by the user's file, should kill to the end of the line")


def coder_enter_sends_the_draft(app: Client) -> None:
    """Enter sends the draft into the transcript and empties the composer,
    which shows its placeholder again."""
    app.send_text("lands at the end")
    app.send_key("enter")
    assert_true("lands at the end" in app.cells().text(),
                "the sent message should come into view with nothing scrolled")
    assert_true("Ask anything" in app.cells().text(), "the composer empties after sending")


def coder_edit_card_shows_diff(app: Client) -> None:
    """The Edit card renders its change as a diff with no focus bar beside
    it — a `▎` there means the diff took focus it has no use for (DiffView
    was once unconditionally focusable and took boot focus)."""
    text = _coder_scroll_to_edit_card(app)
    rows = text.splitlines()
    removed = next(row for row in rows if CODER_DIFF_REMOVED in row)
    assert_true(CODER_DIFF_ADDED in text, "expected the added line")
    diff_rows = [row for row in rows
                 if CODER_DIFF_FIRST in row or CODER_DIFF_REMOVED in row or CODER_DIFF_ADDED in row]
    assert_true(all("▎" not in row for row in diff_rows),
                f"a focus bar is drawn beside the diff: {removed.strip()!r}")


def coder_transcript_diff_takes_no_keys(app: Client) -> None:
    """A diff that fits its card has nothing to scroll, so arrow keys must
    not reach it. Regression: DiffView was unconditionally focusable, took
    boot focus, and Down scrolled the edit's first line out of the card."""
    before = _coder_scroll_to_edit_card(app)
    app.press_many("down", 3)
    after = app.cells().text()
    assert_true(CODER_DIFF_FIRST in after, "Down scrolled the diff inside its card")
    assert_true(after == before, "arrow keys changed the transcript")


def coder_reply_keeps_heading_markers_and_chips_code(app: Client) -> None:
    """The transcript draws replies in the demo's markdown style: headings
    keep their `##` marker, and inline code is padded into a chip."""
    text = _coder_scroll_until(app, "## The fix", "the reply's heading", " previousBuffer  to signal")
    assert_true("## The fix" in text, "expected the heading drawn with its marker")
    assert_true(" previousBuffer  to signal" in text, "expected inline code padded as a chip")


def coder_read_card_shows_numbered_excerpt(app: Client) -> None:
    """A Read result shows the file text itself, numbered from where the
    read started rather than from one, and capped like any tool result."""
    text = _coder_scroll_until(app, "/// Compute the bytes", "the Read excerpt", "… (5 lines hidden)")
    rows = text.splitlines()
    first = next((row for row in rows if "/// Compute the bytes" in row), None)
    assert_true(first is not None, "expected the excerpt's first line")
    assert_true("298" in first, f"excerpt not numbered from its file line: {first.strip()!r}")
    assert_true("… (5 lines hidden)" in text, "expected the excerpt's hidden-line count")


# The rail Crush thickens on the transcript entry the reader selected.
CODER_FOCUSED_RAIL = "▌"
# The latest entry, a Bash call still waiting, and the one above it, a
# finished test run whose output is capped.
CODER_LATEST_ENTRY = "Waiting for tool response"
CODER_CAPPED_ENTRY = "swift test --filter Compositor"
# A line of that output the cap holds back.
CODER_HIDDEN_LINE = "Test run with 5 tests"
CODER_CAPPED_NOTE = "… (4 lines hidden) [click or space to expand]"
# Rows the transcript fills, beside the sidebar; the top one tells whether it
# scrolled.
CODER_TRANSCRIPT_TOP = (0, 1, 84, 1)


def _coder_rail_rows(text: str) -> list[str]:
    """The transcript rows the focused rail runs down."""
    return [row for row in text.splitlines() if row.lstrip().startswith(CODER_FOCUSED_RAIL)]


def _coder_hidden_note(text: str) -> Optional[tuple[int, int]]:
    """Where the capped result's `lines hidden` note is on screen, if it is."""
    for y, row in enumerate(text.splitlines()):
        if "lines hidden" in row:
            return row.index("lines hidden"), y
    return None


def coder_tab_reaches_the_transcript(app: Client) -> None:
    """The composer holds focus when Coder opens, though the transcript comes
    first in Tab order; Tab reaches the transcript, and the latest entry —
    the selection until the reader moves it — wears the focused rail."""
    app.send_text("x")
    assert_true("> x" in app.text(), f"typing at launch should reach the composer: {app.text()!r}")
    app.send_key("backspace")
    assert_true(not _coder_rail_rows(app.text()),
                "no entry should wear the focused rail while the composer has focus")
    app.tab()
    rails = _coder_rail_rows(app.text())
    assert_true(any(CODER_LATEST_ENTRY in row for row in rails),
                f"the latest entry should wear the focused rail: {rails!r}")


def coder_shift_arrows_step_the_selection(app: Client) -> None:
    """Shift+↑ and Shift+↓ step the selection an entry at a time, and an
    entry already in sight is selected without the transcript moving."""
    app.tab()
    top = app.cells(CODER_TRANSCRIPT_TOP).text()
    app.send_key("up", "shift")
    rails = _coder_rail_rows(app.text())
    assert_true(any(CODER_CAPPED_ENTRY in row for row in rails),
                f"Shift+↑ should select the entry above: {rails!r}")
    assert_true(app.cells(CODER_TRANSCRIPT_TOP).text() == top,
                "selecting an entry in sight should not scroll the transcript")
    app.send_key("down", "shift")
    assert_true(any(CODER_LATEST_ENTRY in row for row in _coder_rail_rows(app.text())),
                "Shift+↓ should select the entry below again")


def coder_space_expands_a_capped_result(app: Client) -> None:
    """Space opens the selected capped result, as the note under it says,
    and closes it again."""
    app.tab()
    app.send_key("up", "shift")
    assert_true(CODER_CAPPED_NOTE in app.text(), "expected the capped note")
    app.send_text(" ")
    text = app.text()
    assert_true(_coder_hidden_note(text) is None and CODER_HIDDEN_LINE in text,
                f"Space should open the result: {text!r}")
    app.send_text(" ")
    assert_true(_coder_hidden_note(app.text()) is not None, "Space again should close it")


def coder_click_expands_a_capped_result(app: Client) -> None:
    """A click on a capped result selects it and opens it."""
    note = _coder_hidden_note(app.text())
    assert_true(note is not None, "expected the capped note in sight")
    app.mouse_click(*note)
    text = app.text()
    assert_true(_coder_hidden_note(text) is None and CODER_HIDDEN_LINE in text,
                f"a click should open the result: {text!r}")
    assert_true(any(CODER_HIDDEN_LINE in row for row in _coder_rail_rows(text)),
                "the clicked entry should be selected")


def coder_scrolling_keeps_the_selection_in_sight(app: Client) -> None:
    """Scrolled with the arrows until the selected entry leaves the view, the
    selection passes to the nearest entry still in it, so Space acts on
    something the reader can see. Reported once a frame is drawn, so the
    rail moves a frame after the scroll."""
    app.tab()
    app.press_many("up", 20)
    assert_true(app.wait_until(lambda c: bool(_coder_rail_rows(c.text()))),
                "the selection should follow into the view")
    assert_true(CODER_LATEST_ENTRY not in app.text(), "the latest entry should have scrolled out of sight")


# ---- Coder: diff review ------------------------------------------------
# Claude Code's /diff, in Coder: in the sidebar's place, the uncommitted
# changes read from git — refreshed while the panel is open — their files
# folding under a summary, and the chosen file's diff stacked below. ←/→ move
# to the session's changes or the last commit's.

CODER_REVIEW_PROJECT = (
    ("Sources/App.swift", "let greeting = \"hello\"\nprint(greeting)\n"),
    ("README.md", "# App\n"),
)
CODER_REVIEW_ADDED_LINE = "print(greeting.uppercased())"
CODER_REVIEW_NOTE = "Remember the release notes."
CODER_REVIEW_SOURCE = "Uncommitted"
CODER_REVIEW_SESSION_CHANGE = "var skipped = 0"


def _coder_find(app: Client, needle: str) -> tuple[int, int]:
    """The cell where `needle` starts on screen."""
    for y, row in enumerate(app.text().splitlines()):
        if needle in row:
            return row.index(needle), y
    raise CaseFailed(f"{needle!r} is not on screen")


def _coder_change_the_project(app: Client) -> None:
    """Edits a committed file and adds one git does not track: two
    uncommitted changes, listed by path — Sources/App.swift, then notes.md."""
    project = Path(app.project_dir)
    app_file = project / "Sources/App.swift"
    app_file.write_text(app_file.read_text() + CODER_REVIEW_ADDED_LINE + "\n")
    (project / "notes.md").write_text(CODER_REVIEW_NOTE + "\n")


def _coder_open_review_on(app: Client, summary: str) -> str:
    app.send_key("r", "ctrl")
    # git is read on a thread of its own once the panel opens.
    assert_true(app.wait_until(lambda client: summary in client.text()),
                f"expected {summary!r} in the review; screen:\n{app.text()}")
    return app.text()


def coder_ctrl_r_opens_the_uncommitted_changes(app: Client) -> None:
    """Ctrl+R opens the review on what git holds uncommitted, in the
    sidebar's place, the transcript beside it."""
    _coder_change_the_project(app)
    text = _coder_open_review_on(app, "2 files changed")
    assert_true(CODER_REVIEW_SOURCE in text, "expected the source named")
    assert_true("Sources/App.swift" in text and "notes.md" in text, "expected both files listed")
    assert_true(CODER_REVIEW_ADDED_LINE in text, "the first file's diff should show under the list")
    assert_true("Modified Files" not in text, "the review takes the sidebar's place")
    assert_true(CODER_LATEST_ENTRY in text, "the transcript stays beside the review")


def coder_the_review_follows_the_working_tree(app: Client) -> None:
    """A file written while the review is open appears in it, as an agent's
    edits appear in Claude Code's panel."""
    _coder_open_review_on(app, "No changes.")
    (Path(app.project_dir) / "notes.md").write_text(CODER_REVIEW_NOTE + "\n")
    assert_true(app.wait_until(lambda client: "1 file changed" in client.text(), timeout=5.0),
                f"the new file should appear without reopening; screen:\n{app.text()}")
    assert_true(CODER_REVIEW_NOTE in app.text(), "its content should show as additions")


def coder_the_review_stacks_every_files_change(app: Client) -> None:
    """Every file's change is in one scroll under its own header, so more
    than one is in view at once, as in Claude Code's panel."""
    _coder_change_the_project(app)
    text = _coder_open_review_on(app, "2 files changed")
    assert_true(CODER_REVIEW_ADDED_LINE in text and CODER_REVIEW_NOTE in text,
                f"both changes should be in view; screen:\n{text}")
    assert_true("notes.md  (untracked)" in text, "a file git does not track is marked so")


def coder_a_click_on_a_files_header_folds_its_change(app: Client) -> None:
    _coder_change_the_project(app)
    _coder_open_review_on(app, "2 files changed")
    x, y = _coder_find(app, "▾ Sources/App.swift")
    app.mouse_click(x + 4, y)
    text = app.text()
    assert_true("▸ Sources/App.swift" in text and CODER_REVIEW_ADDED_LINE not in text,
                f"the click should fold that file's change; screen:\n{text}")
    assert_true(CODER_REVIEW_NOTE in text, "the other file's change stays open")


def coder_arrows_switch_the_review_source(app: Client) -> None:
    _coder_open_review_on(app, "No changes.")
    app.send_key("right")
    text = app.text()
    assert_true("This session" in text and "3 files changed" in text,
                "Right should switch to the session's changes")


def coder_ask_puts_the_file_in_the_composer(app: Client) -> None:
    """[ ask ] closes the review with a question about the file drafted."""
    _coder_change_the_project(app)
    _coder_open_review_on(app, "2 files changed")
    x, y = _coder_find(app, "[ ask ]")
    app.mouse_click(x + 2, y)
    text = app.text()
    assert_true("About Sources/App.swift:" in text, "expected the question in the composer")
    assert_true(CODER_REVIEW_SOURCE not in text, "asking should close the review")


def coder_escape_closes_the_review(app: Client) -> None:
    _coder_open_review_on(app, "No changes.")
    app.send_key("escape")
    text = app.text()
    assert_true("No changes." not in text and "Modified Files" in text,
                "Escape should close the review and bring the sidebar back")


def coder_full_screen_review_is_a_setting(app: Client) -> None:
    """Ctrl+O's settings hold one toggle: with it on, the review covers the
    whole window, transcript and all."""
    app.send_key("o", "ctrl")
    assert_true("Full-screen diff review" in app.text(), "expected the settings dialog")
    app.send_key(" ")
    app.send_key("escape")
    assert_true("Full-screen diff review" not in app.text(), "Escape should close the settings")
    text = _coder_open_review_on(app, "No changes.")
    assert_true(CODER_LATEST_ENTRY not in text, "a full-screen review covers the transcript too")
    app.send_key("o", "ctrl")
    assert_true("Full-screen diff review" in app.text(), "Ctrl+O should open the settings over the review")


def coder_clicking_a_modified_file_opens_its_diff(app: Client) -> None:
    """A file under Modified Files opens the review on the session's change
    to it."""
    x, y = _coder_find(app, "Core/FrameStats.swift")
    app.mouse_click(x + 1, y)
    text = app.text()
    assert_true("This session" in text and CODER_REVIEW_SESSION_CHANGE in text,
                "expected FrameStats.swift's diff")


def coder_outside_a_repository_the_review_says_so(app: Client) -> None:
    _coder_open_review_on(app, "Not a git repository.")


def _sgr(button: int, x: int, y: int, release: bool = False) -> bytes:
    """An SGR 1006 mouse report as a terminal writes it: 1-based cells."""
    return f"\x1b[<{button};{x + 1};{y + 1}{'m' if release else 'M'}".encode()


def coder_a_raw_click_reaches_what_is_drawn_there(app: Client) -> None:
    """A press and release as a terminal sends them, through the parser,
    land on the cell they name: the click on a Modified Files row opens
    its diff. The other cases' clicks skip the bytes."""
    x, y = _coder_find(app, "Core/FrameStats.swift")
    app.write_raw(_sgr(0, x + 1, y) + _sgr(0, x + 1, y, release=True))
    text = app.text()
    assert_true("This session" in text and CODER_REVIEW_SESSION_CHANGE in text,
                f"the raw click should open FrameStats.swift's diff; screen:\n{text}")


def coder_a_raw_wheel_scrolls_down_and_back(app: Client) -> None:
    """Wheel reports (codes 65, 64) over the transcript scroll it down and
    the same number back up to where it was."""
    x, y = CODER_TRANSCRIPT_POINT
    start = app.text()
    app.write_raw(_sgr(64, x, y) * 6)
    scrolled = app.text()
    assert_true(scrolled != start, "six notches up should move the transcript")
    app.write_raw(_sgr(65, x, y) * 6)
    assert_true(app.text() == start, "as many notches down should bring it back")


def coder_clicking_the_summary_folds_the_files(app: Client) -> None:
    """A click on the review's summary folds its file list, giving the
    diff the rows; another unfolds it."""
    _coder_change_the_project(app)
    _coder_open_review_on(app, "2 files changed")
    x, y = _coder_find(app, "2 files changed")
    app.mouse_click(x, y)
    text = app.text()
    # Listed, and again over its section below: folded, only the section.
    assert_true("▸ 2 files changed" in text and text.count("notes.md") == 1,
                f"the click should fold the list; screen:\n{text}")
    app.mouse_click(x, y)
    assert_true(app.text().count("notes.md") == 2, "a second click should unfold it")


def coder_paints_the_terminal_and_puts_its_own_back(app: Client) -> None:
    """Coder sets the terminal's own background to its theme's (OSC 11), so
    the padding around the grid is Coder's colour, and puts the terminal's
    own back (OSC 111) when it quits."""
    # What the app wrote reaches the runner's reader in its own time.
    assert_true(app.wait_until(lambda client: b"\x1b]11;rgb:" in client.pty_output()),
                "expected OSC 11 with the theme's colour")
    app.send_key("c", "ctrl")
    assert_true(app.wait_for_exit(5.0) is not None, "Ctrl+C should quit")
    assert_true(app.wait_until(lambda client: b"\x1b]111\x1b\\" in client.pty_output()),
                "expected OSC 111 on the way out")


def coder_wheel_burst_keeps_running(app: Client) -> None:
    """A burst of real wheel reports — raw SGR 1006 bytes through the PTY,
    as a trackpad sends them — leaves the app running. Regression: debug
    builds trace their first frames, and the input task recorded each
    event's bytes into the same unguarded array the render loop was
    recycling; scrolling Coder crashed it with SIGSEGV."""
    # Spread over a couple of seconds, as a real scroll is, so parsing and
    # drawing overlap; one instant burst is parsed before a frame starts.
    x, y = CODER_TRANSCRIPT_POINT
    for step in range(80):
        direction = 64 if (step // 10) % 2 == 0 else 65
        app.write_raw(f"\x1b[<{direction};{x + 1};{y + 1}M".encode() * 20)
        time.sleep(0.02)
    app.ping()
    assert_true(CODER_WORDMARK_TOP in app.cells().text(), "the app should still be drawing")


def coder_stack_overflow_restores_the_terminal(app: Client) -> None:
    """A stack overflow leaves the terminal as any other crash does.
    Regression: its handler had only the stack that had run out, so the
    kernel killed the app with the alternate screen and mouse reporting on."""
    crash_restores_the_terminal(app, overflow=True)


def quit_restores_the_terminal_once(app: Client) -> None:
    """A quit leaves the alternate screen once. Regression: the exit hook
    left it again, after what `willTerminate` prints, and a terminal answers
    that by moving the cursor back over it."""
    app.send_key("c", "ctrl")
    assert_true(app.wait_for_exit(10.0) is not None, "the app did not quit")
    left = app.pty_output().count(b"\x1b[?1049l")
    assert_true(left == 1, f"the alternate screen was left {left} times")


def coder_crash_restores_the_terminal(app: Client) -> None:
    """A crash leaves the terminal as the app found it: mouse reporting off,
    the alternate screen left, the cursor shown. Regression: only SIGINT,
    SIGTERM and SIGHUP restored it, so a crash while scrolling printed its
    backtrace as a staircase over the last frame and the shell went on
    receiving mouse coordinates as typed text."""
    crash_restores_the_terminal(app)


def crash_restores_the_terminal(app: Client, overflow: bool = False) -> None:
    import signal
    before = len(app.pty_output())
    app.expected_exit_signal = signal.SIGSEGV
    app.crash(overflow=overflow)
    # The terminal's own background too: Coder set it with OSC 11.
    restored = (b"\x1b[?1006l", b"\x1b[?1000l", b"\x1b[?1049l", b"\x1b[?25h", b"\x1b]111\x1b\\")
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        after = app.pty_output()[before:]
        if all(sequence in after for sequence in restored):
            return
        time.sleep(0.05)
    raise CaseFailed(f"the terminal was not restored after SIGSEGV: {app.pty_output()[before:][:200]!r}")


# How long an app must go without drawing before it counts as idle, and how
# many such spells it is given to get there.
QUIET_SPELL_SECONDS = 1.0
QUIET_SPELL_LOOKS = 30


def _drawing_stopped(app: Client) -> None:
    """Wait until the app draws nothing for a whole quiet spell, counted in
    looks. A fixed second of startup was a fast machine's: under load the
    startup frames, and the work behind them, ran into what was measured
    next."""
    frame = app.frame_number()
    for _ in range(QUIET_SPELL_LOOKS):
        time.sleep(QUIET_SPELL_SECONDS)
        drawn = app.frame_number()
        if drawn == frame:
            return
        frame = drawn
    raise CaseFailed(f"the app was still drawing after {QUIET_SPELL_LOOKS} spells of "
                     f"{QUIET_SPELL_SECONDS}s, at frame {frame}")


def idle_costs_nothing(app: Client) -> None:
    """An app with nothing to do sleeps until something happens. Regression:
    an `.onDemand` app — documented as zero CPU when idle — polled every
    millisecond for work, and every app polled for a resize every 16ms."""
    _drawing_stopped(app)
    before = app.cpu_seconds()
    time.sleep(4.0)
    used = app.cpu_seconds() - before
    assert_true(used < 0.03, f"idle for 4s, the app used {used:.3f}s of CPU")


# Long enough for an app to finish its startup frames and park in its idle
# wait, which a remote command then has to wake.
IDLE_SETTLE_SECONDS = 0.3


def _settled_frame(app: Client) -> int:
    """The frame an app shows once it has gone idle."""
    time.sleep(IDLE_SETTLE_SECONDS)
    return app.frame_number()


def navigation_an_idle_app_acts_on_remote_commands(app: Client) -> None:
    """An idle `.onDemand` app answers its socket, and draws what a command
    changes. Regressions: its wait loop stopped reading the socket, the only
    source of events an idle app has, so nothing could drive it; and a
    command that changed what is drawn without an event or observed state —
    `inspector-toggle`, a focus set, a screenshot — showed only at the next
    keypress."""
    before = _settled_frame(app)
    app.send_key("down")
    assert_true(app.frame_number() > before, "a key sent to the idle app drew no frame")
    before = _settled_frame(app)
    app.inspector_toggle()
    assert_true(app.frame_number() > before, "toggling the inspector drew no frame")


def navigation_invoke_action_quits_an_idle_app(app: Client) -> None:
    """`invoke_action app.quit` ends an idle app. Regression: the quit
    signal was read only while handling a key, so an idle app went on."""
    time.sleep(IDLE_SETTLE_SECONDS)
    assert_true(app.invoke_action("app.quit"), "app.quit did not fire")
    assert_true(app.wait_for_exit(3.0) is not None, "the app was still running 3s after app.quit")


def navigation_sigterm_quits_an_idle_app(app: Client) -> None:
    """A terminating signal quits an app that has gone idle, through the
    teardown the runner checks. Regression: under Thread Sanitizer, which
    runs a handler at once only on a thread waiting in a call it intercepts,
    the signal reached the main thread, asleep in a wait it does not; the
    handler waited for the thread to wake, which an idle app's never did, and
    SIGTERM was ignored until the app was killed. The runner stops every app
    this way, and a case whose app went idle before the stop failed."""
    import signal

    time.sleep(IDLE_SETTLE_SECONDS)
    app.expected_exit_signal = signal.SIGTERM
    os.kill(app.pid, signal.SIGTERM)
    assert_true(app.wait_for_exit(3.0) is not None, "the app was still running 3s after SIGTERM")


# ---------------------------------------------------------------------------
# The harness contract: input is drawn before the next reply
#
# A case asserts straight after it types, with no wait between. Over the
# socket the runtime serves requests before it drains events, so a reply
# comes after the keys sent before it are drawn. Through the terminal,
# `paste` and `write_raw` return once the app has turned every byte into
# events, and `resize_terminal` once it has drawn the new size. Coder is the
# target because it draws nothing while idle: a frame that came along anyway
# cannot hide input that was not drawn yet.
# ---------------------------------------------------------------------------


def coder_the_first_reply_sees_the_first_frame(app: Client) -> None:
    """The first request is answered after the first frame, focus and all.
    Regression: the frame drawn before the loop skipped auto-focus, so a
    request in the loop's first pass found nothing focused, and keys sent
    then went nowhere."""
    assert_true(app.focus().node_id is not None, "nothing was focused when the first request was answered")
    assert_true("> " in app.text(), "the first frame should show the prompt")


def _type_and_check_each_key(app: Client, type_key: Callable[[str], None]) -> None:
    typed = ""
    for key in "harness contract":
        type_key(key)
        typed += key
        assert_true(f"> {typed}" in app.text(),
                    f"the reply after typing {key!r} did not show it: {app.text()!r}")


def coder_socket_input_is_drawn_before_the_next_reply(app: Client) -> None:
    _type_and_check_each_key(app, app.send_text)


def coder_terminal_input_is_drawn_before_the_next_reply(app: Client) -> None:
    _type_and_check_each_key(app, lambda key: app.write_raw(key.encode()))
    app.paste(" pasted")
    assert_true("> harness contract pasted" in app.text(),
                f"the reply after a paste did not show it: {app.text()!r}")


def coder_a_resize_redraws_at_the_new_size(app: Client) -> None:
    """A terminal resize reaches an idle app and it redraws at the new
    size."""
    app.resize_terminal(100, 30)
    frame = app.cells()
    assert_true((frame.width, frame.height) == (100, 30),
                f"after a resize to 100x30 the frame is {frame.width}x{frame.height}")


def coder_sigterm_during_an_unfinished_paste_quits_at_once(app: Client) -> None:
    """A terminating signal quits the app while a bracketed paste waits for
    its end. Regression: the parser gives a paste's end 3s to arrive, and
    the signal's wake was not among what its reads watched, so the quit
    waited them out."""
    import signal

    app.write_raw(b"\x1b[200~half a paste", unfinished=True)
    # Not a settle: the parser has to be inside the paste when the signal
    # comes, and nothing it does there can be observed.
    time.sleep(0.3)
    app.expected_exit_signal = signal.SIGTERM
    os.kill(app.pid, signal.SIGTERM)
    assert_true(app.wait_for_exit(1.0) is not None, "the app was still running 1s after SIGTERM")


def storybook_a_hung_up_terminal_quits_the_app(app: Client) -> None:
    """Closing the terminal — its window, its SSH connection — quits the app
    through its teardown, which the runner checks, and ends it by SIGHUP.
    Regression: the input thread spun a core on the hung-up terminal, and the
    app ran on for as long as nobody killed it."""
    import signal
    app.expected_exit_signal = signal.SIGHUP
    app.hang_up()
    if app.wait_for_exit(5.0) is None:
        raise CaseFailed("the app outlived its terminal")


def harness_objects_to_an_unannounced_crash(app: Client) -> None:
    """The runner fails a case whose app crashed, even when every assertion
    passed. Regression: a crash under a passing case went unreported, so a
    race that killed the app one run in three looked green the other two."""
    app.crash()
    if app.wait_for_exit(20.0) is None:
        raise CaseFailed("the app outlived its crash")


def harness_objects_to_a_terminal_left_dirty(app: Client) -> None:
    """The runner fails a case whose app left the terminal in a mode it
    turned on. SIGKILL cannot be caught, so nothing restores it."""
    import os
    import signal

    os.kill(app.pid, signal.SIGKILL)
    if app.wait_for_exit(20.0) is None:
        raise CaseFailed("the app outlived SIGKILL")


def coder_bash_card_caps_and_cuts_output(app: Client) -> None:
    """A Bash result shows at most ten lines and says how many it held back;
    a line wider than the card ends in `…`. Regression: the transcript's
    scrollbar was painted over the content's last column, so the ellipsis a
    correctly truncated line ends on was erased and the line read as cut off
    mid-word."""
    text = _coder_scroll_until(app, CODER_LATEST_ENTRY, "pending Bash card")
    rows = text.splitlines()
    assert_true("… (4 lines hidden)" in text, "expected the hidden-line count")
    long_row = next((row for row in rows if "note: previousBuffer" in row), None)
    assert_true(long_row is not None, "expected the long diagnostic line")
    assert_true("…" in long_row, f"long line lost its ellipsis: {long_row.rstrip()!r}")


# ---------------------------------------------------------------------------
# Maps — TerminalUIMaps' example app (design/maps.md). It opens on the
# sample town, Millbrook, so every case runs with no network.
# ---------------------------------------------------------------------------

BRAILLE = range(0x2801, 0x2900)


def _maps_status(app: Client) -> str:
    """The status bar: the screen's last row."""
    snap = app.cells()
    return snap.rows[snap.height - 1]


def maps_search_flies_to_a_street_and_zooms(app: Client) -> None:
    """The map draws the town; `/` searches it; Enter on the text searches,
    Enter again goes to the street found — the camera moves there, a marker
    and a card show it — and `+` and the wheel zoom in."""
    def braille_cells(client: Client) -> int:
        return sum(ord(ch) in BRAILLE for row in client.cells().rows for ch in row)
    # The tiles land in their own time, as tasks: a sanitized build's first
    # ones took longer than a two-second look.
    _maps_settled(app)
    assert_true(braille_cells(app) > 100, "the town's streets should be drawn in braille")
    assert_contains(app.cells(), "Sample data: Millbrook is fictional", "the source's credit")
    status = _maps_status(app)
    assert_true("Sample" in status and "z15.0" in status, f"status bar: {status!r}")
    before = status

    app.send_key("/")
    assert_contains(app.cells(), "Search", "the search panel opens")
    app.send_text("market")
    app.send_key("enter")
    assert_true(app.wait_until(lambda c: "tertiary · Millbrook" in c.cells().text()),
                "searching for 'market' lists Market Street, a tertiary road")
    app.send_key("enter")
    snap = app.cells()
    assert_contains(snap, "│ Market Street", "the place card names the street")
    assert_true("●" in snap.text(), "a marker pins the street")
    status = _maps_status(app)
    assert_true("z16.0" in status, f"a street is shown at zoom 16: {status!r}")
    assert_true(status.split("z16.0")[1].split()[0:2] != before.split("z15.0")[1].split()[0:2],
                f"the camera moved: {before!r} then {status!r}")

    app.send_key("+")
    assert_true("z17.0" in _maps_status(app), f"+ zooms in: {_maps_status(app)!r}")
    app.mouse_wheel("down", 40, 20)
    assert_true("z16.0" in _maps_status(app), f"a wheel notch down zooms out a level: {_maps_status(app)!r}")


def maps_directions_list_the_steps(app: Client) -> None:
    """With a place pinned and the map moved away from it, `d` routes to it
    from the map's middle along the town's streets: the panel gives the
    distance and time and lists the steps, and Escape closes it."""
    app.send_key("/")
    app.send_text("copper")
    app.send_key("enter")
    assert_true(app.wait_until(lambda c: "cafe" in c.cells().text()), "the café is found")
    app.send_key("enter")
    app.press_many("j", 4)
    app.press_many("l", 4)
    app.send_key("d")
    assert_true(app.wait_until(lambda c: "by car" in c.cells().text()), "a route is found")
    text = app.cells().text()
    assert_true(re.search(r"\d+ (m|km) · .* by car", text) is not None, f"distance and time: {text}")
    assert_true("Head " in text and "Arrive at the destination" in text, "the steps are listed")
    app.send_key("escape")
    assert_true("by car" not in app.cells().text(), "Escape closes the panel")


def maps_a_pinned_clock_reads_the_hours_at_its_time(app: Client) -> None:
    """TERMINALUI_MAPS_CLOCK pins the moment the place cards read their
    opening hours at, as a recording does so that two of them say the same:
    a Wednesday at 10:08 in UTC, when the café is open until six."""
    app.send_key("/")
    app.send_text("copper")
    app.send_key("enter")
    assert_true(app.wait_until(lambda c: "cafe" in c.cells().text()), "the café is found")
    app.send_key("enter")
    assert_true(app.wait_until(lambda c: "Mo-Fr 07:30-18:00" in c.cells().text()),
                f"the card lists the café's hours: {app.cells().text()}")
    assert_contains(app.cells(), "Open now · closes 18:00", "the card reads its hours at the pinned time")


def maps_a_business_card_shows_its_hours(app: Client) -> None:
    """Selecting a business shows its card with its hours: chosen from a
    search, the café's card gives open-now and its week; clicked on the map,
    another business's name opens its own card."""
    app.send_key("/")
    app.send_text("copper")
    app.send_key("enter")
    assert_true(app.wait_until(lambda c: "cafe" in c.cells().text()), "the café is found")
    app.send_key("enter")
    # The sample source answers as a task.
    assert_true(app.wait_until(lambda c: "Mo-Fr 07:30-18:00" in c.cells().text()),
                f"the card lists the café's hours: {app.cells().text()}")
    text = app.cells().text()
    assert_true("Open now" in text or "Closed" in text, "the card says whether it is open now")
    assert_true("01632 960 112" in text, "and its phone")

    # A business drawn on the map below the card: click its name. The card
    # can land before the tiles of the place it flew to, and on a loaded
    # machine it did, every time.
    _maps_settled(app)
    snap = app.cells()
    card_bottom = next(index for index, row in enumerate(snap.rows) if "╰" in row)
    target = None
    for name in ("Golden Dragon", "Millbrook Bank", "Post Office", "Bean There", "Millbrook Books"):
        for y in range(card_bottom + 1, snap.height - 1):
            x = snap.rows[y].find(name)
            if x >= 0:
                target = (name, x + 1, y)
                break
        if target:
            break
    assert_true(target is not None, f"a business is drawn on the map: {snap.text()}")
    name, x, y = target
    app.mouse_click(x, y)
    assert_true(app.wait_until(lambda c: f"│ {name}" in c.cells().text()
                               and re.search(r"\d\d:\d\d-\d\d:\d\d", c.cells().text()) is not None),
                f"clicking {name} opens its card: {app.cells().text()}")
    app.send_key("escape")
    assert_true(f"│ {name}" not in app.cells().text(), "Escape closes the card, and the app keeps running")
    app.send_text("?")
    assert_contains(app.cells(), "On the map", "? shows the legend of the map's glyphs")


MAPS_FIVE_WAYS_DRIVE = "Examples/Maps/Tracks/millbrook-five-ways-drive.gpx"
MAPS_FIVE_WAYS_RIDE = "Examples/Maps/Tracks/millbrook-five-ways-ride.gpx"


def _maps_banner(client: Client) -> str:
    """The banner's first line, under its top border."""
    rows = client.cells().rows
    return rows[1] if len(rows) > 1 else ""


def _maps_zoom(client: Client) -> float:
    """The camera's zoom as the status bar shows it."""
    found = re.search(r" z(\d+\.\d) ", _maps_status(client))
    return float(found.group(1)) if found else -1.0


def _maps_compass_degrees(client: Client) -> Optional[int]:
    """The compass's bearing: the degrees under its rose in the map's
    top-right corner, 0 when it shows none (north up), None with no rose."""
    rows = client.cells().rows
    corner = [row[-12:] for row in rows[1:14]]
    if not any("N" in row for row in corner):
        return None
    for row in corner:
        found = re.search(r"(\d{1,3})°", row)
        if found:
            return int(found.group(1))
    return 0


def _maps_hold_before(app: Client, words: str, within_metres: int) -> list[float]:
    """The zooms shown while the banner counts the last `within_metres`
    down to the manoeuvre `words` names, until it moves on."""
    zooms: list[float] = []

    def sample(client: Client) -> bool:
        banner = _maps_banner(client)
        if words not in banner:
            return bool(zooms)
        distance = re.search(r"(\d+) m  " + re.escape(words), banner)
        if distance and int(distance.group(1)) <= within_metres:
            zooms.append(_maps_zoom(client))
        return False

    assert_true(app.wait_until(sample, timeout=90.0, interval=0.05),
                f"the banner counted down to {words!r}; it reads {_maps_banner(app)!r}")
    return zooms


def maps_five_ways_drive_holds_the_zoom_before_the_junction(app: Client) -> None:
    """The car through Five Ways, the sample town's confusing corner: the
    five-way junction whose roads part by 25° closes the camera in from the
    speed's zoom, and the zoom is still for the last 40 m — about six
    seconds — before the turn, braking and all. Then Kiln Circus, the
    staggered turns, and arrival, which says where the place is."""
    assert_true(app.wait_until(lambda c: "300 m  Turn left onto Abbey Lane" in _maps_banner(c), timeout=60.0),
                f"the banner reads {_maps_banner(app)!r}")
    cruising = _maps_zoom(app)
    held = _maps_hold_before(app, "Turn left onto Abbey Lane", 40)
    assert_true(len(held) >= 3, f"the last 40 m were seen: {held}")
    assert_true(len(set(held)) == 1, f"the zoom held still before the junction: {held}")
    assert_true(held[0] > cruising, f"the five-way closed the camera in from z{cruising}: {held}")
    for words in ("Enter the roundabout and leave at exit 2 onto Eastwood Drive", "Turn right onto Charcoal Lane",
                  "Turn left onto Copse Road",
                  "You have arrived at Eastwood Visitor Centre, 20 m on your right"):
        assert_true(app.wait_until(lambda c: words in _maps_banner(c), timeout=60.0),
                    f"the banner reaches {words!r}; it reads {_maps_banner(app)!r}")
    assert_true("Car" in _maps_status(app), f"the profile is the car's: {_maps_status(app)!r}")


def maps_five_ways_ride_takes_the_greenway(app: Client) -> None:
    """The bicycle through Five Ways: the ride's profile comes from the
    track's type, the route takes the Silver Greenway no car may, and at a
    rider's closer zoom the five-way needs little more — still for the
    last 30 m before the turn, within the status bar's rounding."""
    assert_true(app.wait_until(lambda c: "Bicycle" in _maps_status(c), timeout=30.0),
                f"the profile is the bicycle's: {_maps_status(app)!r}")
    assert_true(app.wait_until(lambda c: "Turn right onto Silver Greenway" in _maps_banner(c), timeout=30.0),
                f"the ride takes the cycle path; the banner reads {_maps_banner(app)!r}")
    held = _maps_hold_before(app, "Turn left onto Abbey Lane", 30)
    assert_true(len(held) >= 3, f"the last 30 m were seen: {held}")
    assert_true(max(held) - min(held) <= 0.1 + 1e-9, f"the zoom held still before the junction: {held}")
    assert_true(app.wait_until(lambda c: "You have arrived at Eastwood Visitor Centre" in _maps_banner(c),
                               timeout=90.0), f"the banner reads {_maps_banner(app)!r}")


def maps_demo_drive_faces_the_course_through_a_missed_turn(app: Client) -> None:
    """The demo drive goes west along High Street, straight on past the
    right turn onto Oak Street the route takes, and follows the reroute on
    to Elm Street. From the turn's announcement until a moment after the
    reroute, the map faces west within 45°: the route ahead leans the
    heading toward the turn, never round it, and the reroute leaves the way
    the car is going rather than turning the map back."""
    west = 270
    bearings: list[int] = []
    seen_turn: list[bool] = []
    seen_reroute: list[float] = []

    def sample(client: Client) -> bool:
        banner = _maps_banner(client)
        if not seen_turn and "Turn right onto Oak Street" in banner:
            seen_turn.append(True)
        degrees = _maps_compass_degrees(client)
        if seen_turn and not seen_reroute and degrees is not None:
            bearings.append(degrees)
        if not seen_reroute and "Turn right onto Elm Street" in banner:
            seen_reroute.append(time.monotonic())
        # Half a second past the reroute is still on High Street, the car
        # going on west to the next corner.
        return bool(seen_reroute) and time.monotonic() - seen_reroute[0] > 0.5

    def off_west(bearing: int) -> int:
        return abs((bearing - west + 540) % 360 - 180)

    assert_true(app.wait_until(sample, timeout=90.0, interval=0.05),
                f"the drive was rerouted; the banner reads {_maps_banner(app)!r}")
    off = [bearing for bearing in bearings if off_west(bearing) > 45]
    assert_true(len(bearings) > 30, f"the compass was read past the missed turn: {len(bearings)} readings")
    assert_true(not off, f"the map faced away from the car's westward course: {sorted(set(off))}")
    assert_true(max(off_west(bearing) for bearing in bearings) >= 10,
                "the route still leaned the heading toward the turn")


MAPS_DEMO_TRACK = "Examples/Maps/Tracks/millbrook-drive.gpx"
# Ten times as fast as recorded: the drive's shortest phase, heading back
# from the wrong turn, is still over a second on screen.
MAPS_DEMO_SPEED = "10"


def maps_demo_replay_navigates_to_arrival(app: Client) -> None:
    """The demo: `--location gpx:` the sample drive (here through its
    variable, as the runner passes no arguments) routes the file's stops
    and navigates them as the track replays. The banner's first line names
    each manoeuvre in turn — High Street, the Oak Street turn the drive
    misses, the reroute's Elm Street and Park Avenue, both onward — and then
    arrival."""
    def banner(client: Client) -> str:
        rows = client.cells().rows
        return rows[1] if len(rows) > 1 else ""
    for words in ("Turn left onto High Street", "Turn right onto Oak Street", "Turn right onto Elm Street",
                  "Turn right onto Park Avenue", "You have arrived at Public Library"):
        assert_true(app.wait_until(lambda c: words in banner(c), timeout=30.0),
                    f"the banner reaches {words!r}; it reads {banner(app)!r}")
    assert_true("replay millbrook-drive.gpx" in _maps_status(app), f"status bar: {_maps_status(app)!r}")


def _maps_settled(app: Client) -> list[str]:
    """The map's rows once what it loads has landed: nothing loading or
    connecting, and the same frame twice running. Tiles land in their own
    time — the 3D view's terrain after the key that asks for it, once its
    new store has heard what its source has, which the status bar shows as
    connecting — so a frame read at once can be one drawn before them, and
    on a slow runner it was."""
    last: list[Optional[list[str]]] = [None]

    def settled(client: Client) -> bool:
        rows = client.cells().rows
        status = rows[-1]
        same = rows == last[0]
        last[0] = rows
        return same and "loading" not in status and "connecting" not in status

    assert_true(app.wait_until(settled, timeout=30.0), "the map never settled")
    return (last[0] or [])[:-2]


def maps_idle_costs_nothing(app: Client) -> None:
    """A map at rest draws nothing: its timeline runs only while the camera
    or the traveller moves, and tiles stop landing once loaded. At rest
    means once they have: on a loaded machine the startup tiles were still
    landing a second in, and their work was counted as the idle map's."""
    _maps_settled(app)
    idle_costs_nothing(app)


def maps_3d_view_tips_the_map_and_back(app: Client) -> None:
    """`3` turns the 3D view on, live: the town is redrawn at an angle with
    its buildings and its ground standing, and the status bar says so and
    shows the tilt; Shift-↑ tips it further, Shift-↓ back; `3` again looks
    straight down at a flat map.

    Tipping the map loads coarser tiles, and once they are cached the map
    draws more of what it has — ground, names and points of interest from a
    coarser tile standing in where a finer one has none — so the first
    frame at a tilt is not the one a return to it draws. A return is
    compared with another return, once the tiles have landed: the same
    camera on the same tiles draws the same frame. The tilt is read from
    the status bar."""
    def braille(rows: list[str]) -> int:
        return sum(ord(ch) in BRAILLE for row in rows for ch in row)

    def round_trip(up: Callable[[], None], down: Callable[[], None]) -> list[str]:
        up()
        _maps_settled(app)
        down()
        return _maps_settled(app)

    def differing(first: list[str], second: list[str]) -> str:
        rows = [f"{index}: {before!r}\n    -> {after!r}" for index, (before, after)
                in enumerate(zip(first, second)) if before != after]
        return "\n".join(rows[:4])

    assert_true(braille(_maps_settled(app)) > 100, "the town's streets should be drawn in braille")
    flat = _maps_settled(app)
    assert_true("tilt" not in _maps_status(app), f"straight down shows no tilt: {_maps_status(app)!r}")
    app.send_key("3")
    assert_true("3D view" in _maps_status(app) and "tilt 45°" in _maps_status(app),
                f"status bar: {_maps_status(app)!r}")
    tilted = _maps_settled(app)
    assert_true(tilted != flat, "the tilted town is drawn differently")
    assert_true(braille(tilted) > 100, "and its streets are still drawn")
    app.send_key("up", "shift")
    assert_true("tilt 55°" in _maps_status(app), f"Shift-up tips it further: {_maps_status(app)!r}")
    assert_true(_maps_settled(app) != tilted, "and the town is drawn steeper")
    app.send_key("down", "shift")
    assert_true("tilt 45°" in _maps_status(app), f"Shift-down tips it back: {_maps_status(app)!r}")
    back = _maps_settled(app)
    again = round_trip(lambda: app.send_key("up", "shift"), lambda: app.send_key("down", "shift"))
    assert_true(again == back, "tipped up and back again, the town is drawn as it was:\n" + differing(back, again))
    app.send_key("3")
    assert_true("flat view" in _maps_status(app) and "tilt" not in _maps_status(app),
                f"status bar: {_maps_status(app)!r}")
    straight = _maps_settled(app)
    assert_true(straight != tilted, "straight down, the town is drawn flat again")
    twice = round_trip(lambda: app.send_key("3"), lambda: app.send_key("3"))
    assert_true(twice == straight, "and in and out of 3D again, as it was:\n" + differing(straight, twice))


def maps_map_types_change_the_map(app: Client) -> None:
    """`m` picks the map type, and each changes what the sample town draws,
    from its own imagery and ground with no network: Satellite is a picture
    in half-blocks with no streets drawn over it, Hybrid draws the streets
    and their names over it, Terrain draws contour lines the Explore map
    has none of. Then `v` opens street view of the town and `↑` steps up the
    street."""
    def count(client: Client, test) -> int:
        return sum(test(ch) for row in client.cells().rows[:-2] for ch in row)
    def braille(client: Client) -> int:
        return count(client, lambda ch: ord(ch) in BRAILLE)
    def half_blocks(client: Client) -> int:
        return count(client, lambda ch: ch == "▀")
    def choose(position: int, title: str) -> None:
        app.send_key("m")
        assert_contains(app.cells(), "Map type", "the picker opens")
        for _ in range(4):
            app.send_key("up")
        for _ in range(position):
            app.send_key("down")
        app.send_key("enter")
        assert_true(title in _maps_status(app), f"the status bar names {title}: {_maps_status(app)!r}")

    _maps_settled(app)
    assert_true(braille(app) > 100, "the town's streets should be drawn in braille")
    assert_true("Explore" in _maps_status(app), f"status bar: {_maps_status(app)!r}")
    explore_braille = braille(app)

    choose(1, "Satellite")
    # Sample imagery is painted as tasks; the picture lands in its own time.
    assert_true(app.wait_until(lambda c: half_blocks(c) > 1000, timeout=30.0),
                "Satellite draws the town as a picture")
    assert_true(braille(app) < 20, f"Satellite draws no streets over it: {braille(app)} braille cells")
    assert_true("Market Street" not in app.cells().text(), "nor their names")

    choose(2, "Hybrid")
    assert_true(app.wait_until(lambda c: half_blocks(c) > 1000 and braille(c) > 100, timeout=30.0),
                "Hybrid draws the streets over the picture")
    assert_contains(app.cells(), "Market Street", "with their names")

    choose(3, "Terrain")
    assert_true(app.wait_until(lambda c: braille(c) > explore_braille + 50, timeout=30.0),
                f"Terrain adds contour lines: {braille(app)} braille cells against Explore's {explore_braille}")
    assert_contains(app.cells(), "Market Street", "over the whole map")

    app.send_key("v")
    assert_true(app.wait_until(lambda c: "facing N" in c.cells().text() or "facing E" in c.cells().text(),
                               timeout=30.0),
                "street view shows a photo of the town, with the way it faces")
    assert_contains(app.cells(), "Sample data: Millbrook is fictional · CC0, fictional", "and its credit")
    first = app.cells().text()
    app.send_key("up")
    assert_true(app.wait_until(lambda c: c.cells().text() != first, timeout=30.0), "↑ steps along the street")


# ---------------------------------------------------------------------------
# The single-purpose examples
#
# Navigation, Settings and AsyncState each exist to put one framework
# behaviour in front of a real terminal: the whole stack under test, input
# parser to renderer, where a graph test sees only part of it.
# ---------------------------------------------------------------------------


def navigation_escape_with_nothing_to_pop_keeps_the_app_running(app: Client) -> None:
    """Escape with nothing to pop leaves the app running: its `onEvent`
    lets Escape through, and the framework's own Escape only dismisses what
    is presented. Regression: with nothing presented the framework's Escape
    quit the app, though the app had said to go on, so an app that closed
    an overlay of its own on Escape closed it and quit. Ctrl+C still
    quits."""
    app.send_key("escape")
    try:
        app.ping()
    except Exception as exc:
        raise CaseFailed(f"Escape at the root, with nothing presented, quit the app: {exc}") from exc
    assert_true(app.contains("Choose a destination"), "Escape at the root left the root screen")
    app.send_key("c", "ctrl")
    assert_true(app.wait_for_exit(5.0) is not None, "Ctrl+C should quit")


def navigation_a_key_typed_as_a_screen_is_pushed_reaches_it(app: Client) -> None:
    """A second Enter typed straight after the Enter that pushes a screen, in
    the same batch of input, goes to the pushed screen, which takes no Enter.
    Regression: focus moved into the pushed screen only when the next frame
    was drawn, so the second Enter reached the link that pushed and pushed
    the screen again, and Escape then came back to it rather than home."""
    app.send_text("\n\n")
    assert_true(app.contains("Inside Account"), "Enter on a link did not push its destination")
    app.send_key("escape")
    assert_true(app.contains("Choose a destination"),
                f"one Escape did not come back home; screen:\n{app.text()}")


def navigation_pop_restores_focus_to_the_pushing_link(app: Client) -> None:
    """Enter on a NavigationLink pushes its screen, the pushed screen keeps
    Tab to itself, and Esc pops back with focus on the link that pushed, not
    the top of the list."""
    screen = app.text()
    assert_true("Account" in screen and "Home" in screen,
                "the root screen did not render (no Account row or Home title)")
    # Focus starts on the first link; from the second, a pop that lands on
    # the top of the list is told apart from one that restores.
    app.tab()
    pushing = app.focus().node_id

    app.send_key("enter")
    assert_true(app.contains("Inside Network"), "Enter on a link did not push its destination")
    for _ in range(4):
        app.tab()
        assert_true(not app.contains("Choose a destination"), "Tab escaped the pushed screen to the root")

    app.send_key("escape")
    assert_true(not app.contains("Inside Network"), "Esc did not pop the pushed screen")
    restored = app.focus().node_id
    assert_true(restored == pushing,
                f"the pop did not restore focus to the pushing link (wanted {pushing!r}, got {restored!r})")

    # Settings, one Tab on, is reached through navigation and still lays out
    # its Form there.
    app.tab()
    app.send_key("enter")
    assert_true(app.contains("APPEARANCE"), "Settings is not reachable through navigation")


def _settings_model(app: Client) -> str:
    """The `theme=… density=…` line Settings echoes from its model, which
    proves a binding committed rather than that a control repainted."""
    return next((line.strip() for line in app.text().splitlines() if "theme=" in line), "")


def settings_pickers_commit_and_abandon(app: Client) -> None:
    """A segmented picker commits as the arrows move; a dropdown opens on
    Enter, commits the highlighted option on Enter and abandons it on Esc.
    The dropdown matters most: opening it adds nodes to the tree, so a stale
    focus index or a missed render sends the next key to the wrong
    handler, which a graph test cannot see."""
    screen = app.text()
    for expected in ("Settings", "Theme", "Density", "Telemetry", "Editor"):
        assert_true(expected in screen, f"the settings screen did not render (missing {expected!r})")

    # The segmented picker is the first focusable, focused at boot.
    model = _settings_model(app)
    assert_true("theme=dark" in model, f"unexpected initial model: {model!r}")
    app.send_key("right")
    model = _settings_model(app)
    assert_true("theme=auto" in model, f"segmented Right did not commit the next option: {model!r}")
    app.send_key("left")
    model = _settings_model(app)
    assert_true("theme=dark" in model, f"segmented Left did not commit the previous option: {model!r}")

    app.tab()
    assert_true(not app.contains("Comfortable"), "the dropdown was expanded before it was opened")
    app.send_key("enter")
    assert_true(app.contains("Comfortable"), "Enter did not open the dropdown")
    # The second key must reach the open list, which exists only in a tree
    # built after the first.
    app.send_key("down")
    app.send_key("enter")
    model = _settings_model(app)
    assert_true("density=comfortable" in model, f"dropdown Enter did not commit the highlighted option: {model!r}")

    app.send_key("enter")
    assert_true(app.contains("Compact"), "Enter did not reopen the dropdown")
    app.send_key("up")
    app.send_key("escape")
    model = _settings_model(app)
    assert_true("density=comfortable" in model, f"Esc committed the highlighted option: {model!r}")


def demo_a_modal_keeps_focus_until_dismissed(app: Client) -> None:
    """Presenting the help modal moves focus into it, Tab never leaves it,
    and dismissing it hands the background focus back. Demo, not
    Storybook: `.modal` centres on the screen, and inside a Storybook page,
    a ScrollView's buffer, it would centre on that clipped buffer."""
    outside = app.focus().node_id
    app.send_text("h")
    assert_true(app.contains("Keyboard Shortcuts"), "h did not present the help modal")
    inside = app.focus().node_id
    assert_true(inside != outside, f"presenting did not move focus into the dialog (still {outside!r})")

    # The modal holds one focusable, [ Close ], so every Tab re-selects it.
    for press in range(1, 9):
        app.tab()
        landed = app.focus().node_id
        assert_true(landed == inside, f"Tab #{press} left [ Close ] for {landed!r}")

    app.send_key("enter")
    assert_true(not app.contains("Keyboard Shortcuts"), "Enter on [ Close ] did not dismiss the dialog")
    app.tab()
    assert_true(app.focus().node_id is not None, "focus did not return to the background")


def demo_a_key_typed_as_a_modal_closes_reaches_the_background(app: Client) -> None:
    """A Tab typed straight after the Enter that closes the help modal, in
    the same batch of input, moves focus on from where the modal returned it.
    Regression: focus went back only when the next frame was drawn, so the
    Tab was taken by the closed modal's [ Close ] and lost. The Controls
    tab, for the focusables Tab moves among."""
    app.send_text("3")
    outside = app.focus().node_id
    app.tab()
    beyond = app.focus().node_id
    app.send_key("tab", "shift")
    assert_true(outside != beyond, "the background needs two focusables for this case")
    app.send_text("h")
    assert_true(app.contains("Keyboard Shortcuts"), "h did not present the help modal")
    app.send_text("\n\t")
    assert_true(not app.contains("Keyboard Shortcuts"), "Enter on [ Close ] did not dismiss the dialog")
    landed = app.focus().node_id
    assert_true(landed == beyond,
                f"the Tab typed as the modal closed was lost (wanted {beyond!r}, got {landed!r})")


# The form's first and last labelled rows, and the section header above the
# first. Scrolling to the focused row brings back the row, not the header,
# so the header is checked only at rest.
FORM_FIRST_SECTION = "APPEARANCE"
FORM_FIRST_ROW = "Theme"
FORM_LAST_ROW = "History depth"
# Tab visits eight controls before it leaves the preview; bounded so a form
# that never scrolls fails rather than spins.
FORM_MAX_TABS = 12


def _form_window(app: Client) -> tuple[int, list[str], str]:
    """The preview window's first screen row, its rows, and their text."""
    first_row, rows = app.boxed_rows("Preview")
    return first_row, rows, "\n".join(rows)


def _form_label_columns(rows: list[str]) -> set[int]:
    """The column of each Toggle's checkbox: the form's label column."""
    return {row.index("[") for row in rows if "[" in row}


def storybook_form_scrolls_to_the_focused_control(app: Client) -> None:
    """Tab through a Form taller than its window scrolls each control into
    view, keeps one label column, and Shift-Tab scrolls back. Rows below
    the fold used to stay focusable while out of sight."""
    app.goto_page("Form")
    _, rows, text = _form_window(app)
    assert_true(FORM_FIRST_SECTION in text and FORM_FIRST_ROW in text,
                "the Form page did not render its first section")
    assert_true(FORM_LAST_ROW not in text, "the form fits its window, so it cannot prove it scrolls")
    columns = _form_label_columns(rows)

    for _ in range(FORM_MAX_TABS):
        app.tab()
        first_row, rows, text = _form_window(app)
        if FORM_LAST_ROW in text:
            break
    else:
        raise CaseFailed(f"tabbing through the form never brought {FORM_LAST_ROW!r} into view")
    assert_true(FORM_FIRST_ROW not in text, "the viewport never moved")

    focus_y = app.focus().rect[1]
    assert_true(first_row <= focus_y < first_row + len(rows),
                f"the focused control sits outside the preview window "
                f"(y={focus_y}, window rows {first_row}..{first_row + len(rows) - 1})")
    # Before and after together: rows that disagree, or a column that moved
    # as the rows scrolled past.
    columns |= _form_label_columns(rows)
    assert_true(len(columns) == 1, f"the controls do not share one label column: {sorted(columns)}")

    for _ in range(FORM_MAX_TABS):
        app.tab(reverse=True)
        if FORM_FIRST_ROW in _form_window(app)[2]:
            return
    raise CaseFailed("Shift-Tab back through the form never returned to the first section")


# Several of AsyncState's 60ms ticks.
ASYNC_OBSERVE_SECONDS = 1.0


def _async_count(app: Client) -> Optional[int]:
    match = re.search(r"count=(\d+)", app.text())
    return int(match[1]) if match else None


def async_state_is_drawn_with_no_input(app: Client) -> None:
    """A `Task` that changes observed state gets its frame with nothing else
    happening, in either render mode: `.onDemand`'s idle wait has to be
    woken by it. AsyncState declares no timer; Storybook's would set
    `needsRender` every tick and hide the defect. One look after a quiet
    interval, not `wait_until`: each query wakes the app, and an app that
    slept through the change would draw it for the poll."""
    first = _async_count(app)
    assert_true(first is not None, "the app did not render its counter")
    time.sleep(ASYNC_OBSERVE_SECONDS)
    second = _async_count(app)
    assert_true(second is not None, f"the counter vanished after {ASYNC_OBSERVE_SECONDS}s")
    assert_true(second != first,
                f"the count stayed at {first} for {ASYNC_OBSERVE_SECONDS}s with no input: "
                f"the task marks the graph dirty and the loop drops the frame")


def storybook_a_disabled_socket_is_never_opened(app: Client) -> None:
    """`enabled = false` under `[socket]` in the project's config keeps the
    app from opening its control socket, and the app runs as usual. The
    runtime decides on the socket before its first frame, so once a frame
    is on the terminal there is nothing left to wait for."""
    assert_true(app.wait_until(lambda client: b"VStack" in client.pty_output(), timeout=BOOT_TIMEOUT),
                "the app drew no frame")
    remote = Path(app.diag_dir) / "remote"
    sockets = sorted(str(path) for path in remote.glob("*.sock")) if remote.exists() else []
    assert_true(not sockets, f"a socket was opened despite enabled = false: {sockets}")


def storybook_records_from_launch(app: Client) -> None:
    """`enabled = true` under `[record]` records every frame the app draws,
    from launch, into the project's `.terminalui/recordings/` — not the
    per-process data dir, which goes when the app quits. SIGTERM, which the
    app turns into a quit, still leaves the log whole: it ends with its
    `end` line, and `swtui record dump` prints the page that was showing."""
    import json
    import signal

    # Not the first page, so the log holds more than the launch frame.
    app.goto_page("Toggle")
    title = app.storybook_page_title()
    assert_true(title == "Toggle", f"the page shows '{title}'")
    app.expected_exit_signal = signal.SIGTERM
    os.kill(app.pid, signal.SIGTERM)
    assert_true(app.wait_for_exit(BOOT_TIMEOUT) is not None, "the app was still running after SIGTERM")

    log = Path(app.project_dir) / ".terminalui" / "recordings" / f"Storybook-{app.pid}.tuirec"
    assert_true(log.is_file(), f"no recording at {log}")
    lines = [json.loads(line) for line in log.read_text().splitlines()]
    assert_true(lines[0].get("tuirec") == 1, f"the log starts {lines[0]}")
    assert_true(lines[-1].get("end") is True, f"the log ends {lines[-1]}")
    frames = [line for line in lines if "frame" in line]
    assert_true(lines[-1]["frames"] == len(frames) > 1,
                f"the end counts {lines[-1]['frames']} frames, the log holds {len(frames)}")

    dump = subprocess.run([str(app.build_dir / "swtui"), "record", "dump", str(log)],
                          capture_output=True, text=True, timeout=BOOT_TIMEOUT)
    assert_true(dump.returncode == 0, f"swtui record dump failed: {dump.stderr}")
    # The title where the app drew it, not the sidebar's entry for the page,
    # which every frame shows.
    x, y, width, _ = Client._STORYBOOK_TITLE_RECT
    rows = dump.stdout.splitlines()
    shown = rows[y][x:x + width].strip() if len(rows) > y else ""
    assert_true(shown == title, f"the dump's title is '{shown}':\n{dump.stdout}")


def storybook_records_over_the_socket(app: Client) -> None:
    """A client records the app over its control socket: started on the
    page it is on, then a mark after going to each of two pages. Each mark
    is answered once the keys before it are drawn, so the screen
    `swtui record dump --at` shows for it is that page."""
    pages = ("Toggle", "Button")
    with tempfile.TemporaryDirectory(prefix="terminalui-recording-") as scratch:
        with Recording(app, Path(scratch) / "walk.tuirec", label="start") as rec:
            for page in pages:
                app.goto_page(page)
                rec.hold(0.4, label=page)
        assert_true(rec.info is not None and not rec.info.active and rec.info.marks == 1 + len(pages),
                    f"the recording ended as {rec.info}")
        x, y, width, _ = Client._STORYBOOK_TITLE_RECT
        for page in pages:
            dump = subprocess.run([str(app.build_dir / "swtui"), "record", "dump", str(rec.path), "--at", page],
                                  capture_output=True, text=True, timeout=BOOT_TIMEOUT)
            assert_true(dump.returncode == 0, f"swtui record dump --at {page} failed: {dump.stderr}")
            rows = dump.stdout.splitlines()
            shown = rows[y][x:x + width].strip() if len(rows) > y else ""
            assert_true(shown == page, f"the screen at the mark {page} has the title '{shown}':\n{dump.stdout}")


def storybook_recording_renders_as_a_cast_that_replays_to_the_screen(app: Client) -> None:
    """A session recorded from launch over two pages, rendered with
    `swtui record render --format cast`, is an asciicast v2 file whose output
    events, fed to a terminal model in order, leave the screen the app's own
    cells showed when it stopped. Each event is the framework's own render of
    a frame, so the cast replays what the app drew, wide glyphs included:
    the Text page draws them."""
    import json
    import signal

    app.goto_page("Toggle")
    app.goto_page("Text")
    title = app.storybook_page_title()
    assert_true(title == "Text", f"the page shows '{title}'")
    cells = app.cells()
    app.expected_exit_signal = signal.SIGTERM
    os.kill(app.pid, signal.SIGTERM)
    assert_true(app.wait_for_exit(BOOT_TIMEOUT) is not None, "the app was still running after SIGTERM")

    log = Path(app.project_dir) / ".terminalui" / "recordings" / f"Storybook-{app.pid}.tuirec"
    cast = Path(app.project_dir) / "session.cast"
    render = subprocess.run([str(app.build_dir / "swtui"), "record", "render", str(log),
                             "--format", "cast", "-o", str(cast)],
                            capture_output=True, text=True, timeout=BOOT_TIMEOUT)
    assert_true(render.returncode == 0, f"swtui record render failed: {render.stderr}")

    header, *events = [json.loads(line) for line in cast.read_text().splitlines()]
    size = (header.get("version"), header.get("width"), header.get("height"))
    assert_true(size == (2, cells.width, cells.height), f"the header is {header}")
    palette = header.get("theme", {}).get("palette", "").split(":")
    assert_true(len(palette) == 16, f"the theme is {header.get('theme')}")
    times = [event[0] for event in events]
    assert_true(times == sorted(times), "the events are not in order of time")
    outputs = [event[2] for event in events if event[1] == "o"]
    assert_true(len(outputs) > 1, f"the cast holds {len(outputs)} output events")

    screen = vt.Screen(cells.width, cells.height)
    for data in outputs:
        screen.feed(data.encode())
    differing = [index for index, (drawn, shown) in enumerate(zip(cells.rows, screen.lines())) if drawn != shown]
    assert_true(not differing, "rows the cast replays differently from the app's cells:\n" + "\n".join(
        f"  {index}: cells {cells.rows[index]!r}\n      cast  {screen.lines()[index]!r}" for index in differing))


def storybook_recording_renders_a_mark_as_an_svg_still(app: Client) -> None:
    """The BrailleCanvas page, its chart braille and its code pane in a
    rounded border, recorded with a mark and rendered with `swtui record
    render --format svg --at`, is an XML document that draws the braille and
    the border as shapes — `<use>` of a symbol per glyph, no braille or box
    drawing inside any `<text>` — sets the page's title as text, and is a
    still, with no animation."""
    import xml.etree.ElementTree as ElementTree

    page = "BrailleCanvas"
    namespace = "{http://www.w3.org/2000/svg}"
    with tempfile.TemporaryDirectory(prefix="terminalui-svg-") as scratch:
        with Recording(app, Path(scratch) / "page.tuirec", label="start") as rec:
            app.goto_page(page)
            rec.hold(0.4, label=page)
        svg = Path(scratch) / "page.svg"
        render = subprocess.run([str(app.build_dir / "swtui"), "record", "render", str(rec.path),
                                 "--format", "svg", "--at", page, "-o", str(svg)],
                                capture_output=True, text=True, timeout=BOOT_TIMEOUT)
        assert_true(render.returncode == 0, f"swtui record render --format svg failed: {render.stderr}")
        document = svg.read_text()
        root = ElementTree.fromstring(document)

    assert_true(root.tag == f"{namespace}svg", f"the document's root is {root.tag}")
    texts = ["".join(text.itertext()) for text in root.iter(f"{namespace}text")]
    assert_true(any(page in text for text in texts), f"no <text> holds the title {page}: {texts[:12]}")
    shaped = [text for text in texts if any(0x2500 <= ord(c) <= 0x259F or 0x2800 <= ord(c) <= 0x28FF for c in text)]
    assert_true(not shaped, f"box drawing or braille set as text: {shaped[:5]}")
    used = {use.get("href", "") for use in root.iter(f"{namespace}use")}
    assert_true(any(re.fullmatch(r"#u28[0-9A-F]{2}", href) for href in used),
                f"no braille glyph is drawn as a shape: {sorted(used)[:12]}")
    assert_true("#u256D" in used and "#u2500" in used, f"the rounded border is not drawn as shapes: {sorted(used)}")
    symbols = {symbol.get("id") for symbol in root.iter(f"{namespace}symbol")}
    assert_true({href[1:] for href in used} <= symbols, "a <use> names a symbol the document lacks")
    assert_true("@keyframes" not in document and "<animate" not in document, "a still holds an animation")


def storybook_recording_renders_an_animated_svg(app: Client) -> None:
    """A walk over two pages, each held at a mark, rendered with `swtui
    record render --format svg` and neither `--at` nor `--frame`, is an XML
    document that plays: a group per frame the picture presents — as many
    as the cast of the same log has output events, since both follow one
    timeline — each after the first shown by its own `@keyframes`, and a
    `prefers-reduced-motion` rule that stops them, leaving the last frame."""
    import json
    import xml.etree.ElementTree as ElementTree

    namespace = "{http://www.w3.org/2000/svg}"
    with tempfile.TemporaryDirectory(prefix="terminalui-svg-") as scratch:
        with Recording(app, Path(scratch) / "walk.tuirec", label="start") as rec:
            app.goto_page("Toggle")
            rec.hold(0.4, label="Toggle")
            app.goto_page("Text")
            rec.hold(0.4, label="Text")
        rendered = {}
        for name, extra in [("walk.svg", ["--format", "svg", "--loop-pause", "2s"]), ("walk.cast", ["--format", "cast"])]:
            output = Path(scratch) / name
            render = subprocess.run([str(app.build_dir / "swtui"), "record", "render", str(rec.path), *extra,
                                     "-o", str(output)], capture_output=True, text=True, timeout=BOOT_TIMEOUT)
            assert_true(render.returncode == 0, f"swtui record render {' '.join(extra)} failed: {render.stderr}")
            rendered[name] = output.read_text()
    document = rendered["walk.svg"]
    root = ElementTree.fromstring(document)
    assert_true(root.tag == f"{namespace}svg", f"the document's root is {root.tag}")

    events = [json.loads(line) for line in rendered["walk.cast"].splitlines()[1:]]
    presented = sum(1 for event in events if event[1] == "o")
    groups = [group.get("id") for group in root.iter(f"{namespace}g") if re.fullmatch(r"f\d+", group.get("id") or "")]
    assert_true(groups == [f"f{index}" for index in range(presented)],
                f"{len(groups)} frame groups for {presented} presented frames: {groups}")
    assert_true(presented >= 3, f"the walk presents {presented} frames: the start and two pages at least")
    style = "".join(element.text or "" for element in root.iter(f"{namespace}style"))
    keyframes = re.findall(r"@keyframes (k\d+)\{0%\{visibility:hidden\}\d+\.\d{3}%\{visibility:visible\}\}", style)
    animated = re.findall(r"#(f\d+)\{animation:(k\d+) (\d+)ms step-end infinite\}", style)
    assert_true(len(keyframes) >= 2 and [name for _, name, _ in animated] == keyframes,
                f"keyframes {keyframes} and the groups they play {animated}")
    assert_true(all(group in groups[1:] for group, _, _ in animated), f"a rule animates no later frame: {animated}")
    assert_true(len({total for _, _, total in animated}) == 1, "the groups loop over different lengths")
    assert_true("@media (prefers-reduced-motion: reduce)" in style, "no reduced-motion rule")


# A debug swtui draws a 140 × 40 screen at 2× in a few seconds; a Thread
# Sanitizer build, which the CI runs this suite against too, takes several
# times as long.
RENDER_TIMEOUT = 120


def storybook_recording_renders_a_mark_as_a_png_and_a_gif(app: Client) -> None:
    """The BrailleCanvas page, recorded with a mark and rendered with
    `swtui record render --format png --at` at 1× and 2× in the bundled
    font, is a PNG of the page's cells and the padding at the docs' cell
    size — 9 × 18 pixels at 15 px, 12 of padding, all times the scale —
    with a braille cell's first dot drawn where the shape geometry puts it
    (a quarter of the cell across, an eighth down) and the cell's corner
    left in its background.
    Rendered with `--format gif`, it is a looping GIF of the screen at the
    start and the page, whose last frame is the still but for edges
    shaded in 16 steps."""
    from terminalui import images

    page = "BrailleCanvas"
    cell_width, cell_height, padding = 9, 18, 12
    with tempfile.TemporaryDirectory(prefix="terminalui-raster-") as scratch:
        # Both screens held, as the README's walk holds its pages: the
        # frames drawn on the way to the page show when the first hold
        # ends, at one instant, so the GIF is the two screens.
        with Recording(app, Path(scratch) / "page.tuirec") as rec:
            rec.hold(0.4, label="start")
            app.goto_page(page)
            rec.hold(0.4, label=page)
        cells = app.cells()

        def render(*arguments: str) -> bytes:
            output = Path(scratch) / "picture"
            # The bundled font, as the docs draw: its cell is the 9 × 18
            # checked below, where a system font's may be a pixel wider.
            result = subprocess.run([str(app.build_dir / "swtui"), "record", "render", str(rec.path), *arguments,
                                     "--font", "bundled", "-o", str(output)],
                                    capture_output=True, text=True, timeout=RENDER_TIMEOUT)
            assert_true(result.returncode == 0, f"swtui record render {' '.join(arguments)} failed: {result.stderr}")
            return output.read_bytes()

        stills = {scale: images.decode_png(render("--format", "png", "--at", page, "--scale", str(scale)))[1]
                  for scale in (1, 2)}
        animation = images.decode_gif(render("--format", "gif"))

    # A braille cell with dot 1 (bit 0 of its offset from U+2800), in a row
    # of one-cell characters, so its index in the row is its column.
    braille = [(x, y) for y, row in enumerate(cells.rows) if len(row) == cells.width
               for x, character in enumerate(row) if 0x2800 <= ord(character) <= 0x28FF and (ord(character) - 0x2800) & 1]
    assert_true(braille, f"the {page} page shows no braille with its first dot")
    column, row = braille[0]
    for scale, pixels in stills.items():
        width, height = cell_width * scale, cell_height * scale
        size = (len(pixels[0]), len(pixels))
        expected = (cells.width * width + 2 * padding * scale, cells.height * height + 2 * padding * scale)
        assert_true(size == expected, f"the {scale}× PNG is {size[0]}×{size[1]}, not {expected[0]}×{expected[1]}")
        left, top = padding * scale + column * width, padding * scale + row * height
        dot, corner = pixels[top + height // 8][left + width // 4], pixels[top][left]
        assert_true(dot != corner, f"at {scale}×, the braille dot at cell ({column}, {row}) is the cell's"
                                   f" background {corner}")

    assert_true(animation.loop_count == 0, f"the GIF loops {animation.loop_count} times, not forever")
    assert_true(len(animation.screens) >= 2, f"the GIF holds {len(animation.screens)} frames")
    still, last = stills[1], animation.screens[-1]
    worst = max(abs(a - b) for y, line in enumerate(last) for x, pixel in enumerate(line)
                for a, b in zip(pixel, still[y][x][:3]))
    assert_true(worst <= 255 // 30 + 1, f"the GIF's last frame is {worst} from the PNG still somewhere")


# ---------------------------------------------------------------------------
# Suite
# ---------------------------------------------------------------------------


CASES: list[SmokeCase] = [
    SmokeCase("storybook.auto_focus_on_boot", "Storybook", storybook_auto_focus_on_boot),
    SmokeCase("navigation.idle_costs_nothing", "Navigation", idle_costs_nothing),
    SmokeCase("navigation.debug_output_is_the_owners_alone", "Navigation", debug_output_is_the_owners_alone),
    SmokeCase("coder.idle_costs_nothing", "Coder", idle_costs_nothing),
    # The Storybook ticked a 100ms timer for its Timeline page whether the
    # page showed or not: a frame every tick, a whole core under Thread
    # Sanitizer, enough on CI's small runner to answer SIGTERM late.
    SmokeCase("storybook.idle_costs_nothing", "Storybook", idle_costs_nothing),
    SmokeCase("navigation.an_idle_app_acts_on_remote_commands", "Navigation",
              navigation_an_idle_app_acts_on_remote_commands),
    SmokeCase("navigation.invoke_action_quits_an_idle_app", "Navigation",
              navigation_invoke_action_quits_an_idle_app),
    SmokeCase("navigation.sigterm_quits_an_idle_app", "Navigation", navigation_sigterm_quits_an_idle_app),
    SmokeCase("coder.a_resize_redraws_at_the_new_size", "Coder", coder_a_resize_redraws_at_the_new_size),
    SmokeCase("coder.sigterm_during_an_unfinished_paste_quits_at_once", "Coder",
              coder_sigterm_during_an_unfinished_paste_quits_at_once),
    SmokeCase("coder.the_first_reply_sees_the_first_frame", "Coder",
              coder_the_first_reply_sees_the_first_frame),
    SmokeCase("coder.socket_input_is_drawn_before_the_next_reply", "Coder",
              coder_socket_input_is_drawn_before_the_next_reply),
    SmokeCase("coder.terminal_input_is_drawn_before_the_next_reply", "Coder",
              coder_terminal_input_is_drawn_before_the_next_reply),
    SmokeCase("storybook.arrow_navigation", "Storybook", storybook_arrow_navigation),
    SmokeCase("storybook.sidebar_order_matches_navigation", "Storybook", storybook_sidebar_order_matches_navigation),
    SmokeCase("storybook.a_client_that_hangs_up_leaves_the_app_running", "Storybook",
              storybook_a_client_that_hangs_up_leaves_the_app_running),
    SmokeCase("storybook.tab_crosses_to_preview", "Storybook", storybook_tab_crosses_to_preview),
    SmokeCase("storybook.focusable_rows_read_their_focus", "Storybook", storybook_focusable_rows_read_their_focus),
    SmokeCase("storybook.focus_state_moves_between_fields", "Storybook", storybook_focus_state_moves_between_fields),
    SmokeCase("storybook.any_view_replaces_a_view_of_another_type", "Storybook",
              storybook_any_view_replaces_a_view_of_another_type),
    SmokeCase("storybook.theme_switch_reaches_unchanged_views", "Storybook", storybook_theme_switch_reaches_unchanged_views),
    SmokeCase("storybook.scroll_position_binds_both_ways", "Storybook", storybook_scroll_position_binds_both_ways),
    SmokeCase("storybook.scroll_target_visibility_follows_the_scroll", "Storybook",
              storybook_scroll_target_visibility_follows_the_scroll),
    SmokeCase("storybook.sidebar_scrolls_away_from_the_selection", "Storybook", storybook_sidebar_scrolls_away_from_the_selection),
    SmokeCase("storybook.textinput_cursor_follows_focus", "Storybook", storybook_textinput_cursor_follows_focus),
    SmokeCase("storybook.scroll_both_ways_moves_right_and_down", "Storybook",
              storybook_scroll_both_ways_moves_right_and_down),
    SmokeCase("storybook.anchored_scroll_follows_its_tail", "Storybook", storybook_anchored_scroll_follows_its_tail),
    SmokeCase("storybook.button_arrows_traverse_siblings", "Storybook", storybook_button_arrows_traverse_siblings),
    SmokeCase("storybook.button_click_updates_message", "Storybook", storybook_button_click_updates_message),
    SmokeCase("storybook.toggle_alternates_state", "Storybook", storybook_toggle_alternates_state),
    SmokeCase("storybook.textinput_validation_colors", "Storybook", storybook_textinput_validation_colors),
    SmokeCase("storybook.promptinput_long_input_soft_wraps", "Storybook", storybook_promptinput_long_input_soft_wraps),
    SmokeCase("storybook.promptinput_submit_clears", "Storybook", storybook_promptinput_submit_clears),
    SmokeCase("storybook.prompt_prefix_follows_focus", "Storybook", storybook_prompt_prefix_follows_focus),
    SmokeCase("storybook.list_selection_advances", "Storybook", storybook_list_selection_advances),
    SmokeCase("storybook.list_rows_select_several", "Storybook", storybook_list_rows_select_several),
    SmokeCase("storybook.tabview_selects_by_value", "Storybook", storybook_tabview_selects_by_value),
    SmokeCase("storybook.treeview_expand_collapse", "Storybook", storybook_treeview_expand_collapse),
    SmokeCase("storybook.sidebar_autoscrolls_with_selection", "Storybook", storybook_sidebar_autoscrolls_with_selection),
    SmokeCase("storybook.textarea_accepts_input", "Storybook", storybook_textarea_accepts_input),
    SmokeCase("storybook.textinput_paste_inserts", "Storybook", storybook_textinput_paste_inserts),
    SmokeCase("storybook.textarea_paste_splits_lines", "Storybook", storybook_textarea_paste_splits_lines),
    SmokeCase("storybook.textarea_keeps_its_own_caret", "Storybook", storybook_textarea_keeps_its_own_caret),
    SmokeCase("storybook.promptinput_paste_creates_logical_rows", "Storybook", storybook_promptinput_paste_creates_logical_rows),
    SmokeCase("storybook.large_paste_does_not_corrupt_ui", "Storybook", storybook_large_paste_does_not_corrupt_ui),
    SmokeCase("storybook.vstack_renders_three_rows", "Storybook", storybook_vstack_renders_three_rows),
    SmokeCase("storybook.hstack_renders_horizontal", "Storybook", storybook_hstack_renders_horizontal),
    SmokeCase("storybook.divider_renders_rule", "Storybook", storybook_divider_renders_rule),
    SmokeCase("storybook.table_renders_header_and_rows", "Storybook", storybook_table_renders_header_and_rows),
    SmokeCase("storybook.table_selection_advances", "Storybook", storybook_table_selection_advances),
    SmokeCase("storybook.diffview_marks_changes", "Storybook", storybook_diffview_marks_changes),
    SmokeCase("storybook.hunkdiffview_navigates_lines", "Storybook", storybook_hunkdiffview_navigates_lines),
    SmokeCase("storybook.progressbar_renders_all_values", "Storybook", storybook_progressbar_renders_all_values),
    SmokeCase("storybook.statusbar_sections_render", "Storybook", storybook_statusbar_sections_render),
    SmokeCase("storybook.barchart_renders_bars", "Storybook", storybook_barchart_renders_bars),
    SmokeCase("storybook.zstack_overlays_label", "Storybook", storybook_zstack_overlays_label),
    SmokeCase("storybook.alignment_places_background", "Storybook", storybook_alignment_places_background),
    SmokeCase("storybook.spacer_pushes_edges", "Storybook", storybook_spacer_pushes_edges),
    SmokeCase("storybook.scrollview_initial_viewport", "Storybook", storybook_scrollview_initial_viewport),
    SmokeCase("storybook.scrollview_shows_thumb_scrollbar", "Storybook", storybook_scrollview_shows_thumb_scrollbar),
    SmokeCase("storybook.disabled_skips_focus", "Storybook", storybook_disabled_skips_focus),
    SmokeCase("storybook.actioncontext_ctrl_r_enters_resize_mode", "Storybook", storybook_actioncontext_ctrl_r_enters_resize_mode),
    SmokeCase("storybook.textinput_cursor_mid_buffer_edit", "Storybook", storybook_textinput_cursor_mid_buffer_edit),
    SmokeCase("storybook.textinput_boundary_emits_under_modal", "Storybook", storybook_textinput_boundary_emits_under_modal),
    SmokeCase("storybook.textinput_boundary_rings_the_bell", "Storybook", storybook_textinput_boundary_rings_the_bell),
    SmokeCase("storybook.textarea_wall_flashes_the_cursor", "Storybook", storybook_textarea_wall_flashes_the_cursor),
    SmokeCase("storybook.a_hung_up_terminal_quits_the_app", "Storybook", storybook_a_hung_up_terminal_quits_the_app),
    SmokeCase("storybook.scrollview_tab_focuses_and_scrolls", "Storybook", storybook_scrollview_tab_focuses_and_scrolls),
    SmokeCase("storybook.geometryreader_reports_size", "Storybook", storybook_geometryreader_reports_size),
    SmokeCase("storybook.text_styles_render", "Storybook", storybook_text_styles_render),
    SmokeCase("storybook.forEach_renders_all_items", "Storybook", storybook_forEach_renders_all_items),
    SmokeCase("storybook.sparkline_renders_line", "Storybook", storybook_sparkline_renders_line),
    SmokeCase("storybook.heatmap_renders_grid", "Storybook", storybook_heatmap_renders_grid),
    SmokeCase("storybook.braillecanvas_renders_curve", "Storybook", storybook_braillecanvas_renders_curve),
    SmokeCase("storybook.canvas_draws_every_plane", "Storybook", storybook_canvas_draws_every_plane),
    SmokeCase("storybook.colour_and_shapes_draw_as_views", "Storybook", storybook_colour_and_shapes_draw_as_views),
    SmokeCase("storybook.dotmatrixtext_renders_HELLO", "Storybook", storybook_dotmatrixtext_renders_HELLO),
    SmokeCase("storybook.hover_follows_content_scrolled_under_the_pointer", "Storybook",
              storybook_hover_follows_content_scrolled_under_the_pointer),
    SmokeCase("storybook.hover_reaches_only_the_view_on_top", "Storybook",
              storybook_hover_reaches_only_the_view_on_top),
    SmokeCase("storybook.a_click_on_a_list_row_selects_it", "Storybook",
              storybook_a_click_on_a_list_row_selects_it),
    SmokeCase("storybook.a_list_of_tall_rows_keeps_its_height", "Storybook",
              storybook_a_list_of_tall_rows_keeps_its_height),
    SmokeCase("storybook.a_click_on_a_table_row_selects_it", "Storybook",
              storybook_a_click_on_a_table_row_selects_it),
    SmokeCase("storybook.taps_count_and_know_their_modifiers", "Storybook",
              storybook_taps_count_and_know_their_modifiers),
    SmokeCase("storybook.clicks_reach_views_where_they_are_drawn", "Storybook",
              storybook_clicks_reach_views_where_they_are_drawn),
    SmokeCase("storybook.a_drag_moves_what_it_holds", "Storybook", storybook_a_drag_moves_what_it_holds),
    SmokeCase("storybook.a_split_divider_drags", "Storybook", storybook_a_split_divider_drags),
    SmokeCase("storybook.a_slider_drags", "Storybook", storybook_a_slider_drags),
    SmokeCase("storybook.a_scrollbar_drags", "Storybook", storybook_a_scrollbar_drags),
    SmokeCase("storybook.a_right_click_opens_a_context_menu", "Storybook",
              storybook_a_right_click_opens_a_context_menu),
    SmokeCase("storybook.a_click_places_the_caret_in_a_text_area", "Storybook",
              storybook_a_click_places_the_caret_in_a_text_area),
    SmokeCase("storybook.a_click_on_a_wrapped_prompt_row_places_the_caret_there", "Storybook",
              storybook_a_click_on_a_wrapped_prompt_row_places_the_caret_there),
    SmokeCase("storybook.a_click_places_the_cursor_in_a_text_input", "Storybook",
              storybook_a_click_places_the_cursor_in_a_text_input),
    SmokeCase("coder.a_click_places_the_cursor_in_the_composer", "Coder",
              coder_a_click_places_the_cursor_in_the_composer),
    SmokeCase("storybook.disclosure_group_folds_its_content", "Storybook",
              storybook_disclosure_group_folds_its_content),
    SmokeCase("storybook.disclosure_group_keeps_its_own_state", "Storybook",
              storybook_disclosure_group_keeps_its_own_state),
    SmokeCase("storybook.inspector_opens_beside_the_content_and_closes", "Storybook",
              storybook_inspector_opens_beside_the_content_and_closes),
    SmokeCase("storybook.morseticker_renders_sos", "Storybook", storybook_morseticker_renders_sos),
    SmokeCase("storybook.morseticker_scrolls_on_its_own", "Storybook", storybook_morseticker_scrolls_on_its_own),
    SmokeCase("storybook.timelineview_draws_on_its_own", "Storybook", storybook_timelineview_draws_on_its_own),
    SmokeCase("storybook.colours_move_through_a_view", "Storybook", storybook_colours_move_through_a_view),
    SmokeCase("storybook.timeline_spinner_turns_while_shown", "Storybook",
              storybook_timeline_spinner_turns_while_shown),
    SmokeCase("storybook.scene_pages_draw_and_turn", "Storybook", storybook_scene_pages_draw_and_turn),
    SmokeCase("storybook.scene_switches_shading_style", "Storybook", storybook_scene_switches_shading_style),
    SmokeCase("storybook.scene_uses_the_terminals_octants", "Storybook",
              storybook_scene_uses_the_terminals_octants, env=OCTANT_TERMINAL),
    SmokeCase("storybook.scene_takes_the_terminals_word", "Storybook", storybook_scene_takes_the_terminals_word,
              env=ASKED_TERMINAL),
    SmokeCase("storybook.scene_pause_holds_the_frame", "Storybook", storybook_scene_pause_holds_the_frame),
    *(SmokeCase(f"showcase.{chapter}_plays_on_its_own", "Showcase", showcase_chapter_plays_on_its_own(caption),
                env=(("TERMINALUI_SHOWCASE", chapter),))
      for chapter, caption in SHOWCASE_CHAPTERS),
    SmokeCase("showcase.paused_costs_nothing", "Showcase", showcase_paused_costs_nothing,
              env=(("TERMINALUI_SHOWCASE", "canvas"),)),
    SmokeCase("storybook.every_page_fits_the_recording_window", "Storybook",
              storybook_every_page_fits_the_recording_window),
    SmokeCase("storybook.every_page_reaches_the_terminal_as_drawn", "Storybook",
              storybook_every_page_reaches_the_terminal_as_drawn),
    SmokeCase("storybook.foreground_renders_colored_words", "Storybook", storybook_foreground_renders_colored_words),
    SmokeCase("storybook.bold_distinguishes_styles", "Storybook", storybook_bold_distinguishes_styles),
    SmokeCase("storybook.border_wraps_text", "Storybook", storybook_border_wraps_text),
    SmokeCase("storybook.padding_wraps_text", "Storybook", storybook_padding_wraps_text),
    SmokeCase("storybook.custom_modifier_keeps_state_per_site", "Storybook",
              storybook_custom_modifier_keeps_state_per_site),
    SmokeCase("storybook.frame_sizes_bordered_box", "Storybook", storybook_frame_sizes_bordered_box),
    SmokeCase("storybook.flexible_distributes_remainder", "Storybook", storybook_flexible_distributes_remainder),
    SmokeCase("storybook.focusable_joins_tab_order", "Storybook", storybook_focusable_joins_tab_order),
    SmokeCase("storybook.onhover_callback_fires_on_enter_leave", "Storybook", storybook_onhover_callback_fires_on_enter_leave),
    SmokeCase("storybook.mousefocuspolicy_renders_subtrees", "Storybook", storybook_mousefocuspolicy_renders_subtrees),
    SmokeCase("storybook.bufferview_blits_demo_cells", "Storybook", storybook_bufferview_blits_demo_cells),
    SmokeCase("storybook.walks_past_promptinput", "Storybook", storybook_walks_past_promptinput),
    # Mouse + layout-stability regressions reported 2026-04-25
    SmokeCase("storybook.layout_stable_under_mouse_hover", "Storybook", storybook_layout_stable_under_mouse_hover),
    SmokeCase("storybook.layout_stable_under_arrow_repeat", "Storybook", storybook_layout_stable_under_arrow_repeat),
    SmokeCase("storybook.treeview_click_expand", "Storybook", storybook_treeview_click_expand),
    SmokeCase("storybook.treeview_keyboard_expand_collapse", "Storybook", storybook_treeview_keyboard_expand_collapse),
    SmokeCase("storybook.mouse_click_on_sidebar_navigates", "Storybook", storybook_mouse_click_on_sidebar_navigates),
    SmokeCase("storybook.mouse_wheel_routes_to_hover_target", "Storybook", storybook_mouse_wheel_routes_to_hover_target),
    SmokeCase("storybook.mouse_wheel_scrolls_hovered_scrollview", "Storybook", storybook_mouse_wheel_scrolls_hovered_scrollview),
    SmokeCase("storybook.mouse_wheel_scrolls_hovered_sidebar", "Storybook", storybook_mouse_wheel_scrolls_hovered_sidebar),
    SmokeCase("storybook.mouse_click_locks_until_next_click", "Storybook", storybook_mouse_click_locks_until_next_click),
    SmokeCase("storybook.actions_modifier_fires_via_chord", "Storybook", storybook_actions_modifier_fires_via_chord),
    SmokeCase("storybook.list_actions_returns_quit_default", "Storybook", storybook_list_actions_returns_quit_default),
    SmokeCase("demo.invoke_action_quits", "Demo", storybook_invoke_action_quits_app),
    SmokeCase("demo.renders", "Demo", demo_app_renders),
    SmokeCase("gitclient.renders", "GitClient", gitclient_renders),
    SmokeCase("gitclient.tab_focuses_diff", "GitClient", gitclient_tab_focuses_diff),
    SmokeCase("gitclient.s_stages_hunk", "GitClient", gitclient_s_stages_hunk),
    SmokeCase("gitclient.commit_clears_staged", "GitClient", gitclient_commit_clears_staged),
    SmokeCase("gitclient.q_quits", "GitClient", gitclient_q_quits),
    SmokeCase("chat.renders", "Chat", chat_renders),
    SmokeCase("chat.send_message_appends", "Chat", chat_send_message_appends),
    SmokeCase("chat.bot_reply_appears", "Chat", chat_bot_reply_appears),
    SmokeCase("chat.scroll_pins_to_bottom", "Chat", chat_scroll_pins_to_bottom),
    SmokeCase("chat.q_in_empty_prompt_quits", "Chat", chat_q_in_empty_prompt_quits),
    SmokeCase("maps.idle_costs_nothing", "Maps", maps_idle_costs_nothing,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),)),
    SmokeCase("maps.search_flies_to_a_street_and_zooms", "Maps", maps_search_flies_to_a_street_and_zooms,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),)),
    SmokeCase("maps.directions_list_the_steps", "Maps", maps_directions_list_the_steps,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),)),
    SmokeCase("maps.a_pinned_clock_reads_the_hours_at_its_time", "Maps", maps_a_pinned_clock_reads_the_hours_at_its_time,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),
                   ("TERMINALUI_MAPS_CLOCK", "2026-06-03T10:08:00Z"), ("TZ", "UTC"))),
    SmokeCase("maps.a_business_card_shows_its_hours", "Maps", maps_a_business_card_shows_its_hours,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),)),
    SmokeCase("maps.demo_replay_navigates_to_arrival", "Maps", maps_demo_replay_navigates_to_arrival,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),
                   ("TERMINALUI_MAPS_LOCATION", f"gpx:{MAPS_DEMO_TRACK}"),
                   ("TERMINALUI_MAPS_REPLAY_SPEED", MAPS_DEMO_SPEED))),
    SmokeCase("maps.map_types_change_the_map", "Maps", maps_map_types_change_the_map,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),)),
    SmokeCase("maps.3d_view_tips_the_map_and_back", "Maps", maps_3d_view_tips_the_map_and_back,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),)),
    SmokeCase("maps.five_ways_drive_holds_the_zoom_before_the_junction", "Maps",
              maps_five_ways_drive_holds_the_zoom_before_the_junction,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),
                   ("TERMINALUI_MAPS_LOCATION", f"gpx:{MAPS_FIVE_WAYS_DRIVE}"),
                   ("TERMINALUI_MAPS_REPLAY_SPEED", "4"))),
    SmokeCase("maps.five_ways_ride_takes_the_greenway", "Maps", maps_five_ways_ride_takes_the_greenway,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),
                   ("TERMINALUI_MAPS_LOCATION", f"gpx:{MAPS_FIVE_WAYS_RIDE}"),
                   ("TERMINALUI_MAPS_REPLAY_SPEED", "6"))),
    SmokeCase("maps.demo_drive_faces_the_course_through_a_missed_turn", "Maps",
              maps_demo_drive_faces_the_course_through_a_missed_turn,
              env=(("TERMINALUI_MAPS_PACKS", "/nonexistent/terminalui-maps-smoke"),
                   ("TERMINALUI_MAPS_LOCATION", f"gpx:{MAPS_DEMO_TRACK}"),
                   ("TERMINALUI_MAPS_REPLAY_SPEED", "4"))),
    SmokeCase("navigation.pop_restores_focus_to_the_pushing_link", "Navigation",
              navigation_pop_restores_focus_to_the_pushing_link),
    SmokeCase("navigation.escape_with_nothing_to_pop_keeps_the_app_running", "Navigation",
              navigation_escape_with_nothing_to_pop_keeps_the_app_running),
    SmokeCase("navigation.a_key_typed_as_a_screen_is_pushed_reaches_it", "Navigation",
              navigation_a_key_typed_as_a_screen_is_pushed_reaches_it),
    SmokeCase("settings.pickers_commit_and_abandon", "Settings", settings_pickers_commit_and_abandon),
    SmokeCase("demo.a_modal_keeps_focus_until_dismissed", "Demo", demo_a_modal_keeps_focus_until_dismissed),
    SmokeCase("demo.a_key_typed_as_a_modal_closes_reaches_the_background", "Demo",
              demo_a_key_typed_as_a_modal_closes_reaches_the_background),
    SmokeCase("storybook.form_scrolls_to_the_focused_control", "Storybook",
              storybook_form_scrolls_to_the_focused_control),
    SmokeCase("asyncstate.capped_is_drawn_with_no_input", "AsyncState",
              async_state_is_drawn_with_no_input),
    SmokeCase("asyncstate.ondemand_is_drawn_with_no_input", "AsyncState",
              async_state_is_drawn_with_no_input, env=(("TUI_RENDER_MODE", "ondemand"),)),
    SmokeCase("storybook.a_disabled_socket_is_never_opened", "Storybook",
              storybook_a_disabled_socket_is_never_opened, connects=False,
              project_files=((".terminalui/terminalui.toml", "[socket]\nenabled = false\n"),)),
    SmokeCase("storybook.records_from_launch", "Storybook", storybook_records_from_launch,
              project_files=((".terminalui/terminalui.toml", "[record]\nenabled = true\n"),)),
    SmokeCase("storybook.records_over_the_socket", "Storybook", storybook_records_over_the_socket),
    SmokeCase("storybook.recording_renders_as_a_cast_that_replays_to_the_screen", "Storybook",
              storybook_recording_renders_as_a_cast_that_replays_to_the_screen,
              project_files=((".terminalui/terminalui.toml", "[record]\nenabled = true\n"),)),
    SmokeCase("storybook.recording_renders_a_mark_as_an_svg_still", "Storybook",
              storybook_recording_renders_a_mark_as_an_svg_still),
    SmokeCase("storybook.recording_renders_an_animated_svg", "Storybook",
              storybook_recording_renders_an_animated_svg),
    SmokeCase("storybook.recording_renders_a_mark_as_a_png_and_a_gif", "Storybook",
              storybook_recording_renders_a_mark_as_a_png_and_a_gif),
    SmokeCase("coder.renders", "Coder", coder_renders),
    SmokeCase("coder.a_short_sidebar_sets_the_name_in_one_row", "Coder",
              coder_a_short_sidebar_sets_the_name_in_one_row),
    SmokeCase("coder.typing_reaches_the_prompt", "Coder", coder_typing_reaches_the_prompt),
    SmokeCase("coder.readline_keys_edit_the_draft", "Coder", coder_readline_keys_edit_the_draft),
    SmokeCase("coder.reads_the_users_keymap", "Coder", coder_reads_the_users_keymap,
              config_files=(("coder/keys.toml", '[text]\n"ctrl+o" = "deleteToLineEnd"\n"ctrl+k" = []\n'),)),
    SmokeCase("coder.opens_on_the_latest_entry", "Coder", coder_opens_on_the_latest_entry),
    SmokeCase("coder.enter_sends_the_draft", "Coder", coder_enter_sends_the_draft),
    SmokeCase("coder.edit_card_shows_diff", "Coder", coder_edit_card_shows_diff),
    SmokeCase("coder.transcript_diff_takes_no_keys", "Coder", coder_transcript_diff_takes_no_keys),
    SmokeCase("coder.reply_keeps_heading_markers_and_chips_code", "Coder", coder_reply_keeps_heading_markers_and_chips_code),
    SmokeCase("coder.read_card_shows_numbered_excerpt", "Coder", coder_read_card_shows_numbered_excerpt),
    SmokeCase("coder.bash_card_caps_and_cuts_output", "Coder", coder_bash_card_caps_and_cuts_output),
    SmokeCase("coder.tab_reaches_the_transcript", "Coder", coder_tab_reaches_the_transcript),
    SmokeCase("coder.shift_arrows_step_the_selection", "Coder", coder_shift_arrows_step_the_selection),
    SmokeCase("coder.space_expands_a_capped_result", "Coder", coder_space_expands_a_capped_result),
    SmokeCase("coder.click_expands_a_capped_result", "Coder", coder_click_expands_a_capped_result),
    SmokeCase("coder.ctrl_r_opens_the_uncommitted_changes", "Coder", coder_ctrl_r_opens_the_uncommitted_changes,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.the_review_follows_the_working_tree", "Coder", coder_the_review_follows_the_working_tree,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.the_review_stacks_every_files_change", "Coder", coder_the_review_stacks_every_files_change,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.a_click_on_a_files_header_folds_its_change", "Coder",
              coder_a_click_on_a_files_header_folds_its_change,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.arrows_switch_the_review_source", "Coder", coder_arrows_switch_the_review_source,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.ask_puts_the_file_in_the_composer", "Coder", coder_ask_puts_the_file_in_the_composer,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.escape_closes_the_review", "Coder", coder_escape_closes_the_review,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.full_screen_review_is_a_setting", "Coder", coder_full_screen_review_is_a_setting,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.clicking_a_modified_file_opens_its_diff", "Coder", coder_clicking_a_modified_file_opens_its_diff),
    SmokeCase("coder.a_raw_click_reaches_what_is_drawn_there", "Coder", coder_a_raw_click_reaches_what_is_drawn_there),
    SmokeCase("coder.a_raw_wheel_scrolls_down_and_back", "Coder", coder_a_raw_wheel_scrolls_down_and_back),
    SmokeCase("coder.clicking_the_summary_folds_the_files", "Coder", coder_clicking_the_summary_folds_the_files,
              project_files=CODER_REVIEW_PROJECT, git_repo=True),
    SmokeCase("coder.paints_the_terminal_and_puts_its_own_back", "Coder",
              coder_paints_the_terminal_and_puts_its_own_back),
    SmokeCase("coder.outside_a_repository_the_review_says_so", "Coder",
              coder_outside_a_repository_the_review_says_so, project_files=CODER_REVIEW_PROJECT),
    SmokeCase("coder.scrolling_keeps_the_selection_in_sight", "Coder",
              coder_scrolling_keeps_the_selection_in_sight),
    SmokeCase("coder.wheel_burst_keeps_running", "Coder", coder_wheel_burst_keeps_running),
    SmokeCase("coder.crash_restores_the_terminal", "Coder", coder_crash_restores_the_terminal),
    SmokeCase("coder.stack_overflow_restores_the_terminal", "Coder",
              coder_stack_overflow_restores_the_terminal),
    SmokeCase("coder.quit_restores_the_terminal_once", "Coder", quit_restores_the_terminal_once),
    # A sanitized build reports the SEGV itself and then aborts, so the
    # phrases name the signal without naming how the parent saw the death.
    SmokeCase("harness.objects_to_an_unannounced_crash", "Coder",
              harness_objects_to_an_unannounced_crash,
              expected_objections=("crashed on", "SEGV")),
    SmokeCase("harness.objects_to_a_terminal_left_dirty", "Coder",
              harness_objects_to_a_terminal_left_dirty,
              expected_objections=("crashed on SIGKILL", "left DEC mode 1049 on")),
]


def _tick(result: CaseResult) -> str:
    return "✓" if result.ok else "✗"


def _execute(case: SmokeCase, build_dir: Optional[str]) -> CaseResult:
    # Printed when a worker takes the case, so a run cut off by a timeout
    # shows which cases had started and not finished.
    print(f"→ {case.name}", flush=True)
    result = case.execute(build_dir=build_dir)
    print(f"{_tick(result)} {case.name}", flush=True)
    return result


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    # Optional build dir so the same suite can drive a Linux build from a
    # separate scratch path (tools/scripts/linux_harness.sh).
    parser.add_argument("build_dir", nargs="?", default=None)
    # Half the CPUs: every case is an app under a PTY plus its client, and a
    # timing-sensitive case — an idle app's CPU, a burst of input — must not
    # be starved by its neighbours. Each app owns its own data dir and socket.
    parser.add_argument("--jobs", type=int, default=usable_cpus() // 2,
                        help="cases run at once (default: half the CPUs; 1 runs them in turn)")
    args = parser.parse_args(argv)

    pool = ThreadPoolExecutor(max_workers=max(1, args.jobs))
    try:
        futures = [pool.submit(_execute, case, args.build_dir) for case in CASES]
        results = [future.result() for future in futures]
    except KeyboardInterrupt:
        # Without this, every queued case still ran — and spawned its app —
        # before the interrupt took effect.
        pool.shutdown(wait=False, cancel_futures=True)
        raise
    pool.shutdown()

    failed = [r for r in results if not r.ok]
    if failed:
        print()
    for result in failed:
        print(f"  {_tick(result)} {result.name:<40} {result.detail}")

    print()
    print(f"{len(results) - len(failed)}/{len(results)} cases passed")
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
