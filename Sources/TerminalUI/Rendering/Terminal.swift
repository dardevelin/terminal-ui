#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

import Synchronization

// MARK: - ANSI Escape Sequences
// Reference: ECMA-48, xterm ctlseqs (https://invisible-island.net/xterm/ctlseqs/ctlseqs.html)

/// DEC private modes for alternate screen, cursor visibility, and mouse tracking.
/// These are xterm extensions adopted by virtually all modern terminal emulators.
/// Terminals that don't support them will silently ignore the sequences.
private enum ANSIMode {
    /// DEC private mode: alternate screen buffer (saves/restores main screen)
    static let alternateScreen = 1049
    /// DECTCEM: text cursor enable mode (show/hide cursor)
    static let cursorVisible = 25
    /// xterm: basic mouse click tracking
    static let mouseBasic = 1000
    /// xterm: button-event (drag) tracking
    static let mouseDrag = 1002
    /// xterm: any-event tracking (includes mouse motion without buttons)
    static let mouseMotion = 1003
    /// SGR 1006: extended mouse coordinate format — supports positions beyond column 223
    /// where the legacy X10 encoding breaks (single-byte limit)
    static let mouseSGR = 1006
    /// xterm bracketed paste mode (2004): the terminal wraps pasted content
    /// in `ESC[200~ ... ESC[201~` so the InputParser can disambiguate a
    /// real paste burst from very fast typed input. Without this, pasted
    /// content arrives byte-by-byte indistinguishable from keyboard input.
    static let bracketedPaste = 2004
}

private let csi = "\u{1B}["

/// Enable a DEC private mode
private func enableMode(_ mode: Int) -> String { "\(csi)?\(mode)h" }
/// Disable a DEC private mode
private func disableMode(_ mode: Int) -> String { "\(csi)?\(mode)l" }

/// Platform-agnostic POSIX write — resolves ambiguity between Darwin.write and Glibc.write
/// that arises when both `Foundation` and platform modules are imported.
@inline(__always)
internal func posixWrite(_ fd: Int32, _ buf: UnsafeRawPointer, _ count: Int) -> Int {
    #if canImport(Glibc)
    return Glibc.write(fd, buf, count)
    #elseif canImport(Darwin)
    return Darwin.write(fd, buf, count)
    #endif
}

/// Writes all `count` bytes to `fd`, however many `write` calls it takes.
/// Returns whether they all went; false when the descriptor failed, or took
/// nothing for `patience` milliseconds (-1 waits for ever, as a blocking
/// descriptor does).
///
/// Standard output can be non-blocking without the app's doing: `O_NONBLOCK`
/// belongs to the open file, which a terminal's stdin, stdout and stderr and
/// every process it was handed to share (POSIX `dup`, `fcntl`), so a program
/// that sets it on its stdin sets it here. Its `write` then takes what fits
/// in the terminal's buffer and fails with EAGAIN, and the rest of the frame
/// was dropped while the next was compared with it as if it had been drawn.
///
/// Async-signal-safe: `write` and `poll` both are (POSIX.1-2017 §2.4.3).
@discardableResult
func posixWriteAll(_ fd: Int32, _ bytes: UnsafeRawPointer, _ count: Int, patience: Int32 = -1) -> Bool {
    var written = 0
    while written < count {
        let bytesWritten = posixWrite(fd, bytes + written, count - written)
        if bytesWritten > 0 {
            written += bytesWritten
            continue
        }
        guard bytesWritten < 0 else { return false }
        switch errno {
        case EINTR:
            continue
        case EAGAIN, EWOULDBLOCK:
            var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&descriptor, 1, patience)
            if ready == 0 || (ready < 0 && errno != EINTR) { return false }
        default:
            return false
        }
    }
    return true
}

/// `write` for a socket whose peer may already have gone. A plain `write` to
/// a stream socket the peer closed raises SIGPIPE, and its default action
/// ends the process inside the call: no handler runs, so the terminal stays
/// in raw mode on the alternate screen with mouse tracking on. A client that
/// hangs up before reading its reply is ordinary (`swtui ctl kill` does), so
/// the failure has to come back as `EPIPE` instead. `MSG_NOSIGNAL` does that
/// per call (POSIX.1-2008 `send`, defined by both Glibc and Darwin), without taking
/// SIGPIPE away from the app that owns the process.
@inline(__always)
internal func socketWrite(_ fd: Int32, _ buf: UnsafeRawPointer, _ count: Int) -> Int {
    #if canImport(Glibc)
    return Glibc.send(fd, buf, count, Int32(MSG_NOSIGNAL))
    #elseif canImport(Darwin)
    return Darwin.send(fd, buf, count, MSG_NOSIGNAL)
    #endif
}

/// Atomic flag set by the SIGWINCH handler, for callers that poll with
/// `Terminal.checkResize()`. Atomic<Bool> is async-signal-safe and
/// eliminates TOCTOU races between the handler (any thread) and the poller.
private let _resizeFlag = Atomic<Bool>(false)

/// Write end of the runtime's resize pipe, or -1. The SIGWINCH handler
/// writes a byte to it, which wakes the input task's `poll()`, so a resize
/// reaches an idle app without anything polling for it.
private let _resizeWakeFD = Atomic<Int32>(-1)

// MARK: - Crash-path signal cleanup
//
// Signal handlers and atexit hooks must be `@convention(c)` and
// non-capturing. Swift forbids forming C function pointers from
// closures that close over Self or any state, so these live at
// file scope and call into `Terminal`'s static surface directly.
// Both handlers are async-signal-safe: they only invoke
// `posix_write` and `tcsetattr`, both on POSIX.1's signal-safe list.

#if canImport(Darwin)
typealias SignalHandler = sig_t
#elseif canImport(Glibc)
typealias SignalHandler = __sighandler_t
#endif

