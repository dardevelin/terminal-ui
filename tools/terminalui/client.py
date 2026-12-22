"""Typed Python client for the TerminalUI remote-control socket.

Design:
- One request per call, one response per call, framed as JSON lines over
  AF_UNIX. The framework serves the socket before each frame's event drain —
  an idle app wakes for it — so a call sent after a key is answered after
  that key's frame.
- Responses parse into small frozen dataclasses so tests use dot-access
  instead of dict indexing.
- Every client names its app with ``pid=N``; `swtui ctl list` shows the
  running ones.
- Errors raise ``RemoteError`` with the server-reported string — callers do
  not need to interpret the low-level JSON shape.

Not a goal: streaming subscriptions or out-of-band events. The protocol is
strict request/response, which keeps the client boring and predictable.
"""

from __future__ import annotations

import json
import os
import socket
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Iterable, Mapping, Optional, Sequence


# ---------------------------------------------------------------------------
# Socket path resolution
# ---------------------------------------------------------------------------

def default_socket_path(pid: Optional[int] = None,
                        socket_dir: Optional[str] = None) -> str:
    """The socket of the app with ``pid``: in ``socket_dir`` when given —
    where it is, or will be once the app has made it — or found among the
    per-process dirs in ``/tmp``.

    A pid is required: which app to reach when none is named is a rule
    `swtui ctl` owns, and `swtui ctl list` shows the running ones. Following
    the most recently started app let one a test harness launched take over
    a developer's session.
    """
    if pid is None:
        raise RemoteError("name the app with pid=; `swtui ctl list` shows the running ones")
    if socket_dir:
        return str(Path(socket_dir) / f"{pid}.sock")
    diag_dir = find_diag_dir(pid)
    if diag_dir is None:
        raise RemoteError(f"no debug app with pid {pid} has a data dir")
    return str(Path(diag_dir) / "remote" / f"{pid}.sock")


def fnv1a(text: str) -> str:
    """32-bit FNV-1a of `text`'s UTF-8, in lowercase hex without leading
    zeros: how `DiagPaths` names a working directory."""
    value = 0x811C9DC5
    for byte in text.encode("utf-8"):
        value = ((value ^ byte) * 0x01000193) & 0xFFFFFFFF
    return format(value, "x")


def diag_dir_of(pid: int, cwd: str, tmp_root: str = "/tmp") -> str:
    """Where the app with `pid`, started in `cwd`, keeps its output:
    `DiagPaths.dataDir(forPID:)`, `{tmp_root}/terminalui-{hash}-{pid}`, the
    hash of the working directory as the app's `getcwd` gives it — links
    resolved."""
    return str(Path(tmp_root) / f"terminalui-{fnv1a(os.path.realpath(cwd))}-{pid}")


def reap_dead_data_dirs(tmp_root: str = "/tmp") -> int:
    """Remove every app's data dir, `terminalui-{hash}-{pid}`, from any
    checkout, whose process is gone; return how many. An app removes its
    own as it quits, and the runner one it left; but an app killed before
    its teardown, or a harness killed mid-case, leaves it, and they piled
    up by the hundred. A dir whose pid runs is left, whatever runs it."""
    import re
    import shutil
    reaped = 0
    for entry in Path(tmp_root).glob("terminalui-*-*"):
        match = re.fullmatch(r"terminalui-[0-9a-f]+-([0-9]+)", entry.name)
        if match is None or not entry.is_dir() or entry.is_symlink() or entry.stat().st_uid != os.getuid():
            continue
        try:
            os.kill(int(match.group(1)), 0)
            continue
        except ProcessLookupError:
            pass
        except PermissionError:
            continue
        shutil.rmtree(entry, ignore_errors=True)
        reaped += 1
    return reaped


def find_diag_dir(pid: int, cwd: Optional[str] = None, tmp_root: str = "/tmp") -> Optional[str]:
    """The per-process dir of the app with `pid` — or None before it has
    made one. Given the app's `cwd`, exactly its own; without, any checkout's
    with that pid, which a dead app that had the pid may have left behind."""
    if cwd is not None:
        path = diag_dir_of(pid, cwd, tmp_root=tmp_root)
        return path if Path(path).is_dir() else None
    for match in Path(tmp_root).glob(f"terminalui-*-{pid}"):
        if match.is_dir():
            return str(match)
    return None


# ---------------------------------------------------------------------------
# Response dataclasses
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Focus:
    node_id: Optional[str]
    kind: Optional[str]
    rect: Sequence[int]  # [x, y, w, h]; empty when nothing focused
    value: Optional[str]


@dataclass(frozen=True)
class CellSlice:
    x: int
    y: int
    width: int
    height: int
    rows: Sequence[str]
    ruler_top: Optional[Sequence[str]] = None
    ruler_left: Optional[Sequence[str]] = None

    def text(self) -> str:
        """Join all rows with newlines — handy for substring assertions."""
        return "\n".join(self.rows)

    def grid(self, indent: str = "    ") -> str:
        """Pretty-print with coordinate rulers, if present. Useful when
        looking at a snapshot in logs — every cell aligns with its (x, y)."""
        if self.ruler_top is None or self.ruler_left is None:
            return self.text()
        left_width = max(len(r) for r in self.ruler_left)
        parts: list[str] = []
        for ruler_row in self.ruler_top:
            parts.append(indent + " " * left_width + " " + ruler_row)
        for label, row in zip(self.ruler_left, self.rows):
            padded = label.rjust(left_width)
            parts.append(indent + padded + " " + row)
        return "\n".join(parts)


