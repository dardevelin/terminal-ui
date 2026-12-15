#!/usr/bin/env python3
"""Record every picture the documentation shows, from the code it shows.

The tutorial's previews, chapter GIFs and chapter cards were made by hand,
with no script kept: once the framework changed how the apps draw, nobody
could make them again, and they went on showing the old framework. Each one
is now made here, from the tutorial's own code steps, driven by the code
that checks them, and recorded by the framework itself.

- **Previews**, ``preview-<step>.png`` and ``preview-<step>@2x.png``: each
  code step driven by ``tutorial.run_step`` — the driver
  ``check_tutorial_steps.py`` checks it with — and recorded by the
  framework itself (``[record]``'s socket verbs) once the stage its preview
  shows has passed its checks; kept only if every stage passes. The log
  goes to ``assets/recordings/<step>.tuirec``, and ``swtui record render``
  draws the pictures from it.
- **Chapter cards**, ``card-ch<N>.png`` and ``@2x``: a chapter's preview,
  framed, with the fox in its corner — ``swtui record render --card --logo
  assets/logo.svg``, from the same log.
- **Chapter GIFs**, ``demo-ch<N>.gif``: the chapter's scene
  (``scenes.CHAPTER_SCENES``) played against its last code step and
  recorded to ``assets/recordings/demo-ch<N>.tuirec``, from which ``swtui
  record render --format gif`` draws the whole film.
- **README GIFs and the Pages landing**: ``assets/demo.gif``, the README's
  walk through the Storybook sidebar (``scenes.README_WALK``), drawn as
  ``assets/demo.svg`` too, the animated SVG the Pages landing shows; and
  ``assets/debug.gif``, the debug tools opening in the Demo app
  (``scenes.README_DEBUG``). Each recorded from a debug build to
  ``assets/recordings/<name>.tuirec``, as the chapter films are.
- **The maps films**, ``assets/maps.gif`` and ``assets/maps-3d.gif``:
  ``assets/maps.tape`` and ``assets/maps-3d.tape``, the Maps example on its
  sample town — the second its 3D view — copied into TerminalUIMaps'
  documentation catalog as well.
- **Showcase GIFs**: ``assets/3d.tape`` and ``assets/canvas.tape``, the
  ``Showcase`` example's chapters, from vhs's frames (see
  ``record_showcase``).

A recording's times differ from run to run, so a step recorded again whose
pictures come out the same, byte for byte, leaves its committed log as it
was: recording twice leaves ``git status`` clean. ``render`` draws every
picture again from the committed logs without running an app — all a
change of renderer, palette or font needs — and ``--formats`` adds the
formats no page shows (an SVG still, a cast, a GIF of each log) under
``.build-recordings/media/``.

Run::

    python3 tools/scripts/record_media.py [previews|cards|render|gifs|readme|maps|showcase|all]
        [--only STEP|CHAPTER] [--formats png,svg,cast,gif] [--swtui PATH] [--jobs N] [--no-build]

The previews, cards, chapter GIFs, README films and ``render`` need nothing
installed. The maps and showcase films still need vhs (with ttyd and
ffmpeg).
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterable, Optional, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui.process import usable_cpus  # noqa: E402
# vhs's shell inherits the environment of the terminal this script was
# started in, and an app would then detect that terminal's features rather
# than xterm.js's; ttyd sets `TERM` itself.
from terminalui import scenes  # noqa: E402
from terminalui.recording import Recording, recording_environment  # noqa: E402
from terminalui.scenes import (  # noqa: E402
    CHAPTER_SCENES, README_DEBUG, README_SCENES, README_WALK, Scene, SceneFailed, SpinMissed,
)
from terminalui.tutorial import (  # noqa: E402
    BUILD_DIR, REPO_ROOT, RESOURCES, STEPS, OnStage, Step, build, run_step,
)

WORK = REPO_ROOT / ".build-recordings"

# MARK: - Pictures from recordings

# The framework's own recordings of what the docs show, committed: every
# picture is rendered again from them without running an app.
LOGS = REPO_ROOT / "assets" / "recordings"
# What a fresh recording is written to, before it is compared and kept.
FRESH_LOGS = WORK / "logs"
# Formats no page shows, rendered on request.
MEDIA = WORK / "media"
LOGO = REPO_ROOT / "assets" / "logo.svg"
# The mark at the screen a preview shows.
PREVIEW_MARK = "preview"

# Every picture is drawn alike, whatever the machine or its settings: the
# bundled font, so a picture is the same bytes on macOS and Linux; a glyph
# no font has refused rather than drawn as a box; the palette the README's
# recordings use; the size the steps' window is laid out for; and a PNG's
# colours in one table, as a GIF's, which keeps every colour the app drew
# and takes a third of the bytes.
RENDER_SETTINGS = ("--font", "bundled", "--missing-glyph", "fail", "--palette", "catppuccin-mocha",
                   "--font-size", "15", "--line-height", "1.2", "--padding", "12", "--png-colours", "indexed")
# Each still at 1× and as the @2x DocC shows on a dense screen.
SCALES = ((1, ""), (2, "@2x"))

# The most bytes a picture may take, by the start of its name and whether it
# is @2x: an over-budget picture is refused. The vhs previews were 3–20 KB
# and the cards 30–64 KB, about 560 KB together; indexed, at the size the
# check drives the steps, the previews come to 2–9 KB (4–20 KB @2x) and the
# cards 6–12 KB (15–45 KB @2x, where the fox's edges overflow one table) —
# about 610 KB with every @2x. Each budget is about twice the largest, so a
# picture that went back to truecolour fails.
#
# The chapter films are held to the design's 150 KB each; recorded at the
# check's window, with every screen held rather than captured, they come to
# 9–35 KB, where vhs's took 31–105 KB.
BUDGETS: dict[tuple[str, bool], int] = {
    ("preview-", False): 20_000,
    ("preview-", True): 40_000,
    ("card-", False): 25_000,
    ("card-", True): 80_000,
    ("demo-ch", False): 150_000,
    # The README's walk was 3.3 MB from vhs, the debug tour 0.94 MB; the
    # framework's are about 1.6 MB and 0.3 MB, and the landing's SVG of the
    # walk about 1.1 MB, against the design's 2 MB.
    ("demo.gif", False): 2_000_000,
    ("demo.svg", False): 2_000_000,
    ("debug.gif", False): 800_000,
}
# A film is the whole of its log, played as it was marked, at 1×.
FILM = ("--format", "gif")
ANIMATED_SVG = ("--format", "svg")


@dataclass(frozen=True)
class Picture:
    """A file the documentation shows, rendered from the committed log
    ``assets/recordings/<log>.tuirec`` with ``swtui record render
    <arguments>``. ``boxes``: the characters no bundled font has that it
    may draw as hollow boxes; any other is refused, as every glyph of every
    other picture is."""
    log: str
    output: Path
    arguments: tuple[str, ...]
    boxes: str = ""


def preview_pictures(step: Step) -> list[Picture]:
    return [Picture(step.name, RESOURCES / f"preview-{step.name}{suffix}.png",
                    ("--format", "png", "--at", PREVIEW_MARK, "--scale", str(scale)))
            for scale, suffix in SCALES]


def card_pictures(chapter: int) -> list[Picture]:
    return [Picture(CARD_STEP[chapter], RESOURCES / f"card-ch{chapter}{suffix}.png",
                    ("--format", "png", "--at", PREVIEW_MARK, "--scale", str(scale), "--card", "--logo", str(LOGO)))
            for scale, suffix in SCALES]


def chapter_pictures(chapter: int) -> list[Picture]:
    name = CHAPTER_SCENES[chapter].name
    return [Picture(name, RESOURCES / f"{name}.gif", FILM)]


ASSETS = REPO_ROOT / "assets"
# The walk passes Storybook's Text page, whose wide characters and emoji no
# bundled font has; it shows for a quarter of a second, and only they may
# be boxes. The landing's SVG leaves them to the browser's fonts.
TEXT_PAGE_GLYPHS = "中文🙂⭐"
README_PICTURES = [
    Picture(README_WALK.name, ASSETS / "demo.gif", FILM, boxes=TEXT_PAGE_GLYPHS),
    Picture(README_WALK.name, ASSETS / "demo.svg", ANIMATED_SVG),
    Picture(README_DEBUG.name, ASSETS / "debug.gif", FILM),
]


def pictures(only: Optional[str] = None) -> list[Picture]:
    """Every picture rendered from a recording, or those of one step or
    chapter."""
    chapters = [chapter for chapter in CARD_STEP if only in (None, str(chapter))]
    return ([picture for step in STEPS if wanted(step, only) for picture in preview_pictures(step)]
            + [picture for chapter in chapters for picture in card_pictures(chapter)]
            + [picture for chapter in chapters for picture in chapter_pictures(chapter)]
            + (README_PICTURES if only is None else []))


def budget(picture: Picture) -> int:
    name = picture.output.name
    return next(limit for (prefix, double), limit in BUDGETS.items()
                if name.startswith(prefix) and double == ("@2x" in name))


def render_command(swtui: Path, logs: Path, picture: Picture, output: Path) -> list[str]:
    settings = list(RENDER_SETTINGS)
    if picture.boxes:
        settings[settings.index("--missing-glyph") + 1] = "box"
    return [str(swtui), "record", "render", str(logs / f"{picture.log}.tuirec"), *settings,
            *picture.arguments, "-o", str(output)]


# How swtui names each glyph it drew as a box: `  U+4E2D 中 in frame 13`.
BOXED = re.compile(r"^\s+U\+([0-9A-F]{4,6}) ", re.MULTILINE)


def boxed_glyphs(warnings: str) -> set[str]:
    """The characters swtui's warnings say it drew as boxes."""
    return {chr(int(code, 16)) for code in BOXED.findall(warnings)}


