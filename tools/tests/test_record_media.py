#!/usr/bin/env python3
"""A recording must describe the terminal it is made in: vhs's; a showcase
GIF must be the chapter whole, at the speed it plays; and the tutorial's
pictures are rendered from committed logs, recorded only from a step whose
stages pass, and rewritten only when what they show changed.

vhs runs its shell under ttyd and draws it with xterm.js, but the shell
inherits everything the terminal ``record_media.py`` was started from put in
the environment. An app recorded from iTerm2 then saw ``TERM_PROGRAM=iTerm.app``
and chose iTerm2's inline images, which xterm.js does not draw.

Run::

    python3 tools/tests/test_record_media.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import os
import re
import sys
import tempfile
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import record_media  # noqa: E402
from terminalui import glyph_coverage  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402
from terminalui.client import RecordingInfo  # noqa: E402
from terminalui.scenes import CHAPTER_SCENES, README_DEBUG, README_WALK, Scene, SceneFailed, SpinMissed  # noqa: E402
from terminalui.tutorial import RESOURCES, STEPS, Stage, Step  # noqa: E402


def the_host_terminal_is_not_passed_on() -> None:
    host = {
        "TERM_PROGRAM": "iTerm.app", "TERM_PROGRAM_VERSION": "3.5", "TERM_SESSION_ID": "w0t0p0",
        "LC_TERMINAL": "iTerm2", "LC_TERMINAL_VERSION": "3.5", "ITERM_SESSION_ID": "w0t0p0",
        "ITERM_PROFILE": "Default", "TERMINFO": "/Applications/Ghostty.app/terminfo",
        "GHOSTTY_RESOURCES_DIR": "/x", "KITTY_WINDOW_ID": "1", "WEZTERM_PANE": "0",
        "ALACRITTY_WINDOW_ID": "1", "KONSOLE_VERSION": "230", "VTE_VERSION": "7600",
        "WT_SESSION": "id", "TMUX": "/tmp/tmux", "TMUX_PANE": "%1", "STY": "1.pts",
        "COLORFGBG": "15;0",
    }
    environment = record_media.recording_environment(host)
    assert not set(host) & set(environment), sorted(set(host) & set(environment))


def everything_else_is_kept() -> None:
    host = {"PATH": "/usr/bin", "HOME": "/Users/me", "LANG": "en_US.UTF-8",
            "TERMINALUI_BUILD_DIR": ".build-automation/debug", "TERM_PROGRAM": "ghostty"}
    environment = record_media.recording_environment(host)
    assert {key: environment[key] for key in ("PATH", "HOME", "LANG", "TERMINALUI_BUILD_DIR")} == \
        {key: host[key] for key in ("PATH", "HOME", "LANG", "TERMINALUI_BUILD_DIR")}, environment


def colour_is_what_vhs_draws() -> None:
    assert record_media.recording_environment({})["COLORTERM"] == "truecolor"
    assert record_media.recording_environment({"COLORTERM": "no"})["COLORTERM"] == "truecolor"


SHOWCASE_SOURCES = {"3d": "SceneChapter.swift", "canvas": "CanvasChapter.swift"}
CHAPTER_DURATION = re.compile(r"static let duration = ([0-9.]+)")
TAPE_SLEEP = re.compile(r"^Show\nSleep ([0-9.]+)s$", re.MULTILINE)
# What the tape may leave off a chapter, or run past it, in the chapter's
# own seconds: under a frame or two.
CHAPTER_SLACK = 0.25


def showcase_tape(chapter: str) -> str:
    return (record_media.REPO_ROOT / "assets" / f"{chapter}.tape").read_text()


def each_showcase_tape_records_its_chapter_whole() -> None:
    for chapter, source in SHOWCASE_SOURCES.items():
        tape = showcase_tape(chapter)
        pace = record_media.showcase_pace(tape)
        assert 0 < pace <= 1, (chapter, pace)
        assert f"TERMINALUI_SHOWCASE={chapter} " in tape, chapter
        swift = (record_media.REPO_ROOT / "Examples" / "Showcase" / source).read_text()
        duration = float(CHAPTER_DURATION.search(swift).group(1))
        recorded = float(TAPE_SLEEP.search(tape).group(1)) * pace
        assert abs(recorded - duration) <= CHAPTER_SLACK, (chapter, recorded, duration)


def captured(times: list[float]) -> Path:
    folder = Path(tempfile.mkdtemp())
    for index, moment in enumerate(times):
        frame = folder / f"frame-text-{index + 1:05d}.png"
        frame.write_bytes(b"")
        os.utime(frame, (moment, moment))
    return folder


def a_frame_lasts_as_long_as_it_was_on_screen_at_the_apps_pace() -> None:
    folder = captured([100.0, 100.1, 100.15, 100.25])
    timed = record_media.showcase_frames(folder, 0.25)
    assert [path.name for path, _ in timed] == sorted(path.name for path in folder.iterdir()), timed
    assert [round(seconds, 4) for _, seconds in timed] == [0.025, 0.0125, 0.025, 0.025], timed


def a_recorder_that_fell_behind_is_refused() -> None:
    # At a quarter speed the app draws a frame every fifth of a second; a
    # capture that waited longer missed one.
    folder = captured([100.0, 100.1, 100.35])
    try:
        record_media.showcase_frames(folder, 0.25)
    except SystemExit as refusal:
        assert "fell behind" in str(refusal), refusal
    else:
        raise AssertionError("a recording that missed a frame was accepted")


# MARK: - The tutorial's pictures

def every_step_has_a_preview_and_its_double_from_its_own_log() -> None:
    previews = {(picture.log, picture.output.name) for picture in record_media.pictures()
                if picture.output.name.startswith("preview-")}
    expected = {(step.name, f"preview-{step.name}{suffix}.png") for step in STEPS for suffix in ("", "@2x")}
    assert previews == expected, sorted(previews ^ expected)


def every_chapter_has_a_card_and_its_double_with_the_fox() -> None:
    cards = [picture for picture in record_media.pictures() if picture.output.name.startswith("card-")]
    assert {(picture.log, picture.output.name) for picture in cards} == {
        (step, f"card-ch{chapter}{suffix}.png") for chapter, step in record_media.CARD_STEP.items()
        for suffix in ("", "@2x")}, cards
    for picture in cards:
        assert "--card" in picture.arguments, picture
        assert str(record_media.LOGO) in picture.arguments, picture


def every_picture_is_rendered_alike() -> None:
    settings = ["--font", "bundled", "--missing-glyph", "fail", "--palette", "catppuccin-mocha", "--font-size", "15"]
    for picture in record_media.pictures():
        command = record_media.render_command(Path("swtui"), Path("logs"), picture, Path("out.png"))
        assert command[:4] == ["swtui", "record", "render", f"logs/{picture.log}.tuirec"], command
        assert command[-2:] == ["-o", "out.png"], command
        for flag, value in zip(settings[::2], settings[1::2]):
            assert command[command.index(flag) + 1] == value, (flag, command)
        assert command.count("--missing-glyph") == 1, command
        # The bundled fallbacks, by absolute path: swtui runs from a
        # directory of its own.
        fallbacks = [command[index + 1] for index, flag in enumerate(command) if flag == "--fallback-font"]
        assert fallbacks == [str(path) for path in glyph_coverage.FALLBACK_FONTS], command
        assert all(Path(path).is_absolute() and Path(path).exists() for path in fallbacks), fallbacks
        if picture.output.suffix == ".png":
            assert command[command.index("--at") + 1] == record_media.PREVIEW_MARK, command
            assert command[command.index("--scale") + 1] == ("2" if "@2x" in picture.output.name else "1"), command


def every_chapter_has_its_film_from_its_scenes_log() -> None:
    films = {(picture.log, picture.output) for picture in record_media.pictures()
             if picture.output.name.startswith("demo-ch")}
    assert films == {(scene.name, RESOURCES / f"{scene.name}.gif") for scene in CHAPTER_SCENES.values()}, films
    for picture in record_media.pictures():
        if picture.output.suffix == ".gif":
            # The whole log, as it plays, at 1×.
            assert picture.arguments == ("--format", "gif"), picture
    assert record_media.budget(record_media.Picture("demo-ch1", RESOURCES / "demo-ch1.gif", ())) == 150_000


ASSETS = record_media.REPO_ROOT / "assets"


def the_readme_and_the_landing_are_drawn_from_their_scenes() -> None:
    readme = {(picture.log, picture.output, picture.arguments) for picture in record_media.pictures()
              if picture.output.parent == ASSETS}
    assert readme == {
        (README_WALK.name, ASSETS / "demo.gif", ("--format", "gif")),
        (README_WALK.name, ASSETS / "demo.svg", ("--format", "svg")),
        (README_DEBUG.name, ASSETS / "debug.gif", ("--format", "gif")),
    }, readme
    budgets = {name: record_media.budget(record_media.Picture("x", ASSETS / name, ()))
               for name in ("demo.gif", "demo.svg", "debug.gif")}
    assert budgets == {"demo.gif": 2_000_000, "demo.svg": 2_000_000, "debug.gif": 800_000}, budgets


def the_readme_shows_its_films_and_the_landing_the_svg_with_the_gif_a_line_away() -> None:
    readme = (record_media.REPO_ROOT / "README.md").read_text()
    assert 'src="assets/demo.gif"' in readme and 'src="assets/debug.gif"' in readme
    landing = (record_media.REPO_ROOT / ".github" / "pages" / "index.html").read_text()
    assert '<img src="demo.svg"' in landing, "the landing shows the animated SVG"
    workflow = (record_media.REPO_ROOT / ".github" / "workflows" / "docs.yml").read_text()
    for name in ("demo.svg", "demo.gif"):
        assert f"cp assets/{name} docs-site/{name}" in workflow, f"the site carries {name}"


def a_log_drawing_what_no_bundled_font_has_is_refused_before_it_is_drawn() -> None:
    with tempfile.TemporaryDirectory() as scratch:
        log = Path(scratch) / "korean.tuirec"
        log.write_text('{"tuirec":1,"cols":4,"rows":1,"cursor":"hidden","app":"X","env":{}}\n'
                       '{"style":0,"fg":null,"bg":null}\n'
                       '{"t":0,"frame":1,"rows":[[0,[[0,"ok 한"]]]]}\n', encoding="utf-8")
        picture = record_media.Picture("korean", Path(scratch) / "preview-x.png", ())
        # An swtui that is not there: the refusal comes before it is run.
        draw = record_media.drawing_with(Path(scratch) / "no-swtui")
        try:
            draw(log, picture, Path(scratch) / "out.png")
        except SystemExit as refusal:
            assert "한" in str(refusal) and "run tools/scripts/subset_fonts.py" in str(refusal), refusal
        else:
            raise AssertionError("a log drawing a character no bundled font has was drawn")


def only_a_chapter_renders_only_its_pictures() -> None:
    names = {picture.output.name for picture in record_media.pictures("3")}
    assert "demo-ch3.gif" in names and "card-ch3.png" in names, names
    assert not any(name.startswith(("demo-ch1", "card-ch1", "preview-tasks-")) for name in names), names


class FakeClient:
    """Answers the record verbs as an app does, writing nothing."""

    def __init__(self) -> None:
        self.calls: list[tuple] = []

    def record_start(self, path, label=None) -> RecordingInfo:
        self.calls.append(("start", Path(path).name, label))
        return RecordingInfo(path=str(path), frames=1, marks=1, duration_ms=0, active=True)

    def record_stop(self) -> RecordingInfo:
        self.calls.append(("stop",))
        return RecordingInfo(path=None, frames=1, marks=1, duration_ms=0, active=False)


def a_preview_is_recorded_at_its_stage_once_it_passed() -> None:
    step = Step("tasks9-01-01", [Stage(shows=["a"]), Stage(shows=["b"]), Stage(shows=["c"])], preview=1)
    client = FakeClient()
    installed: list[Path] = []

    def run(step: Step, on_stage) -> None:
        for index, stage in enumerate(step.stages):
            on_stage(client, index, stage)
            client.calls.append(("passed", index))

    with tempfile.TemporaryDirectory() as work:
        failure = record_media.record_preview(step, lambda recorded: installed.append(recorded), run=run,
                                              work=Path(work))
    assert failure is None, failure
    assert client.calls == [("passed", 0), ("start", "tasks9-01-01.tuirec", record_media.PREVIEW_MARK), ("stop",),
                            ("passed", 1), ("passed", 2)], client.calls
    assert [path.name for path in installed] == ["tasks9-01-01.tuirec"], installed


def a_step_that_fails_writes_nothing() -> None:
    step = Step("tasks9-01-01", [Stage(shows=["a"])])
    installed: list[Path] = []
    with tempfile.TemporaryDirectory() as work:
        failure = record_media.record_preview(step, lambda recorded: installed.append(recorded),
                                              run=lambda step, on_stage: "stage 1: does not show ['a']",
                                              work=Path(work))
    assert failure == "stage 1: does not show ['a']", failure
    assert installed == [], installed


SCENE = Scene("demo-ch9", "tasks90101", [])


def a_scene_that_fails_writes_nothing() -> None:
    installed: list[Path] = []

    def record(scene, path, build_dir) -> None:
        path.write_bytes(b"half a film")
        raise SceneFailed("beat 2: does not show ['Delete task?']")

    with tempfile.TemporaryDirectory() as work:
        failure = record_media.record_scene(SCENE, Path("build"), lambda recorded: installed.append(recorded),
                                            record=record, work=Path(work))
    assert failure == "beat 2: does not show ['Delete task?']", failure
    assert installed == [], installed


def a_scene_whose_spinner_was_missed_is_recorded_again() -> None:
    installed: list[bytes] = []
    attempts: list[int] = []

    def record(scene, path, build_dir) -> None:
        attempts.append(len(attempts))
        assert not path.exists(), "an attempt starts from no log"
        path.write_bytes(b"attempt %d" % len(attempts))
        if len(attempts) < 2:
            raise SpinMissed("the spinner turned past ⠋ before its screen was marked")

    with tempfile.TemporaryDirectory() as work:
        failure = record_media.record_scene(SCENE, Path("build"),
                                            lambda recorded: installed.append(recorded.read_bytes()),
                                            record=record, work=Path(work))
    assert failure is None, failure
    assert installed == [b"attempt 2"], installed


def a_spinner_missed_every_time_fails_in_the_end() -> None:
    def record(scene, path, build_dir) -> None:
        raise SpinMissed("the spinner turned past ⠋ before its screen was marked")

    with tempfile.TemporaryDirectory() as work:
        failure = record_media.record_scene(SCENE, Path("build"), lambda recorded: None, record=record,
                                            work=Path(work))
    assert failure is not None and "turned past" in failure, failure


def draws(content: bytes):
    def draw(log: Path, picture: record_media.Picture, output: Path) -> None:
        output.write_bytes(content + log.read_bytes())
    return draw


def a_recording_that_shows_the_same_leaves_everything_as_it_was() -> None:
    with tempfile.TemporaryDirectory() as scratch:
        root = Path(scratch)
        log, recorded = root / "committed.tuirec", root / "work" / "fresh.tuirec"
        recorded.parent.mkdir()
        log.write_bytes(b"old times")
        recorded.write_bytes(b"new times")
        picture = record_media.Picture("committed", root / "preview-x.png", ())
        picture.output.write_bytes(b"pixels")
        # The renderer draws the same pixels from either log.
        changed = record_media.install(recorded, log, [picture], lambda log, picture, output: output.write_bytes(b"pixels"))
        assert not changed
        assert log.read_bytes() == b"old times" and picture.output.read_bytes() == b"pixels"


def a_recording_that_shows_something_else_replaces_the_log_and_its_pictures() -> None:
    with tempfile.TemporaryDirectory() as scratch:
        root = Path(scratch)
        log, recorded = root / "logs" / "committed.tuirec", root / "work" / "fresh.tuirec"
        recorded.parent.mkdir()
        recorded.write_bytes(b"new")
        pictures = [record_media.Picture("committed", root / "preview-x.png", ()),
                    record_media.Picture("committed", root / "preview-x@2x.png", ())]
        pictures[0].output.write_bytes(b"pixels old")
        assert record_media.install(recorded, log, pictures, draws(b"pixels "))
        assert log.read_bytes() == b"new"
        assert [picture.output.read_bytes() for picture in pictures] == [b"pixels new", b"pixels new"]


def a_picture_over_its_budget_is_refused() -> None:
    with tempfile.TemporaryDirectory() as scratch:
        root = Path(scratch)
        log, recorded = root / "committed.tuirec", root / "fresh.tuirec"
        recorded.write_bytes(b"new")
        picture = record_media.Picture("committed", root / "preview-x@2x.png", ())
        try:
            record_media.install(recorded, log, [picture], draws(b"x" * (record_media.budget(picture) + 1)))
        except SystemExit as refusal:
            assert "preview-x@2x.png" in str(refusal) and "budget" in str(refusal), refusal
        else:
            raise AssertionError("a picture over its budget was written")
        assert not log.exists() and not picture.output.exists()


def every_committed_picture_has_its_log_and_keeps_to_its_budget() -> None:
    for picture in record_media.pictures():
        assert (record_media.LOGS / f"{picture.log}.tuirec").exists(), f"no log for {picture.output.name}"
        size = picture.output.stat().st_size
        assert size <= record_media.budget(picture), f"{picture.output.name}: {size} bytes"


def the_pages_show_each_preview_by_its_name() -> None:
    # DocC finds an @2x beside the file a page names; the page names the 1x.
    tutorials = "".join(path.read_text() for path in (RESOURCES.parent / "Tutorials").glob("*.tutorial"))
    for picture in record_media.pictures():
        if "@2x" not in picture.output.name and picture.output.parent == RESOURCES:
            assert f'source: "{picture.output.name}"' in tutorials, picture.output.name


CASES: list[tuple[str, Callable[[], None]]] = [
    ("the host terminal is not passed on", the_host_terminal_is_not_passed_on),
    ("everything else is kept", everything_else_is_kept),
    ("colour is what vhs draws", colour_is_what_vhs_draws),
    ("each showcase tape records its chapter whole", each_showcase_tape_records_its_chapter_whole),
    ("a frame lasts as long as it was on screen, at the app's pace",
     a_frame_lasts_as_long_as_it_was_on_screen_at_the_apps_pace),
    ("a recorder that fell behind is refused", a_recorder_that_fell_behind_is_refused),
    ("every step has a preview and its double, from its own log",
     every_step_has_a_preview_and_its_double_from_its_own_log),
    ("every chapter has a card and its double, with the fox", every_chapter_has_a_card_and_its_double_with_the_fox),
    ("every picture is rendered alike", every_picture_is_rendered_alike),
    ("every chapter has its film, from its scene's log", every_chapter_has_its_film_from_its_scenes_log),
    ("only a chapter renders only its pictures", only_a_chapter_renders_only_its_pictures),
    ("the README and the landing are drawn from their scenes", the_readme_and_the_landing_are_drawn_from_their_scenes),
    ("the README shows its films, and the landing the SVG with the GIF a line away",
     the_readme_shows_its_films_and_the_landing_the_svg_with_the_gif_a_line_away),
    ("a log drawing what no bundled font has is refused before it is drawn",
     a_log_drawing_what_no_bundled_font_has_is_refused_before_it_is_drawn),
    ("a scene that fails writes nothing", a_scene_that_fails_writes_nothing),
    ("a scene whose spinner was missed is recorded again", a_scene_whose_spinner_was_missed_is_recorded_again),
    ("a spinner missed every time fails in the end", a_spinner_missed_every_time_fails_in_the_end),
    ("a preview is recorded at its stage, once it passed", a_preview_is_recorded_at_its_stage_once_it_passed),
    ("a step that fails writes nothing", a_step_that_fails_writes_nothing),
    ("a recording that shows the same leaves everything as it was",
     a_recording_that_shows_the_same_leaves_everything_as_it_was),
    ("a recording that shows something else replaces the log and its pictures",
     a_recording_that_shows_something_else_replaces_the_log_and_its_pictures),
    ("a picture over its budget is refused", a_picture_over_its_budget_is_refused),
    ("every committed picture has its log and keeps to its budget",
     every_committed_picture_has_its_log_and_keeps_to_its_budget),
    ("the pages show each preview by its name", the_pages_show_each_preview_by_its_name),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