/// Install a signal disposition with `sigaction`, never `signal()`.
///
/// `signal()` differs by platform — System V resets the handler on delivery,
/// BSD and glibc keep it and restart interrupted calls — and sanitizers only
/// intercept `sigaction`. Under Thread Sanitizer a handler installed with
/// `signal()` ran straight from the kernel in the middle of whatever the
/// thread was doing; when that was `free`, TSan's own lock was held and the
/// handler aborted on it. Through `sigaction` TSan runs the handler at a safe
/// point. `SA_RESTART` keeps `signal()`'s BSD behaviour: a blocked `read` of
/// stdin resumes after SIGWINCH instead of failing with EINTR.
/// `sigaction` is async-signal-safe (POSIX.1), so handlers use this too.
func installSignalDisposition(_ signum: Int32, _ handler: SignalHandler?, extraFlags: Int32 = 0) {
    var action = sigaction()
    #if canImport(Darwin)
    action.__sigaction_u.__sa_handler = handler
    #elseif canImport(Glibc)
    action.__sigaction_handler.sa_handler = handler
    #endif
    action.sa_flags = SA_RESTART | extraFlags
    sigemptyset(&action.sa_mask)
    _ = sigaction(signum, &action, nil)
}

/// Write end of the runtime's terminate pipe, or -1 while no runtime runs.
private let _terminateWakeFD = Atomic<Int32>(-1)

/// The terminating signal the runtime was asked to quit by, or 0.
private let _terminationSignal = Atomic<Int32>(0)

/// SIGINT, SIGTERM and SIGHUP. The first, while a runtime runs, asks it to
/// quit: the byte written to the terminate pipe wakes the input task, and the
/// app leaves through its normal teardown — terminal restored, socket and
/// per-process dir removed, trace summary written — then dies of the signal,
/// so the parent still sees it. Done here, any of that would have to be
/// async-signal-safe, and most of it is not. A second signal, or one with no
/// runtime to ask, restores the terminal and dies at once: an app that does
/// not answer must still be stoppable.
/// Records `signum` as the reason to quit unless one is recorded already:
/// the first signal, or hang-up, wins. A lock-free compare-and-swap, so a
/// signal handler may call it.
private func claimTermination(_ signum: Int32) -> Bool {
    _terminationSignal.compareExchange(expected: 0, desired: signum,
                                       ordering: .acquiringAndReleasing).exchanged
}

@_cdecl("_terminalSignalHandler")
internal func _terminalSignalHandler(signum: Int32) {
    let wakeFD = _terminateWakeFD.load(ordering: .acquiring)
    if wakeFD >= 0, claimTermination(signum) {
        // The interrupted code may be about to read errno.
        let savedErrno = errno
        SelfPipe.signal(writeEnd: wakeFD)
        errno = savedErrno
        return
    }
    Terminal.cleanUpIfHeld()
    // Restore default disposition + re-raise so the parent shell
    // sees the conventional exit code (130 for SIGINT, 143 for
    // SIGTERM, 129 for SIGHUP).
    installSignalDisposition(signum, SIG_DFL)
    #if canImport(Darwin)
    _ = Darwin.raise(signum)
    #elseif canImport(Glibc)
    _ = Glibc.raise(signum)
    #endif
}

/// Signals that end the process because something went wrong in it rather
/// than because it was asked to stop: a bad memory access, a Swift runtime
/// trap (`brk` on arm64 raises SIGTRAP, `ud2` on x86-64 SIGILL), an
/// arithmetic fault, `abort()`.
private let fatalSignals: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP, SIGABRT]

/// What each of ``fatalSignals`` did before the terminal took it over —
/// usually the Swift runtime's backtracer. Allocated once at install so the
/// handler reads it without allocating, which a signal handler must not do.
nonisolated(unsafe) private let previousFatalActions =
    UnsafeMutablePointer<sigaction>.allocate(capacity: fatalSignals.count)

/// Set once ``previousFatalActions`` holds what came before the terminal's
/// handlers. Installing again must not record those handlers as their own
/// predecessors: a crash would then hand the signal back to the handler
/// that was running, forever.
private let fatalHandlersInstalled = Atomic<Bool>(false)

/// Restore the terminal, then hand the signal back to whoever had it.
///
/// A crash used to leave raw mode, the alternate screen and mouse tracking
/// on: the backtrace printed as a staircase over the app's last frame, and
/// every mouse movement afterwards typed SGR coordinates into the shell.
/// Restoring the previous action and raising again keeps the backtrace — the
/// re-raised signal stays pending while this handler runs, and is delivered
/// to the restored handler, in the faulting thread, when it returns.
@_cdecl("_terminalFatalSignalHandler")
internal func _terminalFatalSignalHandler(signum: Int32) {
    Terminal.cleanUpIfHeld()
    if let index = fatalSignals.firstIndex(of: signum) {
        _ = sigaction(signum, previousFatalActions + index, nil)
    } else {
        installSignalDisposition(signum, SIG_DFL)
    }
    #if canImport(Darwin)
    _ = Darwin.raise(signum)
    #elseif canImport(Glibc)
    _ = Glibc.raise(signum)
    #endif
}

@_cdecl("_terminalAtExitHandler")
internal func _terminalAtExitHandler() {
    Terminal.cleanUpIfHeld()
}

/// Bytes the fatal handlers get to run on: well over what they use, and
/// over the 2 KiB to 32 KiB the kernels ask for at the least (MINSIGSTKSZ).
private let alternateSignalStackSize = 128 * 1024

/// The calling thread's alternate signal stack, freed as the thread ends.
private let alternateSignalStackKey: pthread_key_t = {
    var key = pthread_key_t()
    pthread_key_create(&key) { memory in
        // Given back before it is freed: until the thread is gone, a signal
        // may still be handled on it.
        var none = stack_t()
        none.ss_flags = Int32(SS_DISABLE)
        none.ss_size = alternateSignalStackSize
        _ = sigaltstack(&none, nil)
        free(memory)
    }
    return key
}()

