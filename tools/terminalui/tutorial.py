"""The tutorial's code steps, as a package that builds every one, and what
each does once it runs.

The steps under ``TerminalUI.docc/Resources`` are complete apps the reader
types in and runs. Each builds as an executable of one generated package,
its file the target's ``main.swift``, against this checkout — the shape
``record_media.py`` records them in and ``check_tutorial_steps.py`` gates
them in.

``STEPS`` says, for each, what its captions claim: the keys and clicks the
tutorial tells the reader to try, and what the screen then shows, hides, or
whether the app has quit. One stage of each is the state its preview
captures, so the picture the tutorial shows and the check of what it says
are driven by the same keys and cannot drift apart.

``run_step`` is that driver: ``check_tutorial_steps.py`` runs every step
through it, and ``record_media.py`` records each preview from inside it,
once the preview's stage has passed its checks.
"""

from __future__ import annotations

import re
import shutil
import subprocess
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional, Protocol, Sequence, Union

REPO_ROOT = Path(__file__).resolve().parents[2]
RESOURCES = REPO_ROOT / "Sources" / "TerminalUI" / "TerminalUI.docc" / "Resources"

# The package every step builds in, debug — the control socket the driver
# needs is debug-only — and with warnings as errors, as the reader's
# compiler would show them. The check and the recordings share it, so a
# recording after a check builds nothing.
PACKAGE = REPO_ROOT / ".build-tutorial"
BUILD_DIR = PACKAGE / ".build" / "debug"
BUILD_FLAGS = ("-Xswiftc", "-warnings-as-errors")

# The window every step runs in, and its preview is recorded at: the steps
# lay out for about this many cells.
COLUMNS, ROWS = 94, 26
# The simulated load takes four seconds; a loaded machine may take longer to
# draw what follows it.
LOAD_TIMEOUT_SECONDS = 15.0
QUIT_TIMEOUT_SECONDS = 5.0


@dataclass(frozen=True)
class Press:
    """A key, by the name ``swtui ctl send-key`` takes, and its modifiers."""
    key: str
    modifiers: tuple[str, ...] = ()


@dataclass(frozen=True)
class Type:
    text: str


@dataclass(frozen=True)
class Click:
    """A left click on the first cell of the first place ``text`` is
    drawn."""
    text: str


@dataclass(frozen=True)
class Loaded:
    """Chapters 6 and 7 simulate a four-second load; ``text`` is on the
    screen once it is over."""
    text: str


Action = Union[Press, Type, Click, Loaded]


@dataclass(frozen=True)
class Stage:
    keys: Sequence[Action] = ()
    shows: Sequence[str] = ()
    hides: Sequence[str] = ()
    # The keys end the app.
    quits: bool = False
    # The stage starts the app again first, with what the last run saved.
    relaunch: bool = False


@dataclass(frozen=True)
class Step:
    name: str
    stages: Sequence[Stage]
    # The stage whose screen the step's preview captures.
    preview: int = 0

    @property
    def chapter(self) -> int:
        # Chapter 1's steps were named before there was a second chapter, so
        # its files carry no number: tasks-SS-NN, then tasks<N>-SS-NN.
        number = self.name.split("-")[0].removeprefix("tasks")
        return int(number) if number else 1


SEEDS = ("Read the TerminalUI tutorial", "Build a task list", "Ship it")