def check_boxes(picture: Picture, warnings: str) -> None:
    """Refuses ``picture`` if it was drawn with a box the picture does not
    name."""
    if unnamed := boxed_glyphs(warnings) - set(picture.boxes):
        raise SystemExit(f"{picture.output.name}: no font has {' '.join(sorted(unnamed))}, drawn as boxes: "
                         "draw it as a shape in GlyphGeometry, or name it in the picture's boxes with why")


# Draws `picture` from the log at the given path into the given output.
Draw = Callable[[Path, Picture, Path], None]


def drawing_with(swtui: Path) -> Draw:
    def draw(log: Path, picture: Picture, output: Path) -> None:
        # From a directory of its own: a project's `[render]` section,
        # which swtui reads from the directory it runs in, would otherwise
        # change the docs' pictures.
        quiet = WORK / "render"
        quiet.mkdir(parents=True, exist_ok=True)
        result = subprocess.run(render_command(swtui, log.parent, picture, output), cwd=quiet,
                                stderr=subprocess.PIPE, text=True)
        sys.stderr.write(result.stderr)
        result.check_returncode()
        check_boxes(picture, result.stderr)
    return draw


def drawn(log: Path, picture: Picture, draw: Draw, staging: Path) -> Path:
    """`picture` drawn from `log` into `staging`, held to its budget."""
    staging.mkdir(parents=True, exist_ok=True)
    output = staging / picture.output.name
    draw(log, picture, output)
    size = output.stat().st_size
    if size > budget(picture):
        raise SystemExit(f"{picture.output.name}: {size} bytes, over its budget of {budget(picture)}")
    return output