/// Gives the calling thread a stack for its signal handlers, unless it has
/// one, the backtracer's say.
///
/// A stack overflow — a view that contains itself, a function that recurses
/// without end — faults because there is no stack left, so a handler on the
/// same stack cannot start and the kernel kills the process where it is,
/// with the terminal still in raw mode on the alternate screen.
///
/// The stack is the thread's own (POSIX `sigaltstack`), and the thread that
/// runs bodies, layout and drawing is not always the one that started the
/// app: on Linux `dispatch_main` leaves the main queue to the pool's
/// threads, so the main actor moves at its first suspension. The frame loop
/// therefore asks on every pass; a thread that has its stack costs a lookup.
func giveThreadAlternateSignalStack() {
    guard pthread_getspecific(alternateSignalStackKey) == nil else { return }
    var current = stack_t()
    guard sigaltstack(nil, &current) == 0, current.ss_flags & Int32(SS_DISABLE) != 0,
          let memory = malloc(alternateSignalStackSize) else { return }
    var alternate = stack_t()
    alternate.ss_sp = memory
    alternate.ss_size = alternateSignalStackSize
    guard sigaltstack(&alternate, nil) == 0 else { return free(memory) }
    pthread_setspecific(alternateSignalStackKey, memory)
}

// MARK: - Terminal Size

private let vt100DefaultCols = 80
private let vt100DefaultRows = 24

/// The terminal window's dimensions in character cells.
public struct TerminalSize: Sendable {
    /// Width in columns.
    public var cols: Int
    /// Height in rows.
    public var rows: Int

    /// VT100 default (80x24) — fallback when ioctl(TIOCGWINSZ) fails
    /// (e.g. stdout is piped, not a TTY, or running in CI).
    public static let `default` = TerminalSize(cols: vt100DefaultCols, rows: vt100DefaultRows)
}

// MARK: - POSIX Syscall Injection
//
// `Terminal` calls `tcgetattr`, `tcsetattr`, and `ioctl(TIOCGWINSZ)`
// directly. Failure paths (non-TTY stdin, headless CI, ioctl returning
// 0×0) couldn't be exercised under the real test runner because the
// runner happens to be a TTY. This protocol lets tests inject a
// `FailingPosixSyscalls` mock and pin the failure-mode contract at
// the unit boundary. Production code uses `RealPosixSyscalls` which
// delegates straight through to libc with no overhead.

/// Injection seam for the three libc calls `Terminal` makes — exists so
/// tests can fault-inject syscall failures (non-TTY stdin, headless CI,
/// a 0x0 window size) that a real TTY test runner can never produce.
/// Production uses `RealPosixSyscalls`; tests use ``FailingPosixSyscalls``.
public protocol PosixSyscalls: Sendable {
    /// `tcgetattr(3)`: read `fd`'s termios state into `termiosOut`;
    /// 0 on success, -1 on failure.
    func tcgetattr(_ fd: Int32, _ termiosOut: UnsafeMutablePointer<termios>) -> Int32
    /// `tcsetattr(3)`: apply `termiosIn` to `fd` per `optAct`;
    /// 0 on success, -1 on failure.
    func tcsetattr(_ fd: Int32, _ optAct: Int32, _ termiosIn: UnsafePointer<termios>) -> Int32
    /// `ioctl(2)` with a `winsize` out-parameter (`TIOCGWINSZ`);
    /// 0 on success, -1 on failure.
    func ioctl(_ fd: Int32, _ request: UInt, _ winsizeOut: UnsafeMutablePointer<winsize>) -> Int32
}

/// The production ``PosixSyscalls``: delegates straight through to libc
/// with no overhead.
public struct RealPosixSyscalls: PosixSyscalls {
    /// Creates the pass-through implementation. Stateless.
    public init() {}

    /// Calls libc's `tcgetattr(3)` unchanged; on failure, `errno` is
    /// whatever libc set.
    public func tcgetattr(_ fd: Int32, _ termiosOut: UnsafeMutablePointer<termios>) -> Int32 {
        #if canImport(Darwin)
        return Darwin.tcgetattr(fd, termiosOut)
        #elseif canImport(Glibc)
        return Glibc.tcgetattr(fd, termiosOut)
        #endif
    }

    /// Calls libc's `tcsetattr(3)` unchanged; on failure, `errno` is
    /// whatever libc set.
    public func tcsetattr(_ fd: Int32, _ optAct: Int32, _ termiosIn: UnsafePointer<termios>) -> Int32 {
        #if canImport(Darwin)
        return Darwin.tcsetattr(fd, optAct, termiosIn)
        #elseif canImport(Glibc)
        return Glibc.tcsetattr(fd, optAct, termiosIn)
        #endif
    }

    /// Calls libc's `ioctl(2)` unchanged with `request` and the `winsize`
    /// out-parameter; on failure, `errno` is whatever libc set.
    public func ioctl(_ fd: Int32, _ request: UInt, _ winsizeOut: UnsafeMutablePointer<winsize>) -> Int32 {
        #if canImport(Darwin)
        return Darwin.ioctl(fd, request, winsizeOut)
        #elseif canImport(Glibc)
        return Glibc.ioctl(fd, request, winsizeOut)
        #endif
    }
}