@dataclass(frozen=True)
class ActionBindingInfo:
    """One InputBinding for an action — what chord/click/voice prompt fires it."""
    kind: str  # "keyboard" | "mouse" | "gesture" | "voice" | "accessibility"
    key: Optional[str] = None
    modifiers: Optional[Sequence[str]] = None
    button: Optional[str] = None
    payload: Optional[str] = None


@dataclass(frozen=True)
class ActionInfo:
    """One Action reachable from the focused node — what the app can do."""
    id: str
    title: str
    description: Optional[str]
    enabled: bool
    bindings: Sequence[ActionBindingInfo]


@dataclass(frozen=True)
class Probe:
    cursor_x: int
    cursor_y: int
    active: bool
    node_kind: Optional[str]
    node_rect: Optional[Sequence[int]]
    declared: Mapping[str, str]
    modifier_chain: Sequence[str]


@dataclass(frozen=True)
class RecordingInfo:
    """How the app's recording stands, as the recording verbs answer.
    ``frame`` is set by a start or a mark: the number of the frame the
    recording's screen is at, the last it recorded."""
    path: Optional[str]
    frames: int
    marks: int
    duration_ms: int
    active: bool
    frame: Optional[int] = None

    @staticmethod
    def from_result(result: Mapping[str, Any]) -> "RecordingInfo":
        recording = result.get("recording") or {}
        return RecordingInfo(
            path=recording.get("path"),
            frames=int(recording.get("frames", 0)),
            marks=int(recording.get("marks", 0)),
            duration_ms=int(recording.get("duration_ms", 0)),
            active=bool(recording.get("active", False)),
            frame=result.get("frame"),
        )


@dataclass(frozen=True)
class Response:
    id: int
    ok: bool
    error: Optional[str] = None
    raw: Mapping[str, Any] = field(default_factory=dict)

    @property
    def result(self) -> Mapping[str, Any]:
        return self.raw.get("result") or {}


class RemoteError(RuntimeError):
    """Raised when the socket reports ``ok: false`` or connection fails."""


# How long the app may take to take in input written to its terminal, or a
# resize, before the client calls it stuck. Reached only when it is:
# a sanitizer build on a loaded machine takes a fraction of this.
INPUT_TIMEOUT = 10.0


# ---------------------------------------------------------------------------
# Client
# ---------------------------------------------------------------------------