STEPS: tuple[Step, ...] = (
    # Chapter 1 — BuildATaskList.
    Step("tasks-01-01", [
        Stage(shows=["Tasks", "Nothing here yet."]),
        Stage([Type("q")], quits=True),
    ]),
    Step("tasks-02-01", [
        Stage(shows=["Tasks", "Nothing here yet."]),
        Stage([Press("escape")], quits=True),
    ]),
    Step("tasks-02-02", [
        Stage(shows=[f"☐ {seed}" for seed in SEEDS]),
    ]),
    Step("tasks-03-01", [
        Stage([Press("down")], shows=["▸ ☐ Build a task list"]),
        Stage([Type("j")], shows=["▸ ☐ Ship it"]),
        Stage([Type("k")], shows=["▸ ☐ Build a task list"]),
    ]),
    Step("tasks-03-02", [
        Stage([Press("down"), Press("space")], shows=["▸ ☑ Build a task list"]),
        Stage([Press("enter")], shows=["▸ ☐ Build a task list"]),
    ]),
    Step("tasks-04-01", [
        Stage([Press("down"), Press("space")],
              shows=["▸ ☑ Build a task list", "2 open", "space toggle", "q quit"]),
        Stage([Type("q")], quits=True),
    ]),
    # Chapter 2 — AddInputAndTheMouse.
    Step("tasks2-01-01", [
        Stage([Type("Feed the fox")], shows=["❯ Feed the fox"]),
        Stage([Press("enter")], shows=["☐ Feed the fox", "4 open"]),
        # Letters reach the field: no letter quits any more.
        Stage([Type("quick fix")], shows=["❯ quick fix"]),
        Stage([Press("escape")], quits=True),
    ]),
    Step("tasks2-02-01", [
        Stage([Press("down"), Press("enter")], shows=["▸ ☑ Build a task list", "2 open"]),
        Stage([Click("Ship it")], shows=["☑ Ship it", "1 open"]),
        # With text typed, Enter submits rather than toggles.
        Stage([Type("Feed the fox"), Press("enter")],
              shows=["☐ Feed the fox", "▸ ☑ Build a task list", "2 open"]),
    ]),
    Step("tasks2-03-01", [
        Stage([Type("Feed the fox"), Press("enter"), Press("down"), Press("down"),
               Press("down"), Press("enter")],
              shows=["▸ ☑ Feed the fox", "3 open", "click or Enter toggle"]),
        Stage([Click("Read the TerminalUI tutorial")],
              shows=["☑ Read the TerminalUI tutorial", "2 open"]),
    ]),
    # Chapter 3 — GiveItStructure.
    # The tab bar holds focus at launch, so a digit switches tabs.
    Step("tasks3-01-01", [
        Stage(shows=["Tasks  |  Settings", "☐ Ship it"]),
        Stage([Type("2")], shows=["Nothing to configure yet."], hides=["Ship it"]),
        Stage([Type("1")], shows=["☐ Ship it"]),
    ]),
    Step("tasks3-02-01", [
        # The detail follows the selection, and so does the list's mark.
        Stage([Press("down")], shows=["▸ ☐ Build a task list", "Detail", "id 2"]),
        Stage([Press("down")], shows=["▸ ☐ Ship it", "id 3"]),
        # Focus has left the tab bar for the prompt: a digit types.
        Stage([Type("2")], shows=["❯ 2"], hides=["Show completed"]),
    ]),
    Step("tasks3-03-01", [
        Stage([Type("2")], shows=["Show completed  [x]"]),
        Stage([Type("1"), Click("Build a task list")], shows=["☑ Build a task list"]),
        Stage([Type("2"), Press("tab"), Press("space")], shows=["Show completed  [ ]"]),
        Stage([Press("tab", ("shift",)), Type("1")],
              shows=["☐ Ship it"], hides=["Build a task list"]),
    ]),
    # Chapter 4 — NavigateToDetail.
    Step("tasks4-01-01", [
        Stage([Press("down"), Press("down"), Press("enter")],
              shows=["Detail", "Build a task list", "id 2"], hides=["Ship it"]),
        Stage([Press("escape")], shows=["☐ Ship it"], hides=["id 2"]),
        Stage([Press("escape")], quits=True),
    ]),
    Step("tasks4-02-01", [
        Stage([Press("down"), Press("down"), Press("enter"), Press("space")],
              shows=["[x] Done", "id 2"]),
        # Popped, focus is back on the link that pushed.
        Stage([Press("escape")], shows=["▎☑ Build a task list", "2 open"]),
    ]),
    Step("tasks4-03-01", [
        Stage([Press("down"), Press("down"), Press("enter"), Press("space")],
              shows=["Tasks ▸ Build a task list", "[x] Done", "Space toggle   Esc back"]),
    ]),
    # Chapter 5 — ShowTheNumbers.
    Step("tasks5-01-01", [
        Stage([Press("enter"), Type("3")],
              shows=["Task", "Status", "Read the TerminalUI tutorial   done",
                     "Build a task list              open"]),
    ]),
    Step("tasks5-02-01", [
        Stage([Press("enter"), Type("3")],
              shows=["Completions, last 14 days", "Open vs done",
                     "open ████████████████████ 2", "done ██████████           1"]),
    ]),
    Step("tasks5-03-01", [
        Stage([Press("enter"), Type("3")], shows=["Open vs done", "Done", "0.33"]),
    ]),
    # Chapter 6 — MakeItProduction.
    Step("tasks6-01-01", [
        Stage([Press("backspace")],
              shows=["Delete task?", "This cannot be undone.", "▎[ Cancel ]", "[ Delete ]"]),
        Stage([Press("enter")], shows=["▸ ☐ Read the TerminalUI tutorial", "3 open"],
              hides=["Delete task?"]),
        Stage([Press("backspace"), Press("tab"), Press("enter")],
              shows=["▸ ☐ Build a task list", "2 open"],
              hides=["Delete task?", "Read the TerminalUI tutorial"]),
    ]),
    # Its preview is taken mid-load.
    Step("tasks6-02-01", [
        Stage(shows=["Loading tasks…", "0 open"]),
        Stage([Loaded("3 open")], shows=[f"☐ {seed}" for seed in SEEDS],
              hides=["Loading tasks…"]),
    ]),
    Step("tasks6-03-01", [
        Stage(shows=["loading", "Loading tasks…", "Loading…"]),
        Stage([Loaded("3 open"), Press("enter")],
              shows=["▸ ☑ Read the TerminalUI tutorial", "2 open", "done"]),
        Stage([Press("down"), Press("enter"), Press("down"), Press("enter")],
              shows=["all done"]),
    ], preview=1),
    # Chapter 7 — ArchitectForGrowth.
    Step("tasks7-01-01", [
        Stage([Loaded("3 open"), Press("enter")],
              shows=["▸ ☑ Read the TerminalUI tutorial", "2 open"]),
    ]),
    Step("tasks7-02-01", [
        Stage([Loaded("3 open"), Press("down"), Press("enter")],
              shows=["▸ ☑ Build a task list", "2 open", "id 2", "done"]),
    ]),
    Step("tasks7-03-01", [
        Stage([Loaded("3 open"), Press("down"), Press("down"), Press("enter")],
              shows=["▸ ☑ Ship it", "2 open", "id 3"]),
        # The file service: what was done survives a relaunch.
        Stage([Loaded("2 open")], shows=["☑ Ship it"], relaunch=True),
    ]),
)


