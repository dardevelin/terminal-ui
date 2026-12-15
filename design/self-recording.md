# The framework records its own pictures

Every picture the docs and README show was recorded with vhs (ttyd, headless
Chrome, ffmpeg) and ImageMagick, from tapes that guess timings. This plan
replaces that with a recorder inside the framework and a renderer in `swtui`,
so a picture is made from the frames the app drew, driven by the same code
that checks the tutorial, on macOS and Linux, with nothing to install.

Decided with the project owner (2026-11-09):

- Every format is producible from every recording: SVG (still and
  CSS-animated), PNG (stills), GIF (animations), and an asciinema v2 `.cast`.
- Raster text is drawn with the system font by default (CoreText on macOS,
  FreeType on Linux), and a setting points the renderer at a font file.
  JetBrains Mono is bundled as the reproducible choice the docs use.

The steps are numbered below; the board tracks them, and this document is the
design they implement.

## Formats per surface

| Surface | Default | Files |
|---|---|---|
| README demo and debug tour | GIF, 1× | `assets/demo.gif`, `assets/debug.gif` (names unchanged) |
| Pages landing | animated SVG | `demo.svg` (one-line switch back to the GIF) |
| DocC step previews | PNG, plus `@2x` | `preview-<step>.png`, `preview-<step>@2x.png` |
| DocC chapter cards | RGBA PNG, plus `@2x` | `card-chN.png`, `card-chN@2x.png` |
| DocC chapter intros | GIF, 1× | `demo-chN.gif` |
| `.cast` | every recording, not committed | Pages may link `demo.cast` |

Research behind it: DocC's `@Image` takes png, jpg, jpeg, svg and gif, with
`~dark` and `@2x` variants; `@Video` takes only mov/mp4 and needs a poster, so
it is not used. A README image is an `<img>` served from the repository: a GIF
animates everywhere, including GitHub's mobile app and package indexes; a
CSS-animated SVG animates in browsers (termtosvg, svg-term-cli rely on it).
asciicast v2: header `version, width, height` plus optional `env, title,
idle_time_limit, theme`; events `[t, "o"|"i"|"m"|"r", data]`.

## Targets

| Target | Product | Holds |
|---|---|---|
| `TerminalUIConfig` | existing | `Recording/RecordingLog.swift` (`package`): the `.tuirec` line types, a hand-rolled writer and reader; `[record]` keys on `DiagConfig` (public, documented, memberwise init unchanged) |
| `TerminalUI` | existing | `DevTools/FrameRecorder.swift` (`#if DEBUG`, `@MainActor`, owned by the runtime); the hook; socket verbs; public DEBUG `RecordingInfo`; `OutputBuffer.contents` and `Terminal.windowBackgroundSequence` raised to `package` |
| `TerminalUIRecording` | no | `RecordingReader`, `PresentationClock`, `RecordingPalette`, `CellMetrics`, `GlyphGeometry`, `SVGFrameRenderer`, `SVGAnimationRenderer`, `CastEncoder`, `CardLayout`, `RasterFrameComposer`, `RasterAnimator` |
| `TerminalUIRaster` | no | Pure Swift, integer only: `PixelCanvas`, `CoverageRasterizer`, `TrueTypeFont`, `BuiltinGlyphSource`, `CRC32`, `Adler32`, `Deflate`, `PNGWriter`, `LZW`, `GIFWriter`, `IndexedPaletteBuilder` |
| `TerminalUISystemFonts` | no | `SystemGlyphSource`: CoreText under `canImport(CoreText)`; FreeType and fontconfig through `dlopen` under `canImport(Glibc)` |
| `swtui` | existing | `swtui record start/mark/stop/status/dump/render`; reads a `[render]` section itself |

`TerminalUIRecording` depends on TerminalUI, TerminalUIConfig and
TerminalUIRaster; `TerminalUISystemFonts` on TerminalUIRaster; `swtui` on all
three new targets; `TerminalUIRaster` on nothing (its tests use
`TerminalUIIO.Inflate` as a round-trip check). The three new targets are
`package`-only and in no product: a consumer building TerminalUI compiles none
of them, and nobody needs libfreetype to build.
FreeType is reached with `dlopen("libfreetype.so.6")` because the `swift:6.2`
image ships the library but no headers, so a `systemLibrary` target would make
every Linux build of the package install `libfreetype-dev`. CLAUDE.md's
layering table names them "internal, swtui-only; not products".

## The recording log, `.tuirec` (version 1, JSON lines)

```
{"tuirec":1,"cols":94,"rows":26,"cursor":"hidden","app":"tasks20201","env":{"TERM":"xterm-256color","COLORTERM":"truecolor"}}
{"style":0,"fg":null,"bg":null}
{"style":1,"fg":"rgb:cba6f7","bg":null,"bold":true}
{"t":0,"frame":1,"windowBg":"rgb:1e1e2e","rows":[[0,[[1,"Tasks"],[0,"   …"]]]]}
{"t":0,"mark":"start","hold":2500}
{"t":41233,"frame":7,"rows":[[3,[[2,"▸ ☐ Build a task list"]]]]}
{"t":51200,"resize":[100,30]}
{"t":90000,"end":true,"frames":12,"marks":5}
```

- Styles are declared once, on first use. Colours keep their encoding: `null`
  (terminal default), the 16 `Color` names, `idx:N`, `rgb:rrggbb`; resolving
  them is the renderer's choice of palette.
- A frame holds only the rows that changed; the first holds all. A row is
  `[styleId, text]` runs, one `Character` per cell; a run whose cells would
  merge into one grapheme cluster falls back to a per-cell array.
- `windowBg` is written when it changes. `frame` is the runtime's counter.
  Identical consecutive buffers are not recorded.
- Times are integer µs from `ContinuousClock`, taken after `flush()`. Fixed key
  order and no floats, so the bytes are identical on macOS and Linux.

## Recorder, socket, CLI

- `FrameRecorder` is `@MainActor` and owned by the runtime: the hook and the
  socket both run there, so it needs no lock and no escape hatch. Its hook
  follows `tracer.endFrame` in the diff-frame draw; `finish()` runs in the quit
  path, which SIGTERM reaches. Idle, it costs one bool check.
