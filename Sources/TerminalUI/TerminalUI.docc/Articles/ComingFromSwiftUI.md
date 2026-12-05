# Coming from SwiftUI

What carries over from SwiftUI unchanged, what has another name, and every
default that differs on purpose.

## Overview

TerminalUI is SwiftUI's paradigm on a terminal: a view is a value whose
`body` describes what it shows, state lives in property wrappers and
`@Observable` models, and the framework works out what changed. If you know
SwiftUI, most of what you write here is what you would write there. This
page lists the rest, so it doesn't surprise you.

The terminal is the reason for nearly every difference. Its unit is a whole
cell, not a point, so a gap SwiftUI draws as a hairline is a blank row here.
It is read from the top-left corner, not centred on a glass screen. And it
has no window chrome to fall back on: an app owns every cell, including the
key that quits it.

## The same

These work as SwiftUI's do, under the same names:

- `@Observable` models, read in `body` and observed for you.
- `VStack`, `HStack`, `ZStack`, `Spacer`, `Divider`, `ScrollView`,
  `GeometryReader`, `List`, `Form`, `Section`, `Picker`, `Toggle`,
  `TabView`, `NavigationStack` with `NavigationLink` and
  `.navigationDestination(for:)`.
- `Text`, with `.lineLimit`, `.truncationMode` and
  `.multilineTextAlignment`.
- `Button`, with a text or a view label and a `ButtonRole`.
- `ForEach` over `Identifiable` data, with `id:` a key path, over a range,
  and over bindings: `ForEach($items) { $item in … }`.
- `.onAppear`, `.onDisappear`, `.task`, and `.onChange(of:initial:)` with
  its zero-, one- and two-argument closures.
- `.environment(model)` and `@Bindable` for observable objects, and an
  app's own keys through `EnvironmentKey` and `EnvironmentValues`.
- `Binding`, `.constant`, and `$state` projections.
- `.alert` and `.confirmationDialog`, bound to an `isPresented` flag.
- `List` over data or with rows written out, `ForEach`es among them, with
  one row selected or a `Set` of them.
- Your own modifiers: a ``ViewModifier`` with `body(content:)`, applied
  with `.modifier(_:)`, holding state of its own.
- `.onSubmit`, `.keyboardShortcut`, and `onKeyPress` for one key, a set of
  keys or a set of characters.
- `.offset(x:y:)`, in whole cells: the view is drawn moved and keeps its
  slot. A terminal cell holds one character, so a view drawn after it
  covers it with its blank cells too, where SwiftUI's would show through.
- `.hidden()`: the view keeps its space, draws nothing, and takes no click
  or focus. `.background(_:)` colours the cells its view draws, so on a
  hidden view it colours none; SwiftUI's paints the hidden view's frame.
- `.fixedSize()` and `.fixedSize(horizontal:vertical:)`: on a fixed axis
  the view takes its ideal size, so a `Text` too long for its slot runs
  past it on one line instead of wrapping. It runs on from the slot's
  top-leading corner, over what lies beside it; SwiftUI's container grows
  to hold it and places it by its alignment.
- `.layoutPriority(_:)`: a `VStack` or `HStack` too small for its children
  serves the higher priorities first. Within one priority the first child
  takes what it measures before the next, as a stack here always has,
  where SwiftUI shares the space out by how flexible each child is. And
  what a lower priority keeps back is only a size it states or one
  `.fixedSize` gives it; any other view, a `Text` included, can be cut to
  nothing, where SwiftUI's keeps its minimum. A `ZStack` takes no notice
  of priorities.

## Renamed

Several types carry a terminal name, so an app can import SwiftUI and
TerminalUI side by side without a clash:

| SwiftUI | TerminalUI |
|---------|------------|
| `App`, `@main` | ``TerminalAppProtocol``, `@main`, with a static `content()` |
| `View` | ``TerminalView`` |
| `@ViewBuilder` | ``TerminalViewBuilder`` |
| `@State` | ``TerminalState`` (`@TerminalState`) |
| `@Environment` | ``TerminalEnvironment`` (`@TerminalEnvironment`) |
| `@FocusState` | ``TerminalFocusState`` (`@TerminalFocusState`), with `.focused(_:)` |
| `TextField` | ``TextInput`` |
| `TextEditor` | ``TextArea`` |
| `ProgressView` | ``ProgressBar`` |
| `OutlineGroup`, `List(children:)` | ``TreeView`` |
| `.foregroundStyle`, `.foregroundColor` | `.foreground(_:)` |
| `.background(alignment:content:)` | `.backgroundView(alignment:content:)` |
| `.sheet`, `.fullScreenCover` | `.modal(isPresented:content:)` |

`.background(_:)` takes a colour, as in SwiftUI. A view behind another is
`.backgroundView`, so the colour form stays one word.

An app is a type with static members, not a value with a `body` scene:

```swift
@main
struct Notes: TerminalAppProtocol {
    static func content() -> some TerminalView {
        NotesView()
    }
}
```

`TerminalApp` is a namespace of helpers for printing outside a running app.
It does not start one.

## Different defaults

Each default below is a decision, not an omission. Where SwiftUI's default
is the one you want, say so: every one of these takes an argument.

