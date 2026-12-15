"""The films the README and the documentation play, each driven over the
app's control socket and recorded by the framework itself.

A film is an app, the window it runs in, and a driver: what the driver does
with keys is what the film shows, and what it says with marks is how long
the film shows it (``recording.Recording``). ``record_media.py maps`` and
``record_media.py showcase`` run them and render each log as a GIF.

Two kinds of time are in them (``design/self-recording.md``, "As built:
films"):

- **Stepped.** The Showcase's chapters are a function of their own clock, so
  the driver pauses a chapter at its start and steps it a frame at a time,
  holding each for a frame of the film. Every frame is the one the chapter's
  timeline names at its moment, however long a debug build takes to draw it,
  and a film recorded again is the same film.
- **Held and live.** The Maps example moves its camera at once and loads its
  tiles in their own time, so the driver presses a key, waits until nothing
  is loading and the map has stopped changing, and holds the screen for the
  dwell the old tape slept. What moves on the wall clock — a turn of the
  map, the demo drive — is recorded live, as it plays; those spans differ
  a little from run to run, so whether a fresh recording shows the same is
  decided by its held screens (``held_marks``).
"""

from __future__ import annotations

import json
import tempfile
from contextlib import contextmanager
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Iterator, Mapping, Optional

from .client import Client
from .recording import Recording
from .tutorial import REPO_ROOT, step_environment

# Where each film's GIF is shown besides the README: a catalog can show
# only what its own Resources hold.
MAPS_DOCS = REPO_ROOT / "Sources" / "TerminalUIMaps" / "TerminalUIMaps.docc" / "Resources"
TERMINALUI_DOCS = REPO_ROOT / "Sources" / "TerminalUI" / "TerminalUI.docc" / "Resources"
SCENE_DOCS = REPO_ROOT / "Sources" / "TerminalUI3D" / "TerminalUI3D.docc" / "Resources"

# Drives the app `client` runs, recording into `recording`.
Driver = Callable[[Client, Recording], None]


@dataclass(frozen=True)
class Film:
    """A film: ``app`` run in a ``columns`` × ``rows`` window with
    ``environment``, driven by ``drive`` into the log
    ``assets/recordings/<name>.tuirec``, and rendered as ``gif`` — copied
    to each of ``copies`` — with ``render`` after the shared settings.
    ``setup`` brings the app to the film's first screen before the
    recording starts. ``live`` says the film has live spans."""
    name: str
    app: str
    columns: int
    rows: int
    gif: Path
    drive: Driver
    setup: Callable[[Client], None] = lambda client: None
    environment: Mapping[str, str] = field(default_factory=dict)
    copies: tuple[Path, ...] = ()
    render: tuple[str, ...] = ()
    live: bool = False
    # Where the app runs: the Maps example finds its demo drive relative to
    # the checkout, as `swift run` runs it.
    cwd: Path = REPO_ROOT


# MARK: - Recording a film

@contextmanager
def running(film: Film, build_dir: Path) -> Iterator[Client]:
    """``film``'s app, running in a home directory of its own, so neither
    a developer's saved state nor what the film leaves behind crosses
    over."""
    from .runner import spawn_and_connect
    with tempfile.TemporaryDirectory(prefix="terminalui-film-home-") as home:
        environment = {**step_environment(home), **film.environment}
        with spawn_and_connect(film.app, build_dir=str(build_dir), env=environment, cwd=str(film.cwd),
                               cols=film.columns, rows=film.rows, inherit_terminal=False) as (_, client):
            yield client