- Deltas are buffered and written on mark, stop or finish, or past 256 KB.
  Files open `O_CREAT|O_EXCL|O_NOFOLLOW`, mode 0600; a non-regular file is
  refused. The per-process data dir is removed at exit, so a recording is
  written elsewhere: by default `.terminalui/recordings/<app>-<pid>.tuirec`.
- `[record] enabled/path` records from launch to quit.
- Socket verbs `record_start {path, label?}`, `record_mark {label, hold_ms?}`,
  `record_stop`, `record_status`, routed through an internal
  `RecordingRuntime` protocol reached by `as?` (no new requirement on the
  public `RemoteControlRuntime`). `RemoteRequest` gains `path`, `label`,
  `holdMs`; `RemoteResult` gains `recording` (stored, set after init). Every
  request is served before the next drain, so a mark is answered after all
  earlier input is drawn: the frame at a mark is the screen after the actions
  before it.
- `swtui record start <path> | mark <label> [--hold 400ms] | stop | status`
  (resolving the app as `ctl` does) and `swtui record dump <log> [--at LABEL |
  --frame N]`.

## Timing

The app runs on real time (apps sleep and read `ContinuousClock`), so the log
keeps real µs and `PresentationClock` derives the picture's timeline.

- `.script` (record_media's default): a mark shows the screen as it is for
  `hold`; segment *i* starts at `P_i = Σ D_j` and lasts `hold_i`, or the
  quantised real span when no hold was given (a live segment, for what
  animates). A held segment shows the mark's screen for its whole hold, and
  what was drawn during it appears when it ends, at `P_i + D_i`: a driver's
  dwell does not sleep, so the next key's frame comes milliseconds after the
  mark and would otherwise replace its screen at once. In a live segment a
  frame shows at `P_i + min(q(t − m_i), D_i)`. The last of frames at one
  instant wins; frames before the first mark collapse into it; `q` rounds to
  the quantum, at least 20 ms, default 40 ms. A duration on the command line
  always states its unit (`400ms`, `1.5s`) and is a whole number of
  milliseconds.
- `.draw`: real times with gaps capped at 2 s, for ad-hoc recordings.
- A driver's dwell does not sleep for real (`client.send_key("down");
  rec.hold(0.4)`), so a 45-second walk records in seconds; `rec.live(2.0)`
  does sleep, between two marks.
- GIF delays are cumulative-rounded centiseconds, so drift never builds up; a
  frame under 2 cs is merged into the next, because browsers play such delays
  at about 10 cs.

## Cells, shapes, palette

- `CellMetrics(fontSize, lineHeight = 1.2, advance, scale)`: `cellW =
  round(advance·fontSize·scale)`, `cellH = round(lineHeight·fontSize·scale)`;
  `advance` is the font's (0.6 for JetBrains Mono). SVG and raster share it.
- `GlyphGeometry` draws these as primitives in cell units, on every engine and
  in every format, never from a font: box drawing U+2500–257F (light, heavy,
  double, rounded corners, dashes, reaching the cell edges so borders join),
  block elements U+2580–259F (shades as 0.25/0.5/0.75 opacity), braille
  U+2800–28FF (2×4 dots), and the framework's chrome ▸ ▾ ▲ ▼ ● ❯ ☐ ☑. In a
  raster, strokes snap to whole pixels and are at least 1 px; dots and arcs are
  anti-aliased. Primitives are rects, light or heavy lines (a double line is
  two light ones, ending where the lines across them begin), dashes, rounded
  corners, discs and polygons, in forty-eighths of the cell, of its width
  (what must stay round or square) and whole strokes; `DeviceGlyph` resolves
  them to device pixels for SVG and raster alike, so both snap the same way.
  `tools/font-glyphs.txt` lists every non-ASCII literal in
  `Sources/TerminalUI` and the tutorial steps as `shape` or `font` with why;
  `check_font_glyphs.py` holds the list to the sources, a test holds each
  entry to the geometry, and from step 8 each `font` entry the framework
  actually draws (not the input-only ones) is held to the bundled font's cmap.
- `RecordingPalette { name, foreground, background, ansi[16] }`: the default
  foreground is the palette's; the default background is the recorded
  `windowBg`, else the palette's; the 16 names and `ansi256(0…15)` index the
  palette; `ansi256(16…255)` uses the xterm cube and grey ramp; `rgb` is as
  is. `.catppuccinMocha` (the docs) is pinned by a golden against the official
  scheme; `.xterm` comes from the existing nominal table.

## SVG

Background runs as rects (`crispEdges`); text runs pinned to cells with
`textLength`, every glyph outside printable ASCII/Latin-1 in its own `<text>`
at its cell and wide glyphs over two cells, so a fallback font can never shift
the grid; the font stack `"JetBrains Mono","SF Mono",Menlo,Consolas,"DejaVu
Sans Mono","Liberation Mono",monospace`; shapes as `<symbol>`/`<use>`.
Animation paints delta groups shown by `step-end` keyframes; without animation
support or under reduced motion the SVG shows its last frame; recurring rows
are deduplicated. `--svg-embed-font` embeds the configured font as a `data:`
`@font-face` (about 730 KB, off by default).

## Raster

- `GlyphSource` gives a glyph as 8-bit coverage or premultiplied RGBA
  (colour emoji), with its offsets and advance in device pixels.
- `BuiltinGlyphSource`: a TrueType parser (`head hhea maxp hmtx OS/2`, cmap
  4 and 12, `loca/glyf` simple and composite, TTC) and a signed-area coverage
  rasterizer in integer fixed point (24.8), no hinting. No floating point, so
  output is bit-identical across CPUs and systems. Bold and italic come from
  their files, else a deterministic embolden and a 12° shear. CFF/OTF go to the
  system engine.
- `SystemGlyphSource`: CoreText on macOS (the user's fixed-pitch font, or a
  file; grayscale anti-aliasing; the system cascade for fallback). On Linux,
  FreeType through `dlopen` with the few `FT_*` entry points bound by `dlsym`
  and the public prefixes of `FT_FaceRec`/`FT_GlyphSlotRec` mirrored (soname
  6), checked by a start-up self-test; fontconfig through `dlopen` for
  discovery, else a scan of standard directories. Without libfreetype the error
  says: "system font rendering on Linux needs FreeType (libfreetype.so.6):
  install libfreetype6, or render with --font bundled".
- Glyph fallback: a shape first; then the configured font; then each
  `fallback_fonts` file; then the system cascade (default with `--font
  system`, else only under `--missing-glyph system`); then the policy —
  `system` (cascade, then tofu), `box` (a hollow rect, warned with code points
  and frames), `fail` (exit non-zero). Docs renders use `fail`. A glyph wider
  than its cells is scaled to fit.
- Clusters, in the engines that do not shape (builtin, FreeType;
  `UnshapedCluster`): a base and combining marks (general category Mn or
  Me, not default-ignorable) are drawn as their canonical composition when
  the font maps it — e + U+0301 is the font's é — else as written, each
  mark's outline joined to the base's so that it ends on the pen the base
  leaves (origin = base advance − mark advance, HarfBuzz's placement when
  no GPOS positions marks). JetBrains Mono's marks have no advance and draw
  left of their origin; its own é puts the acute 610 units right, its
  600-unit advance and a 10-unit GPOS nudge, so the pen alone is within
  0.2 px at 15 px. A mark the font lacks makes the glyph missing, for the
  policy. Anything else (an emoji sequence, a variation selector, an Indic
  spacing mark) is its first scalar. The composition is the standard
  library's (`String._nfcCodeUnits`), not Foundation's, so TerminalUIRaster
  stays pure and the result is the same on macOS and Linux. No GPOS:
  marks stack on one pen, and a mark over a capital with no precomposed
  form sits at lowercase height. CoreText shapes clusters itself.
- Compositing: backgrounds, then shapes, then coverage, blended in sRGB with
  integer maths `(fg·a + bg·(255−a) + 127) / 255`.
- PNG: RGB for stills, RGBA for cards (transparent canvas, rounded clip, the
  fox rasterised from `assets/logo.svg`), indexed automatically when the
  palette is exact, or by `--png-colours indexed` as a GIF's table (step
  11); `IHDR sRGB PLTE tRNS IDAT IEND`, no `tIME`; adaptive row
  filters for truecolor, none for indexed. `@2x` is rendered at scale 2.