# MARK: - Driving a step


class StageFailed(AssertionError):
    pass


class Driven(Protocol):
    """What the driver asks of the app it drives: a ``client.Client``."""

    def send_key(self, key: str, *modifiers: str) -> None: ...
    def send_text(self, text: str) -> None: ...
    def mouse_click(self, x: int, y: int) -> None: ...
    def text(self) -> str: ...
    def contains(self, needle: str) -> bool: ...
    def wait_until(self, predicate: Callable[["Driven"], bool], timeout: float = ...,
                   interval: float = ...) -> bool: ...
    def wait_for_exit(self, timeout: float) -> Optional[int]: ...


# Called with the client, the stage's index and the stage, once the stage
# has passed its checks.
OnStage = Callable[[Driven, int, Stage], None]


def perform(client: Driven, action: Action) -> None:
    if isinstance(action, Press):
        client.send_key(action.key, *action.modifiers)
    elif isinstance(action, Type):
        client.send_text(action.text)
    elif isinstance(action, Click):
        x, y = locate(client.text(), action.text)
        client.mouse_click(x, y)
    elif isinstance(action, Loaded):
        if not client.wait_until(lambda c: c.contains(action.text), timeout=LOAD_TIMEOUT_SECONDS):
            raise StageFailed(f"the load never showed {action.text!r}")


