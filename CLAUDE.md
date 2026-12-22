# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

**TerminalUI** — a SwiftUI-paradigm TUI framework for Swift. The north star
(decided 2026-04-11, a deliberate pivot away from a multi-backend
render-to-anything design): *the best SwiftUI-for-terminal framework* — someone
who knows SwiftUI should build a complex TUI app without learning a new
paradigm. Modularity comes from good design, not premature backend abstraction.

The Swift package lives at the repo root: `Package.swift`, `Sources/`, `Tests/`,
`Examples/`, `tools/`. All commands run from the repo root.

The root also holds the FOSS shell: `README.md`, `CHANGELOG.md`, `NOTICE`,
`assets/` (logo), `logo-concepts/`, and the licence files. Licensing is
**tri-licensed at the user's option**: `LICENSE-APACHE` (Apache-2.0),
`LICENSE-MIT`, `LICENSE-EUPL` (EUPL-1.2) — keep `NOTICE` and the README licence
section in sync when any of them change. The one exception is third-party:
the fonts under `tools/fonts/`, all SIL OFL 1.1, which developer tooling draws
documentation media with and no product contains — JetBrains Mono in
`tools/fonts/JetBrainsMono/` (its `OFL.txt` beside it), and in
`tools/fonts/Noto/` subsets of Noto Sans SC and Noto Emoji (`OFL-*.txt`
beside them), the docs' fallback fonts for the few characters JetBrains Mono
lacks. Each directory's README pins each file's SHA-256
(`test_bundled_font.py` checks them); replacing or adding a font means
updating that README, NOTICE's third-party section and the README licence
sentence together. The Noto subsets are written by
`tools/scripts/subset_fonts.py`, never by hand: it reads every log under
`assets/recordings/`, subsets pinned Google Fonts sources to the characters
no bundled font has and no `GlyphGeometry` shape draws, with a pinned fontTools
in a virtualenv under `.build-fonts/`, and writes the README. A recording that
draws a character nothing bundled covers fails `test_glyph_coverage.py` and
its render, naming the script; `test_subset_fonts.py` fails when the subsets
no longer match the logs.

`reference/` (studied prior art — ratatui, SwiftTUI, asciinema, vhs) is
gitignored: separately-cloned repos kept locally, not part of the project. So
is `.claude/` (machine-specific hooks) and `CLAUDE.local.md`.

## Commands

```bash
# Build & test
swift build                          # debug
swift build -c release               # release — all #if DEBUG machinery erased
swift test                           # full suite (Swift Testing)
swift test --filter InputParser      # run one suite by name substring
swift package clean && swift build   # full clean rebuild — must be 0 err / 0 warn

# Warnings-as-errors is opt-in via env (NOT baked into Package.swift, so
# downstream consumers don't inherit the strict gate). CI and local checks:
TUI_WARNINGS_AS_ERRORS=1 swift build

# Run the example apps
swift run Storybook          # every TerminalUI and TerminalUI3D component, one page each — the canonical showcase
swift run Demo               # 12-tab showcase; F1 overlay / F2 panel / F3 inspector (debug build)
swift run -c release Demo    # release build — debug tools gone
swift run ComponentsDemo     # component gallery with realistic data
swift run DotMatrixDemo      # dot-matrix display + Morse ticker
swift run -c release SceneBenchmark  # what a 200×60 TerminalUI3D frame costs, per shading style
swift run GitClient          # example: git client TUI
swift run Chat               # example: chat TUI
swift run Coder              # agent-chat TUI — the Crush-parity forcing function
swift run Maps               # TerminalUIMaps' app, on the fictional sample town: no network
swift run Maps --backend osm # OpenFreeMap, Nominatim, OSRM's demo server (also apple|offline|sample)
swift run Maps --location gpx:Examples/Maps/Tracks/millbrook-drive.gpx  # replay and navigate the demo drive
#   --location gpsd[:HOST:PORT] | nmea:tcp:HOST:PORT | nmea:udp[:PORT] | here | corelocation
#   (corelocation needs TERMINALUI_MAPS_LOCATION_PLIST=1, which embeds an Info.plist); --replay-speed N
TERMINALUI_MAPS_LIVE=1 swift test --filter TerminalUIMapsTests  # also reach the real servers; off by default
#   maps.gif and maps-3d.gif: record_media.py maps (TERMINALUI_MAPS_CLOCK pins the cards' hours)
swift run Showcase [3d|canvas]  # full-screen chapters that play on their own; the README's
                             # 3d.gif and canvas.gif (record_media.py showcase records them,
                             # a frame at a time: space pauses, . and , step a frame)
swift run swtui help         # developer CLI for the .terminalui/ diagnostic system

# Single-purpose examples. These double as fixtures for the behavioural
# harness (storybook_smoke.py drives them) — keep them runnable.
swift run Navigation ; swift run AsyncState ; swift run Settings

# Work tracking — board is gitignored working state, the script is tracked
tools/scripts/kanban.py board
tools/scripts/kanban.py lessons

# Linux verification (image tag MUST be swift:6.2 — Package.swift requires it;
# swift:6.0 rejects the manifest). --scratch-path is NOT optional: without it
# the container writes Linux artifacts into the same .build/ the host uses, and
# the next command in either direction dies on a module-cache collision
# ("module 'SwiftShims' is defined in both …", "missing required module
# 'SwiftOverlayShims'"). Same reason linux_harness.sh uses .build-linux/.
# The same error can ALSO appear intermittently with an isolated scratch path
# (seen once in six runs, cold build → test, never reproduced on demand). It
# is not a code defect: re-run and it passes. Don't pipe these through `tail`
# when judging success — the pipeline reports tail's exit code, not swift's.
docker run --rm -v $(pwd):/app -w /app swift:6.2 swift build --scratch-path .build-linux
docker run --rm -v $(pwd):/app -w /app swift:6.2 swift test  --scratch-path .build-linux
# CI's Linux leg sets TUI_REQUIRE_FREETYPE=1 (so does verify.py's Linux run):
# the system font engine's tests then fail, not skip, without libfreetype.

# PTY-driven visual harness against a Linux build — same coverage as macOS
tools/scripts/linux_harness.sh                      # walk all Storybook pages
tools/scripts/linux_harness.sh storybook_smoke.py   # full behavioural suite

# What CI actually gates on, runnable locally (see .github/workflows/ci.yml)
python3 tools/scripts/storybook_walk.py    # every Storybook page, via PTY
python3 tools/scripts/storybook_smoke.py   # behavioural suite vs every example app
                                           # cases run side by side, half the cores; --jobs N
python3 tools/scripts/integration_suite.py # every test_* script, in turn
python3 tools/scripts/tool_tests.py        # tests of the checks and the harness verdict
python3 tools/scripts/check_api_compat.py  # public API vs the major and the last release (own .build-api/)
python3 tools/scripts/check_doc_pages.py   # every published doc page says something (.build-docs/)
python3 tools/scripts/check_tutorial_steps.py  # every tutorial step builds, warning-free, and does
                                               # what its captions say; every whole app the README
                                               # or an article shows builds too (.build-tutorial/)

# The whole local gate in one command: tooling tests and repository checks →
# build (tests included, warnings as errors) → public API → documentation
# pages → test (on macOS again, on a one-thread pool) → walk →
# integration scripts → smoke → tutorial steps. Skips itself when the turn touched no .swift /
# .py file; --always runs it anyway, as a merge whose changes are all
# committed needs. Builds into .build-automation/.
python3 tools/scripts/verify.py
python3 tools/scripts/verify.py --always
# Before tagging a release: the gate, then what CI runs beyond it — the
# release build, the Thread Sanitizer job and the Linux leg (Docker must be
# running). CI failed releases the gate had passed, on tests whose timing
# held here and not on its three-core runner; a tag waits for this, and is
# pushed once.
python3 tools/scripts/verify.py --release
# Its sanitized suite also runs in a Linux container held to CI's three
# CPUs, where the cooperative pool has CI's three threads; it judges timing,
# not races (verify.py says why).
# Then CI itself, on the release branch, before the tag. The gate runs this
# Mac's toolchain and SDK; CI's macOS runner selects its newest Xcode, which
# can be older (2.6.0 shipped MapKit calls that compiled against the macOS 27
# SDK and not CI's), and its slower Linux runner times out type-checking an
# expression this machine checks in time. Only CI's own run shows either.
git push origin release-X.Y.Z && gh workflow run ci.yml --ref release-X.Y.Z

# Automation (verify.py, an agent at work) builds apart from .build/. SwiftPM
# locks a build directory for the length of a build or test, so sharing .build
# left the developer's `swift run Coder` waiting on "Another instance of
# SwiftPM is already running". TERMINALUI_BUILD_DIR points every harness
# script, and the swtui they call, at the automation build. verify.py builds
# it with warnings as errors; a build there without the variable changes a
# build setting and recompiles everything, so set it by hand too.
TUI_WARNINGS_AS_ERRORS=1 swift build --scratch-path .build-automation
TUI_WARNINGS_AS_ERRORS=1 swift test  --scratch-path .build-automation
TERMINALUI_BUILD_DIR=.build-automation/debug python3 tools/scripts/storybook_smoke.py

# Thread Sanitizer: run before merging anything that touches a lock, a
# Sendable conformance, a signal handler or a task. Its own scratch path.
swift test --sanitize=thread --scratch-path .build-tsan
swift build --sanitize=thread --scratch-path .build-tsan
python3 tools/scripts/storybook_smoke.py .build-tsan/debug
```