#if DEBUG
/// Test-only failing implementation. Records call counts, returns -1
/// on any flagged syscall, and can simulate the ioctl 0×0 fallback.
///
/// Fault-injection mock for ``PosixSyscalls``: a test flips the
/// `...ShouldFail` flags, hands the instance to the code under test, and
/// asserts on the `...CallCount` counters afterward. Unflagged calls
/// succeed with deterministic values (zeroed termios, 80x24 window) so a
/// test only ever exercises the failure it asked for. Debug builds only.
public final class FailingPosixSyscalls: PosixSyscalls, @unchecked Sendable {
    /// Make ``tcgetattr(_:_:)`` return -1 — simulates a non-TTY stdin.
    public var tcgetattrShouldFail: Bool = false
    /// Make ``tcsetattr(_:_:_:)`` return -1 — simulates raw mode failing to apply.
    public var tcsetattrShouldFail: Bool = false
    /// Make ``ioctl(_:_:_:)`` return -1 — simulates the size query failing outright.
    public var ioctlShouldFail: Bool = false
    /// Make ``ioctl(_:_:_:)`` succeed but report a 0x0 window — the
    /// headless-CI case the size-fallback path must survive.
    public var ioctlReturnsZeroSize: Bool = false

    /// Times ``tcgetattr(_:_:)`` was called — assert on it to pin retry/skip behavior.
    public var tcgetattrCallCount: Int = 0
    /// Times ``tcsetattr(_:_:_:)`` was called — assert on it to pin retry/skip behavior.
    public var tcsetattrCallCount: Int = 0
    /// Times ``ioctl(_:_:_:)`` was called — assert on it to pin retry/skip behavior.
    public var ioctlCallCount: Int = 0

    /// Creates a mock with every failure flag off and counters at zero.
    public init() {}

    /// Counts the call, then returns -1 if ``tcgetattrShouldFail`` is set;
    /// otherwise writes a zeroed `termios` and returns 0. It never touches
    /// `errno`, so a failure leaves whatever value was there before.
    public func tcgetattr(_ fd: Int32, _ termiosOut: UnsafeMutablePointer<termios>) -> Int32 {
        tcgetattrCallCount += 1
        if tcgetattrShouldFail { return -1 }
        // Zero out so the real flag-clearing logic in enableRawMode
        // operates on a deterministic input rather than uninitialized
        // memory.
        termiosOut.pointee = termios()
        return 0
    }

    /// Counts the call, then returns -1 if ``tcsetattrShouldFail`` is set
    /// and 0 otherwise. Nothing is applied, and `errno` is never touched.
    public func tcsetattr(_ fd: Int32, _ optAct: Int32, _ termiosIn: UnsafePointer<termios>) -> Int32 {
        tcsetattrCallCount += 1
        if tcsetattrShouldFail { return -1 }
        return 0
    }

    /// Counts the call and ignores `request`. Returns -1 if
    /// ``ioctlShouldFail`` is set; otherwise returns 0 with a 0×0 window
    /// when ``ioctlReturnsZeroSize`` is set, or an 80×24 one. `errno` is
    /// never touched.
    public func ioctl(_ fd: Int32, _ request: UInt, _ winsizeOut: UnsafeMutablePointer<winsize>) -> Int32 {
        ioctlCallCount += 1
        if ioctlShouldFail { return -1 }
        if ioctlReturnsZeroSize {
            winsizeOut.pointee = winsize()
            return 0
        }
        // Default success path returns a non-zero size so the caller
        // gets a usable answer if a test forgets to flag a failure mode.
        var ws = winsize()
        ws.ws_col = 80
        ws.ws_row = 24
        winsizeOut.pointee = ws
        return 0
    }
}
#endif

// MARK: - Terminal Control

/// Static control surface for the physical terminal: raw mode,
/// alternate screen, mouse tracking, bracketed paste, size queries, and
/// crash-path cleanup.
///
/// This is the pipeline's boundary with the outside world. Everything
/// above it (graph, renderer, compositor) works on in-memory cells;
/// `Terminal` owns the stateful device modes those frames assume —
/// `TerminalApp.run()` enables them at startup, and
/// `installSignalCleanup()` guarantees they are unwound on any exit
/// path, because a terminal left in raw mode + mouse tracking corrupts
/// the user's shell. A namespace enum (no instances): a process has one
/// controlling terminal, and the mode changes are process-global
/// termios/escape-sequence state. All sequences are xterm/DEC private
/// modes that unsupporting terminals ignore silently.
public enum Terminal {
    nonisolated(unsafe) private static var originalTermios: termios?

    /// POSIX syscall implementation used by `enableRawMode`, `disableRawMode`,
    /// and `size`. Production builds default to `RealPosixSyscalls`; tests
    /// swap in a `FailingPosixSyscalls` to drive failure modes that the
    /// real test runner can't reach (because the runner is a TTY).
    nonisolated(unsafe) public static var posix: any PosixSyscalls = RealPosixSyscalls()

    #if DEBUG
    /// Debug-only geometry override consulted by ``size()`` when ioctl
    /// reports 0×0 columns or rows — lets headless tests pin a specific
    /// simulated size instead of the VT100 fallback. Set to `nil` to
    /// exercise the release fallback path. Compiled out of release
    /// builds.
    nonisolated(unsafe) public static var debugMinSize: TerminalSize? = .default
    #endif

    /// Current terminal dimensions in cells, via `ioctl(TIOCGWINSZ)` on
    /// stdout. Falls back to ``TerminalSize/default`` (80×24) when the
    /// query fails or reports zero — piped stdout, headless CI — so
    /// callers always get a renderable, non-zero geometry. The runtime
    /// re-queries it on SIGWINCH and delivers a `.resize` event.
    public static func size() -> TerminalSize {
        var windowSize = winsize()
        let ioctlResult = posix.ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &windowSize)
        var size = TerminalSize(cols: Int(windowSize.ws_col), rows: Int(windowSize.ws_row))

