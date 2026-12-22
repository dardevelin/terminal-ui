#!/usr/bin/env python3
"""Each workflow's token can do what its jobs need, and no more.

A workflow with no ``permissions:`` gets whatever the repository's setting
gives, which may be to write everything; one that grants a write at the top
grants it to every job, those that only build included. So every workflow
states that it reads the contents, and a job that writes says so itself.

Read as text, by indentation: the standard library has no YAML parser, and
the tooling depends on nothing else.

Run::

    python3 tools/tests/test_workflows.py

Exit 0 on all green, 1 on any failure.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import Callable

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui.cases import run_cases  # noqa: E402

WORKFLOWS = sorted((Path(__file__).resolve().parents[2] / ".github" / "workflows").glob("*.y*ml"))


def permissions(text: str) -> dict[str, dict[str, str]]:
    """What each ``permissions:`` block grants, by the job it is in; the
    workflow's own under an empty name."""
    granted: dict[str, dict[str, str]] = {}
    job, block, inside = "", None, None
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        if inside is not None and indent > inside:
            scope, access = line.split("#")[0].split(":")
            block[scope.strip()] = access.strip()
            continue
        inside = None
        if indent == 0:
            job = ""
        elif indent == 2 and (named := re.match(r"  ([\w-]+):\s*$", line)):
            job = named.group(1)
        if re.match(r"\s*permissions:", line) and indent in (0, 4):
            block = granted.setdefault(job, {})
            inside = indent
    return granted


def every_workflow_starts_from_reading_the_contents() -> None:
    assert WORKFLOWS, "no workflow found"
    for workflow in WORKFLOWS:
        top = permissions(workflow.read_text()).get("")
        assert top == {"contents": "read"}, f"{workflow.name} grants every job {top}"


def only_the_deployment_writes() -> None:
    writes = {(workflow.name, job): granted for workflow in WORKFLOWS
              for job, granted in permissions(workflow.read_text()).items() if "write" in granted.values()}
    assert writes == {("docs.yml", "deploy"): {"pages": "write", "id-token": "write"}}, writes


CASES: list[tuple[str, Callable[[], None]]] = [
    ("every workflow starts from reading the contents", every_workflow_starts_from_reading_the_contents),
    ("only the deployment writes", only_the_deployment_writes),
]


if __name__ == "__main__":
    sys.exit(run_cases(CASES))