### Alignment starts at the top-left corner

`VStack` aligns its children `.leading`, `HStack` `.top`, and `ZStack`,
`.frame`, `.overlay` and `.backgroundView` `.topLeading`. SwiftUI centres
them all. A terminal reads left to right off a fixed grid, and centred rows
of different widths leave ragged edges a monospaced screen shows plainly.
Write `VStack(alignment: .center)` or `.frame(alignment: .center)` where you
want centring.

### No gap between children

`VStack` and `HStack` put no space between their children: `spacing` is 0.
SwiftUI's default gap is a few points; the smallest gap here is a whole
blank row or column, a visible design decision rather than a hairline. Ask
for one with `spacing: 1`.

### Padding is one cell

`.padding()` insets each side by one cell, and `.padding(.horizontal)` by
one column each side. SwiftUI's default is about 16 points, several cells'
worth.

### A child fills the width across its stack

A child of a `VStack` that asks for no width takes the stack's whole width,
and a child of an `HStack` its whole height. So `.background(.blue)` on a
`Text` in a `VStack` paints the full row, and a `Divider` spans the stack.
In SwiftUI the text would paint only behind its own glyphs. Give the child
a size to stop it: `.frame(width:)`, or `.frame(maxWidth:)`.

### Content is clipped to its frame

A view draws only inside the rectangle its parent gave it. A debug build
reports a view that tried to draw outside, because a control cut off that
way can still hold focus where nobody can see it. Where reaching past the
frame is the point, as with a shadow or a popover, say so with
`.overflowOK()`.

`.offset` and `.fixedSize` are the exceptions: drawing outside the slot is
what they ask for, so what they move or size is drawn where it lands, past
its frame and its parents', as in SwiftUI, and is not reported.

### A border takes cells

`.border()` draws its frame in cells of its own, one on each side drawn,
around the content. SwiftUI strokes a border inside the view's frame and
adds no size. `.border(edges: .leading)` costs one column.

### The app quits on `q` and Escape

`onEvent(_:)` sees every input event first, and returning `false` ends the
app. The default returns `false` for `q` and Escape. An app with text input
overrides it, or typing a `q` into a field quits:

```swift
static func onEvent(_ event: TerminalEvent) -> Bool {
    if case .key(let key) = event, key.key == .character("q"), key.modifiers.contains(.ctrl) {
        return false
    }
    return true
}
```

While a presentation is up, Escape dismisses it and never quits.

### A text field's title is a label

`TextInput("Name", text: $name)` shows "Name" before the value, always.
SwiftUI's `TextField` shows its title as a placeholder that disappears once
you type. For that, pass `placeholder:`.

### A picker lists its options

A ``Picker`` shows every option in place, `.inline`, by default. SwiftUI
picks a style from the platform, often a menu. Set
`.pickerStyle(.dropdown)` or `.pickerStyle(.segmented)` on the picker or on
anything around it.

### A tree starts open

A ``TreeView``'s root items start expanded, so its first screen shows more
than one row.

### Navigation mounts the screen shown

A `NavigationStack` keeps only the level on screen mounted: the root while
nothing is pushed, otherwise the top screen. SwiftUI keeps every level
mounted. Only the top screen is ever visible, so the difference shows in
one place: a covered level's `@TerminalState` starts again when you return
to it. Keep what must survive in a model above the stack.

### Shortcuts hold Control

`.keyboardShortcut("s")` is Ctrl+S. SwiftUI's default modifier is Command,
which a terminal never reports. A few Control chords arrive as other keys:
Ctrl+I is Tab, Ctrl+M is Return and Ctrl+H is Backspace, so choose others.

A shortcut answers only a key the focused view and the `.actions` around
it left alone, so a text field keeps the letters typed into it and a
focused button keeps Return.

### A key filter matches the key alone

`.onKeyPress(.downArrow)` runs for ↓ and not for Shift-↓, and
`.onKeyPress("c")` for `c` and `C` but not Ctrl-C. SwiftUI's filter
matches the key whatever is held with it. Here a chord belongs to the
app's own bindings, so to take one, use `onKeyPress` without a filter and
read the event's modifiers.

### Alerts take actions, not buttons

An alert's actions are ``AlertAction`` values, not `Button`s:

```swift
.alert("Delete task?", isPresented: $confirmingDelete) {
    AlertAction("Delete", role: .destructive) { store.deleteSelected() }
    AlertAction("Cancel", role: .cancel)
}
```

An action is `@Sendable`, so it reaches the model through a reference it
can carry, as the tutorial's `store` does, not through the view.

Return activates the `.default` action, Escape the `.cancel` one, and a
`.destructive` action is never focused first.

## Not here yet

SwiftUI has some APIs that TerminalUI doesn't yet: `PreferenceKey`,
`withAnimation` and transitions, `AnyView`, and a `List`'s sections of
selectable rows. SwiftUI's
`@Entry` macro has no counterpart, because a macro would make the package
depend on swift-syntax and TerminalUI depends on nothing. Write the
`EnvironmentKey` it would have written.

`@TerminalEnvironment` isn't `Sendable`, so a view that reads one can't be
captured by `.task` yet. Read the value into a local first.