- Deflate: LZ77 with a 32 KiB window, hash chains (max 128, deterministic),
  one-step lazy matching; each block the smallest of stored, fixed and dynamic
  Huffman by exact bit count; code lengths limited to 15 by package-merge;
  zlib wrapper and Adler-32; CRC-32 with the reflected `0xEDB88320` table.
- GIF89a: NETSCAPE2.0 loop; per frame a graphic control extension (disposal 1,
  a transparent index, the delay); each frame the dirty rectangle, unchanged
  pixels transparent; LZW up to 12-bit codes with a clear code exactly at 4096
  entries.
- Colour (`IndexedPaletteBuilder`): pixels are keyed `(fg, bg, level)` with 16
  coverage levels, so the ends of every ramp are the exact terminal colours.
  If the exact colours fit 255 entries, one global table, dropping ramp levels
  from the least-used pairs until they fit; else a local table per frame's
  dirty rectangle; past that, the least-used colours map to their nearest in
  Oklab, with a warning. Emoji get up to 32 median-cut slots per frame. No
  dithering.
- Budgets, enforced by record_media: `demo.gif` ≤ 2.0 MB (3.0 MB today),
  `debug.gif` ≤ 0.8 MB, each `demo-chN.gif` ≤ 150 KB, each `@2x` preview ≤ 60
  KB, `demo.svg` ≤ 2 MB. An over-budget walk is split in two.

## Rendering settings

`swtui record render <log> --format svg|png|gif|cast [--at LABEL] [--from L
--to L] [--scale 1|2] [--font system|bundled|PATH] [--font-bold PATH
--font-italic PATH --font-bold-italic PATH] [--fallback-font PATH]... [--engine
auto|builtin|system] [--missing-glyph system|box|fail] [--palette
catppuccin-mocha|xterm] [--font-size 15] [--line-height 1.2] [--padding 12]
[--quantum 40ms] [--loop-pause 1.5s] [--card --logo assets/logo.svg]
[--svg-embed-font] -o OUT`

`--engine auto` picks the platform engine for `system` and for CFF/OTF files,
and the builtin engine for `bundled` and TrueType files. `swtui` reads the same
keys from a `[render]` section of `.terminalui/terminalui.toml` itself (not
`DiagConfig`, so no public API); flags win. `bundled` resolves to
`tools/fonts/JetBrainsMono/` in the checkout, found from the source file's own
path; if missing, the error names the path and suggests `--font PATH`.

### As built in step 9 (where it differs from the above)

- Until step 10 there was no system engine, so `--font` defaulted to
  `bundled`, `--font system` and `--engine system` were refused, and
  `--missing-glyph system` drew boxes saying the cascade was not there yet.
  Step 10 retired all three (below).
- `[render]` keys are the flags' names with `_` for `-` (`font_size`,
  `missing_glyph`, `fallback_fonts = [...]` for `--fallback-font`). The
  settings parser reads no floats, so decimals and durations are quoted
  (`line_height = "1.2"`, `quantum = "40ms"`); an unknown key, or a line in
  `[render]` the parser cannot read, is an error naming its line. `swtui
  set` rewrites the file through the parser's flat view, which drops lists,
  so `fallback_fonts` is hand-edited.
- A raster's cell is `--font`'s own advance (its `0` over `unitsPerEm`), so
  a PATH font lays out on its own grid; the SVG keeps JetBrains Mono's 0.6.
- Pixels are kept as `BlendedPixel` (foreground over background at a
  coverage), so a later layer blends over what the pixel shows and the
  palette builder sees each edge's two colours. "Exact colours" are every
  solid colour and both ends of every edge. Ramps are cut through 16, 6, 4
  and 2 levels (every level, every third, every fifth, the ends — nested,
  as 15 = 3 · 5), the least-used pair to its ends before the next pair is
  touched. Whether one global table fits is decided over every frame's
  changed pixels; if not, every frame gets a local table. Past 255 exact
  colours in one table, the least-used are drawn as their nearest kept
  colour in Oklab, from the framework's own transform (`Color.oklab`,
  `package`), in millionths so the choice is by integers; that path alone
  goes through `pow` and `cbrt`, so only it could, at a near tie, differ
  between two systems' maths libraries. Emoji's median-cut slots came with
  the glyph source that draws colour, in step 10 (below).
