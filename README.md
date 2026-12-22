<p align="center">
  <img src="assets/logo.svg" width="200" alt="TerminalUI — Ember Fox mascot"/>
</p>

<h1 align="center">TerminalUI</h1>

<p align="center">A SwiftUI-paradigm framework for building terminal applications in Swift.<br/>macOS and Linux. Zero dependencies.</p>

<p align="center">
  <a href="https://github.com/dardevelin/terminal-ui/actions/workflows/ci.yml"><img src="https://github.com/dardevelin/terminal-ui/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI"/></a>
  <a href="https://github.com/dardevelin/terminal-ui/actions/workflows/docs.yml"><img src="https://github.com/dardevelin/terminal-ui/actions/workflows/docs.yml/badge.svg?branch=main" alt="Docs"/></a>
  <a href="https://github.com/dardevelin/terminal-ui/releases"><img src="https://img.shields.io/github/v/tag/dardevelin/terminal-ui?label=release&color=f2994a" alt="Latest release"/></a>
  <img src="https://img.shields.io/badge/swift-6.2%2B-orange" alt="Swift 6.2+"/>
  <img src="https://img.shields.io/badge/platforms-macOS%2015%2B%20%7C%20Linux-blue" alt="Platforms: macOS 15+ and Linux"/>
  <img src="https://img.shields.io/badge/license-Apache--2.0%20%7C%20MIT%20%7C%20EUPL--1.2-lightgrey" alt="License: Apache-2.0 or MIT or EUPL-1.2"/>
</p>

---

```swift
import TerminalUI

@main
struct Hello: TerminalAppProtocol {
    static func content() -> some TerminalView {
        VStack {
            Text("Hello from TerminalUI").bold()
            Divider()
            Text("Press q to quit.").foreground(.gray)
        }
    }
}
```

`swift run` starts this as a raw-mode terminal app with keyboard and mouse
input, resize handling, and frame-capped rendering.

<p align="center">
  <img src="assets/demo.gif" alt="A walk through the Storybook example app"/>
</p>

<p align="center"><sub>The <code>Storybook</code> example app — a page for each
component. Recorded by the framework itself, from the frames the app drew; the
walk is <code>README_WALK</code> in <code>tools/terminalui/scenes.py</code>.</sub></p>

## Showcase

Full-screen pieces, each about one thing: the `Showcase` example plays the
first two on its own (`swift run Showcase 3d`, `swift run Showcase canvas`),
and the last two are the `Maps` example (`swift run Maps`, then `3` for its
3D view).

<p align="center">
  <img src="assets/3d.gif" alt="TerminalUI3D: an extruded TERMINALUI wordmark turns into view, a torus turns as a shaded image with its highlight sliding, then in braille and character shading, then the camera flies over a fogged terrain with labelled peaks"/>
</p>
<p align="center"><sub><b>3D, drawn in text</b> — <code>TerminalUI3D</code>: <code>Text3D</code> on a <code>Turntable</code>, a torus in three shading styles, a <code>CameraTour</code> over fog and labels.</sub></p>

<p align="center">
  <img src="assets/canvas.gif" alt="One Canvas redrawn by a TimelineView: a sweep chart with a gradient fill under braille curves, a clock keeping the time, and meters easing to new readings"/>
</p>
<p align="center"><sub><b>Canvas and time</b> — one <code>Canvas</code> in a <code>TimelineView</code>: gradient fills in half cells, curves and a clock in braille, labels in text.</sub></p>

<p align="center">
  <img src="assets/maps.gif" alt="The Maps example: a town in braille, searched, seen from the air and as terrain, then driven through a corner"/>
</p>
<p align="center"><sub><b>Maps, drawn in text</b> — <a href="#maps"><code>TerminalUIMaps</code></a>: a town zoomed from street plan to buildings, a search and its place card, satellite and terrain, then a drive turning through a corner — on a sample town that needs no network.</sub></p>

<p align="center">
  <img src="assets/maps-3d.gif" alt="The Maps example in 3D: the town tilted, its buildings standing in light and shade, the camera moving up to a hill whose lit flank the roads climb, the map turned about the middle, then driven through in 3D"/>
