#!/usr/bin/env python3
"""The public API breaks nothing its last release offered, unless listed.

Released is a promise: an app written against a release keeps compiling on
every later release of the same major version. Nothing checked it, and
between 1.0.0 and 2.0.0 six things a 1.0 app could have written stopped
compiling — a theme's `muted` was silently ignored besides — found only when
the release was being cut.

Swift's API digester (``swift package diagnose-api-breaking-changes``)
compares every library module against a baseline release and names each
removed, renamed or retyped declaration and each new enum case or protocol
requirement. It is strict: a parameter added with a default is "removed" to
it, though every call still compiles. So a break the release accepts — by
judgement that it compiles, or because the next version is a major one — is
listed in ``tools/api-breakage-allowlist.txt``, under the baseline it was
accepted against. This check fails on a break the list does not accept and
on an entry that no longer occurs, so the list is always the true account.

The API is compared with the last release too, found by its tag: what came
after the baseline — a whole module, or one function — is in no comparison
with it, and could be broken unseen. A break accepted here is listed the
same way.

It fails too when a module of a library the baseline offered was not
compared: when the digester fails on one, SwiftPM reports the others and
exits as it does for any break.

After a major release is tagged, the list starts over: its baseline becomes
the new tag and its entries go.

Run::

    python3 tools/scripts/check_api_compat.py [--scratch-path .build-api]

It builds in a directory of its own, without warnings as errors: the
baseline is an old release built by today's compiler, whose new warnings are
not this release's to gate, and a build setting that differs from the one
beside it would rebuild that directory from scratch every time.

Exit 0 when the API and the list agree, 1 otherwise.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable, Optional, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
LIST = Path("tools") / "api-breakage-allowlist.txt"

# The digester's report: a heading per module, then one line per break.
MODULE_WITH_BREAKS = re.compile(r"^\d+ breaking changes? detected in (\S+):$")
MODULE_WITHOUT_BREAKS = re.compile(r"^No breaking changes detected in (\S+)$")
# Printed for a module the baseline lacks, by some versions beside a heading
# that says it has no breaks.
SKIPPED_MODULE = re.compile(r"^Skipping (\S+) because it does not exist in the baseline$")
BREAK = re.compile(r"^\s*💔\s*(API breakage: .*)$")
RELEASE = re.compile(r"^v\d+\.\d+\.\d+$")
BASELINE = re.compile(r"^baseline\s+(\S+)$")
# What the digester reports that no caller can notice: hiding a declaration
# from the documentation changes no line that compiles against it.
NOT_A_BREAK = re.compile(r" is now with @_documentation$")


@dataclass
class Allowlist:
    baseline: Optional[str] = None
    entries: set[str] = field(default_factory=set)
    unreadable: list[str] = field(default_factory=list)


def reported_breaks(output: str) -> set[str]:
    """Every break in the digester's output, as ``Module: message``."""
    breaks: set[str] = set()
    module: Optional[str] = None
    for line in output.splitlines():
        heading = MODULE_WITH_BREAKS.match(line.strip())
        if heading:
            module = heading.group(1)
            continue
        if MODULE_WITHOUT_BREAKS.match(line.strip()):
            module = None
            continue
        found = BREAK.match(line)
        if found and module and not NOT_A_BREAK.search(found.group(1)):
            breaks.add(f"{module}: {found.group(1)}")
    return breaks


def compared_modules(output: str) -> set[str]:
    """Every module the digester compared with its baseline."""
    lines = [line.strip() for line in output.splitlines()]
    def named(*patterns: re.Pattern[str]) -> set[str]:
        return {found.group(1) for line in lines for pattern in patterns if (found := pattern.match(line))}
    return named(MODULE_WITH_BREAKS, MODULE_WITHOUT_BREAKS) - named(SKIPPED_MODULE)


def library_modules(manifest: dict[str, Any]) -> set[str]:
    """The modules of the library products a manifest, as ``swift package
    dump-package`` gives it, declares: what an app can import."""
    return {target for product in manifest["products"] if "library" in product["type"]
            for target in product["targets"]}


def read_allowlist(text: str) -> Allowlist:
    accepted = Allowlist()
    for number, line in enumerate(text.splitlines(), start=1):
        if not line.strip() or line.startswith("#"):
            continue
        baseline = BASELINE.match(line.strip())
        if baseline:
            accepted.baseline = baseline.group(1)
        elif ": API breakage: " in line:
            accepted.entries.add(line.strip())
        else:
            accepted.unreadable.append(
                f"{LIST.as_posix()}:{number}: expected `Module: API breakage: …`, got {line!r}")
    return accepted


