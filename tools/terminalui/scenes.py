"""The films the documentation shows, as what a driver does and how long
the picture shows each screen.

A scene is a run of beats played against a debug app over its socket while
the framework records it (``recording.Recording``). A beat sends its keys,
checks the screen says what the film is about, then marks it: held for so
many seconds of the picture, which takes no real time, or played live for
what moves on its own. A held screen is the screen at its mark whatever
the machine's timing, so a film of input alone records the same pictures
every time, and ``record_media.install`` then keeps the committed log.

- ``CHAPTER_SCENES``: each tutorial chapter's intro GIF, driven through the
  chapter's last code step — the story its vhs tape told, with the tape's
  timings as holds.
- ``README_WALK``: the README's walk through the Storybook sidebar, which
  goes to each landmark by its title, so a page added before one lengthens
  the walk instead of moving its dwell to another page.
- ``README_DEBUG``: the debug tools opening in turn in the Demo app — F1's
  frame stats, F2's panel, F3's inspector — each played live, since their
  numbers are the point.
"""

from __future__ import annotations

import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Optional, Protocol, Sequence, Union

from .recording import Recording
from .tutorial import (
    COLUMNS, ROWS, Action, Driven, Loaded, Press, Stage, StageFailed, Type, binary_name, perform,
    step_environment, verify,
)


class SceneFailed(AssertionError):
    pass


class SpinMissed(SceneFailed):
    """The spinner turned before the screen the spin saw was marked: the
    machine was too busy to follow it. Nothing about the film is wrong,
    and it may be recorded again."""


class Marks(Protocol):
    """What a beat asks of the recording: a ``recording.Recording``."""

    def hold(self, seconds: float, label: Optional[str] = None) -> object: ...
    def live(self, seconds: float, label: Optional[str] = None) -> object: ...


@dataclass(frozen=True)
class Beat:
    """``keys``, then the screen checked to show and hide what it says,
    then marked: shown for ``hold`` seconds of the picture, or ``live``
    seconds really waited and played as drawn. ``label`` names the mark,
    for ``--at`` or ``--from``."""
    keys: Sequence[Action] = ()
    hold: Optional[float] = None
    live: Optional[float] = None
    shows: Sequence[str] = ()
    hides: Sequence[str] = ()
    label: Optional[str] = None

    def __post_init__(self) -> None:
        if (self.hold is None) == (self.live is None):
            raise ValueError("a beat is held or played live: give one of hold and live")

    def play(self, client: Driven, rec: Marks) -> None:
        for action in self.keys:
            perform(client, action)
        try:
            verify(client, Stage(shows=self.shows, hides=self.hides))
        except StageFailed as failure:
            raise SceneFailed(str(failure)) from failure
        if self.live is not None:
            rec.live(self.live, label=self.label)
        else:
            rec.hold(self.hold, label=self.label)


def typing(text: str, every: float, last: float, shows: Sequence[str] = ()) -> list[Beat]:
    """``text`` typed a letter at a time, each shown ``every`` seconds and
    the last ``last``, as a person types it; ``shows`` checked once it is
    all in."""
    return [Beat([Type(letter)], hold=last if index == len(text) - 1 else every,
                 shows=shows if index == len(text) - 1 else ())
            for index, letter in enumerate(text)]


def presses(key: str, count: int, every: float, last: float, shows: Sequence[str] = ()) -> list[Beat]:
    """``key`` pressed ``count`` times, each screen shown ``every`` seconds
    and the last ``last``; ``shows`` checked where the last lands."""
    return [Beat([Press(key)], hold=last if index == count - 1 else every,
                 shows=shows if index == count - 1 else ())
            for index in range(count)]


# How long a spinner may take to come round to a glyph: a turn is a tenth
# of a second, the whole cycle one; a loaded machine draws late.
SPIN_TIMEOUT_SECONDS = 5.0
# How often a spin looks for the next glyph: well inside a turn, so a glyph
# is marked long before the one after it arrives.
SPIN_POLL_SECONDS = 0.01
# `SpinnerStyle.dots`, which the tutorial's loads draw.
DOTS = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"


