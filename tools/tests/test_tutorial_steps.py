#!/usr/bin/env python3
"""The tutorial's step list must cover every step, and its driver check
each stage before anything sees it.

``tools/terminalui/tutorial.py`` lists, for each code step, the stages
``check_tutorial_steps.py`` drives it through and the one its preview
captures. A step file with no entry would gate nothing; an entry with no
file would fail the check for the wrong reason. ``run_step`` drives both
the check and the recordings: a stage's keys, then its checks, and only
then the caller's ``on_stage``, which records a preview — so no picture is
taken of a screen that failed.

Run::

    python3 tools/tests/test_tutorial_steps.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import sys
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import tempfile  # noqa: E402
import record_media  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402
from terminalui.tutorial import (  # noqa: E402
    STEPS, Click, Loaded, Press, Stage, StageFailed, Step, Type, app_samples, drive, launches, locate,
    package_identity, step_files, write_package,
)


def every_step_file_is_listed_once() -> None:
    listed = [step.name for step in STEPS]
    files = [path.stem for path in step_files()]
    assert sorted(listed) == files, f"listed but no file: {sorted(set(listed) - set(files))}; " \
                                    f"file but not listed: {sorted(set(files) - set(listed))}"
    assert len(set(listed)) == len(listed), "a step is listed twice"


def the_pages_apps_are_built() -> None:
    names = app_samples()
    for page in ("pageREADME1", "pageREADME2", "pageTerminalUI1", "pageGettingStarted1"):
        assert page in names, f"{page} is not among {sorted(names)}"


def an_excerpt_is_not_an_app() -> None:
    with tempfile.TemporaryDirectory() as folder:
        page = Path(folder) / "Page.md"
        page.write_text("```swift\n@main\nstruct Part {}\n```\n"
                        "```swift\nimport TerminalUI\n@main\nstruct Whole {}\n```\n"
                        "```bash\nimport TerminalUI @main\n```\n", encoding="utf-8")
        assert app_samples([page]) == {"pagePage1": "import TerminalUI\n@main\nstruct Whole {}\n"}


def every_preview_names_one_of_its_stages() -> None:
    for step in STEPS:
        assert 0 <= step.preview < len(step.stages), f"{step.name}: no stage {step.preview}"
        assert not step.stages[step.preview].quits, f"{step.name}: its preview is of an app that quit"


def every_stage_checks_something() -> None:
    for step in STEPS:
        for index, stage in enumerate(step.stages):
            assert stage.shows or stage.hides or stage.quits, f"{step.name} stage {index + 1}"


def a_quit_ends_the_steps() -> None:
    for step in STEPS:
        assert not any(stage.quits for stage in step.stages[:-1]), step.name


def a_relaunch_starts_a_new_run() -> None:
    first, second, third = Stage([Press("down")]), Stage(relaunch=True), Stage()
    runs = launches(Step("x", [first, second, third]))
    assert runs == [[(0, first)], [(1, second), (2, third)]], runs


def a_click_lands_where_its_text_is_drawn() -> None:
    assert locate("Tasks\n  ☐ Ship it\n", "Ship it") == (4, 1)


def the_steps_name_the_checkout_as_swiftpm_does() -> None:
    assert package_identity(Path("/work/.claude/worktrees/Agent-1")) == "agent-1"
    with tempfile.TemporaryDirectory() as scratch:
        write_package(Path(scratch))
        manifest = (Path(scratch) / "Package.swift").read_text()
    root = Path(__file__).resolve().parents[2]
    assert f'package: "{package_identity(root)}"' in manifest, manifest


class FakeApp:
    """An app the driver can press keys at, whose screen is ``screens``
    in turn, one per check."""

    def __init__(self, screens: list[str]) -> None:
        self.screens = screens
        self.sent: list[str] = []

    def send_key(self, key: str, *modifiers: str) -> None:
        self.sent.append("+".join([*modifiers, key]))

    def send_text(self, text: str) -> None:
        self.sent.append(text)

    def mouse_click(self, x: int, y: int) -> None:
        self.sent.append(f"click {x},{y}")

    def text(self) -> str:
        return self.screens.pop(0) if len(self.screens) > 1 else self.screens[0]

    def contains(self, needle: str) -> bool:
        return needle in self.screens[0]

    def wait_until(self, predicate, timeout: float = 0) -> bool:
        return predicate(self)

    def wait_for_exit(self, timeout: float):
        return 0


def on_stage_follows_each_stage_that_passed() -> None:
    app = FakeApp(["one", "two", "three"])
    seen: list[tuple[int, list[str]]] = []
    run = [(0, Stage([Press("down")], shows=["one"])), (1, Stage([Type("x")], shows=["two"])),
           (2, Stage([Press("tab", ("shift",))], shows=["three"]))]
    drive(app, run, lambda client, index, stage: seen.append((index, list(app.sent))))
    assert seen == [(0, ["down"]), (1, ["down", "x"]), (2, ["down", "x", "shift+tab"])], seen


def nothing_follows_a_stage_that_failed() -> None:
    app = FakeApp(["one", "not what it should be"])
    seen: list[int] = []
    run = [(0, Stage(shows=["one"])), (1, Stage([Press("down")], shows=["two"])), (2, Stage(shows=["three"]))]
    try:
        drive(app, run, lambda client, index, stage: seen.append(index))
    except StageFailed as failure:
        assert str(failure).startswith("stage 2: does not show ['two']"), failure
    else:
        raise AssertionError("a stage whose screen was wrong passed")
    assert seen == [0], seen


def an_error_inside_a_stage_is_named_by_its_stage() -> None:
    def broken(client, index, stage) -> None:
        raise OSError("the socket closed")
    try:
        drive(FakeApp(["one"]), [(4, Stage(shows=["one"]))], broken)
    except StageFailed as failure:
        assert str(failure) == "stage 5: OSError: the socket closed", failure
    else:
        raise AssertionError("an error in on_stage was lost")


def a_load_that_never_ends_fails_its_stage() -> None:
    try:
        drive(FakeApp(["Loading…"]), [(0, Stage([Loaded("3 open")], shows=["3 open"]))])
    except StageFailed as failure:
        assert "the load never showed '3 open'" in str(failure), failure
    else:
        raise AssertionError("a load that never ended passed")


def a_click_is_sent_where_its_text_is() -> None:
    app = FakeApp(["Tasks\n  ☐ Ship it\n"])
    drive(app, [(0, Stage([Click("Ship it")], shows=["Ship it"]))])
    assert app.sent == ["click 4,1"], app.sent


def a_step_knows_its_chapter() -> None:
    assert Step("tasks-03-02", []).chapter == 1
    assert Step("tasks5-03-01", []).chapter == 5
    assert {step.chapter for step in STEPS} == set(record_media.CARD_STEP)


def only_picks_a_step_or_its_chapter() -> None:
    step = Step("tasks4-02-01", [])
    assert record_media.wanted(step, None)
    assert record_media.wanted(step, "tasks4-02-01")
    assert record_media.wanted(step, "4")
    assert not record_media.wanted(step, "5")
    assert not record_media.wanted(step, "tasks4-03-01")


CASES: list[tuple[str, Callable[[], None]]] = [
    ("every step file is listed once", every_step_file_is_listed_once),
    ("the pages' apps are built", the_pages_apps_are_built),
    ("an excerpt is not an app", an_excerpt_is_not_an_app),
    ("every preview names one of its stages", every_preview_names_one_of_its_stages),
    ("every stage checks something", every_stage_checks_something),
    ("a quit ends the steps", a_quit_ends_the_steps),
    ("a relaunch starts a new run", a_relaunch_starts_a_new_run),
    ("a click lands where its text is drawn", a_click_lands_where_its_text_is_drawn),
    ("the steps name the checkout as SwiftPM does", the_steps_name_the_checkout_as_swiftpm_does),
    ("on_stage follows each stage that passed, after its keys", on_stage_follows_each_stage_that_passed),
    ("nothing follows a stage that failed", nothing_follows_a_stage_that_failed),
    ("an error inside a stage is named by its stage", an_error_inside_a_stage_is_named_by_its_stage),
    ("a load that never ends fails its stage", a_load_that_never_ends_fails_its_stage),
    ("a click is sent where its text is", a_click_is_sent_where_its_text_is),
    ("a step knows its chapter", a_step_knows_its_chapter),
    ("--only picks a step or its chapter", only_picks_a_step_or_its_chapter),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
