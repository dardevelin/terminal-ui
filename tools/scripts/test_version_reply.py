#!/usr/bin/env python3
"""An app that asks its terminal's version leaves no answer for the shell.

A terminal that names no version in the environment is asked for it as the
app starts. An app that quits at once can be gone before the answer comes,
and the shell would take it for typing. This plays such a terminal: it lets
the app ask, has it quit, answers late, and reads what the app left unread.

Run::

    python3 tools/scripts/test_version_reply.py [build_dir]

Exit 0 when nothing is left, 1 otherwise.
"""

from __future__ import annotations

import fcntl
import os
import pty
import select
import struct
import subprocess
import sys
import termios
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from terminalui.runner import DEFAULT_BUILD_DIR  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
QUERY = b"\x1b[>0q"
ANSWER = b"\x1bP>|kitty(0.40.0)\x1b\\"
CTRL_C = b"\x03"
ROWS, COLUMNS = 40, 140
# Within the time the app allows an answer (`Terminal.versionReplyGrace`).
ANSWER_DELAYS = (0.0, 0.05, 0.1)
# For an app to start, or to end: long enough for a sanitizer's build.
PATIENCE = 60.0


def read_until(primary: int, wanted: bytes, deadline: float) -> bytes:
    """What the app writes until `wanted` is in it, or it takes too long."""
    output = b""
    while wanted not in output and time.monotonic() < deadline:
        if select.select([primary], [], [], 0.05)[0]:
            output += os.read(primary, 65536)
    return output


def left_unread(app: Path, answer_delay: float) -> bytes:
    """Start `app`, quit it once it has asked, answer `answer_delay` seconds
    later, and return what the terminal still holds once it has gone."""
    primary, replica = pty.openpty()
    try:
        fcntl.ioctl(replica, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLUMNS, 0, 0))
        environment = {key: value for key, value in os.environ.items()
                       if key not in ("TMUX", "TERM_PROGRAM", "TERMINALUI_BLOCKS")}
        process = subprocess.Popen([str(app)], stdin=replica, stdout=replica, stderr=replica, cwd=REPO_ROOT,
                                   env={**environment, "TERM": "xterm-kitty"}, start_new_session=True)
        try:
            deadline = time.monotonic() + PATIENCE
            if QUERY not in read_until(primary, QUERY, deadline):
                raise AssertionError("the app did not ask its terminal's version")
            os.write(primary, CTRL_C)
            answer_at = time.monotonic() + answer_delay
            answered = False
            while process.poll() is None:
                if time.monotonic() > deadline:
                    raise AssertionError("the app did not quit")
                if not answered and time.monotonic() >= answer_at:
                    os.write(primary, ANSWER)
                    answered = True
                # An app whose output is not read cannot finish writing it.
                if select.select([primary], [], [], 0.01)[0]:
                    os.read(primary, 65536)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
        # An app that did not wait is gone, and the answer comes all the same.
        if not answered:
            time.sleep(max(0.0, answer_at - time.monotonic()))
            os.write(primary, ANSWER)
        # As a shell reads: whatever is there, without waiting for a line.
        settings = termios.tcgetattr(replica)
        settings[3] &= ~termios.ICANON
        settings[6][termios.VMIN] = 0
        settings[6][termios.VTIME] = 0
        termios.tcsetattr(replica, termios.TCSANOW, settings)
        return os.read(replica, 1024)
    finally:
        os.close(primary)
        os.close(replica)


def main() -> int:
    build_dir = Path(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_BUILD_DIR)
    app = REPO_ROOT / build_dir / "Storybook"
    failures = 0
    for delay in ANSWER_DELAYS:
        try:
            left = left_unread(app, delay)
            problem = f"left {left!r} for the shell" if left else ""
        except AssertionError as error:
            problem = str(error)
        failures += bool(problem)
        print(f"[{'FAIL' if problem else 'OK'}] an answer {delay:.2f}s after the app quits {problem}".rstrip())
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
