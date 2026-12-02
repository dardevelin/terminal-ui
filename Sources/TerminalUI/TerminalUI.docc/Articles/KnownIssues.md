# Known Issues

Limitations of TerminalUI that an app may run into, and what to do
about each.

## Keys the terminal sends as one

A terminal's legacy keyboard encoding sends some pairs of keys as the same
byte, so no program can tell them apart: Ctrl+I and Tab, Ctrl+M and Return,
Ctrl+[ and Escape, Ctrl+H and Backspace. The input parser reads the kitty
keyboard protocol, which distinguishes them, but the framework does not yet
ask a terminal to switch it on. Bind actions to keys outside these pairs.

Terminal emulators, multiplexers and window managers also keep some
combinations for themselves — Ctrl+Tab, Cmd+anything on macOS, tmux's prefix
— and those never reach the app.

## State changed on another thread

Change the `@Observable` state your views read on the main actor. A change
made on another thread is memory-safe — it never races the graph — but it
can be missed. Observation starts watching what a `body` read only once
that `body` returns, and it reports a change before the new value is
stored. So a change that lands while a `body` reading it runs, or between
Observation's notice and its store, is not shown until something else
redraws that view.

Most code already runs on the main actor: `.task` closures, the
``TerminalTimer`` ticks `onEvent(_:)` receives, `onEvent(_:)` itself and
every view's event handlers. Work that runs elsewhere — a detached task, a
callback from another library — hands its result back:

```swift
let result = await compute()
await MainActor.run { model.result = result }
```

## The mouse the terminal keeps

Most terminals select text on Shift+click and Shift+drag, and some on
Alt+click, so a ``TapGesture`` waiting for those modifiers may never see
them; Ctrl+click reaches the app wherever the terminal reports the mouse.
A tilting wheel's sideways ticks arrive as Shift plus the wheel, which
scrolls sideways, until ``MouseEventKind`` can grow cases of its own in 3.0.

## Colour depth

The renderer emits named colours as ANSI palette escapes, `.ansi256` as
indexed escapes, and `.rgb` as 24-bit truecolor escapes. It does not downgrade
colours for the terminal. `EnvironmentValues.colorSupport` is advisory and
defaults to `.trueColor`; the runtime neither detects nor updates it.
An `.rgb` colour reaches a terminal with only 256 or 16 colours as whatever
that terminal makes of a 24-bit sequence. Use named colours to follow the
terminal's palette. TerminalInk's separate `ColorCapability` downgrade path
applies to styled-string output, not the view renderer.

## The inspector draws over the frame

The debug inspector's crosshair recolours every cell on its row and column,
and the highlight on the node under it covers the node's whole rect,
borders included. It is a debugging aid in debug builds only; release builds
contain none of it.