</p>
<p align="center"><sub><b>Maps in 3D</b> — the camera tilted as MapKit's is, buildings raised to their heights, the ground itself standing up with its hills shaded and its roads and names following them, hidden behind a ridge, and the pointer landing on the hillside — drawn by <a href="#maps"><code>TerminalUIMaps</code></a> through <code>TerminalUI3D</code>.</sub></p>

## Design

TerminalUI follows SwiftUI's model instead of defining its own: declarative
`some TerminalView` bodies, stack-based composition, `@Observable` state
driving re-renders, `Binding`, environment values, and view modifiers. The
intent is that existing SwiftUI knowledge transfers directly — the difference
is that views render into terminal cells rather than pixels, and the runtime
is built around what terminals need (raw mode, escape-sequence input parsing,
delta output over possibly slow connections).

State changes drive rendering through a dirty-flag, so an idle app does no
work per frame. Each rendered frame is diffed against the previous one and
only changed cells are written — measured frame deltas over SSH are typically
69–111 bytes. Uncapped throughput measures ~82,000 fps idle and ~700 fps
active in release builds; the default mode caps at 60 fps, and an `.onDemand`
mode renders only on events.

## Deciding whether to use it

TerminalUI is a good fit when:

- **You already know SwiftUI.** The paradigm, property wrappers, and modifier
  chains transfer as-is; there is no separate widget/event vocabulary to learn.
- **You want a dependency you can audit.** Adding the package clones this
  repository and nothing else, at build time or runtime.
- **Your app runs over SSH or on constrained connections.** Delta output was
  measured, not assumed — see the numbers above.