The harness builds into `.build-linux/`, not `.build/`: a shared build dir leaves
Linux ELF binaries where a later macOS run expects Mach-O, and every case dies
with `Exec format error`. Both harness scripts take an optional build-dir
argument for this. The `swift:6.2` image ships no Python, which is the only
reason the harness cannot run inside the container — PTYs work fine there.

**CI runs the same matrix twice, Linux (`swift:6.2` container) and macOS 15**,
and each leg is: `swift build` → `swift test` → warnings-as-errors debug →
warnings-as-errors release (the debug one builds the tests too: plain
`swift build` never compiles a test target) → `storybook_walk.py` → `integration_suite.py`,
which finds and runs every `test_*` script in `tools/scripts/`
(name a new one that way and it gates) → `storybook_smoke.py` →
`check_tutorial_steps.py`. What one app
driven by one client shows is a smoke case, its terminal, environment and
project files set on the `SmokeCase`; only what takes several apps, `swtui`
or verify.py itself is an integration script. Ahead of
the build, the macOS leg runs `tool_tests.py` — every `tools/tests/test_*.py`,
the tests of the checks and of the runner's exit verdict
(`tools/terminalui/verdict.py`) — then the escape-hatch, colour-literal,
font-glyph and tracker-id checks (`check_font_glyphs.py`: every non-ASCII
literal in `Sources/TerminalUI` is a shape `GlyphGeometry` draws in a recording's
pictures, or listed in `tools/font-glyphs.txt` with why a font may draw it),
and after the release build `check_api_compat.py`: Swift's
API digester against the release `tools/api-breakage-allowlist.txt` names as
its baseline, and against the last release's tag, which sees what came after the
baseline, failing on any break the list does not accept with why, and on
any listed break that no longer occurs. After a major release is tagged, the
baseline becomes the new tag and the list empties. Then `check_doc_pages.py`
builds the documentation as `docs.yml` publishes it and fails on any public
symbol whose page says nothing, and on any DocC warning: document a new
public symbol, or keep plumbing no reader uses (a view's `body`, a
modifier's `ModifierType`) off the site with
`@_documentation(visibility: internal)`. The PTY
harness is a merge gate, not a local nicety — a change that renders differently
fails CI even with a green `swift test`. The Linux leg `apt-get install`s
python3 first; the macOS leg selects the newest Xcode on the image, because the
runner default ships Swift 6.1 and the manifest requires 6.2.

A third CI job runs `swift test`, the smoke suite and the integration scripts
against a **Thread Sanitizer** build. It catches what a crash-based test only sometimes does: the
trace recorder's race crashed one smoke run in three, and TSan reports it on
every run. Signal handlers must be installed with `sigaction` (see
`installSignalDisposition` in Terminal.swift), never `signal()`: TSan
intercepts only `sigaction`, and a handler it does not know about runs inside
whatever the thread was doing — in `free`, it aborted on TSan's own lock.
TSan also runs a signal's handler at once only on a thread waiting in a call
it intercepts, and holds it on any other until that thread calls into its
runtime: an idle main thread waits in `mach_msg`, which it does not, and a
SIGTERM that reached it was ignored. So under TSan the runtime blocks the
signals it handles on every thread but its input thread, whose `poll()` TSan
does intercept (`Terminal.blockWakingSignals`); a thread an app starts before
`run()` keeps its own mask, and may take them. Never without TSan: a child
process inherits the mask, and could not be stopped.

**Every app the harness spawns is checked on the way out**, by
`tools/terminalui/verdict.py`, which `runner.py` consults as each app ends: a
case fails, even with every assertion green, if the app crashed, ignored SIGTERM, left a DEC mode it set (alternate screen,
mouse tracking, bracketed paste, hidden cursor), left its data dir after
stopping, or a sanitizer reported on it. A case that kills its app on purpose
sets `client.expected_exit_signal`; one that tests a crash calls
`client.crash()`, which raises SIGSEGV on the app's main thread — never
`kill -SEGV`, whose signal any thread may take.
The runner turns Swift's backtracer off (`SWIFT_BACKTRACE=enable=no`): on a
PTY it holds a crashed process open for 30s offering a debugger.

## Constraints (non-negotiable)

- **Swift 6.2+** in Swift 6 language mode (the tools version sets it), `StrictConcurrency` + `ExistentialAny`.
- **macOS 15+ / Linux** — cross-platform, Docker-verified. Platform-specific code
  uses `#if canImport(Glibc)` / `#if canImport(Darwin)`, never runtime checks.
  Verify Linux builds via Docker, not assumptions.
- **Zero dependencies** for consumers — not just at runtime: resolving this
  package clones nothing. `swift-docc-plugin` is opt-in behind
  `TUI_BUILD_DOCS=1`, because SwiftPM has no dev-only dependency and declaring
  it unconditionally made every consumer fetch it and swift-docc-symbolkit to
  build a package that references neither:

  ```bash
  TUI_BUILD_DOCS=1 swift package generate-documentation
  ```
- **0 errors, 0 warnings, always.** DX is paramount.
- All debug/diagnostic machinery is `#if DEBUG`-gated — zero release overhead.

## Package layout (10 library targets — a deliberate layering)

The package ships six public libraries so consumers pull only what they need.
This layering is the modularity strategy — not backend abstraction.

| Target | Depends on | Purpose |
|--------|-----------|---------|
| `TerminalInk` | — | Zero-dep styled output: color model, capability detection, ANSI SGR. For tooling that needs styled stdout/stderr without a render runtime. |
| `TerminalLog` | TerminalInk | Structured logging: leveled colored prefixes, console + file sinks, ANSI auto-stripping for non-TTY. |
| `TerminalUIConfig` | — | Config file formats: `TOMLParser`, `KeyCombo` (the one key spelling), and the diagnostic config (`DiagConfig`, `DiagPaths`, debug-only), with `UnixSocket`, the package-only helper the debug sockets and `swtui ctl` open them with. Used by TerminalUI and the `swtui` CLI. |
| `TerminalUI` | Config, Ink, Log | The full TUI runtime — the main framework. |
| `TerminalUIIO` | TerminalUI | Opt-in images: `ImageBuffer`, a decoder protocol with pure-Swift `PNGDecoder` (every colour type, Adam7, `tRNS`) and `JPEGDecoder` (baseline and extended sequential; progressive, arithmetic and CMYK refused by name), each with a `maximumPixelCount`, `HalfBlockRenderer` and `ASCIIRenderer` (characters alone, for `NO_COLOR`) behind `ImageRenderingPipeline`, a pure-Swift inflate (`Inflate.decode(_:outputLimit:)` bounds what it expands to). Apps without image needs don't pay for it. |
| `TerminalUI3D` | TerminalUI | Opt-in 3D in text: `Vector2`, `Vector3`, `Vector4`, `Matrix4`, `Quaternion`; `Mesh` with its primitives, `heightField`, `extrusion(of:)` a `Polygon2D` with holes (ear clipping), and `Text3D` lettering from `DotFont`; `Scene3D` of `Model3D`s, `Material`s, `Light3D`s, a `Camera3D`, `Label3D`s and `Fog3D`; `SceneView` (a scene, or a closure that builds one), placed by `SceneFraming` (`.fit(padding:)` fills the view) and drawn through a `Canvas` by the `SceneRenderer` (package access: TerminalUIMaps draws its buildings with it) — a rasterizer at braille resolution (z-buffer, culling, near-plane clipping, a far plane per sample, perspective-correct attributes), lit once per sample (Blinn–Phong with Schlick's Fresnel) and shaded in Oklab from the theme — as a `ShadingStyle`: `image` (half cells averaged in linear light, edges blended toward a known ground or kept in braille dots over the terminal's own), `image(.dots)`, half-block, braille, hybrid or character ramp, with silhouette and crease outlines; `Turntable` and `CameraTour` for motion. Its DocC catalog is published beside TerminalUI's (`docs.yml`, `check_doc_pages.py`'s `TARGETS`). |
| `TerminalUIMaps` | TerminalUI, TerminalUIIO, Raster, TerminalUI3D | Opt-in maps in text. `MapView` (SwiftUI MapKit's `Map`) draws a `MapTileStore` through a `MapCamera` (centre, zoom, bearing, pitch; regions and taps in cells; a pitched ground is a homography, `GroundProjection`, that the pointer, the tiles and the drawing share), with `MapContentBuilder` content (`Marker`, `MapPolyline`, `RouteEnds`, `TravellerMarker`) and `MapLayers` from `MapTypeModel`; the internal `MapRenderer` decodes Mapbox Vector Tiles (pure Swift, gzip through TerminalUIIO's inflate and Raster's CRC-32) and draws braille lines, filled areas, placed labels and points of interest through a `Canvas`. The seams are protocols — `MapTileSource`/`EncodedTileSource`, `PlaceSearch`, `RouteProvider`, `PlaceDetails`, `StreetImagery`, `LocationProvider`, `HTTPTransport` — with OpenFreeMap, Nominatim, Overpass, OSRM, raster XYZ (EOX 2016, USGS, AWS Terrain), Panoramax, Mapillary and MapKit (`#if canImport(MapKit)`) backends, each needing a `userAgent` and none on by default, and `SampleTown`'s offline sources. `MapLayers.elevation = .realistic` raises each tile's buildings (OpenMapTiles `render_height`) with TerminalUI3D's `Mesh.extrusion`, chunked per tile and built only where the view reaches (`BuildingScene`, `BuildingTile`), through a `Camera3D` that agrees with the ground projection; with a terrain layer too, the ground is a scene of per-tile meshes coloured by their areas (`TerrainGround`), heights from an `ElevationField` measured from the ground under the centre, and lines, names and markers are lifted onto it and hidden behind it by the scene's depth (`TerrainDrape`, `TerrainProjection`). `NavigationController`/`NavigationSession` follow a route; `NavigationCamera` follows the traveller; `RegionDownloader` and the offline sources keep regions on disk. Its DocC catalog is published beside TerminalUI's. Design and gaps: `design/maps.md`. |
| `TerminalUIRaster` | — | Internal; not a product. swtui's renderer, and TerminalUIMaps' gzip (CRC-32, `Deflate`). `package` API, pure Swift and integer only, so a picture is the same bytes on every system: `PixelCanvas`, `BlendCanvas` (pixels kept as foreground over background at a coverage), `IndexedPaletteBuilder`, `CRC32`, `Adler32`, `Deflate` (zlib), `PNGWriter`, `LZW`, `GIFWriter`; `TrueTypeFont` (a `glyf` parser), `CoverageRasterizer` (signed-area coverage in 24.8 fixed point, no hinting) and `BuiltinGlyphSource`, which draws a cluster as `UnshapedCluster` spells it (the precomposed letter, else a base with its combining marks; FreeType shares it). The encoders and glyphs the recording renderer draws stills and animations with (`design/self-recording.md`). |
| `TerminalUISystemFonts` | Raster | Internal, swtui-only; not a product. `SystemGlyphSource`, raster text in the system's fonts, plugged in where `BuiltinGlyphSource` is: the system's monospaced font, font files, or the system cascade. CoreText under `canImport(CoreText)`; under `canImport(Glibc)`, FreeType and fontconfig reached with `dlopen` (`libfreetype.so.6`, `libfontconfig.so.1`) — no headers and no `systemLibrary` target, because the `swift:6.2` image ships the libraries but not their `-dev` packages. The public prefixes of `FT_FaceRec` and `FT_GlyphSlotRec` are mirrored through a C layout model (`FreeTypeABI`, pinned to the headers' offsets by a test) and checked against the loaded library before a glyph is drawn; without fontconfig the font directories are scanned. Its pixels vary with the engine's version, so it is tested by property, not bytes. |
| `TerminalUIRecording` | TerminalUI, Config, Raster | Internal, swtui-only; not a product. Renders a `.tuirec` recording: `RecordingReader`, `PresentationClock`, `RecordingPalette`, `CellMetrics`, `CastEncoder`, `SVGFrameRenderer` and `SVGAnimationRenderer`, and the raster pictures — `RasterFrameComposer` (a screen into pixels), `RasterAnimator` (a timeline into a GIF), `CardLayout` (a still framed as a tutorial chapter's card) and `FlatSVG` (the logo's filled shapes, read from its SVG and rasterized in integers). |

`swtui` is an executable target (the diagnostic CLI); `Examples/*` are executable
targets. Test targets exist per library (`TerminalUITests`, `TerminalInkTests`,
`TerminalLogTests`, `TerminalUIIOTests`, `TerminalUI3DTests`, `TerminalUIMapsTests`, `TerminalUIRasterTests`,
`TerminalUIRecordingTests`, `TerminalUISystemFontsTests`), and `ShowcaseTests` holds the Showcase example's
choreography to what a recording needs, such as the torus clear of every edge
through a whole turn. The raster
goldens under `Tests/TerminalUIRasterTests/Fixtures/` are checked twice: byte
for byte by the Swift tests, and decoded independently (Python's zlib, a GIF
decoder of its own) by `tools/tests/test_raster_encoders.py`. A change that
means to alter the encoding rewrites them with `TERMINALUI_UPDATE_GOLDENS=1
swift test --filter TerminalUIRasterTests`, and the Python test then says
whether they still decode to the same pictures. The PNG stills and GIF that
`Tests/TerminalUIRecordingTests/Fixtures/` holds for the raster renderer are
decoded the same way, the GIF's last frame compared with the still of its
screen. The glyph goldens in `Tests/TerminalUIRasterTests/Fixtures/`
(`glyph-*.pgm`, viewable in any image viewer) are drawn from the bundled
JetBrains Mono, which the tests read from `tools/fonts/JetBrainsMono/`.

Two tables come from the Unicode Character Database, each written by its
script and never by hand: `UnicodeWidthTable.swift`
(`generate_width_table.py`) and `LineBreakTable.swift`
(`generate_line_break_table.py`), the classes `Layout/LineBreaking.swift`
breaks lines by (UAX #14). `LineBreakingTests` holds the latter to every
case of Unicode's LineBreakTest.txt. Both tables, that fixture and NOTICE
name one Unicode version, and move together.

The image decoders' fixtures are checked against readings that are not
their own. `Tests/TerminalUIIOTests/Fixtures/png/` is written by
`tools/scripts/make_png_fixtures.py`, which computes each `.rgba` from its
pixel model, never by decoding, and ImageMagick (`magick NAME.png -depth 8
rgba:-`) gives the same bytes for all 41. `Fixtures/jpeg/` is libjpeg-turbo's
`cjpeg` output (`tools/scripts/make_jpeg_fixtures.py`, macOS), each beside
macOS ImageIO's decode and `djpeg`'s: the tests hold `JPEGDecoder` within 3
levels of djpeg's everywhere and to ImageIO's on average.

## Core architecture

The render loop is a SwiftUI-style declarative pipeline over a terminal cell grid:

```
@Observable state mutation
    → atomic hasDirtyNodes flag (idle = zero work, unchanged state skips everything)
    → content() builds an immutable view value
    → AttributeGraph.update() reconciles it — persistent node identity across frames, cached layout
    → GraphRenderer.render() walks the graph via NodeKind ENUM DISPATCH (no as?) into a fresh CellBuffer
    → Compositor computes the delta vs previousBuffer, bridging gaps and tracking cursor
    → OutputBuffer.flush() — ONE POSIX write syscall per frame, raw [UInt8]
```

Why it matters: idle is free (~82k fps), ~700fps active in release, deltas keep
SSH cheap (~69–111 bytes/frame), and enum dispatch keeps the render hot path
allocation- and cast-free.

### Module map — `Sources/`

| Layer | Path | Core types |
|-------|------|-----------|
| **Core** | `TerminalUI/Core/` | `TerminalApp`, `TerminalView`, `InputParser` (ANSI, SGR 1006 mouse, kitty keyboard, UTF-8; drives off `ByteSource` — stdin or test array), `KeyEvent`, `MouseEvent`, `KeyBindings`, `FrameStats`, `Environment` |
| **Graph** | `TerminalUI/Graph/` | `AttributeGraph`, `AttributeNode`, `NodeKind` (enum dispatch), `NodeID`, `GraphRenderer`, `GraphMeasurer`, `GraphConformances`, `HitTest` |
| **Rendering** | `TerminalUI/Rendering/` | `CellBuffer`, `Compositor` (layers + delta), `OutputBuffer` (raw bytes), `Terminal` (raw mode, ANSI modes), `Rect`, `UnicodeWidth`; `SubCell/` — `AlphaCell`, `SubCellGlyph`, `SubCellRenderer`, `Compositor+Alpha` (half-block/quadrant sub-cell resolution + alpha compositing) |
| **State** | `TerminalUI/State/` | `@TerminalState`, `Binding<Value>`, `StateStorage`, `GraphContext` (`@TaskLocal`), `EnvironmentValues` (its own keys through `EnvironmentKey`, `@Observable` objects by type through `.environment(_:)` and `@TerminalEnvironment(Model.self)`), `@Bindable` |
| **Focus** | `TerminalUI/Focus/` | `FocusEngine` (dual keyboard/mouse, scope-aware arrows, directional `move()`), `FocusModifiers` (`.focusable`, `.focusScope`), `FocusableContainer`, `FocusGraphIntegration` |
| **Actions** | `TerminalUI/Actions/` | Action-context stack, scoped key-bindings |
| **Views** | `TerminalUI/Views/` | Text, VStack, HStack, ZStack, Spacer, Divider, ForEach, List, ScrollView, Button, TextInput, Toggle, Table, GeometryReader, TabView, TreeView, TextArea, DiffView, HunkDiffView, PromptInput, StatusBar, ProgressBar, Alert, Form, Picker, Navigation, BufferView, SyntaxHighlighter, UndoStack, BoundedValue(+Controls); `Split/` — SplitNode, SplitState, SplitView, SplitTreeCoding; `Canvas/` — Canvas, GraphicsContext (+Cells: `fillHalfCells`, `drawCells`), Path, CanvasRaster (the fill, braille-stroke and text planes and their composite) |
| **Charts** | `TerminalUI/Views/Charts/` | BarChart, Sparkline, HeatMap, BrailleCanvas, DotMatrixText, DotFont, MorseTicker |
| **Markdown** | `TerminalUI/Markdown/` | CommonMark *subset* parsed to a style-free value tree (`MarkdownBlock`, `MarkdownInline`); `MarkdownView` renders it. Scope is what agent output contains — no HTML, images, reference links, setext headings |
| **Modifiers** | `TerminalUI/Modifiers/` | `ModifiedView`, overlay modifiers + protocols, lifecycle modifiers |
| **Style / Layout / Timeline** | `TerminalUI/{Style,Layout,Timeline}/` | `Color`, `ColorBlending` (sRGB↔Oklab), `BorderStyle`, `Theme`; `Coordinate`, text layout; timeline scheduling — `Timeline`/`CurveTimeline`/`FrameTimeline`, and `TimelineView` with its schedules, driven by `TimelineScheduler` in the frame loop |
| **DevTools** | `TerminalUI/DevTools/` | DebugOverlay, DebugPanel, Inspector, DevTrace, DebugStream — all `#if DEBUG` |
| **Config / CLI** | `TerminalUIConfig/`, `swtui/` | `DiagConfig`, `TOMLParser`, `KeyCombo`, `DiagPaths`; the diagnostic CLI (links TerminalUI for `swtui keys`) |
| **Raster** (internal) | `TerminalUIRaster/` | `PixelCanvas`, `IndexedImage`, `BlendCanvas`, `IndexedPaletteBuilder`; `Deflate` (LZ77 + `HuffmanCode` package-merge, each block the cheapest of stored/fixed/dynamic), `PNGWriter`, `LZW`, `GIFWriter` |

Tests live in `Tests/<Target>Tests/`, Swift Testing (`import Testing`, `@Test`,
`#expect`). Graph tests are `@MainActor`.

### Render modes

```swift
.uncapped              // benchmark: render every frame
.fps30 / .fps60 / .fps120   // presets, each a .capped(Duration)
.capped(.milliseconds(16))  // explicit frame budget
.onDemand              // zero CPU when idle, render only on events
```

### Theming

Components never hardcode colours: they read `@TerminalEnvironment(\.theme)`
and ask for a semantic *role* (`accent`, `foregroundMuted`, `errorSubtle`, …).
`check_colour_literals.py` (CI, verify.py) holds them to it: a colour named in
drawing code fails unless `tools/colour-literals.txt` lists it with why. Read
the theme once in `body` — `let theme = theme` — and pass `any Theme` down:
each read of the wrapper copies the environment, and a read inside a
`WidthReader` or `GeometryReader` closure runs against the wrong node.
`Theme` (`Style/Theme.swift`) is a protocol of ~30 roles organised as ramps
(foreground, background, status + `…Subtle`), each with a default in a protocol
extension, so a conforming theme states only what it changes.

- Unstated roles are **derived** by mixing toward the ground they sit on, in
  Oklab (`Style/ColorBlending.swift`). `ThemeDerivation.off` makes them borrow
  the nearest stated colour instead — for brand palettes where computed shades
  aren't acceptable. Every derived default must route through the one helper
  that reads that switch.
- **Every role must be a declared protocol requirement**, not just an extension
  member — the environment holds `any Theme`, and a non-requirement would
  dispatch statically and silently ignore the conforming type's override.
  `ThemeRolesTests` checks this through the existential.
- Ramp steps stay below 0.5 so a theme on terminal defaults (`Color.default`,
  unresolvable) falls back to the colour it stated.

### App entry point (a known footgun)

The public entry is `@main struct X: TerminalAppProtocol` with static
`content()` / `onEvent(_:)`. It is **NOT** `TerminalApp(view).run()` —
`TerminalApp` is an enum namespace whose `.print` etc. serve non-render contexts.
See `TerminalAppProtocol` in `Sources/TerminalUI/Core/TerminalApp.swift`.

### State in closures

`@TerminalState` and `@TerminalEnvironment` work in every closure a body makes
— actions, key handlers, `onAppear`, `onChange`, `.task` — as SwiftUI's do.
Each wrapper holds a reference-typed location (`StateLocation`,
`EnvironmentLocation`); before a body runs, `AttributeGraph.bindProperties`
points the view value's locations at its node, and the closures capture them
with `self`. It finds them at offsets learned once per view type (`Mirror`
once, then the reference's word in the value's bytes): `Mirror` on every body
cost microseconds a row. A wrapper nested in another value is bound by the
first body that reads it. `GraphContext.currentNode` is still bound only while a
body runs: nothing that runs later can find its view through it. A view whose stored properties
are all `Sendable` (`TerminalState` is when its value is) can be captured by
`.task`; `@TerminalEnvironment` is not `Sendable`, so a view reading one
cannot yet.

### Canvas and TimelineView

A `Canvas` is a `.primitive(.empty)` node carrying its renderer
(`AttributeNode.canvas`) — a case of its own in the public `PrimitiveContent`
would break every switch over it outside the framework — and its planes
(`canvasRaster`), kept between frames. `GraphRenderer` runs the renderer at
draw time, under observation tracking, only when the planes are stale: a new
renderer from an update, an observed change (the canvas posts itself, and no
body re-runs), an update that passed over it (its renderer may read any of
the environment) or a new size or background. Any other frame composites the
planes as they are; a tracking taken every frame would pile up for as long
as the model held still.

A `TimelineView` asks the runtime's `TimelineScheduler` (in the environment)
for its next date as its body runs; the loop posts what is due to the
graph's invalidation inbox before each frame and arms one sleeping task for
the earliest date after it. Nothing is asked for by a timeline that left the
tree or is paused, and the loop stays idle.

### Block mosaics and ink

`BlockMosaic` (`Rendering/SubCell/`) fits a cell's 2 × 4 samples to an octant,
a sextant or a half block; the runtime picks the finest the terminal draws
(`Core/BlockSupport.swift`: its variables, then its answer to XTVERSION) into
the environment's `blockMosaic`. `TERMINALUI_BLOCKS=octants|sextants|halves`
overrides it, and the harness pins `halves`. `CharacterInk` holds where each
ASCII character's ink lies, counted in JetBrains Mono, for `ShadingStyle.ascii`
and `ASCIIRenderer`. Averaging colour goes through `LinearLight` (`Style/`).

### GeometryReader vs WidthReader

`GeometryReader` is greedy, as in SwiftUI: it fills what it is offered and
claims nothing when a content-sized parent measures it — give it a flexible
slot or a `.frame`. When content's height should follow from its width
(wrapping text, truncating rows, a growing prompt), use `WidthReader`: it is
handed the width only and measured by building its content for that width.
Never read a dimension the content itself decides — that was the measure/layout
cycle the split removed.

## Diagnostics & remote control (`.terminalui/` + `swtui ctl`)

Config-driven, `#if DEBUG` only. Config in `.terminalui/terminalui.toml`;
ephemeral output in a **per-process PID-isolated** dir,
`/tmp/terminalui-{hash}-{pid}/`, which `swtui status` lists and the app removes
when it quits — SIGTERM included, which it turns into a quit. Every running app
owns its own world, and nothing names "the" app — this isolation is load-bearing
for concurrent test runs. Features: `trace`, `capture`, `screenshots`, `events`,
`socket`, `record`.

`[record] enabled = true` (`swtui enable record`) keeps every frame the app
draws, launch to quit, in a `.tuirec` log (`TerminalUIConfig/Recording/`,
written by `DevTools/FrameRecorder.swift`): JSON lines, changed rows only,
fixed key order and integers only, so the bytes match on macOS and Linux. It
goes to `.terminalui/recordings/<app>-<pid>.tuirec` or `[record] path` —
outside the data dir, which the app deletes as it quits — mode 0600, and a
path that already names anything is refused. `design/self-recording.md` plans
how the docs' pictures are rendered from such logs.

A client records a running app over its socket too: the verbs `record_start
{path, label?}`, `record_mark {label, hold_ms?}`, `record_stop` and
`record_status`, reached through the internal `RecordingRuntime` (not the
public `RemoteControlRuntime`), and answered with a `RecordingInfo`. A mark is
served before the next drain, so the screen at it is the one the keys before
it left — no wait. A hold is a number in the log, not a sleep.
`tools/terminalui/recording.py`'s `Recording` wraps them for a driver
(`mark`, `hold`, `live`), and `spawn_and_connect(inherit_terminal=False)`
runs the app as one being recorded: the host terminal's variables dropped,
`TERM=xterm-256color`, `COLORTERM=truecolor`.

```bash
swift run swtui init | status | config | clean
swift run swtui enable trace | disable trace | set frame_limit 50
swift run swtui bind toggle_inspector F5      # remap a debug keybinding
swift run swtui record dump <log> [--at LABEL | --frame N]   # a recorded screen as text
swift run swtui record start <path> [--label L [--hold 1.5s]]  # record a running app, as ctl reaches it
swift run swtui record mark <label> [--hold 400ms] | stop | status
swift run swtui record render <log> --format cast -o OUT     # an asciicast v2 file
#   [--at LABEL | --from L --to L] [--clock script|draw] [--quantum 40ms] [--palette catppuccin-mocha|xterm]
swift run swtui record render <log> --format svg --at LABEL -o OUT   # one screen as an SVG still
#   [--frame N] [--font-size 15] [--line-height 1.2] [--padding 12] [--scale 1|2] [--palette …]
swift run swtui record render <log> --format svg -o OUT   # no --at/--frame: a CSS-animated SVG
#   [--from L --to L] [--loop-pause 1.5s] [--svg-embed-font] (bundled JetBrains Mono, ~740 KB)
swift run swtui record render <log> --format png --at LABEL -o OUT   # one screen as a PNG (--scale 2: @2x)
#   [--png-colours exact|indexed] (indexed: one table, edges in 16 steps) [--card --logo assets/logo.svg]
swift run swtui record render <log> --format gif -o OUT              # the timeline as a looping GIF
#   [--from L --to L] [--loop-pause 1.5s] [--quantum 40ms] and the svg flags, plus the text's fonts:
#   [--font system|bundled|PATH] [--font-bold PATH] [--font-italic PATH] [--font-bold-italic PATH]
#   [--fallback-font PATH]... [--engine auto|builtin|system] [--missing-glyph system|box|fail]

# Remote control of a running debug build, via its socket:
swift run swtui ctl ping | focus | tree | frame | screenshot | quit
swift run swtui ctl send-key <name> [mods...] | send-text "..."
swift run swtui ctl cells [x y w h] | probe <x> <y> | inspect
swift run swtui ctl inspector-move <x> <y> | inspector-toggle
swift run swtui ctl list | reap | kill --pid <N>
```

PNG and GIF text is drawn in the system's monospaced font by default
(`--font system`: CoreText on macOS, FreeType on Linux, `TerminalUISystemFonts`),
whose pixels vary with the system. `--font bundled` is JetBrains Mono from
`tools/fonts/JetBrainsMono/`, found from swtui's own source path, drawn by the
builtin TrueType engine: the same bytes on macOS and Linux, so the docs'
pictures always pass it, with the Noto subsets in `tools/fonts/Noto/` as
`--fallback-font`s (`record_media.RENDER_SETTINGS`). `--engine auto` sends `system` and CFF (OTF) files to
the system engine and `bundled` and TrueType files to the builtin one;
`builtin` and `system` force one. After the fonts named comes the system's
font cascade, with `--font system` or under `--missing-glyph system` (the
default); a glyph no font has is then a hollow box, warned about with its
code point and frames (`system`, `box`), or refuses the render (`fail`, what
the docs' pictures use). On Linux without libfreetype, `--font system` fails
saying to install libfreetype6 or render with `--font bundled`, which always
works. A PNG is indexed when it shows at most 256 colours and RGB otherwise; a
GIF's colours come from `IndexedPaletteBuilder` (exact colours always exact,
anti-aliased edges in up to 16 steps, a colour emoji's pixels in up to 32
median-cut entries). The render flags' defaults can sit in a `[render]` section of
`.terminalui/terminalui.toml`, read by swtui itself, keys spelled like the
flags with `_` (`font_size = 15`, `missing_glyph = "fail"`,
`fallback_fonts = ["a.ttf"]`, decimals and durations quoted:
`line_height = "1.2"`); a flag wins.

With no `--pid`, `ctl` (and `record`) reaches the one app running from this checkout and
refuses, listing them, when several are; `--pid`, `--socket`, `--dir` choose.
`kill` requires an explicit PID (no dragnet); `reap` unlinks stale sockets whose
owning PID is dead; `list` is read-only.

A typed Python client + PTY runner live in `tools/terminalui/` (`client.py`,
`runner.py`); smoke/integration harnesses in `tools/scripts/`. Protocol: strict
one-request/one-response JSON lines over an AF_UNIX socket, served before each
frame's event drain; an idle app wakes for it. So a reply comes after every key
sent before it is drawn, and the client's `paste`/`write_raw`/`resize_terminal`
return only once the app has taken their input, and the app draws its first
frame before it answers anything: assert straight after input or spawn, never
sleep. Wait only for what lands in its own time, a `Task` or a timer, with
`wait_until(predicate)`. Spawn Storybook via PTY only.

## Documentation (DocC → GitHub Pages)

TerminalUI's documentation lives in `Sources/TerminalUI/TerminalUI.docc/`;
TerminalUI3D, TerminalUIMaps and TerminalUIIO each keep a catalog of their
own (`Sources/<Target>/<Target>.docc/`), and the site publishes TerminalUI's,
TerminalUI3D's and TerminalUIMaps' (`docs.yml`, `check_doc_pages.py`'s
`TARGETS`). TerminalUI's catalog holds:

| Path | What it holds |
|------|---------------|
| `Articles/` | Architecture + history prose — `UnderstandingTheAttributeGraph` (not `AttributeGraph`: an article named like a symbol replaces the symbol's page), `Layering`, `ArchitecturalModels`, `Performance`, `GettingStarted`, `DrawingOnACanvas`, `DrawingOnASchedule`, `EditingKeys`, `KnownIssues`; `ComingFromSwiftUI`, every deliberate difference from SwiftUI — a change that closes or opens one updates it |
| `Extensions/` | `Swift.md`, the page for what TerminalUI adds to `Int` and `Double` |
| `Tutorials/` | The guided course: `TerminalUITutorials` (the table of contents) plus per-chapter `.tutorial` files — BuildATaskList, GiveItStructure, AddInputAndTheMouse, NavigateToDetail, ShowTheNumbers, ArchitectForGrowth, MakeItProduction |
| `Resources/` | Tutorial code steps (`tasks-SS-NN.swift` for chapter 1, `tasks<chapter>-SS-NN.swift` after), chapter cards, and demo GIFs |

```bash
TUI_BUILD_DOCS=1 swift package generate-documentation   # one-shot build
tools/scripts/preview_docs.sh                           # local preview, live reload
tools/scripts/preview_docs.sh 9000 TerminalUIIO         # explicit port / target
```

Use the wrapper, not the bare plugin: SwiftPM detaches `docc` into its own
process group, so a plain `kill`/`pkill` (SIGTERM) reaps only the wrapper and
leaves `docc` squatting the port. The script probes upward for a free port and
translates INT/TERM/HUP into the SIGINT that actually takes the tree down.

`.github/workflows/docs.yml` deploys to Pages on every push to `main`. It does
three things beyond `generate-documentation`, all of which break silently if a
path moves: swaps DocC's 404ing root for `.github/pages/index.html`, injects
`reference-pane.{js,css}` + `docc-fixes.css` into every SPA bootstrap copy (so
reference links inside tutorials open in a slide-over instead of navigating
away), and zips each chapter's last code step into
`downloads/tasks-chapter-<N>.zip` — the starting point a later chapter links
to — with chapter 7's as `build-a-task-list.zip`, the finished sample the
landing page offers. The steps themselves are the single source of truth.
`tools/scripts/record_media.py` makes every picture the tutorials show from
those same steps, so after changing a step, re-record its preview
(`record_media.py previews --only STEP`): the app recorded over its socket
by the check's own driver, the log kept in `assets/recordings/`, the
preview, its `@2x` and the chapter's card rendered from it by `swtui`.
Each chapter's intro GIF is a scene in `tools/terminalui/scenes.py`
(`CHAPTER_SCENES`): the chapter's last step driven beat by beat, each
screen checked and held, recorded the same way (`record_media.py gifs
--only N`); a story the step no longer tells fails its beat. The README's
`assets/demo.gif` and `assets/debug.gif` are scenes too (`README_WALK`,
which goes to each Storybook landmark by its title, and `README_DEBUG`),
recorded from debug builds in the 97 × 37 window every Storybook page fits
(`record_media.py readme`); the walk is also drawn as `assets/demo.svg`,
the animated SVG the Pages landing shows — `docs.yml` copies both it and
the GIF, and switching back is the `<img>`'s one `src`.
`record_media.py render` draws them all again from the logs, with no app
run — what a renderer, palette or font change needs. The four films —
`assets/maps.gif`, `maps-3d.gif`, `3d.gif`, `canvas.gif` — are recorded
the same way (`record_media.py maps`, `record_media.py showcase`), each
driven by `tools/terminalui/films.py`: the Showcase stepped a frame at a
time, the map held on each screen once it settles and recorded live
through its drives. No picture needs vhs, ffmpeg or ImageMagick. The
`--hosting-base-path` is derived from the repo name; don't hardcode it.

**The tutorial code steps are real, compiled-by-the-reader code.** Changing a
public API means updating the affected `Resources/tasks-*.swift` steps and the
`.tutorial` files that narrate them, or the course teaches an API that no longer
exists. `check_tutorial_steps.py` (CI, verify.py) builds every step, and every
whole app the README and the articles show, with
warnings as errors and drives each through what its captions claim — the
stages `tools/terminalui/tutorial.py` lists, through its `run_step`, which
also records the previews: a preview is taken only after its stage's checks
pass. A caption that promises new behaviour gets a stage there.

## Code standards

- **Comments** explain research, protocol specs (RFC / ECMA-48 / xterm ctlseqs /
  kitty), undefined behavior, and ABI assumptions — never what the code does.
  No `// Parse X` / `// ESC` / `// Ctrl+key` narration.
- **No magic numbers** — extract into private enums with a spec reference.
  `InputParser.swift` (ASCII, SGRMouse, TildeCode, KittyEventType, UTF8) and
  `Terminal.swift` (ANSIMode) are the established pattern.
- **Naming** — no single-letter variables except loop counters (i, j) and x/y
  coordinates. `n` → `bytesRead`/`bytesWritten`, `cb` → `buttonCode`, `ws` →
  `windowSize`. Prefer full words: `paramString`, not `numStr`.
- **ExistentialAny** — protocol-as-type must use `any`: `[any DebugSink]`,
  `any AnyStateStorage`, `as? any _FocusGraphModifier`.
- **Never block a cooperative pool thread.** The pool has a thread per
  core; a task that blocks in a syscall, a semaphore or `Thread.sleep` holds
  one until it returns, and on a small machine everything else waits — the
  input loop did this for an app's whole life. Blocking work goes on a
  thread of its own (`BlockingThread`, which also serves tests). verify.py
  runs the suite once more with `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` (a
  one-thread pool, macOS only), where any such block deadlocks. CI cannot:
  the switch reaches SwiftPM, which deadlocks under it on the runner. There
  the three-core runner's own small pool, and each job's 60-minute limit,
  are what turn a block into a failure.
- **The frame loop runs above the framework's own work.** A main-actor task
  that suspends is resumed through the pool at its priority, so work at the
  loop's priority that fills the pool holds the screen back: on two cores,
  two busy tasks froze it. The loop and its timers run at
  `FrameLoopPriority.value` (user-initiated), and what it starts inherits
  that; work that decodes or computes across frames — a map's tiles — is
  started at `FrameLoopPriority.background`. `LoopPriorityTests` fills the
  pool and holds the loop to running through it.
- **A test does not race the clock on the cooperative pool.** Swift Testing
  starts every test at once, and a task that suspends — a sleep, a yield, a
  continuation, even on the main actor — is resumed through the pool at its
  priority. On CI's three-core runner under Thread Sanitizer each such turn
  waits behind the rest of the suite, at times for tens of seconds, so a
  clock-limited wait fails a correct test however long its limit (the
  cursor-flash test failed at 5 s, then at 60). So:
  - a wait for something that happens in its own time is counted in looks —
    `finishesEventually`, `waitUntil` (Tests/…/Support/Finishes.swift) —
    each a sleep that waits its turn as the work does;
  - a test of the frame loop's timing runs it at the loop's priority,
    `FrameLoopPriority.run`, as the runtime does;
  - a speed budget is measured in the thread's processor time;
  - an action that must land inside a deadline the code under test keeps is
    taken on a thread of its own (`BlockingThread`), never a task;
  - a value read off the clock is not asserted exactly;
  - and a test waits for the condition it means — bytes taken, a flag set —
    never a guessed sleep.

  None of this shows on a fast Mac. `verify.py --release` runs the
  sanitized suite in a Linux container held to CI's three CPUs, which
  failed as CI did.
- **Concurrency escape hatches are listed.** `@unchecked Sendable` and
  `nonisolated(unsafe)` switch the compiler's checking off, and every data race
  this framework shipped sat behind one. Prefer what the compiler checks:
  `Mutex` / `Atomic` (Synchronization) with a plain `Sendable`, or `@MainActor`.
  Where that is impossible, add the declaration to `tools/escape-hatches.txt`
  with what actually guards it; `check_escape_hatches.py` (CI, verify.py) fails
  on any hatch the list does not name, and on any entry whose hatch is gone.
- **No tracker IDs in code.** Issue identifiers must never appear in filenames,
  code, comments, or commit messages — trackers rot, code outlives them.
- **Commits carry no AI/generated attribution and no human co-author trailers.**
- **Verify before committing framework changes** — run the relevant Example app
  (Storybook / Demo) interactively, not just `swift test`.

## Known performance hot spot

`[Any]` boxing in the graph protocol chain remains the largest active-frame cost:
`graphChildren() -> [Any]` on the stack/ForEach conformances
(`Graph/GraphConformances.swift`, `Views/TabView.swift`, `Views/Form.swift`,
`Views/ListRows.swift`) and `updateLayoutChildren(_:from:)` in `Graph/AttributeGraph.swift`. A prior
visitor-pattern attempt was reverted; the intended fix is parameter packs to
iterate tuple elements with concrete types, removing boxing, ARC, and most
remaining casts. See `Sources/TerminalUI/TerminalUI.docc/Articles/Performance.md`.

## Current direction

The active large effort is **i3-shaped tiling primitives**: the SplitNode model +
SplitView, the `FocusableContainer` protocol + directional `FocusEngine.move()`,
and an ActionContext stack with scoped key-bindings (i3 modes) have shipped;
work heads toward N-way/nested splits, workspaces, multi-output, and an
IPC/hotkey command vocabulary. A parallel SwiftUI API-parity effort is ongoing.

Prefer hardening the core over starting new epics.

## Work tracking (`design/`)

`design/` holds planning that outlives a session but isn't user documentation:

- **`design/crush-parity.md`** — a study of `charmbracelet/crush` against this
  framework, and the gap ledger driving current work. Read §5 first: the rule is
  that **the demo is the forcing function**. `Examples/Coder` gets built, and
  each framework feature is built at the moment the demo actually needs it. The
  ledger is not a work queue — an item the demo never demands never gets built.
- **`tools/scripts/kanban.py`** — the board. Cards carry a type (`bug`, `gap`,
  `feature`, `chore`), a lane, blockers, and a `lessons` list.

  ```bash
  tools/scripts/kanban.py board            # columns
  tools/scripts/kanban.py show <card>      # one card in full
  tools/scripts/kanban.py lessons          # every lesson, with the card that earned it
  tools/scripts/kanban.py move <card> doing
  ```

The board file (`design/board.jsonl`) is **gitignored** — it is working state,
not project truth, and its ids must never appear in code, comments, or commit
messages (see Code standards). Anything the repo should remember permanently
gets promoted out of the board into code, tests, or a document here; a card is
done when its lesson has a home that is not the board.

## Orientation for new sessions

Don't explore the codebase from scratch: start with `git log --oneline -10`
for what changed recently and `git diff HEAD~N` for what's in flight, and
read the DocC articles under `Sources/TerminalUI/TerminalUI.docc/Articles/`
for architecture and performance history.

Commit subjects here are written as prose lines, not `type(scope):` prefixes —
match the existing style rather than introducing conventional commits.