def locate(screen: str, text: str) -> tuple[int, int]:
    """The column and row of the first place ``text`` is drawn."""
    for y, row in enumerate(screen.splitlines()):
        x = row.find(text)
        if x >= 0:
            return x, y
    raise StageFailed(f"nothing to click: {text!r} is not on the screen")


def verify(client: Driven, stage: Stage) -> None:
    if stage.quits:
        if client.wait_for_exit(QUIT_TIMEOUT_SECONDS) is None:
            raise StageFailed("the app was still running")
        return
    screen = client.text()
    missing = [text for text in stage.shows if text not in screen]
    present = [text for text in stage.hides if text in screen]
    if missing or present:
        detail = "; ".join(
            ([f"does not show {missing}"] if missing else [])
            + ([f"still shows {present}"] if present else []))
        raise StageFailed(f"{detail}\n{indent(screen)}")


def indent(screen: str) -> str:
    return "\n".join("    " + row.rstrip() for row in screen.splitlines() if row.strip())


def launches(step: Step) -> list[list[tuple[int, Stage]]]:
    """The stages each run of the app goes through: a stage that relaunches
    starts the next run."""
    runs: list[list[tuple[int, Stage]]] = [[]]
    for index, stage in enumerate(step.stages):
        if stage.relaunch:
            runs.append([])
        runs[-1].append((index, stage))
    return runs


def drive(client: Driven, run: Sequence[tuple[int, Stage]], on_stage: Optional[OnStage] = None) -> None:
    """One run of the app through its stages: each stage's keys, then its
    checks, then ``on_stage`` — which so sees only a screen that passed.
    Raises ``StageFailed`` at the first stage that does not."""
    for index, stage in run:
        try:
            for action in stage.keys:
                perform(client, action)
            verify(client, stage)
            if on_stage is not None:
                on_stage(client, index, stage)
        except StageFailed as failure:
            raise StageFailed(f"stage {index + 1}: {failure}") from failure
        except Exception as exc:  # noqa: BLE001 - the stage's failure, named
            raise StageFailed(f"stage {index + 1}: {type(exc).__name__}: {exc}") from exc


def step_environment(home: str) -> dict[str, str]:
    """A step's home directory, wherever each system's Foundation looks for
    it: CFFIXED_USER_HOME on Darwin, where it does not read HOME, and
    XDG_DATA_HOME on Linux. A step that saves then neither reads a reader's
    saved tasks nor leaves its own."""
    return {"HOME": home, "CFFIXED_USER_HOME": home,
            "XDG_DATA_HOME": f"{home}/.local/share", "XDG_CONFIG_HOME": f"{home}/.config"}