def install(recorded: Path, log: Path, pictures: Sequence[Picture], draw: Draw) -> bool:
    """A fresh recording put in place as `log`, with every picture drawn
    from it — unless the pictures are the committed ones byte for byte,
    when nothing changes: a recording's times differ from run to run, and
    what it shows should not. Whether anything changed."""
    staging = recorded.parent / f"{recorded.stem}.pictures"
    fresh = [(picture, drawn(recorded, picture, draw, staging)) for picture in pictures]
    if log.exists() and all(picture.output.exists() and picture.output.read_bytes() == output.read_bytes()
                            for picture, output in fresh):
        return False
    log.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(recorded, log)
    for picture, output in fresh:
        picture.output.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(output, picture.output)
    return True


def render(pictures: Iterable[Picture], draw: Draw, jobs: int) -> None:
    """Every picture drawn again from its committed log."""
    def one(picture: Picture) -> None:
        output = drawn(LOGS / f"{picture.log}.tuirec", picture, draw, WORK / "rendered")
        if not picture.output.exists() or picture.output.read_bytes() != output.read_bytes():
            shutil.copyfile(output, picture.output)
            print(f"{picture.output.relative_to(REPO_ROOT)}: drawn anew", flush=True)
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(one, pictures))


# The formats a page does not show, each drawn from every log into MEDIA:
# a step's preview as an SVG still, a scene's film as an animated SVG, and
# the whole log as a cast and as a GIF.
EXTRA_FORMATS = {
    "svg": ("--format", "svg", "--at", PREVIEW_MARK),
    "cast": ("--format", "cast"),
    "gif": FILM,
}
SCENE_LOGS = {scene.name for scene in (*CHAPTER_SCENES.values(), *README_SCENES)}