class Client:
    """Connects to one running TerminalUI debug app and issues commands.

    Use as a context manager so the socket closes cleanly on test
    teardown::

        with Client(pid=app_pid) as app:
            app.send_key("tab")

    The client is NOT thread-safe; create one per test. Reads are
    newline-delimited so large responses arrive in full even when the
    kernel delivers them in chunks.
    """

    def __init__(self,
                 pid: Optional[int] = None,
                 socket_dir: Optional[str] = None,
                 path: Optional[str] = None,
                 connect_timeout: float = 2.0,
                 read_timeout: float = 2.0):
        self._path = path or default_socket_path(pid=pid, socket_dir=socket_dir)
        self._sock: Optional[socket.socket] = None
        self._next_id = 1
        self._rx_buffer = b""
        self._connect_timeout = connect_timeout
        self._read_timeout = read_timeout
        # Resolved diag dir for the connected app. The runner sets this
        # after spawning a smoke child so isolation tests can verify the
        # child wrote to a PID-namespaced path under /tmp instead of the
        # canonical live dir. Left None when the client is constructed
        # against an externally-running app (the harness has no way to
        # know where that app put its dir).
        self.diag_dir: Optional[str] = None
        # Optional master-PTY file descriptor for raw-byte injection. Set
        # by the runner after spawn so `paste()` can write
        # bracketed-paste sequences directly to the spawned app's stdin
        # — the JSON-RPC `send_text` path can't synthesise the
        # ESC[200~/ESC[201~ wrappers because they're a TTY-level protocol,
        # not an InputParser-level one.
        self._master_fd: Optional[int] = None
        # Bytes written to that terminal, which the app counts as it turns
        # them into events.
        self._terminal_bytes_written = 0
        # Set by the runner: the spawned app's process id, and a callable
        # returning every byte it has written to its terminal so far — what
        # a case needs to check what the app leaves the terminal in when it
        # dies, which no socket call can report.
        self.pid: Optional[int] = None
        # Set by the runner: the sanitizer the app was built with — "thread",
        # "address" — or None. A sanitizer changes when some things happen:
        # Thread Sanitizer runs a signal's handler only once the thread the
        # signal reached calls into its runtime.
        self.sanitizer: Optional[str] = None
        # Set by the runner: the directory the app's binary was run from,
        # which holds the `swtui` built with it.
        self.build_dir: Optional[Path] = None
        self.pty_output: Callable[[], bytes] = lambda: b""
        # The runner fails any app that dies on a signal. A case that kills
        # the app on purpose names the signal here, and the runner then
        # requires that death instead of a clean exit.
        self.expected_exit_signal: Optional[int] = None
        # Set by a smoke case that runs the app from a directory of its own:
        # that directory, so the case can change what the app is watching.
        self.project_dir: Optional[str] = None
        # Set by the runner: waits up to the given seconds for the app to
        # exit and returns its status, or None if it is still running.
        self.wait_for_exit: Callable[[float], Optional[int]] = lambda _timeout: None
        # Set by the runner: closes the app's terminal, as closing its window
        # does. Nothing more is read from it afterwards.
        self.hang_up: Callable[[], None] = lambda: None

    # -- connection --

    def __enter__(self) -> "Client":
        self.connect()
        return self

    def __exit__(self, *_: Any) -> None:
        self.close()

    def connect(self) -> None:
        """Open the AF_UNIX socket. Raises ``RemoteError`` if the app isn't
        running or the socket path is stale. Retries briefly so tests can
        spawn the app and immediately connect without a hand-tuned sleep."""
        deadline = time.monotonic() + self._connect_timeout
        last_err: Optional[OSError] = None
        while time.monotonic() < deadline:
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.settimeout(self._read_timeout)
                s.connect(self._path)
                self._sock = s
                return
            except OSError as err:
                last_err = err
                time.sleep(0.05)
        raise RemoteError(f"connect to {self._path} failed: {last_err}")

    @property
    def read_timeout(self) -> float:
        """How long a reply may take before the client calls the app stuck."""
        return self._read_timeout

    @read_timeout.setter
    def read_timeout(self, seconds: float) -> None:
        self._read_timeout = seconds
        if self._sock is not None:
            self._sock.settimeout(seconds)

    def close(self) -> None:
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None

    # -- low-level send/recv --

    def _call(self, cmd: str, **fields: Any) -> Response:
        if self._sock is None:
            raise RemoteError("not connected")
        payload = {"id": self._next_id, "cmd": cmd}
        self._next_id += 1
        # Strip None fields so the server sees a compact request matching
        # the Swift decoder's expectations (Optional properties).
        payload.update({k: v for k, v in fields.items() if v is not None})
        data = (json.dumps(payload) + "\n").encode("utf-8")
        self._sock.sendall(data)
        raw = self._recv_line()
        decoded = json.loads(raw)
        response = Response(
            id=int(decoded.get("id", -1)),
            ok=bool(decoded.get("ok", False)),
            error=decoded.get("error"),
            raw=decoded,
        )
        if not response.ok:
            raise RemoteError(f"{cmd}: {response.error}")
        return response

    def _recv_line(self) -> str:
        assert self._sock is not None
        while b"\n" not in self._rx_buffer:
            chunk = self._sock.recv(8192)
            if not chunk:
                raise RemoteError("server closed the connection")
            self._rx_buffer += chunk
        line, _, rest = self._rx_buffer.partition(b"\n")
        self._rx_buffer = rest
        return line.decode("utf-8", errors="replace")

    # -- high-level commands --

    def ping(self) -> None:
        self._call("ping")

    def crash(self, overflow: bool = False) -> None:
        """Make the app crash with SIGSEGV raised on its own main thread, after
        answering — not `kill`, which any thread may take; see the server's
        `crash` for why that matters. With ``overflow`` it runs that thread
        out of stack instead."""
        self._call("crash", **({"text": "overflow"} if overflow else {}))

    def send_key(self, key: str, *modifiers: str) -> None:
        """Inject a single key event. ``key`` accepts named keys (tab, enter,
        up/down/left/right, home/end, pageup/pagedown, f1..f12, escape) or a
        single character. Modifiers: shift, alt/option/meta, ctrl.

        Like every way of sending input, it needs no wait after it: the app
        serves requests before it handles the events queued, so the reply to
        the next request comes after this key is drawn."""
        self._call("send_key", key=key, modifiers=list(modifiers) or None)

    def send_text(self, text: str) -> None:
        """Inject each character as a key event. Newline becomes ``enter``,
        tab becomes ``tab``."""
        self._call("send_text", text=text)

    @property
    def socket_path(self) -> str:
        """The control socket this client talks to."""
        return self._path

    def attach_pty(self, master_fd: int) -> None:
        """Wire the spawned app's master-PTY file descriptor so ``paste()``
        can write bracketed-paste sequences directly into the app's stdin.
        The runner calls this after spawn; tests invoking ``Client``
        without the runner (rare) can pass their own FD."""
        self._master_fd = master_fd
        self._terminal_bytes_written = 0

    def forget_pty(self) -> None:
        """Drop the master FD once the terminal has hung up: its number may
        already belong to another file."""
        self._master_fd = None

    def paste(self, text: str) -> None:
        """Simulate a bracketed-paste at the OS level by writing
        ``ESC[200~<text>ESC[201~`` to the master PTY. The framework's
        InputParser recognises the markers and delivers a single
        ``KeyEvent.paste(text)`` to the focused view.

        Use this anywhere a real OS paste would happen: testing
        PromptInputDraft's collapse logic, asserting the framework's
        bracketed-paste guard rejects malformed sequences, etc.
        Single-character "send_text" can't reproduce paste semantics
        because each character arrives as a typed event, not a paste
        burst — bracketed paste is what disambiguates the two.
        """
        # ESC[200~ start, ESC[201~ end. Bytes go straight to stdin.
        self.write_raw(f"\x1b[200~{text}\x1b[201~".encode("utf-8"))

    def resize_terminal(self, cols: int, rows: int) -> None:
        """Change the spawned app's terminal size as a terminal emulator
        does: set the PTY's window size, then send SIGWINCH. The runner
        starts the app in its own session without making the PTY its
        controlling terminal, so the kernel would not send the signal.
        Returns once the app has taken the resize, as ``write_raw`` returns
        once it has taken the bytes."""
        import signal

        if self._master_fd is None or self.pid is None:
            raise RemoteError("resize_terminal() needs the runner's PTY and pid")
        set_window_size(self._master_fd, cols, rows)
        os.kill(self.pid, signal.SIGWINCH)
        def taken() -> bool:
            terminal_input = self._terminal_input()
            return (terminal_input.get("cols"), terminal_input.get("rows")) == (cols, rows)
        self._wait_for(taken, f"the app to take the resize to {cols}x{rows}")

    def cpu_seconds(self) -> float:
        """User plus system CPU time the app has used so far, from `/proc`
        on Linux and `ps` elsewhere. `ps -o time` prints
        `[[dd-]hh:]mm:ss.cc`."""
        if self.pid is None:
            raise RemoteError("cpu_seconds() needs the runner's pid")
        stat = Path(f"/proc/{self.pid}/stat")
        if stat.exists():
            # Fields 14 and 15 (utime, stime), counted after the parenthesised
            # command name, which may itself contain spaces.
            fields = stat.read_text().rsplit(")", 1)[1].split()
            ticks = int(fields[11]) + int(fields[12])
            return ticks / os.sysconf("SC_CLK_TCK")
        import subprocess

        text = subprocess.run(["ps", "-o", "time=", "-p", str(self.pid)],
                              capture_output=True, text=True, check=True).stdout.strip()
        days, _, clock = text.rpartition("-")
        seconds = 0.0
        for part in clock.split(":"):
            seconds = seconds * 60 + float(part)
        return seconds + (int(days) * 86400 if days else 0)

    def write_raw(self, data: bytes, *, unfinished: bool = False) -> None:
        """Write raw bytes to the master PTY exactly as a real terminal
        would emit them — NO bracketed-paste wrapping, NO escape
        coalescing. Use this to reproduce terminal byte streams that
        ``send_key`` (synthetic KeyEvent) and ``paste`` (bracketed-paste
        wrapper) cannot.

        Concrete use: Apple Terminal sends ``0xC2 0xAE`` (UTF-8 of `®`)
        for Option+R when "Use Option as Meta" is OFF. To reproduce
        this in a smoke test, write those exact bytes — anything that
        wraps or transforms them won't reach the InputParser the way
        the real terminal does.

        Returns once the app has turned all of it into events, which the
        next request then sees drawn, as it would after ``send_key``. Bytes
        that stop part-way through a sequence make no event until the rest
        arrives: say so with ``unfinished``, and it returns at once.
        """
        if self._master_fd is None:
            raise RemoteError("typing into the terminal needs the runner's PTY")
        view = memoryview(data)
        while view:
            view = view[os.write(self._master_fd, view):]
        self._terminal_bytes_written += len(data)
        if unfinished:
            return
        written = self._terminal_bytes_written
        self._wait_for(lambda: self._terminal_input()["bytes"] >= written,
                       f"the app to take in the {written} bytes typed into its terminal")

    def _terminal_input(self) -> Mapping[str, Any]:
        """What the app has taken from its terminal: ``bytes`` turned into
        events, and the ``cols`` and ``rows`` of the last resize."""
        return self._call("terminal_input").result["terminal_input"]

    def mouse_move(self, x: int, y: int, *modifiers: str) -> None:
        """Inject a mouse-move event at (x, y). 0-indexed cell coordinates.
        Updates hover target without changing button state."""
        self._call("send_mouse", kind="move", x=x, y=y,
                   modifiers=list(modifiers) or None)

    def mouse_click(self, x: int, y: int, button: str = "left",
                    *modifiers: str) -> None:
        """Inject a press+release at (x, y). ``button`` is left/middle/right."""
        self._call("send_mouse", kind="click", x=x, y=y, button=button,
                   modifiers=list(modifiers) or None)

    def mouse_press(self, x: int, y: int, button: str = "left",
                    *modifiers: str) -> None:
        """Inject a press only — pair with ``mouse_release`` to test drag."""
        self._call("send_mouse", kind="press", x=x, y=y, button=button,
                   modifiers=list(modifiers) or None)

    def mouse_drag(self, x: int, y: int, button: str = "left",
                   *modifiers: str) -> None:
        """Inject motion to (x, y) with ``button`` held, between a
        ``mouse_press`` and a ``mouse_release``."""
        self._call("send_mouse", kind="drag", x=x, y=y, button=button,
                   modifiers=list(modifiers) or None)

    def mouse_release(self, x: int, y: int, button: str = "left",
                      *modifiers: str) -> None:
        self._call("send_mouse", kind="release", x=x, y=y, button=button,
                   modifiers=list(modifiers) or None)

    def mouse_wheel(self, direction: str, x: int, y: int,
                    *modifiers: str) -> None:
        """Inject a scroll-wheel event. ``direction`` is "up" or "down"."""
        kind = f"wheel_{direction}"
        self._call("send_mouse", kind=kind, x=x, y=y,
                   modifiers=list(modifiers) or None)

    def press_many(self, key: str, count: int, *modifiers: str) -> None:
        """Send ``key`` ``count`` times."""
        for _ in range(count):
            self.send_key(key, *modifiers)

    def send_keys(self, sequence: Iterable[Any]) -> None:
        """Inject an ordered sequence of key events. Each entry may be:

        * a bare string — a single key name (``"tab"``, ``"enter"``, ``"a"``)
          or a ``+``-joined chord (``"ctrl+k"``, ``"shift+tab"``)
        * a tuple ``(key, [modifiers])`` — same spelling as ``send_key``

        Useful for multi-step compose sequences: ``send_keys(["ctrl+x",
        "ctrl+c"])`` fires the two chords in order.
        """
        for item in sequence:
            if isinstance(item, str):
                key, modifiers = _parse_key_expression(item)
            elif isinstance(item, tuple) and len(item) == 2:
                key = str(item[0])
                modifiers = tuple(item[1]) if item[1] else ()
            else:
                raise TypeError(f"invalid key sequence entry: {item!r}")
            self.send_key(key, *modifiers)

    def chord(self, *chords: str) -> None:
        """Fire a chord or a sequence of chords written as ``mod+mod+key``.

        Examples::

            app.chord("ctrl+c")                 # single chord
            app.chord("ctrl+x", "ctrl+s")       # Emacs-style compose
            app.chord("shift+tab")              # Shift-Tab

        Case-insensitive. Accepts ``cmd`` / ``meta`` / ``option`` as aliases
        for ``alt``. Raises ``ValueError`` for empty strings.
        """
        for chord in chords:
            if not chord.strip():
                raise ValueError("empty chord")
            key, modifiers = _parse_key_expression(chord)
            self.send_key(key, *modifiers)

    def tab(self, count: int = 1, reverse: bool = False) -> None:
        """Advance keyboard focus by ``count`` tab stops (positive integer).
        Pass ``reverse=True`` for Shift+Tab."""
        if count < 0:
            raise ValueError("count must be non-negative")
        self.press_many("tab", count, *(("shift",) if reverse else ()))

    def focus(self) -> Focus:
        data = self._call("focus_get").result.get("focus") or {}
        return Focus(
            node_id=data.get("node_id"),
            kind=data.get("kind"),
            rect=data.get("rect") or [],
            value=data.get("value"),
        )

    def set_focus(self, node_id: str) -> None:
        """Focus the node whose stringified id matches ``node_id``. Use the
        id returned by ``focus()`` or ``tree()``."""
        self._call("focus_set", text=node_id)

    def text(self, rect: Optional[Sequence[int]] = None) -> str:
        """Shortcut for ``cells(rect).text()`` — the most common assertion
        shape is 'does the rendered frame contain this substring?'. Lets
        tests write ``"OK clicked" in app.text()`` instead of
        ``"OK clicked" in app.cells().text()``."""
        return self.cells(rect=rect).text()

    # Where a Storybook page's detail starts: the 28-column sidebar, its
    # divider, and the detail's one-cell padding.
    _STORYBOOK_DETAIL_COLUMN = 30

    def preview_rect(self) -> tuple[int, int, int, int]:
        """The Storybook preview box, its border included, found by its own
        corners under the page's ``Preview`` label: the page gives the
        preview the height it needs and the code pane the rest, so where
        the box sits follows from the page. A box the window cuts off runs
        to the window's foot."""
        return self._preview_box(self.cells().rows)

    def preview_cells(self) -> CellSlice:
        """Snapshot the Storybook page's preview box. Keeps assertions
        scoped to the page's rendered output and avoids matching
        substrings in the Code block or sidebar. Storybook-specific by
        convention; other apps call ``cells()``.

        One request, the box cut out of the whole frame: a case that reads
        the preview between two presses spends the read inside the
        double-click interval, and a second request doubled it under a
        sanitizer."""
        rows = self.cells().rows
        left, top, width, height = self._preview_box(rows)
        # A row holds one character per cell, so string indices are columns.
        return CellSlice(x=left, y=top, width=width, height=height,
                         rows=tuple(row[left:left + width] for row in rows[top:top + height]))

    def _preview_box(self, rows: Sequence[str]) -> tuple[int, int, int, int]:
        column = self._STORYBOOK_DETAIL_COLUMN
        label = next((row for row, line in enumerate(rows) if line[column:].strip() == "Preview"), None)
        if label is None or label + 1 >= len(rows) or "╭" not in rows[label + 1]:
            raise RuntimeError(f"no Preview box on page {self.storybook_page_title()!r}")
        top = label + 1
        left = rows[top].index("╭")
        right = rows[top].index("╮", left)
        # By column, since a preview may draw boxes of its own.
        bottom = next((row for row in range(top + 1, len(rows)) if rows[row][left:left + 1] == "╰"),
                      len(rows) - 1)
        return left, top, right - left + 1, bottom - top + 1

    def preview_text(self) -> str:
        return self.preview_cells().text()

    def boxed_rows(self, after: str) -> tuple[int, list[str]]:
        """The rows inside the first ``╭…╰`` box that follows the line
        containing ``after``, and the screen row its first content row
        sits on.

        A fixed rect holds only while every page's summary and code
        block stay the length they were when it was written; a page that
        grows either one slides its box out of that rect and the
        assertions silently read the wrong region. Finding the box by its
        own corners costs one extra scan and survives that drift."""
        lines = self.text().splitlines()
        start = next((i for i, line in enumerate(lines) if after in line), None)
        if start is None:
            return 0, []
        rows: list[str] = []
        top = 0
        for offset, line in enumerate(lines[start + 1:], start=start + 1):
            if "╭" in line:
                top = offset + 1
                continue
            if "╰" in line:
                break
            if top:
                rows.append(line)
        return top, rows

    def contains(self, needle: str, rect: Optional[Sequence[int]] = None) -> bool:
        """Substring check over the rendered cells. Replaces the
        ubiquitous ``needle in app.text()`` pattern with a form that's
        easier to assert-message over: ``assert app.contains("OK")``."""
        return needle in self.text(rect=rect)

    def count_glyph(self, glyph: str, rect: Optional[Sequence[int]] = None) -> int:
        """Count occurrences of ``glyph`` in the snapshot. Used by chart
        tests (`█`/braille dots) to verify bar heights monotonicity
        without pixel-exact assertions that would be brittle."""
        return self.text(rect=rect).count(glyph)

    def wait_until(self, predicate: Callable[["Client"], bool],
                   timeout: float = 2.0,
                   interval: float = 0.04) -> bool:
        """Poll until ``predicate(client)`` returns True or ``timeout``
        elapses. Returns the last predicate result — True on success,
        False on timeout. For what lands in its own time — a ``Task``, a
        timer, an animation; input needs no wait."""
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if predicate(self):
                return True
            time.sleep(interval)
        return predicate(self)

    # Storybook page-title rect. PageDetail.body, right of the `│` rule
    # the Sidebar/PageDetail HStack draws down col 28, renders:
    #   row 0: the top of its padding
    #   row 1: bold cyan page name (e.g. "VStack")
    #   row 2: gray summary
    # Tests inspecting the title use row 1 specifically.
    _STORYBOOK_TITLE_RECT: Sequence[int] = (29, 1, 49, 1)
    _STORYBOOK_SIDEBAR_RECT: Sequence[int] = (0, 3, 28, 40)

    def storybook_page_title(self) -> str:
        """Read the bold-cyan page name from the top of the right pane.

        Returns the stripped title text. Empty string when no title is
        rendered (e.g. before the first frame, or if Storybook is not
        the current app)."""
        slice_ = self.cells(rect=self._STORYBOOK_TITLE_RECT)
        return slice_.rows[0].strip() if slice_.rows else ""

    def storybook_sidebar_rows(self) -> list[str]:
        """Read the visible sidebar entries (page names) in display order.

        Used by :py:meth:`goto_page` for resilience checks and by the
        sidebar-order regression test. Skips category headers
        (which sit at column 0), the gap rows between categories, the
        scrollbar column at the right edge (▎ cursor, ┃/█ thumb, │ track,
        ▼/▲ edge glyphs), and the
        hint lines below the divider (containing ↑↓/→/─ glyphs).

        Returns clean page names matching the titles emitted by
        :py:meth:`storybook_page_title`."""
        slice_ = self.cells(rect=self._STORYBOOK_SIDEBAR_RECT)
        rows: list[str] = []
        for row in slice_.rows:
            # Strip scrollbar/cursor/edge glyphs that bleed in from
            # the right edge of the sidebar pane: ▎ cursor bar, the
            # thumb of either stock ScrollbarStyle (┃ thin, █ block),
            # │ track, ▼/▲ scroll edge indicators.
            text = row.rstrip(" ▎┃█│▼▲")
            if not text:
                continue
            # Hint lines below the divider (`────...`) and below
            # them — `↑↓ navigate`, `Tab → preview`, `Esc: quit` —
            # have ONE leading space. Pages have TWO leading spaces
            # (`  Name`) or `▸ Name` for the selected row. Filter
            # using that convention.
            if text.startswith("──"):
                continue
            if not (text.startswith("  ") or text.startswith("▸ ")):
                # Either a category header (starts at col 0 with a
                # capital letter: "Layout", "Primitives", ...) or a
                # hint line (single space + glyph/text). Both are
                # NOT pages.
                continue
            stripped = text.lstrip(" ▸").rstrip()
            if stripped:
                rows.append(stripped)
        return rows

    @staticmethod
    def sidebar_names(row: str, title: str) -> bool:
        """Whether a sidebar row names the page titled ``title``: a name
        too long for the sidebar is cut short with an ellipsis."""
        if row.endswith("…"):
            return title.startswith(row[:-1])
        return row == title

    def storybook_pages(self, *, max_pages: int = 200) -> list[str]:
        """Enumerate every page title in navigation order, starting from
        the current position.

        Presses Down until the title stops advancing. That terminal
        condition is what keeps callers self-updating as pages are added —
        a hardcoded list silently stops covering the catalog the moment
        someone appends a case (it had drifted to 34 entries against 48
        real pages).

        Raises ``RuntimeError`` rather than returning a short list when
        navigation stalls with sidebar entries still unvisited. "Title
        stopped changing" conflates *end of catalog* with *this page
        swallowed the Down key* — and a page eating arrow keys is exactly
        the focus regression a walk exists to catch, so it must fail
        loudly instead of silently under-reporting.
        """
        titles = [self.storybook_page_title()]
        seen = {titles[0]}
        for _ in range(max_pages):
            self.send_key("down")
            title = self.storybook_page_title()
            if title == titles[-1]:
                self._assert_catalog_exhausted(titles)
                return titles
            if title in seen:
                raise RuntimeError(
                    f"navigation revisited page {title!r} — sidebar order is "
                    f"cyclic or a title is duplicated; walked: {titles!r}"
                )
            seen.add(title)
            titles.append(title)
        raise RuntimeError(
            f"page enumeration did not terminate within {max_pages} presses "
            f"(last title {titles[-1]!r}) — raise max_pages or check for a "
            f"navigation loop"
        )

    def _assert_catalog_exhausted(self, titles: Sequence[str]) -> None:
        """Fail when navigation stopped early with pages still listed in the
        sidebar. The sidebar renders a scrolled window onto the catalog, so
        it can only prove pages were *missed*, never that all were seen —
        which is the direction that matters here."""
        missed = [row for row in self.storybook_sidebar_rows()
                  if not any(self.sidebar_names(row, title) for title in titles)]
        if missed:
            raise RuntimeError(
                f"navigation stalled on {titles[-1]!r} but the sidebar still "
                f"lists unvisited pages {missed!r} — a page is likely "
                f"swallowing the Down key"
            )

    # More presses than Storybook has pages, so a page at either end of the
    # sidebar is reached from the other.
    GOTO_PAGE_STEPS = 160

    def goto_page(self, name: str, *, max_steps: int = GOTO_PAGE_STEPS) -> None:
        """Drive Storybook's sidebar by **page name** (the bold cyan
        title at the top of the right pane). Presses Down until the
        title equals ``name``; if already past it, presses Up.

        Resilient against enum reordering — name-based navigation
        finds the right page regardless of where it sits in the
        declaration, where an index encodes the enum order at
        test-write time and breaks silently when the order changes.

        A page the sidebar shows above the current one is reached by going
        up first: a sweep down past it to the foot of the sidebar drew every
        page on the way, the animated ones at the end included, and grew
        a recorded session past what a test can render in its time.

        Raises ``RuntimeError`` if the page can't be reached within
        ``max_steps`` presses in either direction."""
        current = self.storybook_page_title()
        if current == name:
            return
        rows = self.storybook_sidebar_rows()
        here = next((index for index, row in enumerate(rows) if self.sidebar_names(row, current)), None)
        there = next((index for index, row in enumerate(rows) if self.sidebar_names(row, name)), None)
        directions = ("up", "down") if here is not None and there is not None and there < here else ("down", "up")
        for direction in directions:
            for _ in range(max_steps):
                self.send_key(direction)
                if self.storybook_page_title() == name:
                    return
        raise RuntimeError(
            f"goto_page({name!r}): could not reach page within {max_steps} steps; "
            f"current title={self.storybook_page_title()!r}"
        )

    def cells(self,
              rect: Optional[Sequence[int]] = None,
              grid: bool = False) -> CellSlice:
        """Dump rendered cells. ``rect`` defaults to the full frame; pass
        ``grid=True`` to also receive coordinate rulers (handy when eyeballing
        a snapshot to pick probe coordinates)."""
        data = self._call(
            "query_cells",
            rect=list(rect) if rect else None,
            grid=True if grid else None,
        ).result.get("cells") or {}
        return CellSlice(
            x=data.get("x", 0), y=data.get("y", 0),
            width=data.get("width", 0), height=data.get("height", 0),
            rows=tuple(data.get("rows") or ()),
            ruler_top=tuple(data.get("ruler_top") or ()) or None,
            ruler_left=tuple(data.get("ruler_left") or ()) or None,
        )

    def tree(self) -> Mapping[str, Any]:
        """Return the AttributeGraph snapshot as a nested dict. Use for
        structural assertions ('my page contains exactly one TextInput')
        that don't depend on rendered cells."""
        return self._call("query_tree").result.get("tree") or {}

    def probe(self, x: int, y: int) -> Probe:
        """Probe the node at ``(x, y)`` — returns declared values + modifier
        chain, same data the in-app Inspector overlay shows."""
        return self._probe_from(self._call("inspector_probe", x=x, y=y).result.get("inspector"))

    def inspect_range(self,
                      rect: Sequence[int]) -> Sequence[Probe]:
        """Probe every cell in ``rect`` in one round-trip. The crosshair
        follows to the top-left so a human watching the app sees where
        MCP is looking. Capped at 4096 cells — pass smaller rects for huge
        layouts."""
        payload = self._call("inspect_range", rect=list(rect)).result
        return tuple(self._probe_from(p) for p in payload.get("probes") or ())

    def scan(self,
             kind: Optional[str] = None,
             text: Optional[str] = None,
             focused: bool = False) -> Optional[Probe]:
        """Find the first graph node matching one of the supplied criteria.
        Walks the tree (not cells) so it's cheap even for large layouts.
        Returns ``None`` when nothing matches (does not raise)."""
        try:
            data = self._call(
                "scan",
                match_kind=kind, match_text=text,
                match_focused=True if focused else None,
            ).result.get("inspector")
            return self._probe_from(data)
        except RemoteError:
            return None

    def inspector_move(self, x: int, y: int) -> None:
        self._call("inspector_move", x=x, y=y)

    def inspector_toggle(self) -> None:
        self._call("inspector_toggle")

    def frame_number(self) -> int:
        return int(self._call("frame_number").result.get("frame", 0))

    def _wait_for(self, condition: Callable[[], bool], what: str) -> None:
        """Poll ``condition`` until it holds; raise ``RemoteError`` naming
        ``what`` was awaited if it does not within ``INPUT_TIMEOUT``. An
        acknowledgement is usually there at the first or second poll."""
        if not self.wait_until(lambda _: condition(), timeout=INPUT_TIMEOUT, interval=0.005):
            raise RemoteError(f"timed out after {INPUT_TIMEOUT}s waiting for {what}")

    def screenshot(self) -> None:
        """Ask the runtime to capture the next rendered frame to disk.
        Files land under the captures directory configured by
        ``.terminalui/terminalui.toml``."""
        self._call("screenshot")

    def list_actions(self) -> Sequence[ActionInfo]:
        """Enumerate the action graph reachable from the focused node.

        Includes framework defaults (Ctrl+C → app.quit, Esc → app.dismissOrQuit)
        + every action declared via `.actions { ... }` in scope. Disabled
        actions are returned with `enabled=False` so an LLM can see what's
        currently unavailable.
        """
        response = self._call("list_actions")
        actions_raw = response.result.get("actions") or []
        result: list[ActionInfo] = []
        for entry in actions_raw:
            bindings_raw = entry.get("bindings") or []
            bindings = [
                ActionBindingInfo(
                    kind=b.get("kind", ""),
                    key=b.get("key"),
                    modifiers=b.get("modifiers"),
                    button=b.get("button"),
                    payload=b.get("payload"),
                )
                for b in bindings_raw
            ]
            result.append(ActionInfo(
                id=entry.get("id", ""),
                title=entry.get("title", ""),
                description=entry.get("description"),
                enabled=bool(entry.get("enabled", True)),
                bindings=bindings,
            ))
        return result

    def invoke_action(self, action_id: str) -> bool:
        """Fire an action by its stable ID. Returns True if a matching
        enabled action was found and its handler invoked, False if not.

        Bypasses any input device — same behaviour the harness gets via
        keystrokes, but addressable by name. Lets agents script the app
        without scraping cells or guessing chords.
        """
        response = self._call("invoke_action", action_id=action_id)
        return bool(response.result.get("fired", False))

    # -- recording --

    def record_start(self, path: str | os.PathLike[str], label: Optional[str] = None,
                     hold_ms: Optional[int] = None) -> RecordingInfo:
        """Start recording what the app draws into the ``.tuirec`` file at
        ``path``, which must not exist yet, from the screen as it is now; a
        ``label`` marks that first frame. Made absolute here: the app opens
        it from its own working directory. ``terminalui.recording`` wraps
        the recording verbs for a driver."""
        return RecordingInfo.from_result(self._call(
            "record_start", path=str(Path(path).absolute()), label=label, hold_ms=hold_ms).result)

    def record_mark(self, label: str, hold_ms: Optional[int] = None) -> RecordingInfo:
        """Name this moment of the recording. Answered after every input
        sent before it is drawn, so the screen at the mark is the one that
        input left; ``hold_ms`` is how long a picture shows it."""
        return RecordingInfo.from_result(self._call("record_mark", label=label, hold_ms=hold_ms).result)

    def record_stop(self) -> RecordingInfo:
        """End the recording, its log whole."""
        return RecordingInfo.from_result(self._call("record_stop").result)

    def record_status(self) -> RecordingInfo:
        """The recording being written, or the last one."""
        return RecordingInfo.from_result(self._call("record_status").result)

    # -- internal --

    @staticmethod
    def _probe_from(data: Optional[Mapping[str, Any]]) -> Probe:
        # (see implementation below — duplicated declaration guard removed
        # during refactor; real body follows)
        return _probe_from_impl(data)