def run_step(step: Step, build_dir: Path = BUILD_DIR, env: Optional[dict[str, str]] = None,
             on_stage: Optional[OnStage] = None) -> Optional[str]:
    """Drive ``step``'s built executable in ``build_dir`` through every
    stage, launching it again where a stage relaunches, in a home directory
    of its own; ``env`` over the environment that sets up. Why it failed,
    or None when every stage passed.

    The app runs as one being recorded (``inherit_terminal=False``): told it
    is in a 24-bit xterm, whatever terminal this runs in, so the check sees
    what a recording draws.
    """
    # Imported here: the step list is read by tooling that never spawns.
    from .runner import AppExitedBadly, spawn_and_connect

    index = 0
    with tempfile.TemporaryDirectory(prefix="terminalui-tutorial-home-") as home:
        environment = {**step_environment(home), **(env or {})}
        try:
            for run in launches(step):
                index = run[0][0]
                with spawn_and_connect(binary_name(step.name), build_dir=str(build_dir), env=environment,
                                       cwd=home, cols=COLUMNS, rows=ROWS, inherit_terminal=False) as (_, client):
                    drive(client, run, on_stage)
                    # The app is checked as it ends, after its last stage.
                    index = run[-1][0]
        except StageFailed as failure:
            return str(failure)
        except AppExitedBadly as objection:
            return f"stage {index + 1}: the app ended badly: {objection}"
        except Exception as exc:  # noqa: BLE001 - a step's failure, reported
            return f"stage {index + 1}: {type(exc).__name__}: {exc}"
    return None


# MARK: - The package of steps


def binary_name(step: str) -> str:
    """The executable a step builds as: its name without dashes, so
    ``tasks2-03-01`` is ``tasks20301``."""
    return step.replace("-", "")


def step_files() -> list[Path]:
    return sorted(RESOURCES.glob("tasks*.swift"))


# The pages a reader copies a whole app from.
SAMPLE_PAGES = (REPO_ROOT / "README.md", *sorted(REPO_ROOT.glob("Sources/*/*.docc/**/*.md")))


def app_samples(pages: Sequence[Path] = SAMPLE_PAGES) -> dict[str, str]:
    """Each whole app the pages show, by the executable it builds as: a
    ``swift`` block with both an entry point and its import. A block with
    one and not the other is an excerpt, which a reader cannot run."""
    samples = {}
    for page in pages:
        blocks = re.findall(r"^```swift\n(.*?)^```", page.read_text(encoding="utf-8"), re.MULTILINE | re.DOTALL)
        apps = [block for block in blocks if "@main" in block and re.search(r"^import TerminalUI$", block, re.MULTILINE)]
        for number, app in enumerate(apps, start=1):
            samples[f"page{page.stem}{number}"] = app
    return samples


def package_identity(root: Path) -> str:
    """The name a package depending on ``root`` by path must give it.
    SwiftPM takes a path dependency's identity from its directory's name,
    lowercased, not from its manifest, so a worktree or a clone under
    another name is not ``terminal-ui``."""
    return root.name.lower()


def write_package(package: Path) -> None:
    """Every code step, and every whole app a page shows, as an executable
    target of one package at ``package``, depending on this checkout."""
    sources = package / "Sources"
    if sources.exists():
        shutil.rmtree(sources)
    targets = []
    programs = {binary_name(step_file.stem): step_file.read_text(encoding="utf-8") for step_file in step_files()}
    for name, program in (programs | app_samples()).items():
        (sources / name).mkdir(parents=True)
        (sources / name / "main.swift").write_text(program, encoding="utf-8")
        targets.append(
            f'        .executableTarget(name: "{name}", '
            f'dependencies: [.product(name: "TerminalUI", package: "{package_identity(REPO_ROOT)}")]),')
    (package / "Package.swift").write_text(
        "// swift-tools-version: 6.2\n"
        "// Generated by tools/terminalui/tutorial.py: every tutorial code step and page sample.\n"
        "import PackageDescription\n\n"
        "let package = Package(\n"
        '    name: "TutorialSteps",\n'
        "    platforms: [.macOS(.v15)],\n"
        f'    dependencies: [.package(path: "{REPO_ROOT}")],\n'
        "    targets: [\n" + "\n".join(targets) + "\n    ]\n)\n")


def build(package: Path = PACKAGE, configuration: str = "debug", extra: Sequence[str] = BUILD_FLAGS) -> None:
    """Writes the package and builds it; raises on a failed build."""
    write_package(package)
    command = ["swift", "build", "-c", configuration, *extra]
    print("$", " ".join(command), flush=True)
    subprocess.run(command, cwd=package, check=True)