def extra_arguments(log: str, extension: str) -> tuple[str, ...]:
    """How the format ``extension`` is drawn from ``log``: a scene has no
    preview, and its SVG is the film."""
    if extension == "svg" and log in SCENE_LOGS:
        return ANIMATED_SVG
    return EXTRA_FORMATS[extension]


def render_extras(logs: Iterable[str], formats: Sequence[str], draw: Draw, jobs: int) -> None:
    work = [Picture(log, MEDIA / f"{log}.{extension}", extra_arguments(log, extension))
            for log in sorted(set(logs)) for extension in formats if extension in EXTRA_FORMATS]
    MEDIA.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(lambda picture: draw(LOGS / f"{picture.log}.tuirec", picture, picture.output), work))
    for picture in work:
        print(f"{picture.output.relative_to(REPO_ROOT)}", flush=True)


def record_preview(step: Step, install_log: Callable[[Path], None],
                   run: Callable[[Step, OnStage], Optional[str]] = lambda step, on_stage: run_step(step, on_stage=on_stage),
                   work: Path = FRESH_LOGS) -> Optional[str]:
    """Drive `step` through every stage, recording the screen of its
    preview's stage once that stage has passed its checks, and hand the
    log to `install_log` only if every stage passes. Why it failed, or
    None."""
    work.mkdir(parents=True, exist_ok=True)
    recorded = work / f"{step.name}.tuirec"
    recorded.unlink(missing_ok=True)

    def on_stage(client, index: int, _stage) -> None:
        if index == step.preview:
            # A recording started is its first frame, the screen as it is.
            with Recording(client, recorded, label=PREVIEW_MARK):
                pass

    failure = run(step, on_stage)
    if failure is None:
        install_log(recorded)
    return failure


def record_previews(steps: Sequence[Step], draw: Draw, jobs: int) -> int:
    """Each step's preview recorded, and its pictures — the card's too, of
    a card's step — put in place; the number of steps that failed."""
    every = pictures()

    def one(step: Step) -> Optional[str]:
        def install_log(recorded: Path) -> None:
            own = [picture for picture in every if picture.log == step.name]
            changed = install(recorded, LOGS / f"{step.name}.tuirec", own, draw)
            print(f"{step.name}: {'recorded anew' if changed else 'unchanged'}", flush=True)
        return record_preview(step, install_log)

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        failures = list(pool.map(one, steps))
    for step, failure in zip(steps, failures):
        if failure:
            print(f"[FAIL] {step.name} — {failure}; its pictures are left as they were", flush=True)
    return sum(1 for failure in failures if failure)


# How many times a scene is played when the machine was too busy to follow
# its spinner: the film itself is held, and comes out the same on any try.
SCENE_ATTEMPTS = 3


def record_scene(scene: Scene, build_dir: Path, install_log: Callable[[Path], None],
                 record: Callable[[Scene, Path, Path], None] = scenes.record,
                 work: Path = FRESH_LOGS) -> Optional[str]:
    """``scene`` played against its app in ``build_dir`` and recorded, the
    log handed to ``install_log`` only if every beat passed. Why it failed,
    or None."""
    work.mkdir(parents=True, exist_ok=True)
    recorded = work / f"{scene.name}.tuirec"
    failure = ""
    for _ in range(SCENE_ATTEMPTS):
        recorded.unlink(missing_ok=True)
        try:
            record(scene, recorded, build_dir)
        except SpinMissed as missed:
            failure = str(missed)
            continue
        except SceneFailed as failed:
            return str(failed)
        except Exception as exc:  # noqa: BLE001 - a scene's failure, reported
            return f"{type(exc).__name__}: {exc}"
        install_log(recorded)
        return None
    return f"{failure}, on each of {SCENE_ATTEMPTS} tries: the machine is too busy to follow it"


