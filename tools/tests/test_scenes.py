#!/usr/bin/env python3
"""The films the docs show are played by ``scenes.py``: a beat's keys, its
checks, then how long the picture shows its screen; the README's walk
goes to each page by its title; a load's spinner is shown turn by turn.

Run::

    python3 tools/tests/test_scenes.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import sys
from pathlib import Path
from typing import Callable, Optional

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui import scenes  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402
from terminalui.scenes import Beat, SceneFailed, Spin, Visit  # noqa: E402
from terminalui.tutorial import COLUMNS, ROWS, STEPS, Press, Type, binary_name  # noqa: E402


class FakeApp:
    """An app whose screen is what ``screens`` says after each key, and
    a recording that writes down its marks; both log into ``calls``."""

    def __init__(self, screens: Optional[dict[str, str]] = None, start: str = "") -> None:
        self.screen = start
        self.screens = screens or {}
        self.calls: list[tuple] = []
        # What the screen turns to the next time it is looked at, as an
        # app's own timer would turn it.
        self.ticks: list[str] = []

    def send_key(self, key: str, *modifiers: str) -> None:
        self.calls.append(("key", key, *modifiers))
        self.screen = self.screens.get(key, self.screen)

    def send_text(self, text: str) -> None:
        self.calls.append(("text", text))
        self.screen = self.screens.get(text, self.screen + text)

    def text(self) -> str:
        if self.ticks:
            self.screen = self.ticks.pop(0)
        return self.screen

    def contains(self, needle: str) -> bool:
        return needle in self.text()

    def wait_until(self, predicate, timeout: float = 0.0, interval: float = 0.0) -> bool:
        for _ in range(len(self.ticks) + 1):
            if predicate(self):
                return True
        return False

    def storybook_page_title(self) -> str:
        return self.text()

    # The recording.

    def hold(self, seconds: float, label: Optional[str] = None) -> None:
        self.calls.append(("hold", seconds, label, self.screen))

    def live(self, seconds: float, label: Optional[str] = None) -> None:
        self.calls.append(("live", seconds, label, self.screen))


def marks(app: FakeApp) -> list[tuple]:
    return [call for call in app.calls if call[0] in ("hold", "live")]


def failure_of(play: Callable[[], None]) -> str:
    try:
        play()
    except SceneFailed as failure:
        return str(failure)
    raise AssertionError("the scene played on")


# MARK: - Beats

def a_beat_sends_its_keys_checks_the_screen_then_holds_it() -> None:
    app = FakeApp({"down": "▸ Build a task list"})
    Beat([Press("down")], hold=0.4, shows=["▸ Build"]).play(app, app)
    assert app.calls == [("key", "down"), ("hold", 0.4, None, "▸ Build a task list")], app.calls


def a_beat_that_does_not_show_what_it_says_holds_nothing() -> None:
    app = FakeApp({"down": "▸ Ship it"})
    failure = failure_of(lambda: Beat([Press("down")], hold=0.4, shows=["▸ Build"]).play(app, app))
    assert "▸ Build" in failure, failure
    assert marks(app) == [], app.calls


def a_beat_can_hide_what_it_says_is_gone() -> None:
    app = FakeApp({"enter": "Delete task?"})
    failure = failure_of(lambda: Beat([Press("enter")], hold=1, hides=["Delete task?"]).play(app, app))
    assert "Delete task?" in failure, failure


def a_live_beat_plays_what_is_drawn_and_names_its_mark() -> None:
    app = FakeApp()
    Beat([Press("f1")], live=3.0, label="overlay").play(app, app)
    assert marks(app) == [("live", 3.0, "overlay", "")], app.calls


def a_beat_holds_or_plays_live_never_both_nor_neither() -> None:
    for wrong in ({}, {"hold": 1.0, "live": 1.0}):
        try:
            Beat([Press("down")], **wrong)
        except ValueError:
            continue
        raise AssertionError(f"a beat with {wrong} was made")


def typing_shows_each_letter_for_its_beat_and_the_last_longer() -> None:
    beats = scenes.typing("fox", every=0.09, last=0.49, shows=["❯ fox"])
    assert [beat.keys for beat in beats] == [[Type("f")], [Type("o")], [Type("x")]], beats
    assert [beat.hold for beat in beats] == [0.09, 0.09, 0.49], beats
    assert [list(beat.shows) for beat in beats] == [[], [], ["❯ fox"]], beats


def presses_hold_each_key_and_check_where_the_last_lands() -> None:
    beats = scenes.presses("down", 3, every=0.3, last=0.6, shows=["▸ ☐ Feed the fox"])
    assert [beat.keys for beat in beats] == [[Press("down")]] * 3, beats
    assert [beat.hold for beat in beats] == [0.3, 0.3, 0.6], beats
    assert [list(beat.shows) for beat in beats] == [[], [], ["▸ ☐ Feed the fox"]], beats


def a_scene_names_the_beat_that_failed() -> None:
    app = FakeApp({"down": "x"})
    scene = scenes.Scene("demo-ch9", "tasks90101", [Beat(hold=1), Beat([Press("down")], hold=1, shows=["y"])])
    failure = failure_of(lambda: scene.play(app, app))
    assert failure.startswith("beat 2: "), failure


# MARK: - The README's walk

def a_visit_goes_down_to_its_page_holding_each_page_it_passes() -> None:
    app = FakeApp({"down": ""}, start="VStack")
    pages = iter(["HStack", "ZStack", "SplitView"])
    app.send_key = lambda key, *modifiers: (app.calls.append(("key", key)), setattr(app, "screen", next(pages)))
    Visit("SplitView", dwell=2.25, every=0.25).play(app, app)
    assert app.calls == [("key", "down"), ("hold", 0.25, None, "HStack"),
                         ("key", "down"), ("hold", 0.25, None, "ZStack"),
                         ("key", "down"), ("hold", 2.25, "SplitView", "SplitView")], app.calls


def a_visit_to_the_page_on_screen_presses_nothing() -> None:
    app = FakeApp(start="VStack")
    Visit("VStack", dwell=2.5).play(app, app)
    assert app.calls == [("hold", 2.5, "VStack", "VStack")], app.calls


def a_visit_to_an_animated_page_plays_it_live() -> None:
    app = FakeApp({"down": "MorseTicker"}, start="DotMatrixText")
    Visit("MorseTicker", dwell=3.0, live=True).play(app, app)
    assert marks(app) == [("live", 3.0, "MorseTicker", "MorseTicker")], app.calls


def a_visit_past_the_last_page_fails_naming_its_page() -> None:
    app = FakeApp({"down": "MorseTicker"}, start="DotMatrixText")
    failure = failure_of(lambda: Visit("Gauge", dwell=1).play(app, app))
    assert "Gauge" in failure and "MorseTicker" in failure, failure


# MARK: - A load's spinner

def a_spin_holds_each_turn_from_the_first_glyph() -> None:
    app = FakeApp(start="⠙ Loading tasks…")
    # The spinner comes round to its first glyph, then turns once a look.
    app.ticks = ["⠹ Loading tasks…", "⠏ Loading tasks…", "⠋ Loading tasks…", "⠋ Loading tasks…",
                 "⠙ Loading tasks…", "⠙ Loading tasks…", "⠹ Loading tasks…", "⠹ Loading tasks…"]
    Spin(screens=3, every=0.1).play(app, app)
    assert [call[3] for call in marks(app)] == ["⠋ Loading tasks…", "⠙ Loading tasks…", "⠹ Loading tasks…"], \
        app.calls
    assert {call[1] for call in marks(app)} == {0.1}, app.calls


def a_spin_starts_as_its_first_glyph_arrives_not_on_one_about_to_turn() -> None:
    # On its first glyph already, the spinner may turn at any moment: the
    # spin waits for it to come round again.
    app = FakeApp(start="⠋ Loading tasks…")
    app.ticks = ["⠋ Loading tasks…", "⠙ Loading tasks…", "⠏ Loading tasks…", "⠋ Loading tasks…",
                 "⠋ Loading tasks…"]
    Spin(screens=1, every=0.1).play(app, app)
    assert [call[3] for call in marks(app)] == ["⠋ Loading tasks…"], app.calls
    assert app.ticks == [], app.ticks


def a_spinner_that_turned_while_it_was_marked_fails() -> None:
    app = FakeApp()
    app.ticks = ["⠏ Loading tasks…", "⠋ Loading tasks…", "⠙ Loading tasks…"]
    try:
        Spin(screens=2, every=0.1).play(app, app)
    except scenes.SpinMissed as failure:
        assert "turned" in str(failure), failure
    else:
        raise AssertionError("a mark on a turn the spin did not see was kept")


def a_spinner_that_never_shows_fails() -> None:
    app = FakeApp(start="3 open")
    failure = failure_of(lambda: Spin(screens=2).play(app, app))
    assert "⠋" in failure, failure


# MARK: - The scenes

def every_chapter_has_a_scene_of_its_last_step() -> None:
    last = {step.chapter: step.name for step in STEPS}
    assert sorted(scenes.CHAPTER_SCENES) == sorted(last), sorted(scenes.CHAPTER_SCENES)
    for chapter, scene in scenes.CHAPTER_SCENES.items():
        assert scene.name == f"demo-ch{chapter}", scene.name
        assert scene.app == binary_name(last[chapter]), (chapter, scene.app)
        assert (scene.columns, scene.rows) == (COLUMNS, ROWS), scene


def the_readme_is_recorded_in_the_window_storybook_pages_fit() -> None:
    assert (scenes.README_COLUMNS, scenes.README_ROWS) == (97, 37)
    for scene, app in ((scenes.README_WALK, "Storybook"), (scenes.README_DEBUG, "Demo")):
        assert scene.app == app, scene.app
        assert (scene.columns, scene.rows) == (scenes.README_COLUMNS, scenes.README_ROWS), scene


def the_walk_visits_each_landmark_once() -> None:
    titles = [beat.title for beat in scenes.README_WALK.beats if isinstance(beat, Visit)]
    assert len(titles) == len(set(titles)), titles
    assert titles[0] == "VStack", titles


CASES: list[tuple[str, Callable[[], None]]] = [
    ("a beat sends its keys, checks the screen, then holds it",
     a_beat_sends_its_keys_checks_the_screen_then_holds_it),
    ("a beat that does not show what it says holds nothing", a_beat_that_does_not_show_what_it_says_holds_nothing),
    ("a beat can hide what it says is gone", a_beat_can_hide_what_it_says_is_gone),
    ("a live beat plays what is drawn, and names its mark", a_live_beat_plays_what_is_drawn_and_names_its_mark),
    ("a beat holds or plays live, never both nor neither", a_beat_holds_or_plays_live_never_both_nor_neither),
    ("typing shows each letter for its beat, and the last longer",
     typing_shows_each_letter_for_its_beat_and_the_last_longer),
    ("presses hold each key and check where the last lands", presses_hold_each_key_and_check_where_the_last_lands),
    ("a scene names the beat that failed", a_scene_names_the_beat_that_failed),
    ("a visit goes down to its page, holding each page it passes",
     a_visit_goes_down_to_its_page_holding_each_page_it_passes),
    ("a visit to the page on screen presses nothing", a_visit_to_the_page_on_screen_presses_nothing),
    ("a visit to an animated page plays it live", a_visit_to_an_animated_page_plays_it_live),
    ("a visit past the last page fails, naming its page", a_visit_past_the_last_page_fails_naming_its_page),
    ("a spin holds each turn from the first glyph", a_spin_holds_each_turn_from_the_first_glyph),
    ("a spin starts as its first glyph arrives, not on one about to turn",
     a_spin_starts_as_its_first_glyph_arrives_not_on_one_about_to_turn),
    ("a spinner that turned while it was marked fails", a_spinner_that_turned_while_it_was_marked_fails),
    ("a spinner that never shows fails", a_spinner_that_never_shows_fails),
    ("every chapter has a scene of its last step", every_chapter_has_a_scene_of_its_last_step),
    ("the README is recorded in the window Storybook pages fit",
     the_readme_is_recorded_in_the_window_storybook_pages_fit),
    ("the walk visits each landmark once", the_walk_visits_each_landmark_once),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