@dataclass(frozen=True)
class Spin:
    """A load's spinner turn by turn: from the first time it shows its
    first glyph, each of ``screens`` screens it draws, held ``every``
    seconds. Played live, the spinner's turns would land a quantum apart
    from run to run, and the GIF change every time it is recorded; held,
    the picture shows the same turns for the same time on any machine.
    The film must end the spin before the load does."""
    screens: int
    every: float = 0.1
    glyphs: str = DOTS

    def play(self, client: Driven, rec: Marks) -> None:
        # Each glyph is caught as it arrives, a whole turn before the next:
        # the first too, so the spin starts on the glyph before it rather
        # than on a first glyph that may be about to turn.
        if not self.arrives(client, self.glyphs[-1]):
            raise SceneFailed(f"the spinner never came round to {self.glyphs[0]}")
        for turn in range(self.screens):
            glyph = self.glyphs[turn % len(self.glyphs)]
            if not self.arrives(client, glyph):
                raise SceneFailed(f"the spinner never showed {glyph}")
            rec.hold(self.every)
            # Still on the glyph after the mark, so the mark was made on it.
            if not client.contains(glyph):
                raise SpinMissed(f"the spinner turned past {glyph} before its screen was marked")

    @staticmethod
    def arrives(client: Driven, glyph: str) -> bool:
        return client.wait_until(lambda app: app.contains(glyph), timeout=SPIN_TIMEOUT_SECONDS,
                                 interval=SPIN_POLL_SECONDS)


class Storybook(Driven, Protocol):
    def storybook_page_title(self) -> str: ...


# More presses than any landmark is from the one before it.
MOST_PRESSES = 40


@dataclass(frozen=True)
class Visit:
    """Down Storybook's sidebar until the page titled ``title``, each page
    passed shown ``every`` seconds; the page itself shown ``dwell``, or
    played live for that long when it animates. Its mark is its title."""
    title: str
    dwell: float
    every: float = 0.25
    live: bool = False

    def play(self, client: Storybook, rec: Marks) -> None:
        title = client.storybook_page_title()
        for _ in range(MOST_PRESSES):
            if title == self.title:
                if self.live:
                    rec.live(self.dwell, label=self.title)
                else:
                    rec.hold(self.dwell, label=self.title)
                return
            client.send_key("down")
            passed, title = title, client.storybook_page_title()
            if title == passed:
                raise SceneFailed(f"the sidebar ends at {title}, with no page {self.title} after it")
            if title != self.title:
                rec.hold(self.every)
        raise SceneFailed(f"no page {self.title} within {MOST_PRESSES} presses; at {title}")


Play = Union[Beat, Spin, Visit]


@dataclass(frozen=True)
class Scene:
    """The film ``name`` — its log's name and its picture's — of the
    executable ``app``, in a window of ``columns`` by ``rows``."""
    name: str
    app: str
    beats: Sequence[Play]
    columns: int = COLUMNS
    rows: int = ROWS

    def play(self, client: Driven, rec: Marks) -> None:
        for index, beat in enumerate(self.beats):
            try:
                beat.play(client, rec)
            except SceneFailed as failure:
                raise SceneFailed(f"beat {index + 1}: {failure}") from failure


def record(scene: Scene, path: Path, build_dir: Path) -> None:
    """``scene`` played against its app in ``build_dir`` and recorded to
    ``path``. The app runs as a tutorial step does: told it is in a 24-bit
    xterm, in a home directory of its own, so it finds nothing a reader
    saved. Raises ``SceneFailed``, or the app's own end."""
    # Imported here: the scene list is read by tooling that never spawns.
    from .runner import spawn_and_connect

    with tempfile.TemporaryDirectory(prefix="terminalui-scene-home-") as home:
        with spawn_and_connect(scene.app, build_dir=str(build_dir), env=step_environment(home), cwd=home,
                               cols=scene.columns, rows=scene.rows, inherit_terminal=False) as (_, client):
            # Unlabelled: the first beat's mark is the picture's start.
            with Recording(client, path) as rec:
                scene.play(client, rec)