def record_scenes(played: Sequence[tuple[Scene, Path]], draw: Draw, jobs: int) -> int:
    """Each scene, with the build its app is in, recorded and its pictures
    put in place; the number that failed."""
    every = pictures()

    def one(entry: tuple[Scene, Path]) -> Optional[str]:
        scene, build_dir = entry

        def install_log(recorded: Path) -> None:
            own = [picture for picture in every if picture.log == scene.name]
            changed = install(recorded, LOGS / f"{scene.name}.tuirec", own, draw)
            print(f"{scene.name}: {'recorded anew' if changed else 'unchanged'}", flush=True)
        return record_scene(scene, build_dir, install_log)

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        failures = list(pool.map(one, played))
    for (scene, _), failure in zip(played, failures):
        if failure:
            print(f"[FAIL] {scene.name} — {failure}; its pictures are left as they were", flush=True)
    return sum(1 for failure in failures if failure)


def examples_build(product: str, no_build: bool) -> Path:
    """Where the debug build of the example ``product`` is — built there
    first unless ``no_build`` — apart from .build, as swtui is: the socket
    a scene drives it through is debug-only."""
    if not no_build:
        run(["swift", "build", "--product", product, "--scratch-path", str(WORK / "app")])
    return WORK / "app" / "debug"


def swtui_binary(given: Optional[str]) -> Path:
    """`given`, or swtui built apart from .build, whose lock a developer's
    own `swift run` holds."""
    if given:
        return Path(given).resolve()
    run(["swift", "build", "--product", "swtui", "--scratch-path", str(WORK / "app")])
    return WORK / "app" / "debug" / "swtui"


# MARK: - vhs


def run(command: list[str], cwd: Path = REPO_ROOT, env: dict[str, str] | None = None) -> None:
    print("$", " ".join(command), flush=True)
    subprocess.run(command, cwd=cwd, check=True, env=env)


def run_vhs(tape: Path | str) -> None:
    run(["vhs", str(tape)], env=recording_environment(dict(os.environ)))


# The step each chapter's card shows: its last, except where the chapter's
# picture in the table of contents is an earlier screen — chapter 3's card
# is the split view, not the Settings tab its last step ends on, and
# chapter 6's the confirmation dialog.
CARD_STEP = {
    1: "tasks-04-01",
    2: "tasks2-03-01",
    3: "tasks3-02-01",
    4: "tasks4-03-01",
    5: "tasks5-03-01",
    6: "tasks6-01-01",
    7: "tasks7-03-01",
}


# Where the maps film is shown besides the README: the getting-started
# article of TerminalUIMaps' catalog, which embeds it by name.
MAPS_DOCS = REPO_ROOT / "Sources" / "TerminalUIMaps" / "TerminalUIMaps.docc" / "Resources"
# The 3D view's film, made from vhs's frames: its shaded buildings take
# hundreds of colours, which vhs's own encoder dithers.
MAPS_3D_FRAMES = WORK / "maps-3d"


def record_maps() -> None:
    """The Maps example's films — the town, and its 3D view — from its
    release build, recorded, and copied into the documentation catalog."""
    # Apart from .build, whose lock a developer's own `swift run` holds.
    run(["swift", "build", "-c", "release", "--product", "Maps", "--scratch-path", str(WORK / "app")])
    MAPS_DOCS.mkdir(parents=True, exist_ok=True)
    run_vhs("assets/maps.tape")
    shutil.copyfile(REPO_ROOT / "assets" / "maps.gif", MAPS_DOCS / "maps.gif")
    shutil.rmtree(MAPS_3D_FRAMES, ignore_errors=True)
    run_vhs("assets/maps-3d.tape")
    output = REPO_ROOT / "assets" / "maps-3d.gif"
    showcase_gif(captured_frames(MAPS_3D_FRAMES), ShowcaseEncoding(frame_rate="10", colours=128), output)
    print(f"{output.relative_to(REPO_ROOT)}: {output.stat().st_size / 1e6:.2f} MB", flush=True)
    shutil.copyfile(output, MAPS_DOCS / "maps-3d.gif")
