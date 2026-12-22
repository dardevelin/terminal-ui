#!/usr/bin/env python3
"""A run of nothing passes nothing.

``run_cases`` prints how many cases passed and gives the script its exit
status, and 0/0 passed: a suite whose cases were not found, or a check told
to run one that does not exist, was green.

Run::

    python3 tools/tests/test_cases.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import contextlib
import io
import sys
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import check_tutorial_steps  # noqa: E402
import record_media  # noqa: E402
from terminalui.cases import run_cases  # noqa: E402


def ends(call: Callable[[], int]) -> tuple[int, str]:
    """The exit status `call` returns or exits with, and what it printed."""
    printed = io.StringIO()
    with contextlib.redirect_stdout(printed), contextlib.redirect_stderr(printed):
        try:
            status = call()
        except SystemExit as exc:
            status = exc.code
    return status, printed.getvalue()


def no_cases_do_not_pass() -> None:
    status, printed = ends(lambda: run_cases([]))
    assert status == 1 and "no cases" in printed, (status, printed)


def cases_pass_and_fail_as_they_did() -> None:
    def failing() -> None:
        raise AssertionError("boom")
    assert ends(lambda: run_cases([("fine", lambda: None)]))[0] == 0
    assert ends(lambda: run_cases([("fine", lambda: None), ("broken", failing)]))[0] == 1


def a_name_that_selects_nothing_is_refused_before_a_build() -> None:
    def built(*_: object) -> None:
        raise AssertionError("built something to run nothing")
    saved = (check_tutorial_steps.build, record_media.swtui_binary)
    check_tutorial_steps.build = record_media.swtui_binary = built
    try:
        for main, arguments in ((check_tutorial_steps.main, []), (record_media.main, ["previews"])):
            status, printed = ends(lambda: main([*arguments, "--only", "typo"]))
            assert status == 2 and "typo" in printed, (main.__module__, status, printed)
    finally:
        check_tutorial_steps.build, record_media.swtui_binary = saved


CASES: list[tuple[str, Callable[[], None]]] = [
    ("no cases do not pass", no_cases_do_not_pass),
    ("cases pass and fail as they did", cases_pass_and_fail_as_they_did),
    ("a name that selects nothing is refused before a build", a_name_that_selects_nothing_is_refused_before_a_build),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