- A frame that changes no pixel adds its delay to the one before; a delay
  is capped at GIF's 655.35 s.
- A PNG is indexed only when its pixels are at most 256 colours, which
  changes none of them; anti-aliased text usually makes it RGB.
- Glyph ink is not clipped to its cells (a terminal does not clip an
  italic's overhang either). A glyph wider than its cells is shrunk by a box
  filter in integers. A missing glyph's box is drawn through `DeviceGlyph`
  in the cells it spans, so a wide glyph's box has the stroke of a
  two-cell-wide glyph.
- swtui runs unoptimised (`swift run`), where a range's iterator and an
  array's checked subscript cost a call through generic metadata a pixel:
  the per-pixel loops walk storage with `while`, as LZ77 already did, and
  the PNG filter search was rewritten that way (same bytes). A 97 × 37
  README walk of 79 frames renders in about 8 s in a debug build.

### As built in step 10 (where it differs from the above)

- `SystemGlyphSource(_ font: .system | .files(SystemFontFiles) | .cascade,
  size:)`, in `TerminalUISystemFonts` (`package`, depending on
  TerminalUIRaster alone). The builtin engine's style fallback order
  (`FontStyle.faces`) and synthesis amounts (`SyntheticStyle`, a 17/80 shear
  and 1/32 em a side) became `package`, so all three engines pick faces and
  synthesize styles alike.
- CoreText: `.system` is `CTFontCreateUIFontForLanguage(.userFixedPitch)`
  (Menlo on a stock Mac). A cluster is laid out as a `CTLine` in one font and
  drawn only if every run stayed in that font: CoreText substitutes for what a
  font lacks, and that is the cascade's call, after every font the picture
  names. So a cluster is shaped — a skin tone or a flag is one glyph. Outlines
  are filled as paths in a grey context, so a synthesized style is the
  builtin engine's exactly (a stroke of 1/16 em grows each side by 1/32);
  a colour font is drawn into premultiplied sRGB. The cascade asks
  `CTFontCreateForString` beside the fixed-pitch font and refuses
  `LastResort`, whose placeholder boxes are no glyph.
- FreeType draws unhinted (`FT_LOAD_NO_HINTING`), as CoreText does, and does
  no shaping: a cluster is drawn as the builtin engine draws it (combining
  marks, below; until then it was its first scalar alone).
  `FT_Outline_EmboldenXY` also moves every point up and right by half its
  strength; the outline is translated back so bold grows evenly, as the
  builtin engine's does (without it, synthesized bold scored 0.66 against the
  builtin engine). A face of bitmap strikes alone (Noto Color Emoji) draws at
  its strike nearest above the size, shrunk by `GlyphBitmap.scaled`.
- The mirror: `CStructLayout` lays out the structs as System V and AAPCS64
  do (nested structs aligned to their widest member), and a test pins its
  offsets to `offsetof` from FreeType 2.15's headers on LP64. The self-test
  runs on every face opened until one passes in full: the face's slot must
  point back at the face and the library; `metrics.horiAdvance` and
  `advance.x` must equal `FT_Get_Advance` unscaled; the advance at 64 px must
  match `units_per_EM`; a rendered bitmap's size and placement must agree
  with its metrics. FreeType's major version must be 2.
- fontconfig: `monospace`, `monospace:weight=200`, `monospace:slant=100`; a
  styled match counts only if it is the regular face's family and has the
  trait, else the style is synthesized. The cascade matches `monospace` with
  a charset of the character. Without fontconfig the scan reads
  `/usr/share/fonts`, `/usr/local/share/fonts`, `~/.local/share/fonts` and
  `~/.fonts`, preferring DejaVu Sans Mono, Liberation Mono, Noto Sans Mono
  and other common monospaced families. The `swift:6.2` image ships
  libfreetype 2.13.2, fontconfig 2.15 and DejaVu: no new package.
- `--font system` is the plain default, not one chosen by whether stderr is
  a terminal: a script and a person get the same picture. `--font system`
  with `--font-bold` and its kin is refused (the system family brings its
  own styles), as is `--engine builtin` with `--font system`. Under `auto` a
  family goes to the system engine when any of its files has CFF outlines.
- The cascade follows the fonts named with `--font system`, and else under
  `--missing-glyph system`. When `--font` is not `system` and the cascade
  cannot load (no FreeType), the picture is drawn without it and the warning
  says why, rather than failing: `--font bundled` always works. The warning
  for what the cascade had not either says so.