# The Showcase example's chapters, each recorded as its own GIF.
#
# vhs's GIF will not do for them. Its browser terminal takes up to a quarter
# of a second to capture a frame of a thousand colours, so at the app's own
# pace it falls behind, drops frames and plays the rest too fast; and its
# encoder dithers, which turned twenty seconds of 3D into 11 MB. So each tape
# plays the app at the pace its TERMINALUI_SHOWCASE_PACE names, an eighth of
# its speed, and keeps vhs's frames rather than a GIF, and the GIF is made
# here: each frame held for as long as it was on screen, scaled back to life,
# sampled at the chapter's frame rate, in one palette with no dither.
SHOWCASE_FRAMES = WORK / "showcase"


@dataclass(frozen=True)
class ShowcaseEncoding:
    """How a chapter's GIF is sampled. GIF delays are whole hundredths of a
    second, so a frame rate is 100 over a whole number: twenty a second is
    five hundredths, 16⅔ six."""
    frame_rate: str
    colours: int


# The 3D chapter changes nearly every pixel on nearly every frame, and at
# twenty frames a second in 256 colours it came to 4.4 MB; the canvas
# changes a few columns at a time, and keeps both.
SHOWCASE_CHAPTERS = {
    "3d": ShowcaseEncoding(frame_rate="50/3", colours=192),
    "canvas": ShowcaseEncoding(frame_rate="20", colours=256),
}
# The app draws twenty frames to a second of its own time.
SHOWCASE_APP_FRAME_RATE = 20
PACE = re.compile(r"TERMINALUI_SHOWCASE_PACE=([0-9.]+)")


def showcase_pace(tape: str) -> float:
    match = PACE.search(tape)
    if not match:
        raise SystemExit("a showcase tape must set TERMINALUI_SHOWCASE_PACE")
    return float(match.group(1))


def showcase_frames(frames: Path, pace: float) -> list[tuple[Path, float]]:
    """vhs's frames of the screen, each with the seconds it stood for, in
    the app's own time. vhs writes each as it captures it, so a frame's time
    is its file's; the cursor is a layer of its own, and the app hides it."""
    captured = captured_frames(frames)
    # A frame the app drew and vhs never captured is a jump in the motion.
    longest, drawn = max(seconds for _, seconds in captured), 1 / (SHOWCASE_APP_FRAME_RATE * pace)
    if longest > drawn:
        raise SystemExit(f"vhs fell behind: {longest:.3f}s between captures, longer than the "
                         f"{drawn:.3f}s between the app's frames; record at a slower pace")
    return [(path, seconds * pace) for path, seconds in captured]


def captured_frames(frames: Path) -> list[tuple[Path, float]]:
    """vhs's frames of the screen in `frames`, each with the seconds it was
    on screen: vhs writes each as it captures it, so a frame's time is its
    file's. The cursor is a layer of its own, and the app hides it."""
    captured = sorted(frames.glob("frame-text-*.png"))
    if len(captured) < 2:
        raise SystemExit(f"vhs captured no frames into {frames}")
    times = [path.stat().st_mtime for path in captured]
    gaps = [later - earlier for earlier, later in zip(times, times[1:])]
    return list(zip(captured, gaps + [gaps[-1]]))


def showcase_gif(frames: list[tuple[Path, float]], encoding: ShowcaseEncoding, output: Path) -> None:
    listing = SHOWCASE_FRAMES / f"{output.stem}.txt"
    listing.parent.mkdir(parents=True, exist_ok=True)
    lines = []
    for path, seconds in frames:
        lines += [f"file '{path}'", f"duration {seconds:.4f}"]
    # The concat demuxer takes the last frame's duration only from a repeat.
    lines.append(f"file '{frames[-1][0]}'")
    listing.write_text("\n".join(lines) + "\n")
    run(["ffmpeg", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0", "-i", str(listing),
         "-vf", f"fps={encoding.frame_rate},split[frames][again];"
                f"[frames]palettegen=max_colors={encoding.colours}[palette];"
                f"[again][palette]paletteuse=dither=none:diff_mode=rectangle",
         str(output)])


