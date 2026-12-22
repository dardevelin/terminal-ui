#!/usr/bin/env python3
"""Every tutorial code step builds without a warning, and does what its
captions say.

The steps are code the reader types in and runs, and nothing built them:
an API change could leave the course teaching code that no longer compiles,
or that compiles and no longer behaves as the page describes, and only a
reader would find out. ``check_api_compat.py`` guards released API, not a
step that uses what is new since.

Each step builds as an executable of one package, against this checkout,
with warnings as errors, in ``.build-tutorial/``. Then each runs under a
pseudo-terminal, as the smoke suite runs the examples, driven by
``tutorial.run_step`` (the driver ``record_media.py`` records the previews
with) through the stages ``tools/terminalui/tutorial.py`` lists for it: the
keys and clicks its captions tell the reader to try, and what the screen
must then show, must not, or whether the app has quit. The runner's exit check holds them to
what it holds every app to: no crash, and the terminal handed back as found.

The whole apps the README and the articles show (``tutorial.app_samples``)
build in the same package: Getting Started's own first app did not compile
until they did.

A step that saves runs with its home directory in a temporary one, so the
check neither reads a reader's saved tasks nor leaves its own.

Run::

    python3 tools/scripts/check_tutorial_steps.py [--jobs N] [--only STEP]

Exit 0 when every step builds and passes, 1 when one does not, 2 when
--only names no step.
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui.process import usable_cpus  # noqa: E402
from terminalui.tutorial import STEPS, build, run_step  # noqa: E402


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--jobs", type=int, default=max(1, usable_cpus() // 2),
                        help="steps run at once (default: half the CPUs)")
    parser.add_argument("--only", help="one step, such as tasks2-03-01")
    args = parser.parse_args(argv)
    steps = [step for step in STEPS if args.only in (None, step.name)]
    if not steps:
        parser.error(f"--only names a step such as {STEPS[0].name}, not {args.only}")

    try:
        build()
    except subprocess.CalledProcessError:
        print("a tutorial step, or an app a page shows, does not build, or warns")
        return 1

    with ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        failures = list(pool.map(run_step, steps))
    for step, failure in zip(steps, failures):
        print(f"[{'FAIL' if failure else 'OK'}] {step.name}" + (f" — {failure}" if failure else ""))
    failed = sum(1 for failure in failures if failure)
    print("---")
    print(f"{len(steps) - failed}/{len(steps)} steps pass")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