- Colour: a colour glyph's pixel is a *picture* pixel (a flag in
  `BlendedPixel`'s spare top byte). `IndexedPaletteBuilder` gives pictures up
  to 32 entries by median cut (Heckbert, 1982: the box whose widest channel
  spans most is split at its pixels' median; ties by colour value), each
  shown as its box's mean, and the terminal's colours the rest; a picture
  colour equal to a terminal colour moves only the picture's pixels. A GIF
  takes one global table only when every exact and picture colour fits it as
  it is; else each frame's local table has its own 32 slots.
- The tests: the bundled font through CoreText scores an IoU of 0.996
  against the builtin engine at 15 px, 1× and 2×. Ink may reach a pixel per
  scale past its advance (JetBrains Mono Bold's & does, by its outline).

## The bundled font

`tools/fonts/JetBrainsMono/`: JetBrains Mono v2.304, Regular, Bold, Italic and
BoldItalic TTFs (about 1.1 MB), `OFL.txt`, and a README with the version,
source and each file's SHA-256, which a tool test checks. Under `tools/`, so in
no target and no product. SIL OFL 1.1 allows redistribution with software when
the notice and licence go with it and the font is not sold alone; it is not
modified; pictures drawn with it carry no obligation. NOTICE gains a
third-party section naming it; the README licence section gains one sentence
and "except where a file says otherwise"; CLAUDE.md's licence-sync rule covers
it.

What JetBrains Mono lacks and no shape can be — the Storybook Text page's
CJK and emoji — comes from bundled fallback fonts, subsets of free Noto
fonts holding only the characters the committed logs need, passed as
`--fallback-font` in every docs render.

### As built: the fallback fonts (where it differs from the above)

- `tools/fonts/Noto/`: `NotoSansSC-Subset.ttf` (中 文, 2,692 bytes) and
  `NotoEmoji-Subset.ttf` (🙂 ⭐, 2,404 bytes), each with its source's
  `OFL.txt` (`OFL-NotoSansSC.txt`, `OFL-NotoEmoji.txt`: the copyright
  lines differ, so one file would not do), and a README of sources and
  hashes that `test_bundled_font.py` checks as it checks JetBrains Mono's.
  About 5 KB of fonts, against JetBrains Mono's 1.1 MB and the 17 MB of
  Noto Sans SC alone.
- **Which fonts.** Noto Sans SC, because the text is 中文, "Chinese", and
  Simplified Chinese is the region it names; the ideographs are alike in
  every region's face. Noto Emoji, the monochrome one: the builtin engine
  draws outlines as coverage in the cell's colour, and Noto Color Emoji is
  bitmaps or COLR layers it does not read. So 🙂 and ⭐ draw in the text's
  colour as Noto Emoji's line art, not as the colour emoji a terminal
  would show; the SVG still leaves them to the browser.
- **Which sources.** Google Fonts' builds, `NotoSansSC[wght].ttf` and
  `NotoEmoji[wght].ttf` at one google/fonts commit, each pinned by
  SHA-256: variable fonts with TrueType (`glyf`) outlines. Noto CJK's own
  releases are CFF, which the builtin engine refuses. `TrueTypeFont`
  reads `glyf` and ignores `gvar`, so a variable font draws its default
  instance, and Noto Sans SC's is Thin. Each source is therefore subset
  (no layout tables, since the engine does not shape; no hinting; no
  glyph names), then instanced at `wght` 400 by fontTools' instancer,
  which renames it Regular from `STAT`. No CFF-to-quadratic conversion is
  needed.
- **`tools/scripts/subset_fonts.py`** writes them. It reads every log
  under `assets/recordings/` (and any named on its command line, for a
  recording not yet installed), takes each cluster that no shape and not
  JetBrains Mono draws, and gives it to one source: a symbol (general
  category S) to Noto Emoji if it has it, anything else to Noto Sans SC.
  So no character is in both and the order of the `--fallback-font`s
  decides nothing. fontTools is pinned to one version's pure-Python wheel
  by hash and installed in a virtualenv under `.build-fonts/` (gitignored),
  never the system Python; the fonts keep their sources' `head` timestamp.
  Two runs, the second from a fresh virtualenv, gave the same bytes.
- **Coverage without a build.** `tools/terminalui/glyph_coverage.py` reads
  a font's `cmap` as `CharacterMap` chooses its subtable, spells a cluster
  as `UnshapedCluster` does, and reads the code points `GlyphGeometry`
  draws as shapes from its source (refusing, rather than guessing, when
  `shapeScalar` tests anything else). `test_glyph_coverage.py` holds every
  committed log to it, and `record_media` checks a log before each render,
  so a recording that draws a character nothing bundled covers is refused
  naming the character, its logs and `subset_fonts.py`.
  `test_subset_fonts.py` fails when the subsets no longer hold exactly
  what the logs need. The only picture that changed is `demo.gif`.

## Driving

- `run_step(step, build_dir, env, on_stage)` moves into
  `tools/terminalui/tutorial.py`, and `check_tutorial_steps.py` becomes a thin
  caller. `record_media.py` records each preview after its stage's checks pass,
  then renders the PNG and its `@2x`. Previews may now click. Both build the
  same debug package; each step gets its own temporary HOME.
- `tools/terminalui/scenes.py`: `CHAPTER_SCENES` (each chapter tape, as
  actions with holds and live spans), `README_WALK` (pages with dwells,
  asserting each landmark's title while recording, which retires
  `test_demo_tape.py`), `README_DEBUG` (F1, F2, F3 through the socket).
- `spawn_and_connect(inherit_terminal=False)` builds the environment from
  `record_media.recording_environment`, with `TERM=xterm-256color` and
  `COLORTERM=truecolor`.
- The logs are committed under `assets/recordings/`. `record_media.py render
  [--formats …]` re-renders every picture from them without running an app,
  which is all a renderer, palette or font change needs; formats that are not
  a surface's default go to `.build-recordings/media/`. `record_media.py all`
  drives, logs and renders, always with `--font bundled --missing-glyph fail
  --palette catppuccin-mocha --font-size 15`.

### As built in step 11 (where it differs from the above)

- `run_step(step, build_dir, env, on_stage)` returns why the step failed,
  or None. It drives each run through `drive(client, run, on_stage)`: a
  stage's actions, then its checks, then `on_stage(client, index, stage)`,
  so a callback only ever sees a screen that passed. An error inside a
  stage, the callback's included, is reported as that stage's failure. The
  check now runs its apps with `inherit_terminal=False` too, so it sees
  what a recording draws; its stages and assertions are unchanged. Both
  build one debug package, `.build-tutorial/`, with warnings as errors, so
  a recording after a check builds nothing. (The chapter tapes ran a
  release build in `.build-recordings/tutorial/` until step 12 retired
  them.)
- A preview's log holds one screen: `on_stage` starts a recording at the
  preview's stage, labelled `preview`, and stops it at once (a recording
  starts on the screen as it is). The log is handed on only if every
  stage of the step then passes.
- A log's times differ from run to run, so a fresh recording is compared
  by what it draws: its pictures are rendered from it, and if every one is
  byte for byte the committed file, the committed log stays and nothing is
  written (`record_media.install`). That is what makes a second run leave
  `git status` clean; a log is rewritten only when a picture changes.
- swtui renders from an empty directory of its own, so a developer's
  `[render]` section cannot change the docs' pictures, with every setting
  given: `--font bundled --missing-glyph fail --palette catppuccin-mocha
  --font-size 15 --line-height 1.2 --padding 12 --png-colours indexed`.
- **Stills are indexed for the docs.** `--png-colours indexed` (default
  `exact`) holds a PNG's colours as a GIF's: `IndexedPaletteBuilder`'s one
  table, every solid colour and both ends of every edge exact, an edge's
  shades in up to 16 steps; when the exact colours alone overflow 256 the
  still is drawn exact. Truecolour stills of the steps were 3–22 KB at 1×
  and 5–48 KB at 2×, 1.47 MB in all with the cards; indexed they are 2–9
  KB and 4–20 KB, and the previews and cards with every `@2x` come to
  about 610 KB, against the 560 KB the vhs previews and cards (no `@2x`)
  took. A card stays truecolour RGBA when its rounded corners and the fox
  overflow the table.
- **The fox is drawn from `assets/logo.svg` itself.** The logo is filled
  shapes only (a rounded rectangle, polygons, rectangles, circles; class
  fills from a `<style>`; one `translate`), so `FlatSVG` reads exactly that
  subset with a tokenizer of its own (no XML library, which Linux's
  Foundation would need `FoundationXML` and libxml2 for) and draws each
  shape through `CoverageRasterizer` in integers: coordinates in
  thousandths of a user unit, circles and rounded corners as the quadratic
  arcs `GlyphGeometry`'s discs use. Anything outside the subset — a path,
  a stroke, another transform, a colour by name — is refused naming it,
  so a redrawn logo fails its render rather than drawing differently.
  `CardLayout` keeps ImageMagick's frame: the screen inset 36 px with
  18 px corners on a transparent canvas, the fox 48 px wide at (2, 0),
  each times the scale. A card is the screen's size plus the margin, so it
  grows with the 94 × 26 window (942 × 564 at 1×, from 832 × 532).
- Budgets (`record_media.BUDGETS`, by name and scale, checked before a
  picture is written): previews 20 KB at 1× and 40 KB `@2x`, cards 25 KB
  and 80 KB — about twice the largest today, so a regression to
  truecolour fails.
- `record_media.py render [--formats png,svg,cast,gif]`: `png` (the
  default) draws every committed picture; `svg` (the preview's screen),
  `cast` and `gif` (the whole log) go to `.build-recordings/media/`.
  `cards` draws only the cards. `--swtui PATH` renders with a given swtui
  (a Linux one in Docker), else it is built into `.build-recordings/app`.
- The previews are recorded at the check's 94 × 26, not the ~80 × 21 vhs
  fitted into 760 × 460 at its font size, so a preview is 870 × 492 and
  shows the layout the check asserts on.

### As built in step 12 (where it differs from the above)

- A scene (`tools/terminalui/scenes.py`) is a list of beats. A `Beat`
  sends its keys (the tutorial's `Press`, `Type`, `Loaded`), checks the
  screen shows and hides what the film is about — the tutorial check's
  own `verify` — and then marks it, held or live. `typing` and `presses`
  spell a tape's `Type@90ms` and `Down@300ms 3`. A beat that fails names
  itself, and the chapter's committed log and GIF stay as they were. Each
  chapter's scene runs its last code step, as its tape did, from the
  debug package the check builds (`.build-tutorial/`), at the check's 94 ×
  26, in a home directory of its own (so chapter 7 finds no saved tasks,
  where its tape deleted them by hand).
- The recording starts unlabelled, so the first beat's hold is the
  picture's start: a labelled start is a live mark, and the few
  milliseconds before the first hold would round to 0 or 40 ms.
- **The loads are held too, turn by turn.** Chapters 6 and 7 open on a
  four-second load whose spinner turns every 100 ms. Played live, its
  frames land a quantum apart from run to run (Risk 11), and the GIF would
  change on every recording. A `Spin` waits for the spinner to come round
  to its first glyph — from the glyph before it, so it never starts on one
  about to turn — then holds each of 25 screens it draws for 100 ms,
  checking after each mark that the glyph had not moved on (`SpinMissed`).
  Polled every 10 ms against a 100 ms turn, a miss is rare;
  `record_media.record_scene` then plays the scene again, up to three
  times, since the held film is the same on any try. So every chapter
  records the same bytes twice, and a second `gifs` run leaves git clean.
- The films are 9–35 KB (vhs's were 31–105 KB) and recorded in about ten
  seconds together; `BUDGETS` holds each to the design's 150 KB.
- `render --formats svg` draws a scene's log as an animated SVG, as it
  has no `preview` mark (`extra_arguments`).

### As built in step 13, the README and Pages part (where it differs from the above)

- `README_WALK` goes to each landmark by its title, not by counted
  presses: a `Visit` presses Down until `storybook_page_title()` reads
  its page, holding each page it passes for its brisk step and the page
  for its dwell. The tape's counts drifted whenever a page was added
  before a landmark, which `test_demo_tape.py` caught by replaying them
  over `PageID`'s order; now a new page lengthens the walk by one brisk
  step, and a landmark renamed or gone fails the recording, naming it.
  `tools/terminalui/storybook.py`, which read that order, went with the
  test. The dwells are the tape's, its `@250ms` added to each landing.
- `README_DEBUG` presses F1, F2, then F2 and F3 through the socket and
  checks each tool's heading. The second F2 turns the panel to its frame
  timeline rather than closing it, as it did under vhs. Every beat is
  live: the stats are the point. The walk's last page, the Morse ticker,
  is live too; every other page is held.
- Both run from debug builds in `.build-recordings/app` (the socket is
  debug-only; the README was a release build under vhs) at 97 × 37, the
  window the smoke suite holds every Storybook page to, now
  `scenes.README_COLUMNS`/`README_ROWS`. A picture is 897 × 690, from
  vhs's 1020 × 700.
- **Two Storybook glyphs became shapes, and four were boxes.** The walk
  passes pages drawing ◼ (U+25FC, the ZStack's layers) and ◢ (U+25E2),
  which the bundled font lacks; `GlyphGeometry` now draws them as it
  draws ■ and ▲. The Text page's 中, 文, 🙂 and ⭐ are text no bundled
  font had and no shape can be. They showed for a quarter of a second, as
  hollow boxes: `Picture.boxes` named them for `demo.gif`, which alone
  rendered with `--missing-glyph box`, and `record_media` read swtui's
  warning and refused any other glyph drawn as a box. The SVG leaves them
  to the browser's fonts. The system engine could not draw them without
  giving up identical bytes across systems; the bundled fallback fonts
  (see "The bundled font") now do, and the exception is gone.
- Sizes: `demo.gif` 1.6 MB (vhs: 3.3 MB), `debug.gif` 0.3 MB (0.94 MB),
  `demo.svg` 1.1 MB; `BUDGETS` holds them to the design's 2.0, 0.8 and 2
  MB. No split was needed.
- The landing shows `<img src="demo.svg">`; `docs.yml` copies both
  `demo.svg` and `demo.gif` into the site, so going back to the GIF is that
  one `src`, as a comment beside it says.
- The live spans make a fresh `readme` recording differ from the last by
  a quantum here and there (Risk 11), and the debug tour's numbers differ
  on every run, so `readme` rewrites its logs and pictures each time it
  runs, unlike `gifs`. `render` from the committed logs is byte-exact.
- `check_vhs_compat.py` checked that vhs's xterm.js drew each Storybook
  page as the framework did. A picture is now drawn from the framework's
  own frames, and step 1's byte replay checks what reaches a terminal, so
  it went with its test and the README tapes. No ImageMagick code was
  left: step 11 had already removed it.

### As built in step 13, the films (where it differs from the above)

The four films — `assets/maps.gif`, `assets/maps-3d.gif`, `assets/3d.gif`
and `assets/canvas.gif`, each copied into the catalog that shows it — were
the last pictures vhs and ffmpeg made; with them gone, nothing the
repository records needs vhs, ffmpeg or ImageMagick, and `run_vhs` went
with them. `tools/terminalui/films.py` holds them (`scenes.py` holds the
chapter GIFs and the README): a `Film` is an app, its window, its
environment, a setup that brings it to its first screen, and a driver.
`record_media.py maps` and `showcase` build the apps' debug builds into
`.build-recordings/app`, record each film into
`assets/recordings/<film>.tuirec` and render it with `--format gif` at
`--font-size 13`, the vhs films' text size, through `Picture` and
`install`, so `record_media.py render` draws them again with the rest.
The release builds the films used are gone.

- **The Showcase is stepped, not played.** Its chapters are a function of
  their own clock, so the driver pauses a chapter, starts it again at its
  first frame, and steps it with `.` (new: `.` and `,` step a frame while
  paused) holding each frame for one frame of the film. Every frame is the
  one the timeline names at its moment, `Double(k) × interval`, however
  long a debug build takes to draw it (the 3D chapter's torus draws at
  about 19 frames a second in debug, short of its 20), and two recordings
  render to the same bytes. The Canvas chapter's clock reads the wall
  clock, so `TERMINALUI_SHOWCASE_CLOCK` pins it (10:08:30, read with
  `TZ=UTC`). The pace variable the vhs tapes slowed the app with stays, as
  a way to watch the motion, and no recording uses it.
- **Frame rates are the size budget.** The 3D chapter changes nearly every
  pixel on every frame in up to 1,200 colours, so the GIF writer gives each
  frame a local table and maps the rest to their nearest in Oklab (Risk
  5): the torus's shading and the terrain's fog keep their gradations by
  eye. At the Showcase's own 20 frames a second the film came to 4.3 MB,
  at 16.7 to 3.7 MB and at 12.5 to 2.8 MB, the vhs film's 2.7 MB; most of
  the excess is in fades, where every pixel changes, which ffmpeg's one
  palette for the whole film had quantised into repeated frames — the
  terrain's fade-out did not show in it at all. The vhs film's frames,
  sixteen a second, changed the picture 13.3 times a second, unevenly; the
  Canvas film's twenty, 15.6. So `TERMINALUI_SHOWCASE_FRAME_RATE` (new)
  draws the 3D chapter at 12.5 and the Canvas chapter at 16.7, evenly.
- **A map is held, then live.** The Maps example moves its camera at once
  and loads tiles in their own time, so the driver presses a key, waits
  until nothing is loading or connecting and the screen is the same twice
  running, and holds it for what the tape slept: a held screen is the
  settled one, never a debug build's slower loading. A turn of the map and
  the demo drive play on the wall clock and are recorded live, `.script`
  clock, 40 ms quantum for the flat film and 100 ms (the vhs film's ten a
  second) for the 3D one; a debug build drew the flat drive at 58 frames a
  second and the 3D one at 17, above both. A live span lasts until the
  next mark, so the driver ends one with a hold of nothing before it waits
  for the map to settle, and the wait is not filmed. The place card's
  "open now" reads the wall clock, so `TERMINALUI_MAPS_CLOCK` pins it.
- **A film with live spans is kept by its held screens.** Its live spans
  differ from run to run, so its GIF does: `install` takes a `same` test,
  and for these films it is `same_held_screens` — every mark with a hold
  over nothing, by name and hold, drawn from both logs as an SVG still and
  compared byte for byte. When they agree the committed log stays and its
  GIF is drawn from it, so a second run leaves `git status` clean; a change
  only a live span would show needs its log removed to be re-recorded.
- **Debug and release draw the same** (Risk 12): the Showcase's release
  and debug builds, paused at the same frames and repainted whole, sent
  the terminal the same bytes.
- The navigation banner's ↰ ↱ ↶ ↺ ↻ are not in JetBrains Mono, so a drive
  refused to render under `--missing-glyph fail`; they are `GlyphGeometry`
  shapes now, their arcs as fixed integer points (no sine at run time, so
  the same pixels everywhere).
- The logs are large beside the tutorial's: about 4.8 MB for the 3D
  chapter and 1.1 MB for Canvas (every frame's changed rows, each cell's
  colours), 2–3 MB for each map. Git keeps them compressed, at about a
  fifth, and rewrites them only when a film changes.

## Tests

- Byte-exact on macOS and Linux (CI runs both): CRC-32/Adler-32 vectors;
  deflate round-trips through `Inflate` and goldens; PNG goldens (RGB, RGBA,
  indexed); LZW at the 4096 reset; GIF goldens (deltas, transparency, local
  tables, loop, centiseconds); TrueType parsing of the bundled files;
  rasterizer coverage on synthetic shapes (a half-pixel edge is exactly 128);
  shapes-only raster fixtures at scale 1 and 2; bundled-font text fixtures to
  PNG and GIF; SVG and cast goldens; `.tuirec` round trips; clock and palette.
- Independent oracles in Python: `zlib.decompress` on our IDAT, and a small GIF
  decoder in the test.
- System engines are tested by property, not bytes: ink within its cell, a
  consistent baseline, IoU ≥ 0.85 against the builtin engine over ASCII with
  the bundled font, the ABI self-test; CI sets `TUI_REQUIRE_FREETYPE=1` on
  Linux so a missing library fails rather than skips.
- `FrameRecorderTests`; `test_record_cli.py`; smoke cases "a recording of a
  page is the page" (one log rendered to all four formats, each checked) and
  "record from launch"; the byte-replay case from step 1.

## Steps

| # | Step | Depends on | Done when |
|---|---|---|---|
| 1 | The byte-replay check (`vt.py`, a smoke case on every page) and wide and zero-width characters written to the terminal correctly | — | in progress separately |
| 2 | `.tuirec` log, `FrameRecorder`, `[record]` from launch, `swtui record dump` | — | a session dumps as text; no recorder symbols in release; API, docs and TSan gates green |
| 3 | Socket verbs, `swtui record start/mark/stop/status`, `recording.py`, `inherit_terminal=False`, `test_record_cli.py` | 2 | a mark is answered after earlier input is drawn (by frame number) |
| 4 | `TerminalUIRecording` base: reader, clock, palette, `CellMetrics`, `CastEncoder`, `--format cast` | 2 | cast goldens byte-exact on both systems; plays in asciinema; replays through `vt.py` to the final cells |
| 5 | `GlyphGeometry`, the glyph coverage list, the SVG still renderer | 4 | SVG goldens; shapes not text; borders join at 1× and 2× in Safari, Chrome, Firefox |
| 6 | Animated SVG, starting with a Pages/DocC spike; dedupe; `--svg-embed-font` | 5 | animates on Pages; same bytes on re-render; `demo.svg` ≤ 2 MB |
| 7 | `TerminalUIRaster` encoders: CRC-32, Adler-32, deflate, PNG, LZW, GIF | — | goldens byte-exact on both systems; Python oracles; round trip through `Inflate` |
| 8 | Builtin TrueType parser and rasterizer; JetBrains Mono bundled with licence and hashes; NOTICE, README, CLAUDE.md | 7 | all four files parse; exact coverage tests; hashes checked; licence notices in place |
| 9 | Raster composer: PNG stills, GIF animation, palette builder, render flags and `[render]` | 4, 5, 7, 8 | raster goldens byte-identical on both systems; the README walk GIF within budget; four-format smoke case |
| 10 | `TerminalUISystemFonts`: CoreText; FreeType and fontconfig via `dlopen`; `--font system` the default | 9 | property tests on both systems; the stated error without libfreetype; no new packages to build on `swift:6.2` — built |
| 11 | Tutorial previews and cards from the shared driver; logs committed; `record_media.py render` | 3, 9 | built: tutorial check unchanged; previews written only after their stages pass; same files rendered on Linux and macOS; a second run leaves git clean |
| 12 | Chapter intro GIFs from `CHAPTER_SCENES` | 9, 11 | built: seven GIFs of 9–35 KB; every chapter, the loading ones too, re-records with no diff; the tapes, their release build and `record_gif` gone |
| 13 | README GIFs and the Pages SVG; vhs retired (`check_vhs_compat.py`, its test, `test_demo_tape.py`, the tapes, the vhs and ImageMagick code) | 1, 6, 9 | built: `gifs`, `readme`, `maps` and `showcase` run with no vhs, ffmpeg or ImageMagick, and their pictures render to the same bytes in Linux Docker; `check_vhs_compat.py`, its test, `test_demo_tape.py`, every tape and `run_vhs` gone |
| 14 | Bundled fallback fonts: Noto subsets, `subset_fonts.py`, the coverage check; `Picture.boxes` gone | 13 | built: every picture renders with `--missing-glyph fail`; same subset bytes on a second run; `render` gives the same bytes on Linux |

Steps 7 and 8 run beside 2–6; 9 onward need both. Step 10 is off the docs path
and can land any time after 9. With step 13 built, no picture uses the vhs
pipeline.

## Risks

1. FreeType's struct prefixes are mirrored without headers: only long-stable
   public fields of soname 6, behind a self-test, and only on the
   `--font system` path, which the docs never take.
2. Minimal Linux images without libfreetype or fontconfig: a clear error, a
   directory scan, and the bundled font always works.
3. The builtin rasterizer has no hinting, so 1× text is a little softer than
   CoreText's; stills ship `@2x`; judged by eye in step 9. About 1,000 lines
   to maintain, and the price of byte-identical output.
4. Byte identity holds only for the builtin engine: FreeType's version varies
   by distribution.
5. GIF colour limits on gradient-heavy pages: local tables, then nearest in
   Oklab with a warning; PNG and SVG stay exact.
6. Browser delay clamping: short frames merged, quantum ≥ 20 ms.
7. Repository size: about 1.1 MB of font (and 5 KB of fallback subsets) plus
   logs; budgets enforced.
8. Licence notices must stay in sync with the font (hash-pinned).
9. SVG on Pages and DocC: settled by the step 6 spike; the fallback is the last
   frame, and Pages can return to the GIF. Spike: headless Chrome, driven in
   real time over CDP, played the step-end groups as a file and in an `<img>`,
   looping, and showed the last frame under reduced motion; in a DocC
   `@Image` the SVG drew but mostly stayed on its first frame where a GIF
   animated, so DocC keeps PNG and GIF and the SVG serves the plain Pages
   landing.
10. The recorder shows what the framework meant to draw; step 1's byte replay
    checks what reached the terminal, on every page, in CI.
11. Timer-driven segments vary by one quantum; the debug overlay's live numbers
    differ on every run; goldens use synthetic logs.
12. Recorder overhead (buffered writes, a bool when idle), debug versus release
    appearance (compare a step's first frame once), path safety, the API gates,
    and three non-product targets that must stay so.