def _parse_key_expression(expr: str) -> tuple[str, tuple[str, ...]]:
    """Split ``"ctrl+shift+tab"`` into ``("tab", ("ctrl", "shift"))``.

    Chord parts are case-insensitive; the returned modifier names match
    what the Swift dispatcher understands (``ctrl``, ``shift``, ``alt``).
    A bare key (``"enter"``) returns empty modifiers.
    """
    parts = [p.strip() for p in expr.split("+") if p.strip()]
    if not parts:
        raise ValueError(f"empty key expression: {expr!r}")
    *mod_names, key = parts
    modifier_aliases = {
        "cmd": "alt", "command": "alt", "meta": "alt", "option": "alt",
        "ctrl": "ctrl", "control": "ctrl", "shift": "shift", "alt": "alt",
    }
    canonical: list[str] = []
    for name in mod_names:
        lowered = name.lower()
        if lowered not in modifier_aliases:
            raise ValueError(f"unknown modifier '{name}' in {expr!r}")
        canonical.append(modifier_aliases[lowered])
    return key, tuple(canonical)


def _probe_from_impl(data: Optional[Mapping[str, Any]]) -> Probe:
    if data is None:
        return Probe(
            cursor_x=0, cursor_y=0, active=False,
            node_kind=None, node_rect=None,
            declared={}, modifier_chain=(),
        )
    return Probe(
        cursor_x=int(data.get("cursor_x", 0)),
        cursor_y=int(data.get("cursor_y", 0)),
        active=bool(data.get("active", False)),
        node_kind=data.get("node_kind"),
        node_rect=tuple(data.get("node_rect")) if data.get("node_rect") else None,
        declared=dict(data.get("declared") or {}),
        modifier_chain=tuple(data.get("modifier_chain") or ()),
    )


def set_window_size(fd: int, cols: int, rows: int) -> None:
    """Set a PTY's window size. `struct winsize` puts rows before columns."""
    import fcntl
    import struct
    import termios

    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