# MARK: - The tutorial's chapters

def chapter(number: int, step: str, beats: Sequence[Play]) -> tuple[int, Scene]:
    return number, Scene(f"demo-ch{number}", binary_name(step), beats)


SEEDS_OPEN = "3 open"

CHAPTER_SCENES: dict[int, Scene] = dict([
    # The finished task list in motion: moving the cursor and toggling tasks.
    chapter(1, "tasks-04-01", [
        Beat(hold=0.6, shows=["☐ Read the TerminalUI tutorial", SEEDS_OPEN]),
        Beat([Press("down")], hold=0.4, shows=["▸ ☐ Build a task list"]),
        Beat([Press("space")], hold=0.6, shows=["▸ ☑ Build a task list", "2 open"]),
        Beat([Press("down")], hold=0.4, shows=["▸ ☐ Ship it"]),
        Beat([Press("space")], hold=0.6, shows=["▸ ☑ Ship it", "1 open"]),
        *presses("up", 2, every=0.3, last=0.6, shows=["▸ ☐ Read the TerminalUI tutorial"]),
        Beat([Press("space")], hold=1.0, shows=["▸ ☑ Read the TerminalUI tutorial", "0 open"]),
    ]),
    # Typing a new task into the prompt, then toggling it done.
    chapter(2, "tasks2-03-01", [
        Beat(hold=0.5, shows=[SEEDS_OPEN]),
        *typing("Feed the fox", every=0.09, last=0.49, shows=["❯ Feed the fox"]),
        Beat([Press("enter")], hold=0.5, shows=["☐ Feed the fox", "4 open"]),
        *presses("down", 3, every=0.3, last=0.6, shows=["▸ ☐ Feed the fox"]),
        Beat([Press("enter")], hold=1.2, shows=["▸ ☑ Feed the fox", SEEDS_OPEN]),
    ]),
    # Switching tabs, flipping the settings toggle, watching the list filter.
    # A task is toggled done first, so the filter has something to hide.
    # The tab bar holds focus at launch: digits switch tabs, Tab reaches
    # the toggle.
    chapter(3, "tasks3-03-01", [
        Beat(hold=0.5, shows=["Tasks  |  Settings"]),
        Beat([Press("enter")], hold=0.6, shows=["☑ Read the TerminalUI tutorial"]),
        Beat([Type("2")], hold=0.7, shows=["Show completed  [x]"]),
        Beat([Press("tab")], hold=0.4),
        Beat([Press("space")], hold=0.6, shows=["Show completed  [ ]"]),
        Beat([Press("tab", ("shift",))], hold=0.3),
        Beat([Type("1")], hold=1.5, shows=["☐ Ship it"], hides=["Read the TerminalUI tutorial"]),
    ]),
    # Pushing a task detail, toggling it, popping back. Down leaves the tab
    # bar for the first row; the second reaches the next.
    chapter(4, "tasks4-03-01", [
        Beat(hold=0.5, shows=["☐ Build a task list"]),
        *presses("down", 2, every=0.35, last=0.65, shows=["Build a task list"]),
        Beat([Press("enter")], hold=0.8, shows=["Tasks ▸ Build a task list"]),
        Beat([Press("space")], hold=0.8, shows=["[x] Done"]),
        Beat([Press("escape")], hold=1.2, shows=["☑ Build a task list"], hides=["[x] Done"]),
    ]),
    # Opening the stats tab: table, sparkline, bars and gauge.
    chapter(5, "tasks5-03-01", [
        Beat(hold=0.5, shows=[SEEDS_OPEN]),
        Beat([Press("enter")], hold=0.6, shows=["2 open"]),
        Beat([Type("3")], hold=2.5, shows=["Open vs done", "Done"]),
    ]),
    # The app loading, then a guarded delete with a confirmation dialog.
    # The spinner is the first half of the story.
    chapter(6, "tasks6-03-01", [
        Spin(screens=25),
        Beat([Loaded(SEEDS_OPEN)], hold=0.5, shows=["▸ ☐ Read the TerminalUI tutorial"]),
        Beat([Press("backspace")], hold=1.0, shows=["Delete task?"]),
        Beat([Press("down")], hold=0.6, shows=["▎[ Delete ]"]),
        Beat([Press("enter")], hold=1.2, shows=["2 open"],
             hides=["Delete task?", "Read the TerminalUI tutorial"]),
    ]),
    # The refactored app loading through its service, then toggling tasks.
    chapter(7, "tasks7-03-01", [
        Spin(screens=25),
        Beat([Loaded(SEEDS_OPEN)], hold=0.3, shows=["▸ ☐ Read the TerminalUI tutorial"]),
        Beat([Press("down")], hold=0.4, shows=["▸ ☐ Build a task list"]),
        Beat([Press("enter")], hold=0.6, shows=["▸ ☑ Build a task list", "2 open"]),
        Beat([Press("down")], hold=0.4, shows=["▸ ☐ Ship it"]),
        Beat([Press("enter")], hold=1.2, shows=["▸ ☑ Ship it", "1 open"]),
    ]),
])