        // in release builds, ioctl can fail (stdout piped, headless
        // CI without a TTY) or report `0×0` (some shell harnesses, broken
        // terminal emulators). Falling back to the VT100 default keeps the
        // renderer from dividing by zero or producing a zero-cell buffer
        // that the compositor can't diff. DEBUG path retains the override
        // hook for tests that want a specific simulated geometry.
        #if DEBUG
        if let minSize = debugMinSize, size.cols == 0 || size.rows == 0 {
            size = minSize
        }
        #endif
        if ioctlResult != 0 || size.cols == 0 || size.rows == 0 {
            size = .default
        }

        return size
    }

    /// Switch stdin to raw mode for character-at-a-time input.
    ///
    /// Disables:
    /// - ECHO, ICANON: line buffering and echo (we render our own output)
    /// - ISIG: Ctrl+C/Z signal generation (we handle these as key events)
    /// - IEXTEN: implementation-defined input processing
    /// - IXON: Ctrl+S/Q flow control (we need these keys for shortcuts)
    /// - ICRNL: CR→NL translation (we need raw Enter = 0x0D)
    /// - BRKINT, INPCK, ISTRIP: legacy serial line flags (no-op on modern systems, belt-and-suspenders)
    /// - OPOST: output post-processing (we emit raw ANSI, no translation)
    ///
    /// Sets VMIN=0, VTIME=1 (100ms timeout): read() returns immediately with available bytes
    /// or after 100ms with nothing — the silence that tells a bare Escape from the start of
    /// an escape sequence.
    ///
    /// Returns `true` on success, `false` if the underlying syscalls fail
    /// (e.g. stdin is not a TTY). On failure no termios state is captured,
    /// so `disableRawMode()` is a no-op — the caller is left in cooked mode.
    /// previously this discarded both syscall returns silently,
    /// leaving callers unable to distinguish "raw mode active" from "no-op
    /// because stdin is a pipe."
    @discardableResult
    public static func enableRawMode() -> Bool {
        var raw = termios()
        if posix.tcgetattr(STDIN_FILENO, &raw) != 0 {
            return false
        }
        originalTermios = raw
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL | BRKINT | INPCK | ISTRIP)
        raw.c_oflag &= ~tcflag_t(OPOST)
        // c_cc tuple layout: index 0 = VMIN, index 1 = VTIME
        // This is a POSIX ABI assumption shared by Darwin and Glibc.
        raw.c_cc.0 = 0
        raw.c_cc.1 = 1
        if posix.tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) != 0 {
            // Restore captured termios so the caller can still call
            // disableRawMode() defensively, even though we never made it
            // into raw mode.
            return false
        }
        hold(HeldMode.raw)
        return true
    }

    /// Restore the termios state captured by `enableRawMode()`,
    /// returning stdin to cooked (line-buffered, echoing) mode. A no-op
    /// if raw mode was never successfully enabled — safe to call
    /// defensively on any shutdown path.
    public static func disableRawMode() {
        if var original = originalTermios {
            _ = posix.tcsetattr(STDIN_FILENO, TCSAFLUSH, &original)
        }
        release(HeldMode.raw)
    }

    /// Switch to the alternate screen buffer (DEC 1049) and hide the
    /// cursor. The shell's scrollback is saved untouched underneath;
    /// ``exitAlternateScreen()`` restores it exactly — the standard
    /// full-screen TUI convention.
    public static func enterAlternateScreen() {
        hold(HeldMode.alternateScreen)
        writeRaw(alternateScreenEntry)
    }

    /// DECSET 1049 (alternate screen, saving the cursor) then DECRST 25
    /// (cursor hidden), as xterm ctlseqs lists them: what a full-screen app
    /// sends before its first frame — here and at the head of a recording
    /// rendered as an asciicast.
    package static let alternateScreenEntry: StaticString = "\u{1B}[?1049h\u{1B}[?25l"

    /// XTVERSION, `CSI > 0 q` (xterm ctlseqs): asks the terminal its name
    /// and version. One that does not know it passes over it.
    static let versionQuery: StaticString = "\u{1B}[>0q"

    /// How long after it was asked a terminal's answer may still be on its
    /// way: longer than a round trip to a far server.
    private static let versionReplyGrace = Duration.milliseconds(300)

    /// Waits for the answer to a query sent at `askedAt`, no longer than one
    /// may take, and reads what arrives.
    static func awaitVersionReply(askedAt: ContinuousClock.Instant) {
        var source = StdinByteSource(input: STDIN_FILENO, buffered: true, awaitsVersionReply: true)
        while ContinuousClock.now - askedAt < versionReplyGrace {
            if source.takeVersionReply() != nil { return }
            while source.hasBufferedInput { _ = source.readByte() }
            if source.cutShort { return }
        }
    }

    /// Leave the alternate screen, restoring the user's shell content
    /// and cursor. Also force-disables mouse tracking both before and
    /// after the switch — Apple Terminal keeps per-screen mouse state,
    /// so a single disable would be undone by the screen restore and
    /// leave the shell spewing SGR mouse bytes.
    public static func exitAlternateScreen() {
        // Disable mouse modes BOTH before AND after the
        // alt-screen exit. Apple Terminal.app saves/restores per-
        // screen state on ?1049l: a disable issued only in the alt
        // screen is reverted when the main screen is restored, so
        // moving the mouse over the shell prints raw SGR 1006 byte
        // streams. Re-issuing the disable after ?1049l ensures the
        // user's main-screen state has mouse tracking off.
        //
        // The pre-exit disable still matters: it prevents in-flight
        // mouse events from being reported during the brief window
        // between alt-exit and the second disable, which is the
        // corruption pattern a crash left on the shell.
        disableMouseTracking()
        // cursorVisible on + alternateScreen off
        writeRaw("\u{1B}[?25h\u{1B}[?1049l")
        disableMouseTracking()
        release(HeldMode.alternateScreen)
    }

    /// Enable SGR 1006 extended mouse protocol — supports click, drag, move, scroll.
    /// Enables four progressive tracking modes (must be disabled in reverse order).
    public static func enableMouseTracking() {
        let sequence = enableMode(ANSIMode.mouseBasic)
            + enableMode(ANSIMode.mouseDrag)
            + enableMode(ANSIMode.mouseMotion)
            + enableMode(ANSIMode.mouseSGR)
        hold(HeldMode.mouseTracking)
        write(sequence)
    }

    /// Disable all four mouse tracking modes, in the reverse of the
    /// order `enableMouseTracking()` enabled them. Idempotent — issued
    /// liberally on every shutdown path, since stray mouse reporting is
    /// the classic way a crashed TUI corrupts the shell.
    public static func disableMouseTracking() {
        let sequence = disableMode(ANSIMode.mouseSGR)
            + disableMode(ANSIMode.mouseMotion)
            + disableMode(ANSIMode.mouseDrag)
            + disableMode(ANSIMode.mouseBasic)
        write(sequence)
        release(HeldMode.mouseTracking)
    }

    /// Enable xterm bracketed-paste mode. The terminal will wrap any
    /// pasted content in `ESC[200~ ... ESC[201~`, which the InputParser
    /// converts into a single `TerminalEvent.paste(String)`. Without
    /// this, paste content arrives byte-by-byte indistinguishable from
    /// fast typed input. Idempotent — calling twice is harmless.
    public static func enableBracketedPaste() {
        hold(HeldMode.bracketedPaste)
        write(enableMode(ANSIMode.bracketedPaste))
    }

    /// Turn off bracketed-paste mode (xterm 2004) so pasted text is no
    /// longer wrapped in `ESC[200~ … ESC[201~` markers. Part of the
    /// standard shutdown sequence; idempotent.
    public static func disableBracketedPaste() {
        write(disableMode(ANSIMode.bracketedPaste))
        release(HeldMode.bracketedPaste)
    }

    /// Bypass Swift's buffered print — writes raw bytes to stdout via POSIX write().
    public static func write(_ string: String) {
        var mutableString = string
        mutableString.withUTF8 { buffer in
            guard let bytes = buffer.baseAddress else { return }
            posixWriteAll(STDOUT_FILENO, bytes, buffer.count)
        }
    }

    /// StaticString variant — compile-time known content, zero heap allocation.
    static func writeRaw(_ staticString: StaticString) {
        staticString.withUTF8Buffer { buffer in
            guard let bytes = buffer.baseAddress else { return }
            posixWriteAll(STDOUT_FILENO, bytes, buffer.count)
        }
    }

    /// The pipe a terminating signal writes a byte to while a runtime runs,
    /// so it can quit through its own teardown; nil otherwise.
    static var terminateWakeFD: Int32? {
        get {
            let fd = _terminateWakeFD.load(ordering: .acquiring)
            return fd < 0 ? nil : fd
        }
        set { _terminateWakeFD.store(newValue ?? -1, ordering: .releasing) }
    }

    /// The terminating signal the runtime has been asked to quit by.
    static var terminationSignal: Int32? {
        let signum = _terminationSignal.load(ordering: .acquiring)
        return signum == 0 ? nil : signum
    }

    /// Record that the terminal hung up, as its SIGHUP would have: the kernel
    /// signals only a terminal's controlling process, so an app started
    /// without one — under a harness, a multiplexer's detached pane — hears
    /// of it from its input alone. A signal already recorded stands.
    static func recordHangUp() {
        _ = claimTermination(SIGHUP)
    }

    /// Die of `signum`, now that the runtime has torn down, so the parent
    /// sees it — 143 for SIGTERM — as it would have without the runtime.
    static func end(bySignal signum: Int32) -> Never {
        installSignalDisposition(signum, SIG_DFL)
        // `raise` sends to the calling thread, and the thread `main()` resumes
        // on may block the signals the app handles — on Linux it does, and
        // the signal stayed pending while the process exited 0.
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        sigaddset(&unblocked, signum)
        pthread_sigmask(SIG_UNBLOCK, &unblocked, nil)
        #if canImport(Darwin)
        _ = Darwin.raise(signum)
        #elseif canImport(Glibc)
        _ = Glibc.raise(signum)
        #endif
        // Reached only if the signal is blocked on this thread: the status a
        // shell reports for death by signal (POSIX `sh`, Exit Status).
        exit(128 + signum)
    }

    /// The signals the runtime handles by unwinding the terminal and
    /// quitting; see `installSignalCleanup`.
    static let terminatingSignals: [Int32] = [SIGINT, SIGTERM, SIGHUP]

    /// The signals the runtime's handlers answer by waking its input thread:
    /// the terminating ones and SIGWINCH.
    static let wakingSignals: [Int32] = terminatingSignals + [SIGWINCH]

    /// Whether the process runs under Thread Sanitizer, whose runtime is
    /// then loaded in it.
    static let runsUnderThreadSanitizer: Bool = {
        // RTLD_DEFAULT, a cast macro Swift does not import: every image.
        #if canImport(Darwin)
        let everyImage = UnsafeMutableRawPointer(bitPattern: -2)
        #else
        let everyImage: UnsafeMutableRawPointer? = nil
        #endif
        return dlsym(everyImage, "__tsan_init") != nil
    }()

    /// Keeps the waking signals off the calling thread, and off every thread
    /// it starts from now on, which inherit its mask (POSIX
    /// `pthread_create`); returns the mask to put back.
    ///
    /// A signal sent to the process reaches any one thread not blocking it
    /// (POSIX.1 §2.4.1), and its handler only wakes the input thread, so the
    /// input thread is the one that should take it. Under Thread Sanitizer
    /// it must: TSan runs a handler at once only on a thread waiting in a
    /// call it intercepts, such as the input thread's `poll()`, and holds it
    /// on any other thread until that thread next calls into its runtime.
    /// The main thread of an idle app waits in `mach_msg`, which it does not
    /// intercept, and a SIGTERM that reached it waited there until the app
    /// was killed.
    ///
    /// Done under Thread Sanitizer only. A child process inherits the mask
    /// of the thread that starts it (POSIX `posix_spawn`, `exec`), and one
    /// an app started from its main thread could not be stopped with
    /// SIGTERM or Ctrl+C, nor hear of a resize.
    static func blockWakingSignals() -> sigset_t {
        var previous = sigset_t()
        var waking = wakingSignalSet
        pthread_sigmask(SIG_BLOCK, &waking, &previous)
        return previous
    }

    /// Lets the waking signals reach the calling thread: the input thread,
    /// started with them blocked.
    static func unblockWakingSignals() {
        var waking = wakingSignalSet
        pthread_sigmask(SIG_UNBLOCK, &waking, nil)
    }

    /// Puts back the mask `blockWakingSignals()` returned.
    static func restoreSignalMask(_ mask: sigset_t) {
        var mask = mask
        pthread_sigmask(SIG_SETMASK, &mask, nil)
    }

    private static var wakingSignalSet: sigset_t {
        var set = sigset_t()
        sigemptyset(&set)
        for signum in wakingSignals {
            sigaddset(&set, signum)
        }
        return set
    }

    #if DEBUG
    /// Forget a termination request. For tests, which call the handler
    /// directly.
    static func resetTermination() {
        _terminationSignal.store(0, ordering: .releasing)
    }
    #endif

    /// The pipe the SIGWINCH handler writes a byte to, or nil. Its write end
    /// must be non-blocking: a full pipe must not stall the handler.
    static var resizeWakeFD: Int32? {
        get {
            let fd = _resizeWakeFD.load(ordering: .acquiring)
            return fd < 0 ? nil : fd
        }
        set { _resizeWakeFD.store(newValue ?? -1, ordering: .releasing) }
    }

    /// The handler stores an atomic and calls write(2), which POSIX lists
    /// as async-signal-safe — no Swift allocation or ARC in signal context.
    /// The byte wakes the runtime's input task, which delivers the resize.
    public static func installResizeHandler() {
        installSignalDisposition(SIGWINCH) { _ in
            _resizeFlag.store(true, ordering: .relaxed)
            let fd = _resizeWakeFD.load(ordering: .acquiring)
            guard fd >= 0 else { return }
            // The interrupted code may be about to read errno.
            let savedErrno = errno
            SelfPipe.signal(writeEnd: fd)
            errno = savedErrno
        }
    }

    // MARK: - Crash-path cleanup

    /// OSC 11 or OSC 111 (xterm ctlseqs, "Operating System Commands"): the
    /// terminal's default background set to `color` — what a cell with no
    /// background of its own shows, and the padding a terminal draws around
    /// its grid — or, for `nil` or a colour with no value of its own, the
    /// terminal's own put back. ST ends it: BEL would ring on terminals
    /// that do not know the command.
    package static func windowBackgroundSequence(_ color: Color?) -> String {
        guard let rgb = color?.nominalRGB else { return windowBackgroundReset }
        let hex = { (channel: UInt8) in (channel < 0x10 ? "0" : "") + String(channel, radix: 16) }
        return "\u{1B}]11;rgb:\(hex(rgb.red))/\(hex(rgb.green))/\(hex(rgb.blue))\u{1B}\\"
    }

    /// OSC 111: the terminal's own default background put back.
    static let windowBackgroundReset = "\u{1B}]111\u{1B}\\"

    /// Whether the app has set the terminal's background, so cleanup — the
    /// signal handlers' included — knows to put it back.
    static let windowBackgroundIsSet = Atomic<Bool>(false)

    /// Puts the terminal's own background back, if the app set it. Only an
    /// app that set it does: a reset sent regardless would undo a colour the
    /// user set before starting the app. Async-signal-safe — an atomic
    /// exchange, `strlen` and `write` — so the signal handlers call it too.
    static func restoreWindowBackground() {
        guard windowBackgroundIsSet.exchange(false, ordering: .sequentiallyConsistent) else { return }
        _ = windowBackgroundReset.withCString { ptr in
            posixWriteAll(STDOUT_FILENO, ptr, strlen(ptr), patience: cleanupPatience)
        }
    }

    /// Writes the terminal's background for `color`, and records whether
    /// cleanup must put the terminal's own back.
    static func setWindowBackground(_ color: Color?, into output: inout OutputBuffer) {
        let sequence = windowBackgroundSequence(color)
        for byte in sequence.utf8 { output.write(byte) }
        windowBackgroundIsSet.store(sequence != windowBackgroundReset, ordering: .sequentiallyConsistent)
    }

    /// Concatenated DEC private-mode disable sequence covering every
    /// state TerminalApp.run() enables. Precomputed at file scope so
    /// the signal handler doesn't allocate or call the Swift runtime
    /// (async-signal-safe constraint).
    ///
    /// Ordering matters: the four mouse modes (1006/1003/1002/1000)
    /// disable FIRST so any in-flight mouse events stop being
    /// reported BEFORE the alternate screen is exited and the user's
    /// shell becomes visible again. Disabling alt-screen first would
    /// briefly leave the shell rendering SGR 1006 coordinate strings
    /// before mouse mode is off — the corruption pattern a crash used to
    /// leave on the shell.
    public static let cleanupEscapeSequence: String =
        "\u{1B}[?1006l" +    // SGR 1006 mouse extended-coordinates off
        "\u{1B}[?1003l" +    // mouse motion (any-event) off
        "\u{1B}[?1002l" +    // mouse drag off
        "\u{1B}[?1000l" +    // mouse basic click tracking off
        "\u{1B}[?2004l" +    // bracketed-paste off
        "\u{1B}[?25h"   +    // cursor visible
        "\u{1B}[?1049l" +    // alt-screen exit
        // Re-issue mouse-off in main-screen context. Apple
        // Terminal.app restores per-screen mouse state on ?1049l, so
        // the pre-alt-exit disable doesn't stick. Repeat after the
        // alt-screen exit so the shell-side state is mouse-off too.
        "\u{1B}[?1006l" +
        "\u{1B}[?1003l" +
        "\u{1B}[?1002l" +
        "\u{1B}[?1000l"

    /// What the app has changed about the terminal and not put back.
    private enum HeldMode {
        static let raw: UInt8 = 1 << 0
        static let alternateScreen: UInt8 = 1 << 1
        static let mouseTracking: UInt8 = 1 << 2
        static let bracketedPaste: UInt8 = 1 << 3
    }

    private static let heldModes = Atomic<UInt8>(0)

    private static func hold(_ mode: UInt8) { heldModes.bitwiseOr(mode, ordering: .acquiringAndReleasing) }
    private static func release(_ mode: UInt8) { heldModes.bitwiseAnd(~mode, ordering: .acquiringAndReleasing) }

    /// How long cleanup waits on a terminal that takes nothing: a process
    /// told to stop must not wait for ever on one whose output is paused.
    private static var cleanupPatience: Int32 { 1000 }

    /// ``runCleanup()``, when the terminal is not as the app found it.
    ///
    /// The exit hook runs after an app that tore down has printed its last
    /// words, where leaving an alternate screen it already left is not
    /// nothing: DECRST 1049 also restores the cursor saved on entry (xterm
    /// ctlseqs), and the shell's prompt was drawn over what was printed.
    static func cleanUpIfHeld() {
        guard heldModes.load(ordering: .acquiring) != 0
            || windowBackgroundIsSet.load(ordering: .acquiring) else { return }
        runCleanup()
    }

    /// Emit the cleanup sequence + restore termios using ONLY async-
    /// signal-safe syscalls (posix_write + tcsetattr per POSIX.1).
    ///
    /// Called from two paths:
    ///   1. Signal handler installed by `installSignalCleanup()`.
    ///   2. `atexit` hook for direct `exit()` calls.
    ///
    /// Both skip it when the app has already put back what it changed.
    ///
    /// No Swift heap allocations. No ARC traffic. The escape sequence
    /// is materialised once at file-scope `cleanupEscapeSequence`;
    /// `withCString` reuses that storage without allocating.
    public static func runCleanup() {
        cleanupEscapeSequence.withCString { ptr in
            // strlen is async-signal-safe.
            let len = strlen(ptr)
            posixWriteAll(STDOUT_FILENO, ptr, len, patience: cleanupPatience)
        }
        heldModes.store(0, ordering: .releasing)
        restoreWindowBackground()
        // Restore termios from the cached value taken before raw mode.
        // tcsetattr is on the POSIX list of async-signal-safe functions.
        if var orig = originalTermios {
            #if canImport(Darwin)
            _ = Darwin.tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig)
            #elseif canImport(Glibc)
            _ = Glibc.tcsetattr(STDIN_FILENO, TCSAFLUSH, &orig)
            #endif
        }
    }

    /// Install signal handlers that disable mouse / alt-screen / raw
    /// mode + restore termios on SIGINT, SIGTERM, SIGHUP. Each handler
    /// re-raises the signal with the default disposition so the
    /// parent shell observes the correct exit code.
    ///
    /// The fatal signals — SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP,
    /// SIGABRT — get the same cleanup, then go back to the handler they had
    /// before, so a crash still reaches the Swift backtracer, now printed on
    /// a restored screen.
    ///
    /// Also registers an `atexit` hook so direct `exit()` calls run
    /// the same cleanup. SIGKILL cannot be intercepted by design;
    /// document recovery via `printf '\x1b[?1006l...\x1b[?1049l'` in
    /// the troubleshooting guide.
    ///
    /// Safe to call multiple times — each call replaces any prior
    /// handler with the cleanup-then-default-action shape.
    public static func installSignalCleanup() {
        // The handlers are declared at file scope (see below) — Swift
        // forbids C-function-pointer formation from any closure that
        // captures Self / context, even via static-function calls.
        // File-scope free functions sidestep that.
        for signum in terminatingSignals {
            installSignalDisposition(signum, _terminalSignalHandler)
        }
        // A static `let` is initialised on first use, which allocates — the
        // handler must find each one already built, not build it.
        _ = cleanupEscapeSequence.utf8.count
        _ = windowBackgroundReset.utf8.count
        _ = windowBackgroundIsSet.load(ordering: .acquiring)
        _ = heldModes.load(ordering: .acquiring)
        let firstInstall = !fatalHandlersInstalled.exchange(true, ordering: .acquiringAndReleasing)
        for (index, signum) in fatalSignals.enumerated() where firstInstall {
            // Read the whole previous action, not just its handler: the
            // backtracer installs with SA_SIGINFO, and `signal()` would hand
            // back a pointer to be called with the wrong arguments.
            _ = sigaction(signum, nil, previousFatalActions + index)
            installSignalDisposition(signum, _terminalFatalSignalHandler, extraFlags: Int32(SA_ONSTACK))
        }
        giveThreadAlternateSignalStack()
        if firstInstall { atexit(_terminalAtExitHandler) }
    }

    /// Atomically check and clear the resize flag. Single exchange — no TOCTOU.
    @available(*, deprecated, message: "The runtime delivers a resize as TerminalEvent.resize; nothing needs to poll for it.")
    public static func checkResize() -> Bool {
        _resizeFlag.exchange(false, ordering: .relaxed)
    }
}