- **You need the app to be drivable by tests or AI agents.** The debug build
  exposes a remote-control socket and cell-accurate screenshots
  (see [Debug tools](#debug-tools-and-agent-driven-development) below).
- **You target macOS and Linux from one codebase.** Both are exercised by the
  same test suite and the same PTY-driven behavioural harness.

It is the wrong fit when:

- You need **Windows** — not supported, and not currently planned.
- You can't require **Swift 6.2+ / macOS 15+** toolchains.
- Your users' terminals lack **truecolor** — 256/16-color downconversion is
  planned but not shipped, and colors currently degrade badly without it.
- You want a **curses-style imperative API** — the model here is declarative;
  the escape hatch (`BufferView`) exists but is not the paradigm.

## What's included

40 views and 7 chart components. Every name below links to its documentation,
and all but the maps have a live page in the Storybook — `swift run Storybook`
is the animated version of this table, and `swift run Maps` shows the maps.

| | Components |
|---|---|
| **Layout** | [`VStack`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/vstack) · [`HStack`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/hstack) · [`ZStack`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/zstack) · [`Spacer`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/spacer) · [`Divider`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/divider) · [`ScrollView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/scrollview) · [`SplitView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/splitview) · [`GeometryReader`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/geometryreader) · [`WidthReader`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/widthreader) · [`DisclosureGroup`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/disclosuregroup) |
| **Content & data** | [`Text`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/text) · [`MarkdownView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/markdownview) · [`CodeView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/codeview) · [`ForEach`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/foreach) · [`List`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/list) · [`Table`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/table) · [`TabView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/tabview) · [`TreeView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/treeview) · [`DiffView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/diffview) · [`HunkDiffView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/hunkdiffview) · [`BufferView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/bufferview) · [`ProgressBar`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/progressbar) · [`Gauge`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/gauge) · [`Spinner`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/spinner) · [`StatusBar`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/statusbar) |
| **Input & forms** | [`Button`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/button) · [`TextInput`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/textinput) · [`TextArea`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/textarea) · [`Toggle`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/toggle) · [`Picker`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/picker) · [`Slider`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/slider) · [`Stepper`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/stepper) · [`PromptInput`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/promptinput) · [`Form`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/form) · [`Section`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/section) · [`LabeledContent`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/labeledcontent) · [`NavigationStack`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/navigationstack) · [`NavigationLink`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/navigationlink) |
| **Charts** | [`BarChart`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/barchart) · [`Sparkline`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/sparkline) · [`HeatMap`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/heatmap) · [`BrailleCanvas`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/braillecanvas) · [`DotMatrixText`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/dotmatrixtext) · [`DotFont`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/dotfont) · [`MorseTicker`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/morseticker) |
| **Drawing & time** | [`Canvas`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/canvas) — paths, fills and text on half cells, braille dots and whole cells · [`TimelineView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/timelineview) — redrawn every frame, or at a schedule's dates · [see it](#showcase) |
| **Presentation** | [`.alert`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) · [`.confirmationDialog`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) · [`.modal`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) · [`.inspector`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) · [`.contextMenu`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) — with focus containment |
| **3D** (`TerminalUI3D`) | [`SceneView`](https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/sceneview) — a lit, shaded [`Scene3D`](https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/scene3d) drawn as an image, braille or characters · [`Mesh`](https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/mesh) · [`Text3D`](https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/text3d) · [`Turntable`](https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/turntable) · [`CameraTour`](https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/cameratour) · [see it](#showcase) |
| **Maps** (`TerminalUIMaps`) | [`MapView`](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/mapview) — vector and picture tiles in braille and half blocks, panned, zoomed, turned, and tilted with its buildings and hills standing in 3D · [`MapTileStore`](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/maptilestore) · [`PlaceSearch`](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/placesearch) · [`RouteProvider`](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/routeprovider) · [`NavigationController`](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/navigationcontroller) · [`NavigationCamera`](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/navigationcamera) · [`RegionDownloader`](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/regiondownloader) |
| **Gestures** | [`TapGesture`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/tapgesture) · [`SpatialTapGesture`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/spatialtapgesture) · [`DragGesture`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/draggesture) · [`.onScrollWheel`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) · [`.onTapGesture`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) · [`.onHover`](https://dardevelin.github.io/terminal-ui/documentation/terminalui/terminalview) |

Beyond the components:

- **Theming**: components draw semantic roles — `accent`, `foregroundMuted`,
  `errorSubtle`, ~30 in all — from the app's `Theme`. A theme states the
  colours it cares about and the rest are derived from them, so a brand
  palette restyles every component at once.
- **Markdown and code**: `MarkdownView` renders the CommonMark agents write,
  restyled through `MarkdownStyle`; `CodeView` and `TextArea` highlight
  source through registered lexers, coloured by the theme.
- **Text editing**: one readline keymap in every input — Ctrl+A/E/K/U/W/Y,
  Alt+B/F — that an app can rebind, and can let its users rebind.
- **Input**: SGR 1006 mouse — clicks with their count and modifiers,
  drags, right-click menus, a wheel that scrolls the view under the
  pointer, and hover — plus modifier arrows, Option-as-Meta on macOS,
  bracketed paste, and the kitty keyboard
  protocol's key reports where the terminal sends them.
- **Focus**: independent keyboard and mouse focus, Tab cycling between areas,
  scope-aware arrow navigation, directional movement between panes.
- **Debug tooling**: in-app inspector, frame stats, and a remote-control
  socket — [its own section](#debug-tools-and-agent-driven-development).

## Install

TerminalUI is a Swift package: an app adds it as a dependency and builds it
from source. There is no binary to install, and resolving the package
clones nothing else — there are no transitive dependencies, including
build-time ones.

**What you need:** Swift 6.2 or later — on macOS 15+, Xcode 26 or later; on
Linux, the 6.2 toolchain from [swift.org](https://www.swift.org/install/)
(or `swiftly`), or the `swift:6.2` Docker image.

### Try it first

The example apps run straight from a clone, with no project of your own:

```bash
git clone https://github.com/dardevelin/terminal-ui
cd terminal-ui
swift run Storybook        # every component, one page each
swift run Maps             # the maps app, on a fictional town: no network
```

[Example apps](#example-apps) lists the rest.

### Add it to your package

An app's manifest names the package, the products it uses, and macOS 15 as
its minimum — TerminalUI's own, so a manifest without it fails to resolve
the product:

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "YourApp",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/dardevelin/terminal-ui", from: "2.15.0"),
    ],
    targets: [
        .executableTarget(
            name: "YourApp",
            dependencies: [
                .product(name: "TerminalUI", package: "terminal-ui"),
            ]
        ),
    ]
)
```

Or let SwiftPM write the two entries (the `platforms` line is still yours to
add):

```bash
swift package add-dependency https://github.com/dardevelin/terminal-ui --from 2.15.0
swift package add-target-dependency TerminalUI YourApp --package terminal-ui
```

Add `TerminalUIIO`, `TerminalUI3D` or `TerminalUIMaps` beside `TerminalUI`
for images, 3D or maps ([Library products](#library-products)).

### Vendor it

To keep the source inside your repository — air-gapped builds, audit
requirements, or patch-and-carry — check it out as a submodule at a
release:

```bash
git submodule add https://github.com/dardevelin/terminal-ui Vendor/terminal-ui
git -C Vendor/terminal-ui checkout v2.15.0
git add Vendor/terminal-ui && git commit -m "Vendor TerminalUI 2.15.0"
```

and depend on it by path. The product names stay the same:

```swift
dependencies: [
    .package(path: "Vendor/terminal-ui"),
],
```

SwiftPM names a path dependency after its folder, so keep the folder
called `terminal-ui`: that is what `package: "terminal-ui"` refers to.
A clone of your repository needs the submodule too —
`git clone --recurse-submodules`, or `git submodule update --init` in an
existing clone. Moving to a newer release:

```bash
git -C Vendor/terminal-ui fetch --tags
git -C Vendor/terminal-ui checkout vX.Y.Z      # the release you want
git add Vendor/terminal-ui && git commit -m "Vendor TerminalUI X.Y.Z"
```

Without git, unpack a release's source archive into the same folder:

```bash
mkdir -p Vendor/terminal-ui
curl -L https://github.com/dardevelin/terminal-ui/archive/refs/tags/v2.15.0.tar.gz \
    | tar xz --strip-components 1 -C Vendor/terminal-ui
```

### Build, run and install your app

```bash
swift run YourApp                  # a debug build, with the debug tools
swift build -c release             # a release build: every debug tool erased
cp "$(swift build -c release --show-bin-path)/YourApp" ~/.local/bin/
```

The release binary is the whole app. On macOS it links only the Swift
runtime macOS 15 ships, so it runs on any Mac on 15 or later. On Linux,
build with `swift build -c release --static-swift-stdlib`: the binary then
carries the Swift runtime and Foundation, and runs on a machine with no
Swift installed.

### Work on the framework itself

```bash
git clone https://github.com/dardevelin/terminal-ui
cd terminal-ui
swift test                 # the full suite
swift run Storybook        # every component, one page each
```

Point an app at your clone with `.package(path: "../terminal-ui")` and edits
to the framework rebuild into the app on the next `swift run` — no publishing
step in the loop.

## A complete app

State lives in an `@Observable` class; mutating it triggers a render. Events
arrive in `onEvent`, and returning `false` quits.

```swift
import Observation
import TerminalUI

@Observable
final class Counter {
    var value = 0
}

// The framework calls onEvent and content() on the main thread; file-scope
// state with nonisolated(unsafe) is the pattern the bundled examples use.
nonisolated(unsafe) let state = Counter()

@main
struct CounterApp: TerminalAppProtocol {
    static func onEvent(_ event: TerminalEvent) -> Bool {
        if case .key(let keyEvent) = event {
            switch keyEvent.key {
            case .character("+"): state.value += 1
            case .character("-"): state.value -= 1
            case .character("q"), .escape: return false
            default: break
            }
        }
        return true
    }

    static func content() -> some TerminalView {
        VStack {
            Text("Counter").bold()
            Divider()
            Text("value = \(state.value)")
            Text("  +/-: change   q: quit").foreground(.gray)
        }
    }
}
```

## Example apps

The examples are part of the repository, not something to install: run
them from a clone ([Try it first](#try-it-first)), on macOS or Linux. A
plain `swift run` is a debug build, with the
[debug tools](#debug-tools-and-agent-driven-development) — `Demo`'s F1
overlay, F2 panel and F3 inspector. Add `-c release` for what a shipped
app costs: `swift run -c release Showcase` plays the 3D at full speed.

| Command | What it shows |
|---|---|
| `swift run Storybook` | Every TerminalUI and TerminalUI3D component, one page each — the reference tour |
| `swift run Demo` | 12-tab showcase: charts, diff, tree, modals, focus scopes |
| `swift run ComponentsDemo` | Component gallery with realistic data |
| `swift run GitClient` | A small git client: staging list, hunk diff, commit prompt |
| `swift run Chat` | A chat interface: scrollback, prompt input, timed replies |
| `swift run Coder` | An agent-chat app in the shape of Crush: transcript, tool cards, diffs, sidebar |
| `swift run Maps` | A maps app on TerminalUIMaps: search, place cards, directions, map types, street view, offline regions and a replayed drive — on a fictional town, with no network, unless `--backend osm` is given |
| `swift run Showcase` | Full-screen chapters that play on their own: 3D, and Canvas with TimelineView |

On a Mac, `Maps` can follow the Mac's own location. Location Services asks
only an app with a bundle, so that build embeds one:
`TERMINALUI_MAPS_LOCATION_PLIST=1 swift run Maps --location corelocation`.

## Maps

`TerminalUIMaps` draws a moving map in a view, as SwiftUI MapKit's `Map`
does: streets and areas in braille, names that never overlap, points of
interest by kind, imagery in half blocks and terrain shaded and contoured,
in the app's theme. Search, place details, routes, live location and
turn-by-turn navigation, street view and offline regions sit behind
protocols, so an app chooses its backends — the film at the top of this
page is all on a fictional town the library ships, with no network and no key:

```swift
import TerminalUI
import TerminalUIMaps

struct TownMap: TerminalView {
    let store: MapTileStore          // MapTileStore(source: SampleTileSource()), made once
    @TerminalState var camera = MapCamera(center: SampleTown.origin, zoom: 15)

    var body: some TerminalView {
        MapView(camera: $camera, store: store)
    }
}
```

Nothing reaches the network unless the app asks: OpenFreeMap's tiles,
Nominatim's search and an OSRM server's routes each need the app to name
itself, and each one's terms — and the credit the map draws for it — are in
the [backends article](https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/backendsandtheirterms).
`swift run Maps --backend osm` draws the real world;
`--location gpx:Examples/Maps/Tracks/millbrook-drive.gpx` replays the drive.

The camera tilts, as MapKit's does: `camera.pitch = 45` tips the ground away
with the far streets drawn from coarser tiles, and a realistic map —
`MapLayers.elevation = .realistic` — stands every building up to the height
its tiles give and, with a terrain layer, the ground itself, its hills
shaded and its roads following them, drawn in light and shade by
[`TerminalUI3D`](https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/) — the
[Maps in 3D](#showcase) film above. A drag holds the hillside it grabbed,
and `MapCamera.coordinate(atCell:in:layers:)` gives the ground a tap lands
on. In the example, `3` is the 3D view, browsing or navigating.

A few more single-purpose targets live in `Examples/`: `AsyncState`,
`Navigation` and `Settings`, which double as fixtures for the behavioural test
harness; `DotMatrixDemo`; and `SceneBenchmark`, which times a 3D frame.

## Debug tools and agent-driven development

Web development changed the day browsers shipped DevTools: inspect an
element, watch the console, drive the page from a script. Terminal apps
never got that — raw mode swallows the screen, and `print` debugging
corrupts the UI it's meant to inspect. TerminalUI brings the DevTools model
to TUIs. All of it is `#if DEBUG`-gated — release builds contain none of
this machinery.

<p align="center">
  <img src="assets/debug.gif" alt="The Demo app with the frame-stats bar, debug panel, and inspector opening in sequence"/>
</p>
<p align="center"><sub>The debug tools opening in sequence — driven entirely
through the remote-control socket, which also recorded them
(<code>README_DEBUG</code> in <code>tools/terminalui/scenes.py</code>).</sub></p>

### Try it in sixty seconds

Run any example in a debug build:

```bash
swift run Demo
```

- **F1** — frame stats in the corner: fps, build/io time per frame, bytes
  written, dirty-cell percentage.
- **F2** — the debug panel: live graph tree, event and trace streams, a
  frame timeline.
- **F3** — the inspector: point it at any cell and the footer names the view
  that drew it, its rect, and its modifier chain — Inspect Element, for a
  terminal.

Then, from a second terminal, the same app over its socket:

```bash
swift run swtui ctl list                # every running debug app
swift run swtui ctl screenshot          # cell-accurate capture of the live app
swift run swtui ctl tree                # the current view hierarchy as JSON
swift run swtui ctl send-key down       # inject input
swift run swtui ctl send-text "hello"
swift run swtui ctl probe 12 4          # what view owns cell (12,4)?
swift run swtui ctl cells 0 0 40 10     # dump a region of the cell grid
```

This is what makes the framework practical for **agent-driven development**:
a coding agent (or a plain test script) can launch an app in a PTY, press
keys, read back the exact cell grid it produced, and assert on it — no OCR,
no screenshot diffing, no guessing. A typed Python client and PTY runner ship
in `tools/terminalui/`, and the repository's own behavioural suite is built
on them: it walks and verifies every Storybook page this way, on macOS and
on Linux.

The same machinery is why TUIs built on this framework can be **tested like
web apps**: deterministic cell-grid assertions instead of eyeballing a
terminal. That matters most for internal tooling — the software companies
run their engineering on, where a broken flow blocks a team and nobody
outside hears about it. A TUI whose features are pinned by real behavioural
tests keeps working release after release.

Diagnostics are configured per-project in `.terminalui/terminalui.toml`
(`swift run swtui init`), and every running app writes to its own
PID-isolated output directory, readable by you alone, so concurrent sessions
never collide. Per-frame tracing — a screenshot and a trace log for every
frame — is off until you turn it on: `swift run swtui enable trace`, capped
with `swift run swtui set frame_limit 200`.

A debug build can also **record what it draws**, and play it back anywhere.
Turn it on for a whole run with `swift run swtui enable record`, or start and
mark a recording from outside while you, a script or an agent drives the app:

```bash
swift run swtui record start session.tuirec   # from the screen the app shows now
swift run swtui ctl send-key down
swift run swtui record mark after-down --hold 400ms
swift run swtui record stop
swift run swtui record dump session.tuirec --at after-down   # that screen, as text
swift run swtui record render session.tuirec --format cast -o session.cast
asciinema play session.cast
```

A recording keeps only the rows each frame changed, and a mark is answered
once every key sent before it has been drawn, so a scripted recording comes
out the same every time, and the same on macOS and Linux. The recorder is
compiled out of release builds. `swtui record render` turns a recording
into an asciicast, an SVG, a PNG or a GIF. An asciicast or an SVG is the
same bytes on macOS and Linux; a PNG's or a GIF's text is drawn in the
system's monospaced font, unless `--font bundled` asks for the one that is
the same everywhere.

## How rendering works

A `content()` body builds an immutable view value. The framework reconciles it
into an attribute graph with persistent node identity across frames and cached
layout. A renderer walks the graph via enum dispatch (no casts on the hot
path) into a cell buffer; a compositor diffs that buffer against the previous
frame and emits cursor moves plus writes only for changed cells, flushed in a
single POSIX `write` per frame. `@Observable` tracking means unchanged state
skips the entire pipeline.

## Documentation

The API reference and the architecture articles (the attribute graph, the
layout model, the performance history) are DocC, deployed to GitHub Pages on
every push to `main` by `.github/workflows/docs.yml`:

**<https://dardevelin.github.io/terminal-ui/documentation/terminalui/>**

TerminalUI3D's reference, with an article on drawing a scene, sits beside it:
**<https://dardevelin.github.io/terminal-ui/documentation/terminalui3d/>**

So does TerminalUIMaps', with articles on getting a map on screen, the
backends and their terms, search and routes, navigation and offline regions:
**<https://dardevelin.github.io/terminal-ui/documentation/terminaluimaps/>**

To browse it locally with live reload while working on the docs:

```bash
tools/scripts/preview_docs.sh
```

This wraps `TUI_BUILD_DOCS=1 swift package --disable-sandbox
preview-documentation --target TerminalUI`, picking the next free port when
8080 is taken and shutting the server down cleanly however the script is
stopped — killing the bare `swift package` wrapper with anything but SIGINT
orphans the underlying `docc` server, which then squats the port.

The `TUI_BUILD_DOCS` gate exists because SwiftPM has no dev-only
dependencies — without it, every consumer of the package would clone the
DocC plugin to build a library that doesn't need it.

## Library products

One package, seven products — six libraries, so consumers pull only the
layer they need, and the `swtui` command-line tool:

```mermaid
graph TD
    App["your app"] --> TUI
    ImgApp["your app,<br/>with images"] --> IO
    SceneApp["your app,<br/>with 3D"] --> Scene3D
    MapApp["your app,<br/>with maps"] --> Maps
    CLI["a plain CLI that wants<br/>styled output or logging"] --> Log
    Dev["you, or an agent,<br/>driving a debug build"] --> SW

    IO["TerminalUIIO<br/><i>PNG and JPEG decoding, half-block and character rendering</i>"] --> TUI
    Scene3D["TerminalUI3D<br/><i>meshes, scenes, a text rasterizer</i>"] --> TUI
    Maps["TerminalUIMaps<br/><i>maps, search, routes, navigation</i>"] --> TUI
    Maps --> IO
    Maps --> Scene3D
    SW["swtui<br/><i>diagnostics and remote control</i>"] --> TUI
    TUI["TerminalUI<br/><i>the full TUI runtime</i>"] --> Ink
    TUI --> Log
    TUI -.-> Config["TerminalUIConfig<br/><i>internal: TOML, key spelling, diagnostics</i>"]
    SW -.-> Config
    Log["TerminalLog<br/><i>structured, leveled logging</i>"] --> Ink
    Ink["TerminalInk<br/><i>colors, capability detection, ANSI SGR</i>"]
```

| Product | Depends on | Purpose |
|---|---|---|
| `TerminalUI` | Ink, Log | The full TUI runtime described above |
| `TerminalInk` | — | Styled output alone: color model, terminal capability detection, ANSI SGR. For CLIs that want styled stdout/stderr without a render runtime |
| `TerminalLog` | TerminalInk | Structured logging with leveled colored prefixes; strips ANSI when output is not a TTY |
| `TerminalUIIO` | TerminalUI | Opt-in images: `ImageBuffer`, pure-Swift PNG and JPEG decoders behind a decoder protocol you can conform your own to, renderers in half blocks and, where there is no colour, in characters, and a pure-Swift inflate |
| `TerminalUI3D` | TerminalUI | Opt-in 3D: meshes and their primitives, height fields and lettering; a scene of models, materials, lights, a camera, labels and fog; and `SceneView`, which rasterizes it at braille resolution and draws it as an image, half blocks, braille, characters from a ramp, or a fill under them |
| `TerminalUIMaps` | TerminalUI, TerminalUIIO, TerminalUI3D | Opt-in maps: `MapView` on vector and picture tiles, seen straight down or at an angle with its buildings standing, the camera and its content, search, place details, routes, live location and turn-by-turn navigation, street view and offline regions, behind protocols an app fills with the backends it chooses — a fictional sample town needs no network or key, and every open service it can use requires the app to name itself |
| `swtui` | TerminalUI | The [debug tools](#debug-tools-and-agent-driven-development)' command line: `swift run swtui ctl …` from your own package drives the debug build you are running |

`TerminalUIConfig` (the TOML parser, the one spelling of a key combination,
the diagnostics configuration) is a target the others build on, not a
product: nothing outside the package imports it. So are `TerminalUIRecording`,
`TerminalUIRaster` and `TerminalUISystemFonts`: `swtui` renders recordings
with them, and `TerminalUIMaps` takes its gzip's CRC-32 from
`TerminalUIRaster`. An app that depends on `TerminalUI` alone never builds any
of them.

`import TerminalInk` in a script-sized CLI costs you the color layer and
nothing else; `TerminalUIIO` exists so apps without image needs never carry
image code, `TerminalUI3D` so apps without 3D never carry a rasterizer, and
`TerminalUIMaps` so apps without maps never carry a tile renderer.

## Requirements & compatibility

- **Swift 6.2+**, built in Swift 6 language mode with `StrictConcurrency`
- **macOS 15+** or **Linux** (verified against the Docker `swift:6.2` image)
- Any VT100/ANSI terminal — exercised on iTerm2, Terminal.app, Alacritty,
  kitty, wezterm, tmux, and over ssh
- Truecolor output; 256-color and 16-color downconversion is planned

## Status

v2.15.0. 3271 tests in 536 suites, run on macOS and Linux, plus a PTY-driven
harness that walks every Storybook page, runs 207 behavioural cases against
the example apps and drives every tutorial step through what its page
says, and a Thread Sanitizer build of the tests and the cases. Builds with
zero warnings under `-warnings-as-errors`, and every change is checked for
breaking the public API of the last release.

## How this was built

TerminalUI is developed in extensive collaboration with
[Claude Code](https://claude.com/claude-code). That is not incidental to the
design: the debug socket, the PTY harness, and the cell-grid assertions
described above are the loop the AI works in — it drives the running apps,
reads the frames back, and verifies its changes the same way any contributor
would. Direction, design taste, and acceptance stay human. If something in
here looks wrong, it probably is — please open an issue.

## License

TerminalUI is available under any of:

- Apache License, Version 2.0 ([`LICENSE-APACHE`](LICENSE-APACHE) or
  <http://www.apache.org/licenses/LICENSE-2.0>)
- MIT License ([`LICENSE-MIT`](LICENSE-MIT) or
  <http://opensource.org/licenses/MIT>)
- European Union Public Licence 1.2 ([`LICENSE-EUPL`](LICENSE-EUPL) or
  <https://joinup.ec.europa.eu/collection/eupl/eupl-text-eupl-12>)

at your option, except where a file says otherwise. Unless you explicitly
state otherwise, any contribution you submit for inclusion will be licensed
as above without additional terms or conditions.

The JetBrains Mono font in [`tools/fonts/JetBrainsMono/`](tools/fonts/JetBrainsMono/),
which only developer tooling uses, to draw the documentation's pictures, and
no library product contains, is Copyright 2020 The JetBrains Mono Project
Authors under the SIL Open Font License, Version 1.1
([`OFL.txt`](tools/fonts/JetBrainsMono/OFL.txt)); the subsets of Noto Sans SC
(Copyright 2014-2021 Adobe) and Noto Emoji (Copyright 2013 Google LLC) in
[`tools/fonts/Noto/`](tools/fonts/Noto/), used the same way for the few
characters JetBrains Mono lacks, are under the same licence
([`OFL-NotoSansSC.txt`](tools/fonts/Noto/OFL-NotoSansSC.txt),
[`OFL-NotoEmoji.txt`](tools/fonts/Noto/OFL-NotoEmoji.txt)). The OpenStreetMap tiles and
answers in [`Tests/TerminalUIMapsTests/Fixtures/`](Tests/TerminalUIMapsTests/Fixtures/),
test fixtures no library product contains, are © OpenStreetMap contributors
under the Open Database License 1.0. TerminalUI's character width and line
breaking tables are generated from the Unicode Character Database, Copyright
© 1991-2025 Unicode, Inc., under the Unicode License v3
([`LICENSE-Unicode.txt`](Tests/TerminalUITests/Fixtures/LICENSE-Unicode.txt)).