# MARK: - The README

# The window the README is recorded in: every Storybook page fits it, as
# the smoke suite checks.
README_COLUMNS, README_ROWS = 97, 37


def readme(name: str, app: str, beats: Sequence[Play]) -> Scene:
    return Scene(name, app, beats, README_COLUMNS, README_ROWS)


# The showpiece pages get the long dwells; the brisk steps between them
# keep the tour honest — every page shown is a real Storybook page, in
# sidebar order.
README_WALK = readme("demo", "Storybook", [
    # Layout: a dwell on VStack, then on to SplitView.
    Visit("VStack", dwell=2.5),
    Visit("SplitView", dwell=2.25),
    # Primitives, briskly, to Button.
    Visit("Button", dwell=1.4, every=0.2),
    # Input.
    Visit("Picker", dwell=1.45),
    Visit("Form", dwell=2.25),
    # Display, then the markdown and code views.
    Visit("Table", dwell=2.25),
    Visit("TreeView", dwell=1.75),
    Visit("DiffView", dwell=2.0),
    Visit("MarkdownView", dwell=2.25),
    Visit("CodeView", dwell=2.0),
    # Charts, the Canvas among them; the ticker moves on its own.
    Visit("BarChart", dwell=2.0),
    Visit("Sparkline", dwell=1.2),
    Visit("HeatMap", dwell=1.5),
    Visit("BrailleCanvas", dwell=1.5),
    Visit("Canvas", dwell=2.0),
    Visit("DotMatrixText", dwell=2.0),
    Visit("MorseTicker", dwell=3.0, live=True),
])

# F1's stats bar, F2's panel on its graph tree, F2 again for its frame
# timeline and F3's inspector over it all — the keys a reader presses,
# sent through the socket as `swtui ctl send-key` sends them.
README_DEBUG = readme("debug", "Demo", [
    Beat(live=1.5, label="demo", shows=["Build Pipeline"]),
    Beat([Press("f1")], live=3.0, label="stats", shows=["dbg", "fps"]),
    Beat([Press("f2")], live=3.5, label="panel", shows=["GRAPH TREE"]),
    Beat([Press("f2"), Press("f3")], live=3.5, label="inspector", shows=["FRAME TIMELINE", "chain:"]),
])

README_SCENES: tuple[Scene, ...] = (README_WALK, README_DEBUG)