def record(film: Film, build_dir: Path, path: Path) -> Path:
    """Record ``film`` with the debug build in ``build_dir`` into
    ``path``; the log's path."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.unlink(missing_ok=True)
    with running(film, build_dir) as client:
        film.setup(client)
        with Recording(client, path) as recording:
            film.drive(client, recording)
    return path


def held_marks(log: Path) -> list[tuple[str, int]]:
    """Each mark of ``log`` that holds its screen for a while, with its
    hold in milliseconds, in order: the screens a film shows whatever the
    wall clock did while it was recorded. A hold of nothing only ends a
    live span, on whatever screen the span was at."""
    marks = []
    with log.open(encoding="utf-8") as lines:
        for line in lines:
            if '"mark"' in line:
                entry = json.loads(line)
                if entry.get("hold", 0) > 0:
                    marks.append((entry["mark"], entry["hold"]))
    return marks


# The films' text size: the vhs films' 13, which keeps a 96 × 23 window to
# about the pixels they took; the tutorial's pictures are drawn at 15.
FONT_SIZE = "13"

# MARK: - The Showcase, stepped

# The Showcase's frame rates in its films. A GIF's delays are whole
# hundredths of a second, so a rate is 100 over a whole number. The 3D
# chapter changes nearly every pixel on every frame, in up to 1,200
# colours: at the Showcase's own twenty frames a second its film came to
# 4.3 MB, at 16.7 to 3.7 MB, and at 12.5 to 2.8 MB, about what the vhs film
# took — whose captures, for all its sixteen frames a second, changed the
# picture 13.3 times a second, unevenly. The Canvas chapter, 0.79 MB at
# twenty, keeps to its old 0.64 MB at 16.7; the vhs film changed 15.6 times
# a second.
SCENE_FRAME_RATE = 12.5
CANVAS_FRAME_RATE = 100 / 6
# The time the Canvas chapter's clock shows as the film starts — ten past
# ten, as a watch is photographed — read in UTC.
CLOCK = "2026-01-01T10:08:30Z"
# The window the chapters are composed for (TorusFramingTests).
SHOWCASE_COLUMNS, SHOWCASE_ROWS = 96, 23
# Seconds each chapter plays, from the background it fades in from to the
# one it fades out to: `duration` in SceneChapter.swift and
# CanvasChapter.swift.
SCENE_SECONDS, CANVAS_SECONDS = 17.9, 13.0


def stepped(seconds: float, frame_rate: float) -> Driver:
    """A driver that shows ``seconds`` of a paused chapter, a frame at a
    time, each held for one frame of the film."""
    frame = 1 / frame_rate
    frames = round(seconds * frame_rate)

    def drive(client: Client, recording: Recording) -> None:
        recording.hold(frame)
        for _ in range(frames - 1):
            client.send_key(".")
            recording.hold(frame)
    return drive


def paused_at_the_start(client: Client) -> None:
    """Pause the chapter, then start it again: it holds its first frame."""
    client.send_key(" ")
    client.send_key("r")


def showcase(chapter: str, seconds: float, frame_rate: float, gif: Path, copy: Path) -> Film:
    return Film(
        name=f"showcase-{chapter}", app="Showcase", columns=SHOWCASE_COLUMNS, rows=SHOWCASE_ROWS,
        gif=gif, copies=(copy,), setup=paused_at_the_start, drive=stepped(seconds, frame_rate),
        environment={"TERMINALUI_SHOWCASE": chapter, "TERMINALUI_SHOWCASE_FRAME_RATE": str(frame_rate),
                     "TERMINALUI_SHOWCASE_CLOCK": CLOCK, "TZ": "UTC"},
        # The chapter fades in from the background it fades out to, so the
        # film loops without a seam, and without a pause.
        render=("--loop-pause", "0ms"),
    )


# MARK: - The Maps example, held and live

# The window the films are made in, the size of the old tapes' terminal.
MAPS_COLUMNS, MAPS_ROWS = 110, 28
MAPS_ENVIRONMENT = {
    # No directory: a developer's own downloaded regions never show.
    "TERMINALUI_MAPS_PACKS": "/nonexistent/terminalui-maps-recording",
    # The demo drive at thirty times its pace, through a corner in seconds.
    "TERMINALUI_MAPS_REPLAY_SPEED": "30",
    # A Wednesday morning, read in UTC: the café's card says it is open
    # until six whenever the film is made.
    "TERMINALUI_MAPS_CLOCK": "2026-06-03T10:08:00Z",
    "TZ": "UTC",
}
# How long the map may take to land what a key asked for, in a debug
# build on a loaded machine.
SETTLE_TIMEOUT_SECONDS = 60.0
# Seconds between keys typed: vhs's default typing speed, which the tapes
# typed at where they named none.
TYPING = 0.05


def settled(client: Client) -> None:
    """Wait until the map has landed what it loads: nothing loading or
    connecting, and the same screen twice running."""
    last: list[Optional[list[str]]] = [None]

    def still(client: Client) -> bool:
        rows = client.cells().rows
        same, last[0] = rows == last[0], rows
        return same and "loading" not in rows[-1] and "connecting" not in rows[-1]

    if not client.wait_until(still, timeout=SETTLE_TIMEOUT_SECONDS, interval=0.1):
        raise RuntimeError(f"the map never settled; its status reads {(last[0] or [''])[-1]!r}")


def press(client: Client, recording: Recording, key: str, hold: float = TYPING) -> None:
    """``key``, then its screen once the map has settled, for ``hold``."""
    client.send_key(key)
    settled(client)
    recording.hold(hold)


def type_text(client: Client, recording: Recording, text: str, each: float = TYPING) -> None:
    for character in text:
        press(client, recording, character, each)


def drive_away(client: Client, recording: Recording, seconds: float) -> None:
    """The demo drive, chosen from the location panel, routed and
    navigated, recorded live for ``seconds``."""
    press(client, recording, "g", 0.3)
    press(client, recording, "down")
    press(client, recording, "down")
    client.send_key("enter")
    recording.live(seconds)


def maps_setup(client: Client) -> None:
    """The town, from half a level further out than it opens."""
    settled(client)
    client.send_key("[")
    client.send_key("[")
    settled(client)


def maps_drive(client: Client, recording: Recording) -> None:
    """The town appears; the camera closes in from the town to its
    streets; a search finds a café and its card; the map turns to
    Satellite and to Terrain; and the demo drive takes the car through a
    corner, the map turning with it under the banner and the compass."""
    recording.hold(2.0)
    for index in range(5):
        press(client, recording, "]", 0.6 if index < 4 else 2.6)
    press(client, recording, "/", 0.4)
    type_text(client, recording, "copper", 0.08)
    press(client, recording, "enter", 1.0)
    press(client, recording, "enter", 2.5)
    press(client, recording, "escape", 0.3)
    # Satellite, then Terrain, from a little higher.
    press(client, recording, "[")
    press(client, recording, "[", 0.3)
    for row, dwell in ((1, 2.5), (3, 2.5), (0, 0.3)):
        press(client, recording, "m", 0.3)
        for _ in range(4):
            press(client, recording, "up")
        for _ in range(row):
            press(client, recording, "down")
        press(client, recording, "enter", dwell)
    drive_away(client, recording, 7.5)


def maps_3d_setup(client: Client) -> None:
    """The streets by the café, found by a search, straight down."""
    settled(client)
    for key in ("/", "c", "o", "p", "p", "e", "r", "enter"):
        client.send_key(key)
    settled(client)
    client.send_key("enter")
    settled(client)
    client.send_key("escape")
    client.send_key("]")
    client.send_key("]")
    settled(client)


def turn(client: Client, recording: Recording, key: str, seconds: float) -> None:
    """``key``, which turns the map, and ``seconds`` of the turn as it
    eases, live; then the map once it has settled. A live span lasts until
    the next mark, so a hold of nothing ends it: what the map draws while
    it settles shows at once, as the next held screen."""
    client.send_key(key)
    recording.live(seconds)
    recording.hold(0)
    settled(client)


def maps_3d_drive(client: Client, recording: Recording) -> None:
    """The 3D view tilts the map with its buildings standing on the
    ground; the camera moves out and up toward Beacon Hill, its flank lit
    from the north-west and the roads bending as they climb; the map turns
    about the middle a step at a time; and the demo drive takes the car
    through the town in 3D, the map turning with it."""
    recording.hold(1.5)
    press(client, recording, "3", 2.5)
    for key in "[[[[":
        press(client, recording, key, 0.25)
    recording.hold(0.3)
    for index, key in enumerate("hhhhhkkk"):
        press(client, recording, key, 0.3 if index < 7 else 2.8)
    for index in range(4):
        turn(client, recording, ">", 0.5)
    recording.hold(1.5)
    drive_away(client, recording, 6.0)


# MARK: - The films

FILMS: dict[str, Film] = {film.name: film for film in (
    showcase("3d", SCENE_SECONDS, SCENE_FRAME_RATE, REPO_ROOT / "assets" / "3d.gif", SCENE_DOCS / "showcase-3d.gif"),
    showcase("canvas", CANVAS_SECONDS, CANVAS_FRAME_RATE, REPO_ROOT / "assets" / "canvas.gif",
             TERMINALUI_DOCS / "showcase-canvas.gif"),
    Film(name="maps", app="Maps", columns=MAPS_COLUMNS, rows=MAPS_ROWS, gif=REPO_ROOT / "assets" / "maps.gif",
         copies=(MAPS_DOCS / "maps.gif",), environment=MAPS_ENVIRONMENT, setup=maps_setup, drive=maps_drive,
         live=True),
    Film(name="maps-3d", app="Maps", columns=MAPS_COLUMNS, rows=MAPS_ROWS, gif=REPO_ROOT / "assets" / "maps-3d.gif",
         copies=(MAPS_DOCS / "maps-3d.gif",), environment=MAPS_ENVIRONMENT, setup=maps_3d_setup,
         drive=maps_3d_drive, live=True,
         # The 3D drive at ten frames a second, as the vhs film had it: a
         # debug build draws it at about seventeen, and every frame of a
         # tilted map changes most of its pixels, so at the default
         # twenty-five the film came to 3.1 MB, at ten to 2.2.
         render=("--quantum", "100ms")),
)}
# The films each of record_media's commands records.
SHOWCASE_FILMS = ("showcase-3d", "showcase-canvas")
MAPS_FILMS = ("maps", "maps-3d")