def record_showcase(only: str | None) -> None:
    run(["swift", "build", "-c", "release", "--scratch-path", str(WORK / "app"), "--product", "Showcase"])
    for chapter, encoding in SHOWCASE_CHAPTERS.items():
        if only not in (None, chapter):
            continue
        tape = REPO_ROOT / "assets" / f"{chapter}.tape"
        frames = SHOWCASE_FRAMES / chapter
        # vhs writes its frames only into a folder it makes itself, in one
        # that is already there.
        shutil.rmtree(frames, ignore_errors=True)
        frames.parent.mkdir(parents=True, exist_ok=True)
        run_vhs(tape)
        output = REPO_ROOT / "assets" / f"{chapter}.gif"
        showcase_gif(showcase_frames(frames, showcase_pace(tape.read_text())), encoding, output)
        print(f"{output.relative_to(REPO_ROOT)}: {output.stat().st_size / 1e6:.2f} MB", flush=True)
        shutil.copyfile(output, SHOWCASE_DOCS[chapter])


# Where the documentation shows each chapter: a catalog's own Resources, as
# the tutorials keep theirs, since an article can show only what its
# catalog holds.
SHOWCASE_DOCS = {
    "3d": REPO_ROOT / "Sources" / "TerminalUI3D" / "TerminalUI3D.docc" / "Resources" / "showcase-3d.gif",
    "canvas": RESOURCES / "showcase-canvas.gif",
}


def wanted(step: Step, only: str | None) -> bool:
    return only in (None, step.name, str(step.chapter))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("what", nargs="?", default="all",
                        choices=["previews", "cards", "render", "gifs", "readme", "maps", "showcase", "all"])
    parser.add_argument("--only", help="one step (tasks2-03-01), chapter number, or showcase chapter (3d)")
    parser.add_argument("--no-build", action="store_true", help="reuse the last build of the steps")
    parser.add_argument("--formats", default="png",
                        help="render: png (what the pages show), and any of svg, cast, gif besides")
    parser.add_argument("--swtui", help="an swtui to render with, instead of building one")
    parser.add_argument("--jobs", type=int, default=max(1, usable_cpus() // 2),
                        help="steps recorded, or pictures rendered, at once (default: half the CPUs)")
    args = parser.parse_args()
    jobs = max(1, args.jobs)
    formats = [name.strip() for name in args.formats.split(",") if name.strip()]
    if unknown := [name for name in formats if name != "png" and name not in EXTRA_FORMATS]:
        parser.error(f"--formats takes png, {', '.join(EXTRA_FORMATS)}; not {', '.join(unknown)}")

    failed = 0
    if args.what in ("previews", "cards", "render", "gifs", "readme", "all"):
        draw = drawing_with(swtui_binary(args.swtui))
        if args.what in ("previews", "gifs", "all") and not args.no_build:
            build()
        if args.what in ("previews", "all"):
            failed += record_previews([step for step in STEPS if wanted(step, args.only)], draw, jobs)
        if args.what in ("gifs", "all"):
            failed += record_scenes([(scene, BUILD_DIR) for chapter, scene in CHAPTER_SCENES.items()
                                     if args.only in (None, str(chapter))], draw, jobs)
        if args.what in ("readme", "all"):
            failed += record_scenes([(scene, examples_build(scene.app, args.no_build)) for scene in README_SCENES],
                                    draw, jobs)
        if args.what == "cards":
            render([picture for picture in pictures(args.only) if picture.output.name.startswith("card-")], draw, jobs)
        if args.what == "render":
            if "png" in formats:
                render(pictures(args.only), draw, jobs)
            render_extras((picture.log for picture in pictures(args.only)), formats, draw, jobs)
    if args.what in ("maps", "all"):
        record_maps()
    if args.what in ("showcase", "all"):
        record_showcase(args.only)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