@dataclass(frozen=True)
class Comparison:
    """The digester's report against ``release``, whose libraries offered
    the modules ``offered``."""
    release: str
    output: str
    offered: set[str]


def uncompared(comparison: Comparison) -> list[str]:
    """What the digester did not compare, though the release offered it."""
    compared = compared_modules(comparison.output)
    lines = comparison.output.strip().splitlines()
    if not compared:
        tail = "\n".join(lines[-15:])
        return [f"the digester compared nothing against {comparison.release}:\n{tail}"]
    errors = "".join(f"\n  {line.strip()}" for line in lines if line.startswith("error: "))
    return [f"not compared: {module}, which {comparison.release} offered{errors}"
            for module in sorted(comparison.offered - compared)]


def findings(comparisons: Sequence[Comparison], accepted: Allowlist) -> list[str]:
    """Everything that keeps the list from being the true account of how
    the API differs from the releases it was compared with."""
    if accepted.baseline is None:
        return [f"{LIST.as_posix()} names no `baseline <tag>` to compare against"]
    partial = [finding for comparison in comparisons for finding in uncompared(comparison)]
    if not all(compared_modules(comparison.output) for comparison in comparisons):
        return partial
    reported = {entry for comparison in comparisons for entry in reported_breaks(comparison.output)}
    return (accepted.unreadable
            + partial
            + [f"unaccepted: {entry}: keep the API source-compatible, or list it in "
               f"{LIST.as_posix()} if this is a major release or it still compiles"
               for entry in sorted(reported - accepted.entries)]
            + [f"gone: {entry}: remove it from {LIST.as_posix()}"
               for entry in sorted(accepted.entries - reported)])


def digest(baseline: str, scratch_path: str) -> str:
    """The digester's report against ``baseline``. Its baseline API is
    kept per tag under the scratch path, so only the first run builds the
    old release."""
    baseline_dir = Path(scratch_path) / "api-baseline" / baseline
    result = subprocess.run(
        ["swift", "package", "--scratch-path", scratch_path,
         "diagnose-api-breaking-changes", baseline, "--baseline-dir", str(baseline_dir)],
        cwd=REPO_ROOT, capture_output=True, text=True,
        env={name: value for name, value in os.environ.items() if name != "TUI_WARNINGS_AS_ERRORS"})
    return result.stdout + result.stderr


def offered_modules(baseline: str) -> set[str]:
    """The library modules ``baseline`` offered, by its own manifest."""
    manifest = subprocess.run(["git", "show", f"{baseline}:Package.swift"], cwd=REPO_ROOT,
                              capture_output=True, text=True, check=True).stdout
    with tempfile.TemporaryDirectory(prefix="terminalui-baseline-") as directory:
        (Path(directory) / "Package.swift").write_text(manifest)
        dumped = subprocess.run(["swift", "package", "--package-path", directory, "dump-package"],
                                capture_output=True, text=True, check=True).stdout
    return library_modules(json.loads(dumped))


def newest_release(tags: Iterable[str]) -> Optional[str]:
    """The highest ``vX.Y.Z`` of ``tags``; a pre-release promises nothing."""
    releases = [tag for tag in tags if RELEASE.match(tag)]
    return max(releases, key=lambda tag: [int(part) for part in tag[1:].split(".")], default=None)


def last_release() -> Optional[str]:
    """The newest release this commit has in its history."""
    return newest_release(subprocess.run(["git", "tag", "--merged", "HEAD"], cwd=REPO_ROOT,
                                         capture_output=True, text=True, check=True).stdout.split())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--scratch-path", default=".build-api")
    args = parser.parse_args()
    accepted = read_allowlist((REPO_ROOT / LIST).read_text())
    releases = dict.fromkeys(filter(None, [accepted.baseline, last_release()])) if accepted.baseline else {}
    problems = findings([Comparison(release, digest(release, args.scratch_path), offered_modules(release))
                         for release in releases], accepted)
    if problems:
        print("\n".join(problems))
        return 1
    print(f"the public API breaks nothing {' or '.join(releases)} offered that the list does not accept")
    return 0


if __name__ == "__main__":
    sys.exit(main())
