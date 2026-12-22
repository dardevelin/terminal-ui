# Changelog

All notable changes to TerminalUI are documented here. Format based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versioning follows
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [2.16.0] — 2026-12-22 — A finer grain

Pictures and scenes are drawn in the finest characters the terminal has:
octants or sextants where it draws them, and ASCII matched by shape where it
has no colour. Lines break where a reader would break them.

### Added

- **`.colorCycle(through:)`** moves colours through a view while what it draws
  stays where it is: a label that shimmers while work goes on, or, given a
  colour to replace, one part of a view that glows. No body runs as they
  move, and an app whose cycles are paused or not on screen stays idle.
- **Pictures in octants and sextants.** A 3D scene's image, and an image drawn
  by `ImageRenderingPipeline`, use the finest block characters the terminal is
  known to draw: octants (eight parts a cell) in kitty 0.40, Ghostty 1.1.1,
  foot 1.20, VTE 0.78 (GNOME Terminal) and WezTerm's nightlies, sextants (six)
  in earlier versions of these and in Rio, and half blocks elsewhere. A
  terminal whose variables name no version, as kitty's and foot's do not, or
  none over SSH, is asked for it (XTVERSION) as the app starts.
  `TerminalCapabilities.blockMosaic` says which blocks were chosen;
  `TERMINALUI_BLOCKS=octants`, `sextants` or `halves` overrides it, and
  `.environment(\.blockMosaic, …)` sets it for a subtree. `MosaicRenderer`
  draws an image in the blocks it is given.
- **`ShadingStyle.ascii`** draws a 3D scene in the ASCII characters shaped
  most like it: each cell's is the one whose ink lies as the cell's light
  does, in how much there is and where, so an edge is drawn along itself.
- **`ASCIIRenderer`** draws an image in characters alone, with no colour, over
  a dark or a light ground, each character chosen by its shape as
  `ShadingStyle.ascii` chooses it. Every `ImageRenderingPipeline` holds one,
  so under `NO_COLOR` an image is a picture rather than the text `[image]`;
  `ImageRenderingPipeline()` alone now draws half blocks and characters.

### Changed

- **A text is read once, not every frame.** Its characters, their widths and
  where its lines may break are kept with the view, as are its rows at the
  widths it was last laid out at. A frame that did not change a text draws
  it from those, where measuring and drawing each wrapped it anew, and a
  resize only adds up widths.
- **`CharacterRamp.standard` and `.detailed` are in the order of their ink**,
  counted in JetBrains Mono: `:` was drawn as darker than `-`, and thirty-two
  of the detailed ramp's steps went down. A cell's character is chosen by its
  ink, not its place in the ramp, so a ramp of ASCII and block shades may be
  given in any order.

### Fixed

- **A line breaks where a reader would break it.** `Text`, `TextArea` and
  `PromptInput` broke only at whitespace, and cut anything longer wherever
  the row ended. Within a word they now follow the Unicode Line Breaking
  Algorithm (UAX #14, Unicode 17), checked against all of Unicode's own
  test cases: after a hyphen, a dash or a path's slash, between two
  ideographs, never before a closing mark such as `。`, and never beside a
  no-break space or inside a number. Chinese or Japanese after a Latin word
  fills its row instead of leaving it short. A zero-width space is a break,
  and in `Text` a soft hyphen shows only where the row breaks at it. An
  option's dashes stay with it (`--filter`), and a path's first slash.
- **Character and dithered braille shading is as bright as it can be, and
  even.** Both darkened a cell twice, once by how much ink it had and again
  by the ink's colour. Density now carries the shade, and the colour makes
  that much ink add up to it. Over a dark ground a drawing gives off about
  twice the light it did, and distant hills no longer drop out.
- **Dithered braille shades in 65 levels, not nine.** Its pattern repeated in
  every cell; it now runs across four.
- **Images are averaged as light, and transparency is kept.** Shrinking an
  image averaged sRGB's numbers, which darkens detail, and let a transparent
  pixel's hidden colour into its neighbours'; `HalfBlockRenderer` drew
  transparent pixels as opaque. What lies beneath a transparent part now shows
  through it.

## [2.15.0] — 2026-12-22 — What it is given, it survives

A minor release over 2.14.0, from a review of the whole repository: some
thirty defects fixed, with tests that hold them fixed. A change to a view,
its state or its environment always reaches the screen; focus and `.disabled()` agree about every control; text, charts, Markdown
and maps take whatever an app, a file or a server hands them; and the
terminal is restored however an app ends. The API gains two settings for
maps and loses nothing. Two behaviours to know of: a map region across the
antimeridian has an `east` past 180, and on Linux `URLSessionTransport` no
longer asks a delegate of the session it is given.

### Added

- **`URLSessionTransport.init(session:maximumResponseSize:)`**, and the
  `defaultMaximumResponseSize` it otherwise keeps to: 64 MiB.
- **`NavigationConfiguration.passAmbiguity`:** how alike two passes of a
  route must be, in metres, for a fix to be taken for the earlier.

### Fixed

- **A view that changes is drawn as it now is.** An update kept part of the
  old view, and nothing said so. A stack kept its first `spacing` and
  `alignment`, and a scroll view under a body or a modifier its first axes. A
  changed `.padding`, `.frame`, `.border(edges:)` or `.fixedSize`, and an
  environment value text is laid out by (`.lineLimit`, `.wrap`), kept the
  size measured before, so a row that grew was cut off. A `BufferView` never
  showed another buffer, and a `SplitView` collapsed to one pane went on
  drawing both. A node that cannot become what the new view says is now built
  again, wherever it sits.
- **Content over or behind a view is built once.** Every update built an
  `.overlay`, `.backgroundView` or presented `.modal` a second time and threw
  the copy away, so its `onAppear` ran again and its `.task` started again,
  with nothing to cancel it.
- **`.disabled()` reaches every control, and focus stays off disabled ones.**
  A custom control whose own inputs had not changed kept taking keys and
  clicks after it was disabled, and stayed dead after it was enabled again.
  The first focus, a click and the arrows could land on a disabled control;
  they now pass it, as Tab does. A control disabled while it holds focus
  keeps its place, and takes no keys, until the user moves on.
- **A focusable that appears later is in the `.focusScope` around it.** It
  belonged to none, so arrows could not reach it from inside the scope.
- **A paste stays in the dialog that has the keyboard**, as keys do, instead
  of reaching an `.onPaste` in the view behind it.
- **One view value in two places has state of its own in each**, as in
  SwiftUI. `let row = Row()` put twice in a stack kept one location for its
  `@TerminalState`, `@TerminalFocusState` and `@TerminalEnvironment`, so
  pressing the first changed the second.
- **State read in a `GeometryReader` or `WidthReader` closure is watched**,
  and so is a `SplitState`'s `root` wherever the `SplitView` is. A change to
  either drew nothing until something else did.
- **Whole frames reach a terminal that another program made non-blocking.**
  `O_NONBLOCK` belongs to the open terminal, which every program on it
  shares; with it set, a large frame lost what did not fit in the terminal's
  buffer, and nothing sent it again.
- **A child process an app starts can be stopped.** One started from the
  main thread inherited SIGINT, SIGTERM, SIGHUP and SIGWINCH blocked.
- **A stack overflow leaves the terminal restored**, as other crashes do. Its
  handler had only the stack that had run out.
- **The terminal is restored once.** The exit hook left the alternate screen
  again after `willTerminate` had printed, which moves a terminal's cursor
  back over the text.
- **`swtui ctl` and `swtui record` refuse a target they cannot read.**
  `swtui ctl quit --pid 12x`, or `--pid` with nothing after it, dropped the
  flag and quit the one app running. A `--pid`, `--socket` or `--dir` without
  a usable value is now a usage error that exits 2 and reaches no app, and so
  is a stray argument to a command that takes none. `--pid=N` is read too.
- **`swtui ctl` exits 1 when the app refuses a command or hangs up without a
  reply,** as its documentation said; it exited 0. The reply is still printed
  as it came.
- **`swtui enable`, `disable`, `set` and `bind` change one key of
  `.terminalui/terminalui.toml` and leave every other byte as it was.** They
  read what they understood of the file and wrote that back, so comments,
  lists such as `[render]`'s `fallback_fonts` and the order of the file were
  lost, and `set frame_limit 0` dropped every section swtui does not know.
  A string holding a quote or a backslash is now escaped. A write that fails,
  a file that is not UTF-8 and a key whose own line cannot be read are errors
  that leave the file alone, where each printed success, and a linked file is
  changed where it is kept rather than replaced.
- **Settings and keymap files with CRLF line endings are read.** The whole
  file read as one line, so its settings were ignored, and the next
  `swtui enable` wrote over them. A byte order mark at the start is read past.
- **Keys under a header the settings parser cannot read, such as
  `[tool.other]`, are no longer taken for the section above it.**
- **`swtui`'s help names `png` and `gif` among the formats
  `record render` writes.**
- **The project's own checks no longer pass what they did not check.** The
  colour check skipped a whole line that began with a `case` pattern, so
  `case .failed: return .red` went by; `verify.py` skipped a turn whose only
  sources were in a new folder; the API check passed when the digester failed
  on one module and compared the rest; and `check_tutorial_steps.py --only`
  with a name no step has, or a script with no cases, reported 0/0 and
  success. CI's workflows now state that their token only reads, and in the
  documentation workflow only the deploying job may write.
- **A `TextArea` whose text the app replaced no longer crashes on its old
  selection.** A selection over several rows, kept in the state while the
  app cleared the text or loaded a shorter file, made the next key or paste
  that replaced it index past the last line. The cursor and the selection
  are now both brought into the text wherever they are read against it:
  drawing, keys, paste, undo and redo. What is left of a selection is still
  selected, and a position below the last line is the end of the text.
- **A `PromptInput` draws a paste marker only over the paste it stands
  for.** An app that cleared or shortened the text while the prompt's state
  held a marker crashed the next frame, and one that put other text there
  had it hidden behind the old marker. A marker whose paste the text no
  longer holds is not drawn, and the next key or paste drops it from the
  state. History keeps the submitted text trimmed, as before, and now moves
  its markers with it: recalling a prompt that began with spaces drew the
  marker over the wrong characters, and one whose paste ended in a newline
  could crash. A paste trimmed away whole leaves no marker.
- **A chart draws values off its scale instead of crashing on them.** A
  negative bar in a `BarChart`, a NaN or infinite sample in a `Sparkline`
  and a value below a `HeatMap`'s pinned minimum each stopped the app. All
  three now keep one rule: a value past an end of the scale, infinity
  included, is drawn at that end, and NaN is not drawn — a bar with no
  length, a gap in the line, a blank cell. Neither NaN nor infinity
  stretches a scale taken from the data. So a bar past `maxValue` fills its
  column rather than running over its value, a sparkline past a pinned
  `min:` or `max:` follows the edge rather than leaving the chart, a lone
  sample is a dot, and a negative value past a thousand is shortened as a
  positive one is. A `BrailleCanvas` curve with a coordinate that is not a
  finite number draws nothing, and one that runs far off the canvas no
  longer crashes. A `Slider`, `Stepper` or `Gauge` writes a value too large
  for an `Int`.
- **Markdown keeps every character of a list indented with tabs.** An
  item's indent is counted in columns, a tab as four, and was then cut from
  the line in characters, so `- a`, `⇥- b`, `⇥continued` lost the c of
  "continued" and `⇥- b` alone lost its text. A source indented with tabs
  now parses as the same one indented with four spaces each. A code fence's
  own indent is taken from the lines it holds, as CommonMark has it.
- **A line that starts with a very long number is text, not a crash.** An
  ordered list marker has at most nine digits, as in CommonMark, so
  `9223372036854775807. x` is a paragraph. `MarkdownView(blocks:)` also
  draws a list an app starts at the last integer, or at a negative number.
- **Text with CRLF line endings is edited, numbered and compared by the
  lines it is drawn in.** `TextArea`, `PromptInput`, `CodeView` and
  `DiffEngine` took a CRLF text for one long line while it drew as several,
  so the caret moved through the wrong rows, `CodeView` numbered one line
  and a diff marked everything changed. An edit now leaves every line
  ending it does not touch as it is, in a file that mixes them too, and a
  line break typed, pasted or yanked takes the ending of the text's first,
  LF when it has none. A diff leaves the endings out: two texts that differ
  only in them have no changed lines.
- **`HunkDiffView` keeps its cursor in view.** Its window is counted in
  rows and its cursor in lines, and the two were compared as they stood, so
  the cursor went below the window by a row for each `@@` header above it.
  A hunk's first line now brings its header with it, the diff's first
  header included, which scrolling back up did not show. A diff that shrank
  while scrolled shows its last lines, the cursor on the last, where it said
  "(no hunks)".
- **ß, å, ø, ç, £ and § can be typed on the keyboards that have them.** They
  are also what Terminal.app sends for Option+S, A, O, C, 3 and 6, and were
  read as those chords, which a text field does not type. A binding on the
  chord still takes it; a chord nothing takes is now the letter it came as.
- **A `Spinner` or `MorseTicker` counting below zero, and a `BrailleCanvas`
  curve of no steps, no longer crash,** and text with CRLF line endings
  measures as wide as its widest line rather than all of them together.
- **`swtui set` refuses a value the setting cannot take,** such as
  `frame_limit abc`, which it wrote and the app then read as the default.
  `trace.frame_limit 0` removes the limit, as `frame_limit 0` does.
- **A map's opening hours survive any span, and a clock change.**
  `OpeningHours("26:00-01:00")`, whose end is before its start even a day
  on, ended the app; such hours are now ones it does not read. On the day a
  clock goes forward or back, `OpeningHours.status(at:in:)` was an hour off
  after the change, taking the minutes since midnight for the clock's: a
  shop open 09:00-18:00 read as open until 19:00. It now reads the clock.
- **A number in a tile, a route or a position no longer ends the app.** A
  vector tile whose `rank` was a NaN, an infinity or too large for an `Int`
  trapped as the tile was made ready; such a name is now unranked.
  `NavigationWording.duration(_:)` trapped on a duration a router's JSON can
  hold (`1e300`), and gives a dash. An NMEA time such as `08181e99`, or an
  `inf` speed, was read as given, and saving a track of it as GPX trapped;
  the first is now no time, the second no speed, and GPX leaves out a time
  outside the years four digits write.
- **A GPX file of deeply nested elements is refused, not a crash.** Reading
  one recursed an element at a time and ran off the end of the stack.
  `GPXDocument` now throws past 256 elements inside one another; GPX goes six
  deep.
- **What a tile server sends has a bound.** A gzipped vector tile was inflated
  however much it held — 97 KB of one can be 100 MB — a picture tile could
  claim 64 megapixels, and a response's body had no limit. A vector tile may
  now be 16 MiB inflated, a picture or terrain tile 2048 × 2048 pixels, a
  street photo 32 megapixels, and `URLSessionTransport` stops reading a body
  at 64 MiB, or at the new `init(session:maximumResponseSize:)`'s limit.
  Each is several times the largest real one.
- **A round trip no longer arrives before it begins.** Navigation matched
  a fix to the nearest point of the whole route, so on one that ends where
  it starts the first fix could be the destination, and arriving is final;
  on a street gone out and back along, a walker's fix could jump to the way
  back. Where a fix fits more than one pass of the route, within the new
  `NavigationConfiguration.passAmbiguity` (25 m), `NavigationSession` takes
  the first the traveller has not left behind. A start midway, a gap in the
  fixes and a reroute find their place as before, and a trusted course still
  tells the two directions of a street apart. A step on a street gone along
  twice is found on its own pass too.
- **A map across the antimeridian knows what it shows.** `MapCamera`'s
  `visibleRegion(in:)` gave the rest of the world for a view of Fiji, so a
  search preferred the wrong half and a download counted a world of tiles. A
  `GeoRect` can now cross it, its `east` running past 180 (170 to 190 is
  170° E to 170° W): `contains`, `intersects`, `center`, `TileID.covering`
  and `MapCamera.fitting` follow it round, and `union` and
  `init(covering:)` take the shorter way. A box short of the antimeridian
  is as it was. An app that reads `east` as a longitude of its own should
  use `northEast`, which stays within ±180.
- **Turning in street view no longer loses the photo.** `turn(by:)` while a
  photo loaded, or while a look searched, cancelled it and left
  `StreetViewModel.status` at `.loadingPhoto` or `.searching` for good. It
  now asks only for the images either side again. Those are shown as they
  come rather than after the photo, so a photo that fails can be stepped
  past.
- **A Plus Code can be searched for with Nominatim.** The `+` in one was sent
  as it is, which a server reads as a space.
- **A route or a replayed track that crosses the antimeridian goes the short
  way,** as does the camera following it, not round the world.
- **A street that reaches far past its tile no longer holds the map up.** Its
  name was offered at every interval of a length only the tile's bytes
  bound; it is now named once, where it is seen.

## [2.14.0] — 2026-12-15 — The framework records itself

A minor release over 2.13.0, and a release of the project's own tooling:
the framework's API is unchanged, and an app written for 2.13 builds and
behaves as it did. Every picture the documentation and README show — the
tutorial's previews, cards and chapter films, the README's walk and debug
tour, the Pages landing, and the Maps and Showcase films — is now recorded
by the framework from the frames it drew, driven over the app's socket by
the same code that checks the tutorial, and drawn by `swtui record render`
from logs committed beside it, byte for byte the same on macOS and Linux.
vhs, ffmpeg and ImageMagick are no longer needed for any of them. `swtui`
draws raster text in the system's font by default, CoreText on macOS and
FreeType on Linux, with emoji in colour; the docs keep the bundled
JetBrains Mono, now with small Noto subsets for the CJK and emoji they show.

### Added

- **The tutorial's previews and chapter cards are recorded by the framework
  itself.** `record_media.py previews` drives each code step with the
  driver the tutorial check uses (`run_step` in
  `tools/terminalui/tutorial.py`), and records the preview's screen over the
  app's socket once its stage has passed its checks. A step whose stages do
  not all pass leaves its pictures as they were. The logs are committed
  under `assets/recordings/`, and `record_media.py render` draws every
  preview, its `@2x` and every card from them without running an app, the
  same bytes on macOS and Linux. Neither vhs nor ImageMagick is needed for
  these pictures any more; a step recorded again whose pictures come out
  the same leaves its log alone, so recording twice changes nothing. The
  previews show the 94 × 26 window the check drives, in the bundled
  JetBrains Mono, and the pages gain `@2x` versions at about the size the
  old previews and cards took together.
- **The tutorial's chapter films are recorded by the framework too.** Each
  chapter's intro GIF is a scene in `tools/terminalui/scenes.py`: the
  chapter's last code step driven beat by beat, each screen checked against
  the story it tells and shown for the time its vhs tape gave it, then
  drawn by `swtui record render --format gif` from a log committed beside
  the previews'. `record_media.py gifs` needs nothing installed, records
  all seven in seconds, and a second run changes nothing — the loading
  chapters too, whose spinner is followed turn by turn. The GIFs come to
  9–35 KB, from 31–105 KB, and the chapter tapes are gone.
- **The README's films and the Pages landing are recorded by the framework.**
  `record_media.py readme` plays two scenes against debug builds over their
  sockets: the walk through the Storybook sidebar, which goes to each
  landmark by its title and checks it, and the debug tools opening in the
  Demo app. They are drawn as `assets/demo.gif` and `assets/debug.gif`,
  about half and a third of vhs's bytes, and the walk as `assets/demo.svg`,
  the animated SVG the Pages landing now shows (the GIF is one `src`
  away). vhs and its page-by-page compatibility check are no longer needed
  for them. The recording renderer draws ◼ and ◢ as shapes, as it draws ■
  and ▲.
- **The docs' pictures draw CJK and emoji from bundled fallback fonts.**
  The README's walk passes the Storybook Text page, whose 中, 文, 🙂 and ⭐
  JetBrains Mono lacks; they were hollow boxes in `assets/demo.gif`, the one
  picture allowed them. `tools/fonts/Noto/` now holds subsets of Noto Sans
  SC and the monochrome Noto Emoji, about 5 KB together and under the SIL
  Open Font License like JetBrains Mono, and every docs render names them
  with `--fallback-font`. Every picture renders with `--missing-glyph
  fail`, the same bytes on macOS and Linux. `tools/scripts/subset_fonts.py`
  writes the subsets from pinned sources, with a pinned fontTools in a
  virtualenv of its own, holding exactly the characters the committed
  recordings draw that no bundled font has and no shape draws. A recording
  that draws a new one is refused before it is drawn, naming the character
  and the script; the tool tests check the same without a build. This is
  developer tooling: no product contains the fonts.
- **`swtui record render --card` frames a still as a tutorial chapter's
  card.** The screen's corners are rounded, it is inset on a transparent
  canvas, and `--logo assets/logo.svg` puts the fox in its corner. The
  logo is drawn from its SVG by the framework's own rasterizer, which reads
  the filled rectangles, circles and polygons the logo is made of and
  refuses anything else by name.
- **`swtui record render --png-colours indexed` holds a still's colours in
  one table, as a GIF's.** Every solid colour and both ends of every
  anti-aliased edge stay exact, and the edge's shades take up to 16 steps:
  a screen of text comes to about a third of its truecolour bytes. `exact`
  stays the default, and `png_colours` sets it in `[render]`.
- **The Maps and Showcase films are recorded by the framework too.**
  `record_media.py maps` and `record_media.py showcase` drive the examples
  over their control sockets (`tools/terminalui/films.py`), keep each log
  under `assets/recordings/`, and render `assets/maps.gif`, `maps-3d.gif`,
  `3d.gif` and `canvas.gif` and their copies in the documentation with
  `swtui record render --format gif`, and `record_media.py render` draws
  them again from the logs. They were the last pictures vhs and ffmpeg
  made: no picture now needs vhs, ffmpeg or ImageMagick. The
  Showcase is stepped a frame at a time, so every frame of a chapter is
  the one its timeline names, however slowly a debug build draws: the 3D
  chapter plays at 12.5 frames a second and the Canvas chapter at 16.7,
  evenly, where the vhs films changed their picture 13 and 16 times a
  second unevenly, and the 3D chapter's fade-out, which the old film's one
  palette had flattened, now shows. A Maps film holds each screen once the
  map has settled and plays its turns and drives live, as recorded.
- **The Showcase steps a frame at a time and draws at a chosen rate.**
  While paused, `.` and `,` step a frame forward and back (pausing first
  if it plays); `TERMINALUI_SHOWCASE_FRAME_RATE` sets the frames a second
  of the programme it draws, and `TERMINALUI_SHOWCASE_CLOCK` pins the time
  the Canvas chapter's clock shows at the start, as an ISO 8601 instant.
- **The Maps example can pin the moment its place cards read opening hours
  at.** `TERMINALUI_MAPS_CLOCK`, an ISO 8601 instant, so a recording made
  again says the same of whether a place is open.
- **`swtui record render` draws PNG and GIF text in the system's font.**
  Raster pictures now default to `--font system`: the user's fixed-pitch
  font through CoreText on macOS, and on Linux fontconfig's monospaced font
  through FreeType. Both libraries are loaded at run time, so building the
  package needs neither, and the `swift:6.2` image has both. `--engine
  system` draws any font file with the system's engine, and `--engine
  auto` sends OpenType (CFF) files to it. A glyph no font given has is
  looked up in the system's font cascade before it is drawn as a box
  (`--missing-glyph system`, the default). Emoji come out in colour, with a
  GIF's colour table giving them up to 32 entries of their own. The pixels
  are the system engine's, so they can differ between systems;
  `--font bundled` draws JetBrains Mono byte for byte the same everywhere,
  and the docs' pictures use it. On Linux without libfreetype,
  `--font system` fails with what to install, and `--font bundled` still
  works. This is developer tooling: swtui alone uses the new
  `TerminalUISystemFonts` target, and no product contains it.

### Fixed

- **A raster picture keeps a letter's combining accent.** `swtui record
  render` drew only a cluster's first scalar in a PNG or GIF, so the
  Storybook Text page's "cafe" with a combining acute (e + U+0301) came out
  as "cafe". The builtin engine (`--font bundled`), and FreeType on Linux,
  now draw the font's precomposed letter when the cluster composes to one
  (é), and otherwise the base with each mark over it where the font's
  metrics place the mark. A mark the font lacks is a missing glyph, which
  the `--missing-glyph` policy handles, rather than a mark dropped without
  a word. CoreText already shaped the cluster. Emoji sequences are drawn as
  before. This is developer tooling, and `assets/demo.gif` is re-rendered
  with the accent.
- **A recording draws the navigation banner's turn arrows.** ↰ ↱ ↶ ↺ ↻
  are not in the bundled JetBrains Mono, so a picture rendered with
  `--missing-glyph fail` refused a drive and any other drew boxes; they are
  now shapes, drawn the same in every format, as the framework's other
  marks are.

## [2.13.0] — 2026-12-05 — Layout, shapes and type erasure

A minor release over 2.12.0. SwiftUI's layout modifiers arrive —
`.offset`, `.hidden`, `.fixedSize` and `.layoutPriority` — with
`Spacer(minLength:)` and a `ScrollView` that scrolls both ways. `Color` is
a view, and `Rectangle`, `RoundedRectangle`, `Circle`, `Ellipse`, `Capsule`
and an app's own `Shape`s fill and stroke. `AnyView` erases a view's type.
`TabView` selects by value, with `if` and `ForEach` among its tabs; a
`DisclosureGroup` and a `TextArea` keep their own state when given no
binding. An app written for 2.12 compiles unchanged, with one exception:
`ScrollAxis` is now a name for `Axis.Set`, so a `switch` over one that
lists `.horizontal` and `.vertical` with no `default` adds one.

### Added

- **`Spacer` takes a minimum length, as SwiftUI's does.**
  `Spacer(minLength: 2)` never shrinks below two cells along its stack's
  axis: columns in an `HStack`, rows in a `VStack`. The stack counts the
  minimum in the size it measures, and when it is squeezed it keeps the gap
  and clips what follows instead, so a title and its shortcut never run
  together. With room to spare, spacers in one stack still share it
  equally, none below its minimum. The length is a count of cells, and
  `nil` means none: `Spacer()` still shrinks to nothing, where SwiftUI's
  keeps a small gap.
- **A `DisclosureGroup` needs no binding, as SwiftUI's does not.**
  `DisclosureGroup("Advanced") { … }` and `DisclosureGroup { … } label: { … }`
  keep whether they are open in state of their own and start closed. Each
  group folds on its own, a `ForEach` of them included, and stays open or
  closed while its parent's body runs again, for as long as it keeps its
  place in the tree. Enter, Space, the arrows and a click flip it as they
  flip a bound group, and the `isExpanded:` forms are unchanged.
- **`TerminalState()` makes an optional state that starts at `nil`, as
  SwiftUI's `State()` does.** An initializer that assigns its wrapper by
  hand writes `_selection = TerminalState()` for an `Int?`, or any value
  written `nil`, and the slot is keyed where it is written, as
  `TerminalState(wrappedValue:)`'s is. `@TerminalState var selection: Int?`
  with no `= nil` already compiled and started at `nil` — Swift starts a
  wrapped optional that way — and tests now hold it to that: in a view with
  an initializer of its own that never assigns it, each such state keeps a
  slot of its own, keyed by its declaration, and a key handler reaches it
  however rarely the body reads it. A memberwise initializer still takes
  the state's first value, `Chooser(selection: 3)`.
- **A text area keeps its own editing state, as SwiftUI's `TextEditor`
  does.** `TextArea(text: $source)` binds the document and nothing else:
  the caret, selection, scroll and undo history live in the editor's own
  view state, kept from frame to frame and apart for each editor, and
  start fresh when it appears again. It takes every other argument the
  bound form does, and behaves as that form given a fresh `TextAreaState`.
  Bind one with `TextArea(text:state:)`, as before, to read or set the
  caret from the app or keep the history while the editor is away.
  `TextArea.state` is now that binding or the editor's own.
- **`AnyView` erases a view's type, as SwiftUI's does.** `AnyView(view)`
  or `AnyView(erasing: view)` holds a view of any type behind one, for an
  array of different views, a function that returns one of several, or
  `ForEach` rows that draw differently. The wrapped type is its identity,
  as an `if`'s branch is: while it stays the same from one update to the
  next, the view is updated in place and keeps its `@TerminalState`, focus
  and scroll; when it changes, the old view's `onDisappear` runs, then the
  new one is built afresh and its `onAppear` runs. A `List` sees through
  it: a wrapped `ForEach` gives a row per element, and a `.tag(_:)` on the
  wrapped view makes its row selectable.
- **`TabView` takes SwiftUI's forms: a selection by value, and tabs that
  come and go.** `TabView(selection: $mailbox) { … }` takes a binding to
  any `Hashable` value and selects the tab made with `Tab("Sent", value:
  .sent)` or tagged `.tag(Mailbox.sent)`; in a `ForEach` of tabs, a tab's
  element id is its value unless it has one of its own. `if`, `else` and
  `ForEach` put tabs in and take them out, and the selection stays on its
  tab when one before it leaves. A tab with no value of the selection's
  type is drawn in the bar and passed over by the arrows, Home/End, the
  digits and the mouse, as an untagged `List` row is. While the selection
  names no tab, the first tab it can name is shown and the binding is left
  as it is. `TabView(selection:)` with an `Int` binding selects by value
  when any tab has an `Int` value, and by index, as before, when none
  does; a `TabView` with no selection keeps its own, which stays on the tab
  chosen as tabs before it come and go. `Tab` is now a view, so `.tag(_:)`
  and `ForEach` take it.
- **A `Color` is a view, and shapes are views, as in SwiftUI.** `Color.blue`
  written among a stack's children fills every cell it is offered, on both
  axes, as a `Canvas` does: in a `VStack` it takes the rows the others
  leave, in a `ZStack` it lies under the layers above it. `Rectangle`,
  `RoundedRectangle(cornerRadius:)`, `Circle`, `Ellipse` and `Capsule` are
  views too, and a type of your own conforms to `Shape` by giving
  `path(in:)` a path for its rectangle. `.fill(_:style:)` fills a shape on
  half cells; `.stroke(_:)` outlines it inside its frame, as SwiftUI's
  `strokeBorder` does — in box-drawing glyphs for a rectangle, `┌─┐`, or
  `╭─╮` with rounded corners, and in braille dots for anything round.
  `Rectangle().stroke(_:style:)` takes a `BorderStyle`. A shape with no
  colour, or on its own, takes the foreground: a `.foreground(_:)` around
  it, else the theme's; where that is the terminal's own text colour, the
  fill is drawn in `█`, `▀` and `▄`, since no background can show it.
  `cornerRadius` is in rows and a circle is twice as many columns as rows,
  since a cell is about twice as tall as it is wide. A `Canvas` renderer
  draws in the same foreground with `GraphicsContext.Shading.foreground`,
  and `Path(roundedRect:cornerSize:)` and `addRoundedRect(in:cornerSize:)`
  build rounded rectangles. `.background(_:)`, `.foreground(_:)` and
  `.border(_:color:edges:)` take a colour exactly as before.
  `Color.primary`, `.secondary` and `.accentColor` are left out: each
  would be a new case of the `Color` enum, and a `switch` over it in an app
  would stop compiling. The theme's roles say the same.
- **`ScrollView` scrolls both ways, and takes SwiftUI's `Axis.Set`.**
  `ScrollView([.horizontal, .vertical]) { … }` lays its content out at its
  natural size — no line wraps at the viewport's width — and scrolls it
  either way, so a wide table, a map or a log of long lines can be read to
  its last column as well as its last row. ←/→ move it across and ↑/↓
  down; PageUp/PageDown and Home/End page down, as in a vertical scroll
  view; the wheel moves it down and, with Shift or a tilting wheel, across.
  Each axis that overflows gets a bar in a row or column of its own, so
  the bars never cover the last line or column, and the corner where they
  meet stays blank; each bar takes presses for its own axis.
  `.scrollPosition(id:anchor:)`, `.defaultScrollAnchor(_:)`,
  `.onScrollTargetVisibilityChange` and scroll-to-focus work on both axes:
  `.bottomTrailing` opens on the end of the last line, a bound id is
  brought into sight across and down, and a view counts as seen by the
  share of its area that shows. `ScrollView(_:showsIndicators:content:)`
  hides the bars of one view; its `false` wins over a `.scrollIndicators`
  around it. `Axis`, with `Axis.Set`, is SwiftUI's; the set is
  `FrameAxes`, which `.flexible(_:)` already took, and `ScrollAxis` is now a
  name for it, so `ScrollView(.vertical)` and code holding a `ScrollAxis`
  compile as before — except a `switch` over a `ScrollAxis` with no
  `default`, which a set needs.
- **`.offset(x:y:)` draws a view moved, as SwiftUI's does.** The view is
  drawn `x` columns right and `y` rows down — negative counts move it left
  and up — while its slot, and every sibling, stay where its container laid
  them out. Its drawing is not clipped to the slot or to the views around
  it: a view drawn after it still covers it, and a scroll view still shows
  it only through its viewport. The pointer and the focus ring find the
  view where it is drawn, and so do handlers applied outside the offset:
  `.offset(x: 4).onTapGesture { … }` is tapped where the view is.
- **`.hidden()` keeps a view's space and shows nothing in it, as SwiftUI's
  does.** The view is measured and laid out as if shown, so its siblings
  stay where they would be beside it, and none of it is drawn. It is as
  absent to input as to the eye: a click passes through it to whatever lies
  beneath, and nothing in it is a Tab stop, takes focus from a click or is
  focused first when nothing is.
- **`.fixedSize()` and `.fixedSize(horizontal:vertical:)` give a view its
  ideal size whatever it is offered, as SwiftUI's do.** Fixed across, a
  view takes its ideal width — a `Text` its longest line — so a `Text` in a
  slot too narrow for it stays on one line and runs past the slot instead
  of wrapping, and its container measures and makes room for that one
  line. Fixed down, a view takes every row it needs at its width, so a
  frame too short for it no longer cuts it. What runs past the slot starts
  at its top-leading corner and is drawn, not clipped, and a debug build
  does not report it as overflow. A view that would take all it is offered
  — a `Spacer`, a `.frame(maxWidth: .infinity)` — takes its ideal size on a
  fixed axis instead, and still fills an axis left free.
- **`.layoutPriority(_:)` sets the order in which a stack serves its
  children, as SwiftUI's does.** A `VStack` or `HStack` too small for its
  children takes out its gaps, then serves the highest priority first,
  from what is left once every lower-priority child's due is kept back: a
  length it states with `.frame`, or the ideal length `.fixedSize` gives
  it, and nothing for any other. Within a priority, children that size
  themselves take what they measure, in order, and flexible ones share the
  rest by their `grow` weights; then the next priority down is served from
  what is left. So `HStack { Text(label); Text("STATUS").layoutPriority(1) }`
  keeps the status whole and wraps the label in what remains, where the
  label used to push the status out of the row. A priority set on a view
  reaches its stack through the modifiers around it and from a view's
  body. While every child of a stack has the same priority — and none set
  is 0 for all — the stack divides its space exactly as before.

### Changed

- **`AttributeGraph.update(from:)` always returns `true`: a frame is due.**
  It reported whether a node's value changed, and said `false` when an
  update changed only a modifier's colour, a padding or a value a body
  read from the environment — frames that did look different. Whether a
  frame differs is known only once it is drawn, and the compositor already
  compares it with the last one cell by cell, so the graph no longer
  guesses: the runtime draws after every update, as it already did.
  `drain()` keeps its answer, now documented as whether anything was due —
  a body, a `Canvas` whose renderer runs again — rather than whether the
  frame will differ. Code that skipped a draw on `update`'s `false` now
  draws; nothing else changes, and both still return `Bool`.

### Fixed

- **A progress bar or spinner changed in place shows what it was given.**
  A `ProgressBar` took a new view's properties only when its value moved,
  and a `Spinner` only when its frame did, so a new label or new glyphs on
  a bar at the same value, or a new style on a spinner at the same frame,
  kept the first view's.
- **A frame that states one axis leaves the other to what it holds.** A
  view that takes what it is offered, such as a `Color` or a scroll view,
  lost that on both axes under any `.frame`: `Color.gray.frame(height: 1)`
  in an `HStack` took one column where SwiftUI's takes the rest of the row,
  and `.frame(width:)` kept a view from the rows a `VStack` left it. A frame
  now passes the question to its content on an axis it states nothing for.
- **Two tabs whose panes are of one type no longer share their state.** A
  `TabView` kept the pane's views when the tab chosen had a pane of the
  same type, so the second tab showed the first one's `@TerminalState`. A
  pane is now keyed by the tab it belongs to.

## [2.12.0] — 2026-12-03 — Modifiers, focus and shortcuts

A minor release over 2.11.0. An app writes its own modifiers as SwiftUI's
`ViewModifier`, moves focus from code with `@TerminalFocusState` and
`.focused`, runs `.onSubmit` when Return submits a field, presses a control
from anywhere with `.keyboardShortcut`, filters `onKeyPress` to the keys it
wants, and writes a `List`'s rows out in a builder with one row selected or
a set of them. A new article, Coming from SwiftUI, lists every default that
differs on purpose. An app written for 2.11 compiles unchanged, unless it
is generic over any `ViewModifier` and relied on `ModifiedView`'s body
being `Never`: such code adds `where Modifier.Body == Never`.

### Added

- **Apps write their own modifiers, as SwiftUI's `ViewModifier`.** A type
  conforming to `ViewModifier` implements `body(content:)`, places
  `content` — the view it is applied to — wherever that view belongs, and
  is applied with `.modifier(_:)`; `.modifier(A()).modifier(B())` composes.
  `ViewModifier` was a marker the framework's own modifiers carried, so a
  reusable look could only be an `extension TerminalView` function, which
  holds no state. A modifier is now a view's equal: it may hold
  `@TerminalState`, kept across frames and for each place it is applied,
  and read `@TerminalEnvironment` as it stands where it is applied; its
  body runs again only when its properties, its content or what it read
  change, as a view's does. Placed in a stack beside other views, the
  content lays out as if written there. Conformances written before
  compile unchanged: `Body` defaults to `Never`, the framework's own
  modifiers' — only a generic over an arbitrary modifier that relied on
  `ModifiedView.Body` being `Never` needs `where Modifier.Body == Never`.
- **`List` takes SwiftUI's forms: rows written out, and several selected.**
  `List { Text("Staged"); ForEach(files) { … } }` makes each view a row and
  each element of a `ForEach` a row, through `if`, `else` and `Group`, and
  builds a `ForEach`'s rows only around the visible window, as a
  collection's list does. `List(selection: $value) { … }` selects a row by
  its `.tag(_:)`, or a `ForEach` row by its element's id unless it is
  tagged; a row with no value of the selection's type, such as a heading,
  is drawn and passed over. A row keeps its state when an `if` above it
  shows another. `List(items, selection: $set)`, `List(selection: $set)
  { … }` and `Table(items, selection: $set, columns:)` select several rows,
  as macOS does: an arrow selects one row and Shift+arrow extends the
  selection from where it started; a click selects one row, Ctrl+click adds
  or removes one (Ctrl for ⌘, which terminals do not report) and
  Shift+click extends. Ctrl+arrow moves the cursor alone and Space adds or
  removes the row under it, as in a Windows or GTK list. The `▸` is the
  cursor; selected rows are filled with the theme's `backgroundSelected`.
  A list that selects one row behaves as before.
- **`onSubmit` runs when Return submits a text field**, as SwiftUI's does.
  `.onSubmit { … }` on a `TextInput`, or on a form holding several, runs
  when the user presses Return in a field inside it; every `.onSubmit`
  around the field runs, the innermost first, and `.submitScope()` keeps a
  field's Return from the ones above it. Submitting is the field's answer
  to Return, so the key goes no further. A field with no `.onSubmit` around
  it still leaves Return to the views and bindings above it, so an app that
  took Return in an `onKeyPress` keeps working.
- **`keyboardShortcut` presses a control from anywhere in its window.**
  `Button("Save") { … }.keyboardShortcut("s")` answers Ctrl+S wherever focus
  is — Control standing in for SwiftUI's Command, which a terminal has no
  key for — and `.keyboardShortcut(.defaultAction)` and `.cancelAction`
  give a dialog's buttons Return and Escape. On any control it does what a
  click on it does. The shortcut is an action bound to its key: a key the
  focused view and the `.actions` around it pass on reaches it before the
  framework's own Escape and Ctrl+C, so a field keeps the letters typed into
  it and a focused button keeps Return. It answers only in the presentation
  on top, never from behind a sheet or alert, and not while its control is
  disabled; it shows in the action readouts under the button's label.
- **`onKeyPress` takes SwiftUI's filtered forms**: one key
  (`.onKeyPress(.return) { … }`), a set of keys
  (`.onKeyPress(keys: [.upArrow, .downArrow]) { press in … }`) or a set of
  characters (`.onKeyPress(characters: .decimalDigits) { press in … }`),
  named with `KeyEquivalent`'s character literals and SwiftUI's key names.
  Any other key passes the handler by. A filter matches a key as typed,
  not a chord: Shift+↓ is not `.downArrow` and Ctrl+C is not `"c"`, so a
  view's filter cannot take a chord the app binds. There is no `phases:`
  parameter, since the terminal reports a press only.
- **Focus moves from code, as SwiftUI's `@FocusState` moves it.**
  `@TerminalFocusState var isFocused: Bool` with `.focused($isFocused)`
  reads whether keyboard focus is in a view; setting it `true` focuses the
  view's first focusable, `false` takes focus away and leaves nothing
  focused until Tab or a click. `@TerminalFocusState var field: Field?` with
  `.focused($field, equals: .name)` follows several views at once, so a
  form's Return handler moves to the next field with `field = .email`. A
  write takes effect when the graph next settles — the next frame, or
  before the next key of the same burst, so text typed straight after
  Return reaches the new field. Tab, a click and a focused view that leaves
  the tree write the wrapper back at once, and closures made long before
  read where focus is now. Programmatic focus was reachable only through
  the runtime's `FocusEngine`. A child view takes the state as a
  `@TerminalFocusState.Binding`. The name follows `@TerminalState`, so a
  file importing SwiftUI too can use it unqualified. `.focusable(false)`
  takes a view out of the Tab order, as SwiftUI's `focusable(_:)`.

### Fixed

- **A root view of another type is rebuilt.** `AttributeGraph.update(from:)`
  updated its root in place whatever it was handed, so a root followed by
  a view of another type — the same view with a modifier on it — kept
  drawing the first tree. It is now replaced as a child of another type
  is: the outgoing tree's `onDisappear` runs before the new one's
  `onAppear`. An app's root keeps its type from frame to frame, so this
  reached code driving a graph itself, as tests and `TerminalApp.print`
  do.
- **A `TextArea` scrolled by display rows draws and clicks from the row
  scrolled to.** In `.display` arrow mode the scroll counts wrapped rows,
  and the rows drawn and the line a click landed on read it as a line
  number: a view scrolled into a long wrapped line drew lines further
  down the text, and a click put the caret on one of them.

### Documentation

- **Coming from SwiftUI**, an article for a SwiftUI developer to read
  first: what carries over unchanged, what has a terminal name
  (`TerminalView`, `@TerminalState`, `TextInput`, `.modal`…), and every
  default that differs on purpose — alignment from the top-left corner, no
  gap between a stack's children, one-cell padding, children filling the
  cross axis, clipping, borders that take cells, the default `q` and
  Escape quitting — with what to write for SwiftUI's.

## [2.11.0] — 2026-12-03 — SwiftUI's forms

A minor release over 2.10.0. Code written for SwiftUI now compiles in more
places: `ForEach` takes an id key path, a range and bindings to its
elements; `onChange` takes `initial:` and its one- and zero-argument
closures; a `Button` takes a view label and a role; `Text` takes
`lineLimit`, `truncationMode` and `multilineTextAlignment`; and observable
objects and an app's own keys go in the environment, read back with
`@TerminalEnvironment` and bound with `@Bindable`. An app written for 2.10
compiles unchanged, unless it extends `ForEach` relying on `Identifiable`
elements: such an extension adds `where Data.Element: Identifiable`.

### Added

- **`onChange` can run when a view first appears.** The zero-argument and
  old/new-value closures accept `initial: true`; the first call receives
  the initial value as both old and new. Unchanged updates stay silent.
  The one-argument closure receives the new value on changes, and the
  existing two-argument `perform:` form keeps working.
- **Buttons accept view labels and semantic roles.** `Button(action:) { ... }`
  draws its label inside the familiar brackets; multiline labels keep their
  height, with the brackets on the top row. Both text and view labels accept
  the existing `ButtonRole`, and destructive buttons use the theme's error
  colour. A standalone cancel button leaves Escape to its presentation.
- **`ForEach` takes SwiftUI's forms.** `ForEach(names, id: \.self)` keys
  rows by an id key path, `ForEach(0..<count)` draws a row per number, and
  `ForEach($items) { $item in … }` hands each row a binding to its
  `Identifiable` element (`ForEach($items, id:)` for any other key), so a
  row edits its element in place. Each was a compile error: `ForEach` took
  only `Identifiable` elements, and the key-path form was a type of its
  own, `ForEachWithID`, which stays and is now the same view. Every form
  keys its rows by the id, so a row's `@TerminalState` follows its element
  as the data reorders or grows above it. A binding finds its element by
  id, so one held after rows above it were removed still edits its own,
  and one whose element was removed reads it as last seen and drops its
  writes rather than reaching past the collection's end. The constraint
  moved from the type to the initialiser that needs it: only an
  unconstrained `extension ForEach` that relied on `Identifiable` elements
  needs `where Data.Element: Identifiable` added.
- **Observable objects in the environment**, as SwiftUI passes them:
  `.environment(model)` puts an `@Observable` object in for a subtree, keyed
  by its type, and `@TerminalEnvironment(Model.self) var model` reads it —
  stopping the app with a message naming the type where no view above put
  one in, or reading nil when declared `Model?`. A body that read the object
  runs again when another object takes its place, even an equal one, and
  what it reads of the object is observed as for any model. `@Bindable`
  makes bindings into an object's properties — `$model.name` — as a view's
  property or in the body: `@Bindable var model = model`. The Settings
  example reads its model this way.
- **An app's own environment keys.** A type conforming to `EnvironmentKey`
  names a value and its default, and a property on `EnvironmentValues` that
  reads and writes `self[Key.self]` makes it an environment value like the
  framework's: set with `.environment(\.key, value)`, read with
  `@TerminalEnvironment(\.key)`, and re-running only the bodies that read it
  when it changes. The value is `Sendable`, as the framework's own are.
  SwiftUI's `@Entry` macro has no counterpart: a macro needs swift-syntax,
  and TerminalUI depends on nothing.
- **`Text` takes SwiftUI's `lineLimit`, `truncationMode` and
  `multilineTextAlignment`.** `.lineLimit(2)` caps the rows a text takes,
  and the last row shown ends in an ellipsis; `.lineLimit(3, reservesSpace:
  true)` and the range forms (`2...4`, `2...`, `...4`) also hold rows the
  text does not need. `.truncationMode(.head | .middle | .tail)` says where
  the ellipsis goes — `.head` keeps the end and `.middle` both ends — and
  `.multilineTextAlignment(.center | .trailing)` lines each row up with
  the text's widest, so a one-row label stays put and a paragraph's rows
  centre among themselves. All
  three are environment values, so one on a stack reaches every `Text` in
  it. A limit counts rows however `.wrap(_:)` made them: wrapped, or one
  per line under `.wrap(.none)` and `.wrap(.truncate(_:))`, which keeps its
  own edge for each line it shortens. A cut never splits a wide character
  or leaves a combining mark on the ellipsis, and each run of styled text
  keeps its style across it. Editors — `TextInput`, `TextArea`,
  `PromptInput` — lay out their own rows and are unchanged.

### Fixed

- **A `Text` is measured at the rows it is drawn in.** The measurer
  wrapped the joined string at spaces and the renderer wrapped styled
  text at any whitespace, each with code of its own; now both take their
  rows from one layout. A CRLF ended a row when drawn but not when
  measured, a run of spaces too wide for the row glued the next word onto
  the one before it, an indent before a long word drew a blank row, and
  `.wrap(.truncate(_:))` cut styled text as one line, dropping the lines
  after the first. A row ends at its last word, the whitespace it broke at
  drawn on neither row.

## [2.10.0] — 2026-12-02 — State in every closure

A minor release over 2.9.0: an app written for 2.9 compiles unchanged.
`@TerminalState` and `@TerminalEnvironment` now work in every closure a
body makes — an action, a key handler, `onAppear`, `onChange`, `.task` —
where a write went nowhere and a read gave the initial value. A
`.navigationDestination` written inside a `NavigationStack` reaches it, a
list without a selection scrolls from the keyboard, and the frame loop
runs above the work an app starts, so a busy pool no longer holds back its
frames.

### Fixed

- **An app's own work no longer holds back its frames.** A main-actor task
  that suspends is resumed through the cooperative pool at its priority,
  and the frame loop ran at the default an app's tasks start with: with
  every pool thread busy on the app's decoding or meshing, the loop drew
  one frame in the seconds the work took — on a two-core server, two busy
  tasks froze the screen. The loop, and the named timers, now run at
  user-initiated priority, and what the loop starts inherits it: a `.task`
  as before, a handler's `Task`, a cursor flash. TerminalUIMaps decodes its
  tiles at utility priority, below it; an app's own work meant for the
  background is started lower too, or detached.
- **A list without a selection scrolls from the keyboard.** Its Tab stop
  ignored every key; now the arrows, PageUp/PageDown and Home/End move its
  window, and pass on to what encloses it when there is nothing to scroll.
  With a selection binding whose value is nil, Down selects the first row
  and Up the last — Down used to select the second — in a table too.
- **`.navigationDestination(for:)` works inside a `NavigationStack`.** Its
  documentation said a registration reached the stack written inside the
  stack's content or on the stack, but the environment flows only down,
  and the stack saw only one written on it or above it: SwiftUI's idiom,
  the destination on the root content, pushed a screen saying there was
  no destination. A registration anywhere inside the stack now reaches it
  — on the root content, deeper in it, or on a pushed screen for the
  pushes made from there — and shadows one on the stack for the same
  type. A deep link at launch through such destinations shows each level
  it has not yet seen for a frame, so its registrations are made, then
  the screen it names.
- **A bound path of `AnyHashable` resolves its destinations.** The stack
  looked a destination up by the element's type, which for every element
  of a `Binding<[AnyHashable]>` was `AnyHashable`; it now reads the value
  inside, so one path can hold values of several types.
- The `NavigationStack` example in its documentation compiles: `List` has
  no initialiser that takes only rows.
- **`@TerminalState` works in the closures a body makes.** A read in a
  button's action, a key handler, `onAppear`, `onChange` or `.task` gave the
  initial value, and a write there went nowhere: the wrapper found its slot
  only while the body ran. Each wrapper now holds a reference the graph
  points at the view's slot before the body runs, so every closure that
  captured the view reaches the slot whenever it runs, as with SwiftUI's
  `@State` — state only a handler reads included. `$state` projected
  outside `body`, in a `GeometryReader` closure, reaches the slot too.
  `TerminalState` is `Sendable` when its value is, so a view holding only
  such state can be captured by `.task`.
- **`@TerminalEnvironment` reads the view's environment in those closures**,
  where it read the defaults: a key handler that rings `\.bell` rings the
  one set for its subtree.
- **The Maps example shows what it loads beside a notice.** The notice an
  action leaves — `3`'s "3D view" — took the place of "loading N tiles…"
  and "connecting…" until the next action replaced it, so the terrain the
  3D view asks for loaded with nothing said. The status bar now shows both.

### Changed

- **The Maps example's bundle identifier is
  `com.dbrasdasilva.terminalui.maps`.** It was `org.terminalui.maps`. Only
  the build `TERMINALUI_MAPS_LOCATION_PLIST=1` makes carries one, for
  Location Services, which asks again under the new name.

### Documentation

- **The README says how to get started, vendor and ship.** Trying the
  examples from a clone; an app's manifest in full, with the
  `platforms: [.macOS(.v15)]` it needs, since without it the product does
  not resolve; vendoring as a submodule pinned to a release, cloned and
  updated, or from a release's source archive; and building a release
  binary, statically linked on Linux, to install.
- The changelog links 2.7.0 to 2.9.0, the Pages install line pins 2.9.0,
  the README's counts and its account of rendering recordings are current,
  and the Layering article no longer says SwiftUI has no `zIndex(_:)`.

## [2.9.0] — 2026-11-13 — The ground stands up

A minor release over 2.8.0: an app written for 2.8 compiles unchanged.
On a realistic map with a terrain layer the ground itself rises — hills
shaded, roads and names following them and hidden behind them — and the
pointer meets it: the third step of the 3D map. A debug app's data dir now
lives exactly as long as its run.

### Added

- **The ground stands up on a realistic map with terrain.** With
  `MapLayers.elevation = .realistic` and a terrain layer, the ground is a
  surface raised to the terrain's heights, measured from the ground under
  the camera's centre: each tile's ground a mesh coloured by the areas it
  holds — water, parks, landuse — and shaded by hillshade's sun from the
  north-west; roads, rivers, routes and contours follow it, stepped a few
  dots at a time, and they, names, points of interest, markers and the
  traveller are hidden where a hill or a building stands in front of them.
  Buildings stand on the ground under them. Without a terrain layer, the
  map is drawn as before.
- **The pointer meets the raised ground.** On terrain a drag holds the
  hillside it grabbed under the pointer, the wheel zooms about the ground
  under it, and `MapCamera.coordinate(atCell:in:layers:)` gives the ground
  a tap lands on — a hill's face before the plain behind it. The camera's
  heights are measured from the ground under its centre, which a drag
  moves, so the pan is settled in a few steps until the grabbed ground is
  within a hundredth of a dot of the pointer.
- **`MapTypeModel.elevation`**, as MapKit's elevation is part of a map's
  style: `.realistic` raises every map type's buildings and stands it on
  the offer's terrain. The `Maps` example's `3` now brings the sample
  town's hills with its buildings.

### Fixed

- **A debug app's `/tmp` data dir lives exactly as long as its run.** The
  runtime made `/tmp/terminalui-{hash}-{pid}/` as it was created, and only
  a run's teardown removed it: a runtime never run, and a run that failed
  to start — an app launched without a terminal, which throws
  `rawModeUnavailable` — left it behind. The dir is now made as the run
  starts and removed on every way out of it.

## [2.8.0] — 2026-11-13 — Buildings stand up

A minor release over 2.7.0: an app written for 2.7 compiles unchanged.
A realistic map stands its buildings up from their footprints, drawn in
light and shade through TerminalUI3D — the second step of the 3D map,
after the tilted camera and before the terrain.

### Added

- **Buildings stand up on a realistic map.** `MapLayers.elevation`, as
  SwiftUI MapKit's `MapStyle.Elevation`, is `.flat` by default; set to
  `.realistic`, a map raises every footprint to the height its tiles give
  (OpenMapTiles' `render_height` and `render_min_height`, 5 m without one,
  an outline marked `hide_3d` left to its parts) and draws the buildings in
  light and shade over the ground and its streets, beneath the routes and
  names. They stand where the ground is drawn at zoom 16 or closer, and lie
  flat further out; a tile's buildings are built in chunks only where the
  view reaches, so a close view of a city builds a fraction of its tile.
  The `Maps` example's `3` is now the 3D view — tilted, its buildings up —
  and its Camera panel turns each on alone.
- **`Mesh.extrusion(of:height:base:material:roofMaterial:)`** in
  TerminalUI3D raises a `Polygon2D` — an outline with holes, of `Vector2`
  points, triangulated by ear clipping — into a prism with walls, a roof
  and a floor.

### Changed

- **TerminalUIMaps depends on TerminalUI3D**, which draws its buildings.

## [2.7.0] — 2026-11-11 — The map at an angle

A minor release over 2.6.1: an app written for 2.6 compiles unchanged.
A map can now be seen at an angle, as SwiftUI MapKit's camera sees it — the
first step toward the 3D map, before buildings and terrain stand up on it.
A debug app no longer inherits the data dir a dead process left at its id.

### Added

- **A map seen at an angle.** `MapCamera.pitch` tips the ground away from
  straight down, up to `MapCamera.maximumPitch` (60°), as SwiftUI MapKit's
  camera does; `MapCamera(center:zoom:zoomRange:bearing:pitch:)` makes one
  pitched. The ground recedes in perspective about the view's middle,
  where the zoom's scale holds; the far ground is drawn from coarser tiles
  and named as its own zoom would name it; markers, routes, the pointer and
  the wheel agree on where every coordinate lies; nothing behind the eye is
  drawn. A navigation camera keeps the pitch it is given.
- **`MapView` tips with the keyboard:** Shift with ↑ and ↓, ten degrees a
  press, MapLibre's keys. The `Maps` example tilts with `3` and from its
  Camera panel, live, while browsing or navigating.

### Changed

- **Shift with ↑ or ↓ on a focused `MapView` pitches the map** where it
  used to pan it as the plain arrows do.

### Fixed

- **A debug app no longer inherits what a dead process left at its data
  dir.** A process id names one live process, but an app that was killed
  or crashed leaves `/tmp/terminalui-{hash}-{pid}/` behind, and the next
  app given that id used it as it was: its stale socket was found before
  the new app bound its own, refusing the client, and an app told to open
  no socket appeared to have one. The first time an app prepares the
  directory, it now empties it.

## [2.6.1] — 2026-11-10 — Maps that build where CI does

A patch release over 2.6.0: an app written for 2.6 compiles unchanged.
TerminalUIMaps now builds with the Swift 6.2 toolchains and SDKs before
macOS 27, and asks OSRM for routes the way its API writes them under every
Foundation. An app's debug socket no longer cuts a large reply short.

### Fixed

- **TerminalUIMaps builds with Xcode 26 and Swift 6.2.** Its Look Around
  and place-details calls awaited MapKit's `scene`, `snapshot` and
  `mapItem` from the main actor, which compiles only against the macOS 27
  SDK, whose completions are marked to arrive there; under an earlier SDK
  the await sent a MapKit object that is not `Sendable` off the main actor,
  and the library did not build. Each is now read in its completion
  handler, and only what is `Sendable` — whether a scene is there, the
  photo's pixels, the place's details — is handed back.
- **OSRM is asked for a route with its coordinates as its API writes
  them.** The `;` between coordinates was built with
  `appendingPathComponent`, which percent-encodes it under one Foundation
  and not another; the path is now set as it stands, `;` and `,` being
  allowed in a URL path unencoded.
- **A large reply from an app's debug socket arrives whole.** A write to
  a Unix socket that macOS refused with `ENOBUFS` — the kernel briefly
  short of buffers, under memory pressure or for a write far larger than
  the socket's buffer — dropped the client, so `swtui ctl` or a test's
  client got half a reply. The server now waits for room as it does for a
  full buffer, and never offers more than its send buffer in one write.

## [2.6.0] — 2026-11-10 — Maps, drawn in text

A minor release over 2.5.0: an app written for 2.5 compiles unchanged.
TerminalUIMaps, a new library product, draws maps in a terminal as
SwiftUI MapKit's `Map` does — streets and areas in braille, names that
never overlap, imagery and terrain — and puts search, place details,
routes, live location, turn-by-turn navigation, street view and offline
regions behind protocols an app chooses between. It ships a fictional
town, so a map draws with no network and no key; nothing reaches a server
unless the app asks, and each source's terms are documented. The `Maps`
example is built on it, and the README shows 3D, the Canvas and the maps
in films of their own.

### Added

- **TerminalUIMaps, a new library product, draws maps in text.** A
  `MapView` draws a `MapTileStore`'s tiles through a `MapCamera` — centre,
  fractional zoom and bearing, written back by every drag, wheel notch and
  key — with `Marker`s, `MapPolyline`s, `RouteEnds` and a
  `TravellerMarker` listed in a `MapContentBuilder` closure. Vector tiles
  in the OpenMapTiles schema are drawn in braille at eight dots a cell,
  areas filled, roads ranked, names placed so none overlap and points of
  interest marked by kind, with a ladder of detail from z0 to z22 that
  keeps a dense city readable; `MapLayers` and `MapTypeModel` add imagery
  in half blocks and terrain shaded and contoured (Explore, Satellite,
  Hybrid, Terrain), all in the app's theme, with each source's credit
  drawn whole in the corner. The data comes through protocols an app
  fills: `MapTileSource`, `PlaceSearch`, `RouteProvider`, `PlaceDetails`,
  `StreetImagery` and `LocationProvider`, over an injectable
  `HTTPTransport`. A fictional town, `SampleTown`, answers every one of
  them with no network and no key. The open services — OpenFreeMap tiles,
  Nominatim search and details, Overpass details, an OSRM server's routes,
  EOX's Sentinel-2 cloudless 2016, USGS imagery, AWS Terrain Tiles,
  Panoramax and Mapillary — are each constructed by the app, require it to
  name itself in a User-Agent, and keep their usage policies for it:
  Nominatim and Overpass paced to a request a second across the process,
  Overpass backing off when busy, OSRM given no default server; MapKit's
  search, routes, snapshots and Look Around build where MapKit is.
  `NavigationController` and `NavigationSession` follow a route fix by
  fix — steps, stops, off route, reroutes that leave the way the traveller
  is going, arrival and the side the place is on — drawn by
  `NavigationBanner`; `NavigationCamera` follows the traveller, carried
  along the route between fixes, turned heading up, eased through corners
  and closed in before a junction that would not read. Location comes from
  a GPX replay, gpsd, NMEA over TCP or UDP, a point set by hand, or
  Location Services on macOS. `RegionDownloader` and
  `RegionLayerDownloader` keep a region's tiles, imagery and terrain on
  disk for `OfflineTileSource` and `OfflineSearch`. Its reference, with
  articles on getting a map on screen, the backends and their terms,
  search and routes, navigation and offline regions, is on the
  documentation site beside TerminalUI's.
- **`swift run Maps`**, an example app on TerminalUIMaps: search, place
  cards, directions through many stops, map types, street view, offline
  regions, a backend picker and a replayed drive, on the sample town until
  `--backend osm` or `--location` says otherwise.
- **The README shows 3D and the Canvas in motion, each in a GIF of its
  own.** `Examples/Showcase` plays full-screen chapters on its own, built
  from a `TimelineView` and the motion helpers alone: the TerminalUI
  wordmark in `Text3D` turning into view, a torus as an image and in two
  other shading styles, a `CameraTour` over a fogged, labelled terrain;
  then one `Canvas` holding a sweep chart, a clock and eased meters. Choose
  a chapter with `swift run Showcase 3d` or `TERMINALUI_SHOWCASE=canvas`;
  by hand, the arrows step between them and space pauses, which costs
  nothing. `python3 tools/scripts/record_media.py showcase` records
  `assets/3d.gif` and `assets/canvas.gif` from `assets/3d.tape` and
  `assets/canvas.tape`, and the articles on drawing a scene, a canvas and a
  schedule show them too.

### Fixed

- **`swtui ctl` reaches an app that has only just started.** A debug
  socket was bound at its path before it listened, so a client that found
  the path in between — `swtui ctl` run as an app came up, a test's client
  under Thread Sanitizer — was refused; on a fast machine nearly every new
  socket refused its first finder. The socket is now bound under an
  unpublished name and renamed into place once it listens, so whoever finds
  the path finds it accepting.

## [2.5.0] — 2026-11-10 — 3D, drawn in text

A minor release over 2.4.0: an app written for 2.4 compiles unchanged.
TerminalUI3D, a new library product, draws lit, shaded 3D scenes into a
terminal — meshes, height fields and lettering, lights, fog and labels,
rasterized at braille resolution and drawn as an image, braille or
characters — and turns them with eased motion on a `TimelineView`. Apps
that draw no 3D never link it. Its reference now sits on the
documentation site beside TerminalUI's.

### Added

- **TerminalUI3D, a new library product, draws lit, shaded 3D in a
  terminal.** A `SceneView` draws a `Scene3D` — `Mesh` models placed by a
  `Matrix4` or a `Quaternion` and painted in `Material`s from the theme's
  roles, the `Light3D`s on them, a `Camera3D`, `Label3D`s pinned to points
  and hidden behind what stands in front of them, and `Fog3D` — given as a
  value or built in a closure, as RealityKit's `RealityView` builds its
  content. A software rasterizer renders it at braille resolution, eight
  samples to a cell, with a depth buffer, back faces culled, triangles cut
  at the near plane and attributes interpolated perspective-correct; each
  sample is lit once, by Blinn–Phong with Schlick's Fresnel, and shaded in
  Oklab, so a shadow keeps its hue. A `ShadingStyle` turns the samples into
  cells: an image whose half cells are averaged in linear light and whose
  edges blend into the background (the default), braille dots, half
  blocks, characters from a `CharacterRamp`, or a fill under them, with
  the silhouette and creases outlined. `.framing(.fit())` brings the camera
  in until the scene fills the view on cells twice as tall as they are
  wide. Meshes come from boxes, spheres, tori, cylinders and prisms, from
  height fields coloured by height along a gradient material, and from
  `Text3D` lettering in the dot-matrix font; `Turntable` turns a model as a
  thing with weight turns, and `CameraTour` flies the camera between stops.
  Built in a `TimelineView`, a scene animates; a 200 × 60 cell frame of
  five to ten thousand triangles takes 2 to 6 ms in a release build,
  allocating nothing per sample (`swift run -c release SceneBenchmark`).
  The Storybook shows a
  torus, lettering and a terrain fly-over on pages of their own, and the
  documentation site publishes the library's reference beside TerminalUI's.

## [2.4.0] — 2026-11-10 — Drawing, time and pictures

A minor release over 2.3.2: an app written for 2.3 compiles unchanged, and
gains views it could not build before. `Canvas` draws paths, fills and
text at braille and half-block resolution, as SwiftUI's does;
`TimelineView` redraws on a schedule and costs nothing while it waits; a
view can take the wheel with where the pointer is, and a tap can say
where it landed. TerminalUIIO now decodes PNG and JPEG in Swift alone,
and inflates thirty to a hundred times as fast. `swtui` draws a recording
as an SVG, a PNG or a GIF, the same bytes on macOS and Linux.

### Added

- **`swtui record render --format svg` draws a recorded screen as an SVG.**
  With `--at LABEL` or `--frame N` it draws one screen, sized by
  `--font-size` (15), `--line-height` (1.2), `--padding` (12) and `--scale`
  (1 or 2): every run of text pinned to its cells, so a fallback font cannot
  shift the grid, and box drawing, block elements, braille and the
  framework's own marks — its triangles, radio dot, prompt chevron and check
  boxes — drawn as shapes rather than from a font, so borders join from cell
  to cell and braille dots sit where they were set. Bold is a heavier weight,
  never a brighter colour. The same log gives the same file on macOS and
  Linux. `tools/font-glyphs.txt` lists every other character outside ASCII
  the framework draws, with why a font may draw it, and a new check holds
  the list to the sources.
- **Without `--at` or `--frame`, `swtui record render --format svg` plays
  the recording.** The SVG animates by CSS alone, so it plays as a file and
  inside an `<img>`: each frame is a layer that redraws only the rows that
  changed, shown at its time by a `step-end` keyframe, and the last frame
  holds for `--loop-pause` (1.5 s) before it loops. A viewer that asks for
  reduced motion, or plays no animation, sees the last frame. A row drawn
  the same in several frames is written once, and a run of box-drawing
  lines or blocks is one shape, so a 40-page walk of the Storybook comes to
  about 575 KB. `--from` and `--to` play the part between two marks, and
  `--svg-embed-font` carries the bundled JetBrains Mono, Regular and Bold,
  inside the file (about 740 KB more), stills included.
- **`swtui record render --format png` and `--format gif` draw a recording
  as pixels.** A PNG is one screen (`--at` or `--frame`), at `--scale 2`
  drawn at twice the size rather than enlarged; a GIF is the recording's
  timeline, looping, its last frame held `--loop-pause` (1.5s) longer. The
  cells, baseline and shapes are the SVG's, the shapes landing on the same
  pixels, and the text is drawn from JetBrains Mono, bundled under
  `tools/fonts/`, by a TrueType rasterizer written for this in integers, so
  the same log gives the same file on macOS and Linux. `--font PATH`,
  `--font-bold`, `--font-italic`, `--font-bold-italic` and `--fallback-font`
  take other TrueType files. A character no font has is drawn as a box and
  warned about with its code point and frames, or, with `--missing-glyph
  fail`, refuses the picture. A GIF's colours stay exact, its anti-aliased
  edges shaded in up to 16 steps, and only a frame of more than 255 colours
  is approximated, with a warning that names it. Defaults for every render
  flag can be set in a `[render]` section of `.terminalui/terminalui.toml`.
- **TerminalUIIO decodes PNG and JPEG, in Swift alone.** `PNGDecoder` reads
  every image the PNG specification defines — greyscale, truecolour,
  indexed and the alpha types at each depth they allow, `tRNS`
  transparency, all five row filters and Adam7 interlacing — and checks
  every chunk's CRC, the chunks' order and the image data's Adler-32.
  `JPEGDecoder` reads baseline and extended sequential JPEG: greyscale,
  JFIF's YCbCr and RGB, any sampling factors that divide the largest, with
  chroma upsampled as libjpeg does, restart intervals and one scan a
  component; it refuses progressive, lossless, hierarchical and
  arithmetic-coded JPEG, 12-bit samples and CMYK with a reason that names
  them. Both are `ImageDecoder`s, decode the same bytes to the same pixels
  on macOS and Linux, and throw rather than trap on any input: every
  truncation of the test images, and half a million corrupted copies of
  them, end in an error or a picture. Each refuses an image of more than its
  `maximumPixelCount` (2^26 unless given one) before allocating for it. A
  512 × 512 photo decodes in about 5 ms as a 4:2:0 JPEG and 16 ms as a PNG
  in a release build.
- **`Inflate.decode(_:outputLimit:)` stops a stream at a bound**, throwing
  `BoundedInflateError.outputLimitExceeded(limit:)` rather than inflating
  a stream built to fill memory, and `.malformed(_:)` with the
  `InflateError` of one that is not deflate.
- **`Canvas` draws paths, fills and text, as SwiftUI's does.** Its
  renderer is handed a `GraphicsContext` and the canvas's size in cells,
  and strokes, fills and clips `Path`s — lines, quadratic and cubic Bézier
  curves, rectangles and ellipses — and places `Text` anchored at a
  `UnitPoint`, with `translateBy`, `scaleBy` and `opacity` as in SwiftUI.
  Fills land on half cells, two to a cell, under the non-zero or the
  even-odd rule (`FillStyle`); strokes on braille dots, two by four to a
  cell, one colour to a cell, so a later stroke of another colour takes
  the cells it crosses; text on whole cells over both, the fill beneath as
  its background. `canvasResolution(_:)` strokes on half cells or whole
  cells instead, and a translucent colour is mixed in Oklab toward what
  lies beneath it. `fill(_:with:)` for a `CanvasRect`, `fillHalfCells`
  and `drawCells` draw a picture worked out sample by sample — an image, a
  software renderer's frame — without a path or a `Text` per sample, and
  allocate nothing once the canvas's palette has seen its colours. The
  renderer's reads of an `@Observable` model are tracked as a body's are,
  and it runs only when the canvas has something new to show: a frame
  drawn for a spinner beside it shows what it last drew.
- **`TimelineView` draws again on a schedule.** `.animation` builds its
  content every frame the app draws — sixty a second in an `.onDemand`
  app — `.animation(minimumInterval:paused:)` holds frames apart or still,
  and `.periodic(from:by:)`, `.everyMinute` and `.explicit(_:)` wake the
  app at their dates and sleep between them. Only the timeline's own body
  runs again, and a timeline that leaves the tree or is paused asks for
  nothing, so an app with none running stays idle. A clock set back while
  a timeline waits draws it at once.
- **`onScrollWheel(perform:)` hands a view each wheel step with where the
  pointer is**, as a `ScrollWheelEvent` of a direction and a location in
  the view's cells: a map zooms about the pointer, a dial turns. Return
  whether anything moved, and a view with nothing left to do passes the
  wheel to the scroll view around it. It is never delivered as a key.
- **`SpatialTapGesture` says where a tap landed**, in the tapped view's
  cells: SwiftUI's, with `TapGesture`'s count and `modifiers(_:)`.

### Changed

- **`Inflate` decodes thirty to a hundred times as fast**: 1.5 MB of a
  photo's deflated pixels in 8 ms rather than 1.2 s, in a release build. A
  Huffman code is looked up from the next nine bits in one step, and a
  longer one counted out a bit at a time as zlib's puff does, where every
  symbol used to be searched at every bit; back-references copy from the
  output itself, with no second window. Code lengths that over-subscribe a
  code, a block that declares more codes than deflate has or none to end
  it, are refused as zlib refuses them.

## [2.3.2] — 2026-11-10 — Keys and taps where they are meant

A patch release over 2.3.1: an app written for 2.3 compiles unchanged.
A key typed as a presentation closes reaches the view focus returns to, a
handled Escape no longer quits, a tap drawn over a focusable view takes
the click, and a status line fed by a task shows what the task last said.
One behaviour moves with the Escape fix: an app whose `onEvent` returns
`true` for Escape no longer quits on it, as it asked; Ctrl+C still does.

### Fixed

- **A `WidthReader` shows what its view's state now says, however the
  state changed.** A body run again because a task changed its state, not
  because of a key, handed its reader a new closure, and the reader kept
  what the old one had built at that width: every `StatusBar` holds one,
  so a status line fed by a task read its old text until a key was
  pressed. A `List` given a `visibleCount` kept its old rows the same way.
  A new closure now forgets the old one's build.
- **A stack nested in a stack gives a greedy child the height left.** A
  `List` sized by its container, under a heading in a `VStack` that sat in
  another, was measured with its stack as content and drew no rows, and a
  `Spacer` in an inner `VStack` pushed nothing that followed the outer
  one's end. As in SwiftUI, a stack holding a view that takes the height
  it is offered now takes it too; a `Spacer` in an `HStack` still leaves
  the row one line tall. The same rule across the width already held.
- **A key handler can return what an `@MainActor` model decided.**
  `KeyEventResult` was not `Sendable`, so a handler could not hand back
  the result of `MainActor.assumeIsolated { model.handle(event) }`. It is
  now.
- **A tap drawn over a focusable view takes the click.** A compass with
  `.onTapGesture`, overlaid on a focusable map, never ran: the map under
  it took the click and the focus. What is drawn on top now acts, and
  focus stays where it was, as it already did over a view that cannot
  take focus.
- **An overlay on a view that fills its space is aligned in all of it.**
  Given any alignment but `.topLeading`, an `.overlay` or
  `.backgroundView` on a `GeometryReader`, or on a `.frame(maxWidth:
  .infinity, maxHeight: .infinity)`, was aligned in the base's measured
  size — a single cell for a reader, the content's size for the frame —
  so a banner at `.top` was squeezed into one cell and a badge at
  `.bottomTrailing` sat at the top left. A base that takes what it is
  offered is now as big as that.
- **Escape quits only where the app's `onEvent` says so.** An app that
  closed an overlay of its own on Escape in `onEvent` and returned `true`
  was quit all the same: an overlay is not a presentation, and with none
  up the key fell through to the framework's Escape binding, which quit.
  That binding now only dismisses: whether Escape quits is `onEvent`'s
  to say, and the default `onEvent` still quits on it. An app whose
  `onEvent` returns `true` for Escape — Coder, Navigation, Settings,
  AsyncState among the examples — no longer quits on it; Ctrl+C still
  does. `invoke_action app.dismissOrQuit` from a control client, which no
  `onEvent` sees, still quits with nothing presented.
- **A paste reaches a field whose body the last frame did not run.** A
  frame clears every handler and puts back what the graph update
  registers; key, click, tap, drag and wheel handlers ride on their
  view's node, so one whose body was skipped is put back too, but
  `.onPaste` and `.onHover` did not. After a frame drawn only for a
  change elsewhere — a task's, a timer's — a focused field dropped a
  paste until a key was pressed, and a view stopped being told of the
  pointer. Both now ride on the node.
- **A key typed straight after a presentation closes reaches the view
  focus returns to.** The events that arrive between two frames are
  handled together, and the views were brought up to date only when the
  next frame was drawn. A key that closed a modal left focus inside it
  until then, so the next key — from a scripted client, or a fast typist
  over SSH — went to the closed modal and was lost; a second Enter after
  the one that pushed a `NavigationStack` screen reached the link and
  pushed it again. When an event may have presented or dismissed
  something — state `content()` read changed, or a body due to run again
  holds a presentation — the runtime now updates the views before the
  next key or paste, as the frame would, without drawing. Typing, which
  moves no focus, waits for the frame as before.

## [2.3.1] — 2026-11-09 — The caret where it is drawn

A patch release over 2.3.0: an app written for 2.3 compiles unchanged.
A caret in a `PromptInput` or `TextArea` lands where it is drawn — after
a line wraps, and on either side of a wide character — and the emoji
below plane 1 that terminals draw two columns wide are two columns.

### Fixed

- **A `PromptInput`'s caret keeps its column after a wrap.** Word wrapping
  drops the space a line breaks at, and the prompt counted it as drawn: on
  each row after such a wrap a click landed one character before the one
  clicked, the caret was drawn one column past the cursor, and a collapsed
  paste's marker was styled one column off. Up and Down stepped a row's
  width of characters, so they drifted further on every row, and they and
  the scroll position counted the expanded text where the prompt draws a
  marker. Drawing, the caret, a click, Up and Down and scrolling now read
  one projection of the text onto the rows as drawn, markers included. A
  `TextArea` skipped one dropped space where a wrap can drop a run of them,
  and drew no caret at all on a dropped space; a caret there is now drawn
  where the next row starts.
- **A click, Up and Down over wide characters land on the column aimed
  at.** A `TextArea` and a `PromptInput` drew a CJK ideograph or an emoji
  in two columns but read a column as a character, so a click past a wide
  glyph landed characters to the right of the one clicked, and Up and Down
  kept a character count across rows rather than a column. A column now
  means the glyph drawn over it, and either half of a wide glyph is that
  glyph, as a block caret covers both cells and as a `TextInput` already
  placed a click. Up and Down, and a `TextArea`'s PageUp and PageDown, aim
  for the column the caret is drawn in and keep it across rows of any
  content; `TextAreaState.desiredCol` is that display column, and a
  `TextArea` in `.display` mode no longer took the caret's character
  index for it, which sent the first Down from a wrapped row to the next
  row's end. Past a row's last character is the row's end; on a row a wrap
  ends, its last character, so the caret stays on the row clicked.
- **An emoji below U+10000 takes the two columns a terminal gives it.**
  `Character.displayWidth` counted ⭐, ⌚, ⌛, ☔, ♈–♓, ⚡, ⛔, ✅, ❌ and the
  rest of the Emoji_Presentation characters in plane 0 as one column, where
  xterm, VTE, kitty, iTerm2, WezTerm and Ghostty draw them in two, so
  everything after one on its row was drawn a column late. The widths now
  come from a table generated from Unicode 17.0's EastAsianWidth.txt
  (UAX #11: W and F are two columns, marks and ignorable format characters
  none, ambiguous width one), which
  `tools/scripts/generate_width_table.py` rebuilds from a copy of the file.
  A text-default emoji followed by U+FE0F (❤️, ⚠️, a keycap) is two
  columns, as most terminals draw an emoji presentation sequence; a symbol
  in plane 1 that is text by default (🌡, 🖥) is one, as a terminal draws it,
  where every code point from U+1F000 to U+1FAFF used to be two.

## [2.3.0] — 2026-11-09 — Wide characters, drawn where they belong

A minor release: an app written for 2.2 compiles unchanged. CJK text and
emoji reach the terminal in the columns the framework gave them — every
character after one used to land a column late — and a combining mark joins
the letter before it instead of replacing it; text input, tables, the status
bar, forms and the other views that measured text by characters now measure
it in columns. A `ForEach` whose rows only moved is laid out again, and the
repeat in a tree that contains itself is a leaf. In debug builds an app can
record what it draws — from launch, or started and marked over its socket —
and `swtui record render` turns a recording into an asciinema cast. One
addition to the public API: `Cell.isContinuation`, true for the right half
of a double-width glyph.

### Added

- **A debug build records what it draws.** With `enabled = true` under
  `[record]` in `.terminalui/terminalui.toml` (or `swtui enable record`), a
  debug build keeps every frame it draws, from launch until it quits, in a
  `.tuirec` log: one JSON line per frame, holding only the rows that changed,
  each style declared once, with times in whole microseconds, so the same
  session gives the same bytes on macOS and Linux. The log goes to
  `.terminalui/recordings/<app>-<pid>.tuirec`, or to `path` under `[record]`,
  and outlives the app, whose own data dir is removed as it quits; a SIGTERM
  still ends it whole. It is created readable by its owner alone, and a path
  that already names something — a file, a link — is refused, never written
  over. `swtui record dump <log>` prints the screen it ends on, `--at LABEL`
  the screen at a mark and `--frame N` the screen after a frame. The
  recorder is compiled out of a release build, and costs a debug build one
  check per frame while it is off. `DiagConfig` gains `recordOnLaunch` and
  `recordPath`.
- **A running debug build is recorded from outside it.** `swtui record start
  <path>` opens a recording on the screen the app shows now, `swtui record
  mark <label> [--hold 400ms]` names a moment of it, `swtui record stop` ends
  it and `swtui record status` says how it stands; they reach the app as
  `swtui ctl` does, by `--pid`, `--socket` or `--dir`, or the one app running
  from the checkout. Over the control socket they are `record_start`,
  `record_mark`, `record_stop` and `record_status`, answered with the new
  `RecordingInfo` in `RemoteResult.recording`; `RemoteRequest` gains `path`,
  `label` and `holdMs`. A mark is answered once every key sent before it has
  been drawn, so the screen at a mark is the one those keys left, with no
  wait, and its reply names that frame. A hold is how long a picture made
  from the log shows the mark, written into it rather than slept. The
  Python harness gains `terminalui.recording.Recording` for a driver —
  `mark`, `hold` and `live` — and `spawn_and_connect(inherit_terminal=False)`,
  which runs an app as one being recorded: in an xterm with 24-bit colour,
  whatever terminal the harness runs in.
- **`swtui record render` turns a recording into an asciicast.**
  `swtui record render <log> --format cast -o OUT` writes an asciicast v2
  file that asciinema plays: each frame as the bytes the framework itself
  would send a terminal for it, marks as markers and resizes as resize
  events, with a theme from `--palette` (`catppuccin-mocha`, the default,
  or `xterm`). A log with marks plays as its driver scripted it — each mark
  held for its hold, live segments at their real pace rounded to
  `--quantum` (40 ms by default, 20 at least) — and one without plays in
  real time with every pause cut to 2 s; `--clock script|draw` chooses.
  `--at LABEL` renders the screen at a mark, `--from L --to L` the part
  between two. The same log gives the same file on macOS and Linux.

### Fixed

- **A `ForEach` whose rows only moved is laid out again.** Reordering a
  `ForEach`'s elements, with none added or removed, kept the sizes its
  containers had measured for the old order, and the graph's update said
  nothing had changed. A container's size can follow the order of its rows
  — an `HStack` measures only the rows that start inside its width, and
  hands the columns an even split of its spare width leaves over to the
  first of its flexible rows — so a row
  moved to the front of an `HStack` could be drawn cut to the height the
  old order had, its lower lines missing and the view below it drawn in
  their place. A reorder now re-measures the rows' containers and counts as
  a change, as an added or removed row does.
- **The repeat in a `TreeView` that contains itself is a leaf.** The tree
  stopped at an item found among its own ancestors, but expansion is kept
  by id, so the repeat drew an open `▾` with nothing under it, and Enter,
  Space, Left or a click on it closed its earlier occurrence instead —
  folding away the branch the cursor stood in. It now draws a leaf's mark,
  Right, Enter, Space and a click open and close nothing, and Left selects
  its parent, as from any leaf. The earlier occurrence opens and closes as
  before.
- **Text after a wide character is drawn where it belongs.** A CJK
  ideograph or an emoji takes two columns, and the buffer held it in two
  cells, but every frame sent the terminal both: the glyph, which moves the
  cursor two columns, and then the space in its second cell. Everything
  after it on the row landed one column late per wide glyph, and pieces of
  the shifted row stayed on screen after the view that drew them had gone.
  A wide glyph's second cell is now its continuation
  (`Cell.isContinuation`), which output never sends. A frame that changes a
  wide glyph rewrites it whole; a write over either half of one blanks the
  other, as a terminal does; a wide glyph with no room for its second
  column, at the right edge or a clip, is drawn as a space. A combining
  mark that arrives in a span of its own is drawn on the letter before it,
  where it used to replace that letter, and a zero-width character with
  nothing to join is dropped. Views that measured text in characters
  rather than columns measure it in columns: a `TextInput`'s scrolling
  window, prompt and placeholder, a `TextArea`'s wrapping, `Table` cells,
  `StatusBar` sections, `BarChart` labels, a `ProgressBar`'s label, `Form`
  labels, the segmented `Picker`, and the padding of a plain `Text`.

## [2.2.0] — 2026-11-08 — Layout and identity, as SwiftUI's

A minor release: an app written for 2.1 compiles unchanged. Layout and
identity now do what SwiftUI's do where they did not: a `ZStack` child, an
overlay and a background sit at their own size; a `List` or `TreeView` takes
rows of any height; a `Divider` in an `HStack` rules down it; a view given a
new `.id`, or a row a `ForEach` drops, leaves as SwiftUI's does, and a tree
row keeps its identity while the tree opens and closes around it. A `Table`
gains a selection, and a busy app runs its `.task` work. Changes in
behaviour, each under Changed or Fixed: an unsized `ZStack` child, overlay
or background no longer covers the whole stack; PageUp and PageDown move by
the rows drawn; a `Divider` in an `HStack` is vertical; and a debug build
traces only what `.terminalui/terminalui.toml` asks for. Observed state
should change on the main actor — the Known Issues page says why.

### Added

- **`Table(_:selection:scroll:visibleCount:columns:separator:showHeader:)`**
  — a table whose rows a reader can select. The rows are a `List`'s: a `▸`
  cursor on the selected row, the arrows, PageUp/PageDown and Home/End to
  move it, a click to select a row, the wheel to scroll, and only the
  visible window built; the header and its rule stay put above them, and a
  click on either selects nothing. `visibleCount` counts the row lines, the
  `▲`/`▼` indicators included and the header not; `nil` fits the rows to
  the room under the header. Empty, it is still a Tab stop. A table built
  without a selection draws exactly as before.

### Changed

- **A `ZStack` child sits at its own size.** Each child is offered the
  stack's size and takes what it claims, as in SwiftUI, under every
  alignment: all of an axis it claims — a `GeometryReader`, a scroll view,
  a `Divider` across, `.frame(maxWidth: .infinity)`, a stack holding one of
  these — and its measured size on one it does not. Under the default
  `.topLeading` a child that stated no size took the whole stack, so a label
  on top held the pointer everywhere in it and nothing under it could be
  hovered or clicked, its padded rows blanked the layers beside it, and a
  border or background on it spanned the stack. A child that should cover
  the stack says so with `.frame(maxWidth: .infinity, maxHeight: .infinity)`.
  `.overlay` places its content over the base view by the same rule: under
  `.topLeading` an unsized overlay took the base's whole frame, so a mark in
  its corner held the pointer across the base and blanked the rest of its
  row; under the other alignments a `Divider` or `GeometryReader` overlay
  was measured to a dash or a row, and now spans the base. Overlay content
  that should cover the base asks the same way.
- **A `.backgroundView` sits at its own size, where its alignment puts it.**
  Its alignment was ignored and the background drawn over the view's whole
  rect, so a mark meant for a corner sat at the top-leading one and padded
  its row to the view's width. It is now offered the view's frame and
  placed at what it claims, by the rule a `ZStack` and `.overlay` share. A
  background that should fill the view still does, by claiming both axes
  with `.frame(maxWidth: .infinity, maxHeight: .infinity)`. A handler in a
  background no longer takes the pointer from the view drawn over it.
- **PageUp/PageDown in a `List` or `TreeView` move the selection by the rows
  last drawn**, not by `visibleCount`: with rows taller than a line, a page
  of lines skipped rows that were never shown. With one-line rows a page is
  now the rows between the `▲`/`▼` lines — two fewer than before when both
  show.
- **Change observed state on the main actor.** A change made on another
  thread is still safe and never races the graph, but Observation installs
  a view's observers only when its body returns, and reports a change
  before the new value is stored, so a change that lands while a body
  reading it runs is not seen until something else redraws that view.
  `.task` closures, timers and `onEvent(_:)` already run on the main actor;
  hand other work's results back with `await MainActor.run { … }`. This
  corrects 2.0.0, which said a model may change on any thread; the docs'
  Known Issues page explains the gap.

### Fixed

- **A `Divider` in an `HStack` is a vertical rule.** Its documentation
  promised a rule down an `HStack`, but it always drew `─` along its top
  row, so a divider between two columns was a single dash at the top of
  the gap — Storybook's own between its sidebar and page. It now draws `│`
  one cell wide down the height the stack's other children give it, and
  never makes the stack taller; nor does it make a row in a `ZStack` or an
  overlay take the whole width any more. The nearest enclosing stack
  decides, wherever the divider is written in it — a `ForEach`, a
  condition, a view's `body` — and a `VStack` or `ZStack` inside the
  `HStack` rules its own dividers across, as before. A divider behind a
  colour, padding or other modifier that sets no size now spans a stack
  under every alignment too, where under `.center` or `.trailing` it was
  one cell.
- **A busy app runs its `.task` work.** While frames kept coming — an
  animation, a stream of input, a frame longer than its interval — the
  frame loop never suspended, so nothing else on the main actor ran until
  the app fell idle: a `.task` body, a timer's continuation, the end of a
  cursor flash. The loop now gives them a turn after every frame.
- **A cursor flash is always seen.** The flash at a text input's wall was
  timed from the key, so a frame that came later than the flash is long —
  a busy app, a loaded machine — drew the cursor already dark. It is now
  timed from the first frame that draws it lit, and goes out between
  frames, where it can no longer be missed by the redraw that ends it.

- **A `List` or `TreeView` takes rows of any height**, as SwiftUI's `List`
  does. It counted one line a row when it chose which rows to draw, so a row
  of several lines — wrapped text, a `VStack` of a title and a detail —
  overflowed the height it measured, and a size-driven list overflowed its
  frame. The rows are now measured at the width the list is laid out at,
  and placed whole until its lines run out, a line held for `▼` while rows
  remain below; a row taller than the whole list is drawn from its top and
  cut off, and no view reports `componentOverflow` for the lines the cut
  hides. `visibleCount` counts lines, the `▲`/`▼` indicators included, as
  its documentation said; with one-line rows nothing changes. Selecting a
  row below the window brings it in whole at the bottom, the wheel stops
  where the last row is drawn, `▲`/`▼` count rows, and a click on any line
  of a tall `TreeView` row selects that row. Only the rows around the window
  are built, so a list of any length still costs what its window does.
- **A size-driven `List` keeps the selected row in view under its
  siblings.** A list in a stack is laid out twice in a frame, first at the
  stack's size and then at its own, and it followed the selection at the
  first: moving the selection down could leave it below the window.
- **`.overflowOK()` quiets the views around it too.** It kept the views
  inside it from reporting `componentOverflow`, but every view around it —
  the modifier itself included — counted the same clipped cells as its own
  and reported them, so a shadow or banner marked as intended still warned
  once for each enclosing view. Cells clipped inside a marked view now count
  for no view, whether they fell outside its own frame or an enclosing one;
  an enclosing view still reports what its other children and its own
  drawing clip. In debug builds `CellBuffer.clipRejectedWrites` no longer
  counts the cells it excused.
- **A row a `ForEach` drops runs its `onDisappear` and stops its `.task`.**
  When an update removed elements, their rows left without `onDisappear`
  running for them or for any view inside them, and a `.task` started in
  one was never cancelled: it kept running, and kept waking the render
  loop, for as long as the app did. A removed row now leaves as an `if`
  branch that switches away does: `onDisappear` runs for every view in it,
  innermost first, before any row the same update adds appears, and its
  `.task` is cancelled. A reorder removes nothing and runs none. A `List` or
  `TreeView` row scrolled out of its window leaves the same way, as in
  SwiftUI; the row just past the window's edge, kept to be measured, still
  counts as shown. A view that has left no longer runs again when state it
  read changes.
- **A view given a new `.id` is a new view.** `.id(_:)` with a different
  value updated the view in place, so the docs' promise did not hold: its
  `@TerminalState` kept its values, `onAppear` and `onDisappear` did not
  run, and a `.task` in it kept running. Now, as in SwiftUI, the view it is
  applied to leaves as an `if` branch that switches away does —
  `onDisappear` runs for every view in it, innermost first, and its tasks
  are cancelled — and the new one is built, with fresh state, its
  `onAppear`, and its `.task` started. Modifiers written after `.id` belong
  to the view around it and are kept. The same id still updates in place,
  so a row tagged with its own key, as `.scrollPosition(id:)` targets are,
  is unaffected. An id made new each time a body runs, such as `UUID()`,
  rebuilds the view each time.
- **A `TreeView` row keeps its identity while the tree opens and closes
  around it**, as a row of SwiftUI's `OutlineGroup` does. A row was known by
  its place among the rows shown, so expanding or collapsing a node gave
  every row below it a new identity: each was rebuilt, lost its
  `@TerminalState`, ran `onDisappear` and `onAppear`, and had its `.task`
  cancelled and started again. A row is now known by its item's id and its
  ancestors': the rows around a node that opens or closes stay as they
  were, and closing a node runs `onDisappear` only for the rows it hides. An
  item that appears under two parents is a row under each, and Left on a
  row selects its own parent, where it chose the first row with that
  parent's id. A tree whose item contains itself stops at the repeat
  instead of hanging. A `List` row likewise keeps its state when rows are
  inserted above it.
- **A debug build traces what `.terminalui/terminalui.toml` says.**
  `TerminalAppProtocol.devTrace` defaulted, in debug builds, to tracing on
  with a 100-frame limit, and a configuration an app states replaces the
  file's, so the file's `[trace]` section reached no app that did not
  override it: `swtui disable trace` and `swtui set frame_limit` changed
  nothing, and every run traced exactly 100 frames, writing a screenshot
  and a trace file for each. The default is now `nil`, which follows the
  file — and, with no file, as `swtui status` already said, traces nothing;
  `swtui enable trace` turns it on. An app that states its own `devTrace`
  still has it in place of the file's settings.

## [2.1.0] — 2026-10-24 — The pointer, as a desktop's

A minor release: an app written for 2.0 compiles unchanged. The mouse does
what it does on a desktop — clicks that count and know their modifiers,
drags, right-click menus, a caret placed by a click, a wheel that scrolls
what is under it and hover on what is drawn on top — and the panels an
agent's review needs: an inspector beside the content, and groups that
fold. Every tutorial step is now built and run against the page that
teaches it. One change in behaviour: the wheel no longer reaches
`.onKeyPress` as arrow keys (see Changed).

### Added

- **`.inspector(isPresented:content:)`** — a panel in a column taken off the
  trailing edge of the view it is declared on, that view's full height and as
  wide as its content; the view beside it is laid out narrower, as beside
  SwiftUI's. Unlike SwiftUI's it holds the keyboard while it is up, as a
  dialog does: focus moves in, Tab stays inside, a click beside it reaches
  nothing, and focus returns when it closes. Bind Escape in its content to
  close it.
- **`TerminalAppProtocol.windowBackground`** — the colour the terminal
  itself takes behind the app (OSC 11), which also fills the padding a
  terminal draws around its grid, so an app's colour reaches the window's
  edge rather than stopping a frame short of it. Read every frame, so it can
  follow a theme; the terminal's own is put back (OSC 111) however the app
  ends, a crash included. `nil`, the default, leaves the terminal alone.
- **Taps that count clicks and know their modifiers**: `TapGesture`,
  `.gesture(_:)` and `.onTapGesture(count:perform:)`, as in SwiftUI. A
  press of the same button on the same cell within 500 ms continues a run
  of clicks, as AppKit counts them, so `.onTapGesture(count: 2)` opens what
  `.onTapGesture` selects; `TapGesture().modifiers(.ctrl)` takes only
  Ctrl+clicks. `.onClick` still takes every left click.
- **Drags**: `DragGesture` and `.gesture(_:)`, as in SwiftUI — `onChanged`
  as the pointer moves with the button held, `onEnded` at the release, each
  with where the drag started, where it is and how far it has come. The
  drag belongs to the view pressed and follows the pointer out of it.
  The framework's own controls drag too: a `SplitView`'s divider resizes
  the panes either side and writes the new ratios to its `SplitState`, a
  scrollbar scrolls along its track, and a `Slider` slides from its track.
  `swtui ctl` and the harness client send drags (`mouse_drag`).
- **`.contextMenu(menuItems:)`** — a menu where a view is right-clicked, as
  SwiftUI's. It opens at the cell clicked, kept on the screen, and holds the
  keyboard while it is open; choosing an item runs it and closes the menu,
  and Escape or a press outside closes it alone. The secondary button had
  reached nothing.
- **A click places the caret** in `TextInput`, `TextArea` and `PromptInput`,
  on the character it lands on — through the line-number gutter, wrapped
  rows, a scrolled view, the caret's own cell and wide characters; inside a
  collapsed paste, at its nearer edge. A click focused the field and left
  the caret where it was.
- **`TerminalAppProtocol.linesPerWheelNotch`** — how many lines a notch of
  the wheel scrolls; 3 by default, as before.
- **`DisclosureGroup`** — a label that folds its content away: Enter, Space
  or a click flips it, → opens and ← closes it. Closed, its content takes no
  rows, so a pane of a stacked panel folds with one.
- **Coder reviews its changes**, as Claude Code's `/diff` panel does: Ctrl+R
  opens it in the sidebar's place, a third of the window, on what git holds
  uncommitted — read again every second while it is open, so a file changed
  meanwhile appears. The files fold under their summary; below them every
  file's change is stacked in one scroll, each under its own header and
  folding on a click there, and choosing a file scrolls to it. ←/→ switch to
  the session's changes or the last commit's. A settings dialog (Ctrl+O)
  makes the review full-screen.

- **A diff's changed rows take their status as a ground, and its code can be
  highlighted.** `Theme` gains `addedBackground` and `removedBackground`: by
  default the ground mixed a fifth of the way toward `success` or `error`,
  which on the terminal's own ground — the stock theme — is no tint at all.
  `DiffView` paints each changed row's whole width in them, and
  `.diffLanguage(_:)` highlights the code with the lexer registered for the
  language, the `+` and `-` keeping the status colour. A theme that states
  its own tint is used as stated.

### Changed

- **The wheel is not a key.** It climbs from the view under the pointer to
  the first that moves for it — a scroll view on its axis, or a `List`,
  `TreeView`, `DiffView` or `TextArea` — and only moving counts, so the end
  of an inner list hands it to the view holding it, and a vertical wheel
  over a horizontal scroller reaches the vertical one around it. Delivered
  as ↑/↓ it moved a list's selection and a text field's caret, cleared a
  selection, and reached every `.onKeyPress(.up)` above the pointer. Over a
  `List`, `TreeView` or `TextArea` it now scrolls the view and leaves the
  selection and caret where they are. An app that read the wheel from
  `.onKeyPress` reads `MouseEvent`s in `onEvent` instead.
- **Shift turns the wheel sideways**, and a tilting wheel's ticks arrive as
  shift-wheel, until `MouseEventKind` can grow cases of its own in 3.0.
- **The wheel reaches the content beside an open `.inspector`**; clicks
  still do not.

### Fixed

- **An idle app built with Thread Sanitizer quits on SIGTERM.** The signal
  reached the main thread, asleep in a wait TSan does not intercept, and TSan
  held its handler until the thread woke, which an idle app's never did. The
  signals the runtime handles — SIGINT, SIGTERM, SIGHUP, SIGWINCH — now go to
  its input thread alone, which waits for what their handlers write; while
  the app runs, they are blocked on the thread that called `run()`, and on
  threads it starts.
- **A stack holding a view that takes the width it is offered takes it
  too**, as in SwiftUI. An `HStack` with a `Spacer`, nested in another,
  stayed at its natural width, so what followed the `Spacer` never reached
  the edge; and a `.frame(maxWidth: .infinity)` with an alignment placed such
  a child at its natural width rather than giving it the frame's. A `Spacer`
  in a `VStack` stretches only down it, and does not make it wide.
- **A wrapped line in a numbered `TextArea` continues under its start.**
  Continuation rows were indented one cell less than the first.
- **What a `ForEach` row reads redraws it.** A row closure runs after the
  body holding the `ForEach` has returned, so what it read from an
  `@Observable` model was tracked by no body: a list whose rows read the
  selection kept its old marks when only the selection changed. It was
  hidden while a `SplitView` rebuilt its panes on every update.
- **A `SplitView`'s panes keep their state.** It rebuilt them from nothing
  on every update, so a pane's `@TerminalState` reset whenever anything
  above the split drew again, and on every resize. Panes are reconciled by
  position, as a stack's children are.
- **A view disabled after it was drawn no longer takes clicks or keys.** Its
  handlers, kept on the graph node so a cached update can restore them,
  were restored every frame after `.disabled()` too.
- **Hover reaches only what is drawn on top.** `.onHover` fired for every
  handler whose rect held the pointer, so a card under a badge lit with the
  badge; now the handler a click there would reach is hovered, with those
  holding it. A `ZStack` child that states its size — a
  `.frame(width:height:)` — is laid out at that size rather than over the
  whole stack, where it caught the pointer everywhere.
- **A `List` row takes its own clicks.** The row was found by counting lines
  from the list's top, so on rows taller than a line a click selected the
  wrong one.
- **The pointer reaches only what a viewport shows.** Rows scrolled out of a
  scroll view kept rects over the header and footer around it, and a click,
  a wheel or a hover there found a row nobody could see.
- **The mouse protocol is read as xterm writes it.** Sideways wheel ticks
  (codes 66, 67) were both read as wheel-down; the back and forward buttons
  (code 128 and up) as a left click; a zero coordinate as −1; and a report
  cut off by typing swallowed keys until a literal `M` arrived.
- **A `Button` in a clickable row runs its own action**, and a click handler
  above the control clicked gets coordinates in its own view rather than in
  the control's.
- **A `Slider` click on its label or its value no longer sets the minimum or
  maximum**, and `Slider`, `Stepper` and `TabView` measure labels in cells,
  so a label of wide characters puts the clickable parts where they are
  drawn.
- **A `DiffView` stops at its last page** instead of scrolling into blank
  rows, and pages by its own height.
- **Hover follows content scrolled under a still pointer**, instead of
  staying on the row scrolled away until the pointer moved.
- **A `List` given no `scroll` binding keeps its own offset**, as its
  documentation said it did. It worked its window out from the top every
  frame: moving the selection back up snapped the window to the top while
  the selection was still in view, and a click on a row of a scrolled list
  chose the row that many places from the top.
- **An empty `List` is a Tab stop**, as SwiftUI's is. A list whose rows
  arrived after its screen opened was skipped when focus was placed, and
  focus stayed wherever it had gone.
- **A view behind `.overlay`, `.background` or `.modal` keeps its
  flexibility.** Those modifiers were treated as fixed size, so a flexible
  transcript under one took its whole natural height and pushed the rows
  below it off screen.

- **Side by side, a diff's columns line up.** The separator sat wherever the
  left line ended, so a long line pushed its row's `│` out past the others.
  Every left half is as wide as the widest one in view, counted in cells.

## [2.0.1] — 2026-10-24 — Runs on small machines

A patch release: nothing a 2.0.0 app writes changes. An app on a machine
with one or two cores no longer hangs, a colour stated on a control is the
colour it draws in, and the documentation, tutorials and their pictures
describe 2.0 as it is.

### Added

- **The tutorials teach 2.0, and every picture in them is made from their
  own code.** The previews, chapter animations and cards had been made by
  hand and showed 1.0; `tools/scripts/record_media.py` now records each from
  the code step it illustrates, with the tapes in `tools/recordings/`. Along
  the way the course was corrected: a prompt no longer quits on `q` (a task
  called "quick fix" ended the app) and gives the list its arrows instead of
  recalling history with them; the selection stays on rows the filter shows;
  leaving the Tasks tab no longer reloads it over the user's changes; a
  saved empty list stays empty; and the chart, focus and debug-tool
  instructions match what 2.0 does. Each chapter's finished code is a
  download now, so a chapter that builds on another links to its start.

- **`swtui` is a product,** so an app's own package can drive the debug build
  it is running: `swift run swtui ctl screenshot` from the app's directory.
  As a bare target it ran only from this checkout.

### Fixed

- **An app runs on a machine with one or two cores.** The input loop blocks
  in `poll()` between events for the app's whole life, and it ran as a
  detached task, holding one of Swift's cooperative pool threads — one per
  core — for good. Where the pool is a thread or two wide, timers and every
  task the app started waited behind it: on a one-thread pool an app did
  not even answer its control socket, and on CI's three-core macOS runner
  the test suite, which starts several such loops at once, deadlocked. The
  input loop has a thread of its own now.
- **Storybook's code panel wraps cleanly, and is highlighted.** It wrapped
  code by hand to a width it guessed, and a continuation line overflowed it:
  `Text("row 2").foreground(.yellow)` broke into a fragment, a blank line and
  an unindented tail — on the README's tour. The panel is a `CodeView` now.
- **A colour stated on a control is the colour it draws in.** `Button`,
  `Toggle`, `Picker`, `Slider`, `Stepper`, `Gauge`, `TextInput` and
  `TextArea` painted themselves in the theme's foreground beneath anything
  stated above them, so `.foreground(.red)` on a button did nothing — and a
  dialog's destructive action, which states the theme's destructive colour
  that way, came out in plain foreground. A control now takes a colour
  stated above it, as SwiftUI's foreground style does, and the theme's
  foreground where none is; disabled, it stays muted.
- **The inspector names the view under the cursor, not a `Spacer`.** A
  spacer draws nothing, so the stacks skipped it when they placed their
  children, and it kept the whole stack as its rect. Hit testing searches the
  last child first, so a trailing spacer owned every point in its stack: the
  F3 inspector and `swtui ctl probe` named `Spacer` over a task row, a header,
  a detail pane. A spacer has the slot it takes now.

### Changed

- **Every page of the documentation says something.** 2.0.0 published 92
  public symbols with no documentation, beside some 3,500 pages that only
  repeated others: every view listed every modifier again as a page of its
  own, and each `Equatable` type had a `!=` page. The site is built without
  the repeats now, a view's `body` and a modifier's `ModifierType` — plumbing
  no reader calls — are kept off it, and the rest are documented: what each
  `Theme` role derives from when a theme leaves it out, what `DefaultTheme`
  states for each, and the edges, markdown and timeline members besides.
  `check_doc_pages.py` holds CI to it.

## [2.0.0] — 2026-10-24 — Themed, SwiftUI-shaped, hardened

Every component now draws in the app's theme, from a ramp of semantic roles
that derives what a theme leaves unstated. Much more of SwiftUI's vocabulary
is here: stack alignment, edge padding, `.task`, `@Binding`, the two-way
`.scrollPosition`, `.defaultScrollAnchor`, `.prefersDefaultFocus` and
`.onScrollTargetVisibilityChange`. Markdown and code views come with it. The
runtime underneath was hardened against what an agent-chat app does to it:
idle apps cost nothing, signals and crashes restore the terminal, races
found by the Thread Sanitizer are gone, and layout measures what it lays
out.

It is a major release because a few things a 1.x app could write no longer
compile. Everything that could be kept compiling was, and the public API is
now checked against the last release on every change.

### Upgrading from 1.x

- **A `switch` over one of these enums needs its new case:**
  `BorderStyle.halfBlock`, `TextWrapMode.truncate(_:)`,
  `DotMatrixText.RenderMode.halfBlock`,
  `TerminalRuntimeError.wakePipeUnavailable` and
  `FrameworkWarningCode.debugSocketUnavailable`.
- **`TextArea.theme` is a `SyntaxTheme?`.** `nil`, the default, takes the
  app theme's `syntax` colours; read it with `?? .defaultDark` where a value
  is needed.
- **The graph's internals changed shape.** They are public for the renderer,
  the inspector and remote control, and an app rarely touches them:
  `ModifierEffect.background` takes a `Color?`, `.padding` an `EdgeInsets`,
  `.border` a style, colour and edges, and there is a new `.prefersDefaultFocus`
  case; `PaddingModifier.ModifierType` is `EdgeInsets`;
  `AttributeGraph.hasDirtyNodes` and `AttributeNode.containmentDepth` are
  read-only; and a `RemoteControlRuntime` implements
  `remoteTerminalInputTaken()`.
- **Some things behave differently** — see Changed below. Most visible:
  `GeometryReader` is greedy, as in SwiftUI; `TextInput`, `TextArea` and
  `PromptInput` draw their cursor only while focused; in `TextArea`, Ctrl+Y
  yanks and Ctrl+Shift+Z redoes.
- **A theme that states `muted` keeps working.** The ramp names it
  `foregroundMuted` now, and a theme may state either.

### Added

- **`DotMatrixText` half blocks and gradients.** `mode: .halfBlock` packs two
  dot rows into each cell with `▀ ▄ █`: solid letters four rows tall, the
  wordmark style of agent TUIs such as Crush. `.gradient(from:to:)` and
  `.gradient(through:)` sweep a colour ramp across the letters, one step per
  column, so each column is one colour from top to bottom, in every mode.
  `columns` says how many columns the letters span, to size a rule or a
  caption that lines up with them. A switch over `DotMatrixText.RenderMode`
  needs the new case.
- **`DiffLine` is `Equatable`**, so a model holding a diff can be too, and a
  view handed one compares it by value.
- **`.prefersDefaultFocus(_:)`** — a view asks for keyboard focus when
  nothing holds it, at launch most of all; without one, the first focusable
  in Tab order takes it, as before. A chat whose transcript comes before its
  composer puts it on the composer, so typing works at once. On a
  container, the first focusable inside it is the one; a dialog pulls focus
  to the view in it that asked. Tab order is unchanged. SwiftUI's modifier,
  with the whole app as the namespace.
- **`.onScrollTargetVisibilityChange(idType:threshold:_:)`** — learn which
  `.id(_:)`-tagged views in a `ScrollView` the reader can see, whenever that
  set changes. A view counts once `threshold` of it is in the viewport,
  half by default. Reported once a frame is drawn, so the offset a tail
  anchor or a position binding settled on is the one reported; what the
  action sets is drawn in the next frame. SwiftUI's API, with `.id(_:)`
  marking the targets.
- **`BorderStyle.halfBlock`** — a frame of half blocks, `▛▀▜ ▌ ▐ ▙▄▟`, each
  leaning toward the content, so it hugs what it encloses. On the leading
  edge alone, `.border(.halfBlock, edges: .leading)`, it is the thick `▌`
  rail Crush marks a focused message with. A switch over `BorderStyle`
  needs the new case.

- **Remote control: input of every kind is drawn before the next reply.** The
  new `terminal_input` command reports what a debug app has taken from its
  terminal: how many bytes it has turned into events, and the size of the last
  resize. The Python client's `paste`, `write_raw` and `resize_terminal` return
  once the app has taken their input, as socket input already did. A test can
  assert straight after typing, with no wait or sleep. `wait_for_frame`, which
  returned quietly when no frame came, is gone; for work that lands in its own
  time, wait on a condition with `wait_until`. The smoke suite dropped 183
  waits and now runs in 10s instead of 25s.
- **`CursorFlash`, as `@TerminalEnvironment(\.cursorFlash)`** — the focused
  cursor's flash at a wall, which a running app supplies. An input that draws
  a cursor of its own reads `isLit` while it holds focus, as the framework's
  inputs do.
- **Users can keep their own editing keys, if the app lets them.** An app
  opts in with `TerminalAppProtocol.userKeymap` — `.configFile(named:)` for
  `keys.toml` in the user's config directory (`$XDG_CONFIG_HOME`, or
  `~/.config`), `.file(at:)` for any other — and the file's bindings lie over
  the app's keymap. The file is TOML, keys written as `ctrl+k` or
  `shift+enter`; a line that cannot be read is printed with its number and
  the rest still applies. `.allowsUserKeymap(false)` keeps a subtree's keys
  the app's. Coder reads `~/.config/coder/keys.toml`. `swtui keys` lists the
  commands and their keys, and `swtui keys --check <file>` checks a file.
  An app reads the file's problems from `@TerminalEnvironment(\.userKeymap)`
  to show them, as stderr is hidden once it has the screen.
  `InputBinding(keySpec:)` reads a chord as a person writes it, and
  `TOMLParser.document(_:)` reads quoted keys, string arrays and comments
  after a value, with the line of each.
- **One keymap for text editing, the same in every input.** TextInput,
  TextArea and PromptInput perform one set of named `TextEditCommand`s —
  Ctrl+A/E and Home/End to the line's ends, Alt+B/F and Alt+←/→ by word,
  Ctrl+K and Ctrl+U to kill to either end of the line, Ctrl+W back to
  whitespace, Alt+Backspace and Alt+D a word, Ctrl+Y to yank the last kill,
  Ctrl+Z / Ctrl+Shift+Z to undo and redo — through one engine. These are
  readline's keys, which Claude Code, Codex and Crush follow, and which macOS
  terminals send for Command and Option chords: Cmd+← arrives as Ctrl+A.
  `TextKeymap.standard` holds them, and `.textKeymap(_:)` rebinds keys for
  a subtree. A key binds an ordered list of commands, and the focused input
  performs the first that means something to it, as a key goes up Cocoa's
  responder chain: Enter is `[.submit, .insertNewline]`, so a prompt sends,
  an editor starts a line, and a single-line field leaves Enter to the app;
  Up and Ctrl+P are `[.moveUp, .previousHistory]`; Enter with any modifier
  is a new line. A prompt that takes Enter as a new line and sends on
  Shift+Enter is two bindings. `merging(_:)` replaces a key's list, and an
  empty list unbinds it. `TextEditCommand` is an open name, as `ActionID`
  is, so a keymap can bind a command the framework does not declare. One
  `KillBuffer` serves the app, so a kill in one input yanks into another;
  `\.killBuffer` gives a subtree its own. A key whose commands have nothing
  to do passes on to the app, as Ctrl+D on an empty line does in readline.
- **A `crash` remote command** (debug builds) — the app raises SIGSEGV on its
  own main thread, as a fault in its code would; the Python client's `crash()`
  sends it. Crash tests that sent the signal with `kill` passed or failed by
  chance under Thread Sanitizer.
- **`.scrollPosition(id:anchor:)` with a binding** — SwiftUI's two-way scroll
  position. Set the binding and the view with that `.id(_:)` scrolls into
  sight, at the anchor; scroll, and the binding is set to the view now at the
  anchor. The view is moved only when the bound id changes, so a reader can
  scroll away from it.
- **`.defaultScrollAnchor(_:)`** — where enclosed `ScrollView`s open, and what
  they keep in view as their content changes size. `.bottom` is a transcript's
  tail: it opens on the latest entry and follows new ones in; scroll away and it
  stays where it was left, scroll back to the end and it follows again. SwiftUI's
  name and meaning, with `Alignment` in place of `UnitPoint`.

- **`PromptPrefix` and `.promptPrefix(_:)`** — replace a `PromptInput`'s prompt
  glyph with a column drawn per row and for focus, such as Crush's composer:
  `>` on the first row while focused, `:::` on the rest. Every row's prefix is
  the stated width, and the text wraps in what is left.
- **`PromptInput(placeholder:)` and `PromptInput(minimumHeight:)`** — a faint
  placeholder while the buffer is empty, with the cursor on its first
  character; and a floor on the prompt's height, the rows past the text
  carrying the prefix's continuation.
- **`VStack(alignment:spacing:)`, `HStack(alignment:spacing:)`,
  `ZStack(alignment:)`** — with `HorizontalAlignment`, `VerticalAlignment` and
  `Alignment` value types. The defaults are `.leading` / `.top` rather than
  SwiftUI's `.center`: every layout written against this framework assumed
  top-left placement, and a centring default would silently move all of them.
  Spacing defaults to none, the unit being a whole cell.
- **`alignment:` on `frame`, `overlay` and `backgroundView`.** A view smaller
  than its frame now has a stated placement rule, and an overlay can be pinned
  to a corner — `.overlay(alignment: .topTrailing) { … }` for badges, close
  buttons and corner indicators. An overlay aligns within the *base view's*
  frame, not the rect its parent handed down, so a badge pins to the thing it
  belongs to rather than to the screen edge.
- **`.task { }` and `.task(id:)`** — async work owned by a view: started when it
  appears, cancelled when it leaves, restarted when the id changes. The action
  is `@MainActor`, so an app touches its `@Observable` model inside it the same
  way it does in `onAppear`, with no hop and no wrapper.
- **`.padding(_ edges:_ length:)`, `.padding(EdgeInsets)`, `Edge` and `Edge.Set`**
  — padding on the sides you name, in SwiftUI's words. A message keeps a column
  of room beside its rail without blank rows above and below it.
  `BorderEdges` is now `Edge.Set`, so borders and padding name their sides
  alike; existing `.border(edges:)` calls are unchanged.
- **`WidthReader`** — hands its content the width it is given and is as tall as
  that content is at that width: the container for text that wraps, rows that
  truncate, and a prompt that grows. The content receives the width only, so it
  cannot read back the height it decides.
- **`@Binding`, `$value.property` and `Binding.constant(_:)`** — `Binding` has
  SwiftUI's shape. A child view that edits a value it does not own declares it
  `@Binding var value`; `$value.field` derives a binding to one property, writing
  the whole value back; `.constant(x)` reads `x` and ignores writes. Hand-built
  `Binding(get:set:)` still works.
- **`MarkdownStyle` and `.markdownStyle(_:)`** — restyle any markdown element
  per subtree: colour, background, weight, and a prefix and suffix, so headings
  can keep their `##` markers and inline code can be a padded chip. Every field
  starts unset and an unset field keeps the theme default, so a style states only
  what it changes. A heading level beats every heading, which beats the whole
  document (`text`), which beats the default; `text.background` fills the whole
  document, blank rows included.
- **`CodeView`** — read-only source, highlighted by language and numbered from
  any line, so an excerpt keeps the numbering of the file it came from. Long
  lines follow `.wrap(_:)`; a wrapped line continues under its code, not under
  the gutter. It takes no focus.
- **`Theme.syntax`** — code colours are a theme role, like `border`. `CodeView`,
  `MarkdownView`'s fenced blocks and a highlighting `TextArea` all follow it;
  the stock value is `SyntaxTheme.defaultDark`, the palette they drew before.
- **`.syntaxHighlighter(_:for:)` and `SyntaxHighlighters`** — register a lexer
  for a language, and every view handed that language uses it. Registration
  adds to what a subtree inherits rather than replacing it. Swift is standard.
- **`transformEnvironment(_:transform:)`** — edit an inherited environment value
  for a subtree instead of replacing it. SwiftUI parity.
- **`SyntaxHighlighter.highlight(lines:theme:)`** — colour a document line by
  line with tokenizer state carried across lines; stretches a lexer leaves
  unclassified are drawn plain rather than dropped.
- **`ScrollbarStyle` and `.scrollbarStyle(_:)`** — the glyphs a scroll view's bar
  is drawn with, per subtree: `.thin`, `.block`, `.hairline`, or your own. The
  edge arrows are their own optional `ScrollEdgeMarkers`, so they can go while
  the bar stays.

### Changed

- **Every component draws in the app's theme.** TabView, TreeView,
  HunkDiffView, StatusBar, TextInput's prompt and placeholder, Form's
  section headers, the empty placeholder and Navigation's missing-screen
  text drew gray, white, cyan, magenta and a fixed gray band whatever theme
  was set. Tabs take `foregroundEmphasis`, `foregroundMuted` and
  `separator`; a tree's arrows, connectors and rows take `foregroundMuted`,
  `accent`, `separator`, `foregroundEmphasis` and `foreground`; a hunk
  diff's lines take `success`, `error` and `foreground`, as `DiffView`'s
  do, its headers `info`, its cursor `accent` and a locked range
  `attention`; a status bar's band is `backgroundRaised` and its text
  `foreground`, with key hints' keys in `foregroundEmphasis`; a field's
  prompt is `foregroundMuted` and its placeholder `foregroundFaint`, as
  PromptInput's are. A colour stated on the view still wins:
  `StatusBar(background:foreground:)` and `keyHints`' colours now default
  to `nil`, meaning the theme's, and a `TreeViewStyle` colour left unset is
  the theme's — read unset, it gives the stock colour, as it did. On the
  stock theme, whose raised ground is the terminal's own, a status bar has
  no band and its text is the terminal's: pass `background:` to keep one.
  Hunk headers are blue where they were magenta, a hunk diff's context
  lines are the terminal's text colour where they were gray, and the tab
  separator is gray where it was a darker gray. `StatusBarSection` and
  `StatusBarAlignment` are `Equatable`.
- **One spelling for keys.** The debug keybindings, `swtui bind`, a user's
  `keys.toml` and the remote control's `send-key` read keys through one
  grammar, `KeyCombo`, where each had its own and they disagreed: `meta` is
  Alt everywhere now, `space` and `F13`–`F24` are keys everywhere, and an
  unknown modifier in `send-key` is an error where it was dropped.
- **`terminalui.toml` is read as TOML.** A comment after a value is no
  longer part of it, and quoted keys and escapes are read; a value TOML
  cannot read — an unquoted word — is skipped where it used to be taken as
  text.
- **Ctrl+Y yanks in TextArea; redo is Ctrl+Shift+Z.** Ctrl+Y was a redo
  alias there, and nowhere else. To keep it,
  `.textKeymap(.standard.merging([.keyboard(.character("y"), .ctrl): [.redo]]))`.
- **Word movement in TextArea goes by letters and digits**, as Alt+B/F do in
  readline and Emacs: Ctrl+←/→ stopped only at whitespace, so `path/to/file`
  was one word. Ctrl+W still deletes back to whitespace.
- **`TextArea` draws in theme colours.** Its literal cyan cursor, blue
  selection, grey gutter and disabled text are now the theme's `accent` (with
  `foregroundEmphasis` under the cursor), `backgroundSelected`,
  `foregroundMuted`, and `foregroundFaint` for the `~` rows past the end. The
  stock theme reproduces the old colours, except the `~` rows: they were a
  darker 256-colour grey and are now `foregroundFaint`.
- **`TextInput` and `TextArea` draw their cursor only while they hold focus**,
  as `PromptInput` now does. Two fields both showing a cursor left the user to
  guess which one keys would reach.
- **`PromptInput` draws its cursor only while it holds focus, in theme
  colours.** The cursor was drawn whether or not keys would reach the prompt.
  Its literal cyan, white and greys are now the theme's `accent` (prompt glyph,
  cursor), `foregroundEmphasis` (the character under the cursor),
  `foreground` (text), `foregroundMuted` (collapsed pastes, the paste hint,
  the badge on `backgroundRaised`) and `foregroundFaint` (placeholder).
- **Resolving TerminalUI now clones nothing.** `swift-docc-plugin` was declared
  unconditionally, so every consumer fetched it and `swift-docc-symbolkit` to
  build a package that references neither — SwiftPM has no dev-only dependency.
  It is opt-in behind `TUI_BUILD_DOCS=1`, the same shape the strict-warnings
  gate already used. Building documentation is unchanged:
  `TUI_BUILD_DOCS=1 swift package generate-documentation`.
- **Framework-drawn affordances take theme roles.** The scrollbar thumb and edge
  arrows use `borderActive`, its track `separator`, the focus bar `accent`, and
  the read-only and hover bars `foregroundMuted`. The stock theme's values are
  the colours drawn before. The default scrollbar thumb is now a heavy line
  (`┃`) rather than a full block; `.scrollbarStyle(.block)` keeps the old one.
- **`GeometryReader` is greedy, as in SwiftUI.** It fills what it is offered, and
  when a container that sizes to its content measures it, it claims nothing.
  It used to report the height of whatever its content had last been built at,
  and three passes built it at three sizes, so a parent's measurement depended
  on which ran last. Content whose height follows from its width belongs in
  `WidthReader`; `TextInput`, `PromptInput` (`.fixed`/`.unbounded`), `TabView`,
  `StatusBar` and `BarChart` moved there.
- **Markdown rows paint only the fills something stated.** Prose no longer
  paints the theme's ground behind its text, so markdown inside a panel of
  another colour shows that panel; a code block's fill now reaches the edge of
  its column instead of stopping where its text does.
- **A markdown quote keeps a column of room beside its rail** (`┃ quoted`),
  on every row it wraps to, instead of the rail touching the text.
- **`PaddingModifier` carries `insets: EdgeInsets`** instead of `amount: Int`.
  Code that read `amount` reads `insets`; `.padding(n)` itself is unchanged.
- **`TextArea(theme:)` is optional and follows `Theme.syntax` when omitted.** The
  stored `theme` property is now `SyntaxTheme?`; passing a theme still wins.
- **`DiffView` takes focus only when it has rows below its viewport,** and draws
  in theme roles (`success`, `error`, `foregroundMuted`, `foregroundEmphasis`,
  `separator`). A diff that fits is content: it no longer becomes a Tab stop
  that swallows the arrows meant for its container.

### Deprecated

- **`DefaultTheme.muted`** — renamed `foregroundMuted`; it still reads and
  sets the muted step. `Theme.muted` itself stays, for themes written for
  1.0.
- **`PaddingModifier.amount`** — padding may differ by edge; read `insets`.
- **`BoundaryFeedbackProbe`.** The environment's `boundaryHit` action already
  routes a hit to the subtree's bell and `.onBoundaryHit` callback; a test
  supplies those and reads what they received. It keeps working until the
  next major version.
- **`StdinByteSource.shutdownReadFD`.** The runtime's input source now owns
  its wake pipes, and nothing sets this global any more. A source made
  without pipes still honours it until the next major version.
- **`BoundaryFeedbackEmitter.emit(reason:env:callback:)` and `bellSink`.** No
  input calls them any more: they read the environment's `boundaryHit`
  instead, and the bell is the environment's `\.bell`. `bounceSink` stays the
  `.bounce` hook. Both keep working until the next major version.
- **`.scrollPosition(id:)` with a value.** It re-applies its target every
  frame, so a reader cannot scroll away from the view it names — the Storybook
  sidebar snapped back to the selected page under the wheel. Bind the position
  with `.scrollPosition(id:anchor:)`, or follow a tail with
  `.defaultScrollAnchor(.bottom)`. It keeps working until the next major
  version.

### Fixed

- **A debug app's output is its owner's alone.** A debug build traces its
  first frames — every key typed in them — and keeps screenshots and its
  control socket in `/tmp/terminalui-{hash}-{pid}/`, a name any local user can
  predict. The directory was made with the default mode, readable by every
  user on the machine, and one another user had made there first was written
  into all the same. It is created for its owner alone now, and a directory
  that is not — another user's, a link, one others can read — is refused: the
  run writes no diagnostics, opens no socket, and says why. Release builds
  never had any of this.

- **A theme written for 1.0 lost its `muted` colour.** Components read
  `foregroundMuted` now, and `muted` had become an extension alias, so a
  theme's own `muted` still compiled and was ignored: its hints and
  placeholders came out gray. `muted` is a `Theme` requirement again, and an
  unstated `foregroundMuted` takes it. `DefaultTheme().muted = …` compiles
  again too, deprecated in favour of `foregroundMuted`.
- **`TextWrapMode` is `Hashable` again**, as it was in 1.0 — adding
  `.truncate` had dropped the conformance. `TextTruncationEdge` is too.
- **`PaddingModifier.amount` is back**, deprecated: padding may differ by edge
  now, so it reports the widest side, and `insets` has each.

- **Braille `DotMatrixText` drew a blank column after the last letter** when
  the dots came to an even width: the gap after each letter was added after
  the last one too, and the trim meant to remove it looked for spaces, which
  braille never draws.

- **Scrolling to a view lands on it, however its content wraps.**
  `.scrollPosition(id:anchor:)` and scrolling to the focused view worked out
  where a view started by measuring everything before it at no width, as if
  nothing wrapped, and by stacking views with no spacing and no insets. In
  a chat transcript — wrapped messages, a gap between them, a rail on each
  — bringing an entry into sight scrolled when it was already in sight,
  and to the wrong place when it was not, and the id reported for the top
  was another entry's. Positions are now worked out as the frame is drawn:
  at the width the content wraps at, with each stack's spacing and each
  modifier's insets.
- **Views leave modified navigation keys to the app.** A scrollable
  `ScrollView`, `List`, `TreeView`, `DiffView`, `HunkDiffView`, `Picker`,
  `TabView`, `Slider` and `Stepper` took Shift+↓, Ctrl+↑ or Alt+PageDown as
  the plain key, and a view sees a key before the app's bindings, so an app
  could not bind a modified arrow, PageUp, PageDown, Home or End anywhere a
  focused view moves by them. They move on the plain keys only now.
- **A TreeView or a segmented Picker on a themed panel no longer punches
  holes in it.** Every tree row, selected or not, painted the terminal's
  own ground, and every unselected segment the theme's window ground, so
  on a raised sidebar or sheet each showed a stripe of another colour. A
  row and a segment now keep the ground they sit on; only a selected row
  whose style states `selectedBackground`, and the selected segment, paint
  a fill.
- **A debug socket that cannot be opened says why.** A path too long for a
  socket address, which `use_tmp = false` makes under a deep checkout, was
  cut to fit, so the app listened, and `swtui ctl` connected, somewhere
  other than the path. Remote control and the debug stream also said
  nothing when they could not listen. Such a path is now refused, and the
  new `FrameworkWarningCode.debugSocketUnavailable` warning says what
  failed.
- **A remote-control client that reads slowly no longer stalls a debug app.**
  A reply larger than the socket's buffer, such as a whole app's tree, was
  written in a loop that slept on the app's main thread until the client
  read it. A client that never read froze the app. A reply now waits on its
  own connection and goes out as the socket drains, and that client's next
  request waits until it has taken it, as one request, one response
  intends. A slow client holds up only itself, and one that never reads
  costs one reply.
- **Ctrl+C, or any terminating signal, quits at once during a paste the
  terminal never finished.** The parser gives a bracketed paste's end 3s to
  arrive, and its reads watched stdin and the shutdown pipe but not the
  signal's wake, so the quit waited all 3s. The input source now owns all of
  its wake pipes, and a wake to stop ends a read at once. What the parser had
  made of the unfinished sequence is dropped, as it is on a hang-up.
- **An app comes up focused.** The first frame, drawn before the event loop
  starts, took a render path of its own that skipped auto-focus. Every app
  drew an unfocused first frame and focused only on the loop's next one, and
  a key that arrived in between went nowhere. The first frame now takes the
  path every other frame takes.
- **A debug app quitting on its own still removes its data dir when a
  terminating signal arrives.** Teardown cleared the descriptor through
  which a signal asks the app to quit before it removed the dir. A SIGTERM
  sent in between ended the process at once and left the dir behind. The
  dir and socket now go first.
- **Clients connecting at once are all served.** The control socket
  listened with a backlog of one, so when two `swtui ctl` calls or harness
  clients connected between frames, macOS refused the second. It now queues
  as many as the system allows. `swtui ctl kill` no longer deletes the socket
  of a live app it failed to reach; only a dead app's socket is stale.
- **Input is read in chunks.** Every byte from the terminal cost a `poll()`
  and a `read()`, so a 10 KB paste took twenty thousand system calls. The
  input task now keeps one buffered source: a read takes everything waiting,
  up to 4 KiB, and the bytes past one event serve the next. A bare Escape
  still waits the same 100ms to be told from a sequence.
  `InputParser.readEvent()` makes a source per call, so it still reads a
  byte at a time and never reads past its event. A hang-up is now noted on
  the source that saw it, not in a flag that outlived the runtime.
- **`.boundaryFeedback(.bounce)`, the default, shows something.** It called
  a hook nothing filled, so a wall hit in any input was silent. Now the
  focused cursor lights in the theme's warning colour for a tenth of a
  second, and an app's own `bounceSink` is still called. `.bell` and `.none`
  remain a modifier away.
- **Text inputs no longer re-run on every frame.** Since the bell came
  through the environment, the editing context every input reads compared
  as changed from one frame to the next — a closure made afresh on each
  read, and padding bytes after a one-byte field — so each TextInput,
  TextArea and PromptInput rebuilt its body on every active frame.
- **An app quits when its terminal goes away.** The kernel sends SIGHUP only
  to a terminal's controlling process; an app without one — started by a
  harness, or in a detached multiplexer pane — learned of the hang-up from
  stdin alone. macOS reports a hung-up terminal readable and empty, so the
  input thread spun a core for as long as nobody killed the app; on Linux the
  input stopped and the app ran on with no terminal. A hang-up is now handled
  as SIGHUP, through the app's teardown, and a key the hang-up cut short is
  not delivered.
- **On Linux, an app stopped by a signal dies by it.** After teardown the
  runtime re-raised the signal on a thread that blocked it, so it stayed
  pending and the app exited 0 — its parent could not tell it was stopped.
  The signal is unblocked first, and the test harness now fails an app that
  exits 0 on SIGTERM.
- **`.boundaryFeedback(.bell)` rings.** It called a bell sink nothing had
  installed, so a wall hit was silent. The bell now comes from the running app,
  through the environment, and BEL goes out with the next frame — on its own
  when that frame changed no cell.
- **A trackpad does not leave the app behind.** A trackpad reports a scroll,
  or a hover sweep, as hundreds of events a second, and each one found what was
  under the cursor afresh — the wheel three times over. A debug build under
  Thread Sanitizer fell seconds behind and stopped answering its control
  socket. Now a run of wheel notches at one cell is routed once and moves its
  target by the whole run, stopping at the first step nothing takes, and of a
  run of moves only the last is routed, as AppKit coalesces mouse-moved events.
  `FocusEngine.routeWheel` takes a `steps` count; `onEvent` still sees every
  event.
- **Each app is addressed by its own id.** `swtui ctl` without `--pid`
  followed `latest.sock`, the most recently started app's socket, so an app a
  test harness launched took over a developer's `swift run Coder` session,
  and when it exited left `ctl` with nothing to reach. Now `ctl` reaches the
  one app running from the checkout and, when several are, refuses and lists
  them by pid and name; `swtui ctl list` and `swtui status` show each app,
  including those writing inline with `use_tmp = false`. Apps no longer
  publish `latest.sock`, nor point `.terminalui/data` at themselves — the
  same "newest wins" choice, which every app a harness started claimed; `swtui
  status` lists each app's dir instead, and `DiagPaths.updateDataSymlink()`
  is deprecated. The Python client requires a `pid`. New in `DiagPaths`:
  `runningApps()`, `debugApps()`, `removeDeadApps()`,
  `socket(inRemoteDir:pid:)`, `isAlive(_:)` and the app-name record.
- **SIGINT, SIGTERM and SIGHUP quit through the app's teardown.** The handler
  restored the terminal and died on the spot, since little else is safe in a
  signal handler, so every app ended that way — each one a test harness
  stops, each closed terminal tab — left its socket and output in `/tmp` and
  never wrote its trace summary. The first such signal now asks the running
  app to quit, as a key would, and it dies of the signal after tearing down,
  so the parent still sees it; a second signal ends it at once. `swtui ctl
  reap` removes the whole output of an app that crashed or was killed, not
  just its socket, and the harness flags an app that stopped normally but
  left its output behind.
- **`swtui clean` leaves running apps alone.** It deleted every per-process
  dir of the checkout, the sockets of live apps among them, breaking a
  running session; it now skips live processes and says which.
- **`swtui status` shows the running apps.** It reported the CLI's own data
  dir, which no app writes, as "not yet created".
- **An idle app costs nothing.** An `.onDemand` app — documented as zero CPU
  when idle — polled for work every millisecond, every app polled for a
  resize every 16ms, and the input thread woke ten times a second. Now an
  event, a change to observed state, a resize and a remote command each wake
  the frame loop, which otherwise sleeps; the input thread blocks in one
  `poll()` between events, and SIGWINCH writes to a pipe it watches. A capped
  mode such as the default `.fps60` sleeps the same way and still draws at
  most one frame per interval. An idle `.onDemand` app went from about 2% of
  a core to nothing measurable. `TerminalRuntimeError.wakePipeUnavailable` is
  new: the runtime throws it when it cannot open those pipes, and
  `Terminal.checkResize()` is deprecated, since nothing needs to poll.
- **A remote command reaches an idle app.** `swtui ctl inspector-toggle`, a
  focus set and a screenshot changed what is drawn but asked for no frame,
  and `invoke_action app.quit` fired a quit only a key's handling looked for,
  so an idle `.onDemand` app did neither until the next keypress.
- **A modal presented from inside a modal is drawn.** A presentation is drawn
  after the tree, over the whole screen; one declared while drawing another
  was added to a list that had already been read, so an alert raised from a
  sheet never appeared. Presentations are now drawn level by level, each over
  the one before.
- **A dialog owns the keyboard and the pointer.** Focus contained itself to
  the first dialog at the deepest level while a later one at that level was
  drawn over it, so Tab walked a dialog the user could not see. A key or an
  action binding the dialog did not take climbed out into the view that
  declared it, and a click on a `.onClick` row, a hover, or the wheel reached
  the content under the dim; only focusable controls had been fenced off. Hit
  testing pruned by the rect of the declaring view, so the inspector and
  `swtui ctl probe` missed any dialog declared below the root. The renderer,
  focus, key routing, hit testing and every pointer path now agree on one
  order of presentations — level by level, then tree order — and on the one
  drawn on top.
- **`containmentDepth` is right after a partial update.** A dialog whose view
  re-evaluated on its own restamped its content at depth 1 whatever enclosed
  it, and a node a reader rebuilt during layout read 0. The depth is now read
  from the tree.
- **`TerminalApp.print` may run on several threads at once.** What a render
  had left to draw was kept in statics every render shared, so two at once
  drew each other's dialogs or crashed. The renderer now keeps no state
  between calls.
- **An `@Observable` model may change on any thread.** Observation reports a
  change on the thread that made it, and the graph marked the node and wrote
  its drain queue right there, racing the frame that was reading both; under
  load the queue's dictionary was corrupted and the app crashed. The changing
  thread now only records the node under a lock, and the main actor marks it
  at the start of the next frame, as SwiftUI does for `@Observable` models.
  `AttributeGraph.hasDirtyNodes` is read-only.
- **A change that lands while the graph updates is no longer dropped.** The
  update cleared the dirty flag when it finished, discarding a change made
  meanwhile, so an `.onDemand` app showed the old value until something else
  changed. The flag is now cleared only when no change is pending.
- **Quitting waits for the input task before closing its wake pipe.** The
  runtime cleared and closed the pipe while the input task, cancelled but
  still running, could be reading it: it could poll a closed descriptor, one a
  later cleanup had reopened, or fall back to a blocking read of the shell's
  stdin. The task is now awaited first; the wake byte stays in the pipe so a
  half-parsed escape sequence gives up at once; and `StdinByteSource.shutdownReadFD`
  is held atomically, with the same API.
- **A control client that hangs up no longer kills the app.** `swtui ctl kill`
  sends its quit and disconnects without reading the reply; the reply then went
  to a closed socket, SIGPIPE ended the app inside the write, and nothing
  restored the terminal, which was left in raw mode with mouse tracking on.
  Socket writes now pass `MSG_NOSIGNAL`, so a gone peer is an `EPIPE` the
  server handles, and SIGPIPE stays the app's to decide.
- **Scrolling no longer crashes debug builds.** The input task records each
  event's bytes in the dev trace while the render loop opens and closes frames
  on another thread, and both wrote one unguarded array — a burst of wheel
  events crashed it, and debug builds trace their first hundred frames by
  default. The recording is now behind a lock. Input traced between frames
  goes into the next frame instead of being cleared away, and nothing is
  recorded past the frame limit.
- **A crash restores the terminal.** Only SIGINT, SIGTERM and SIGHUP put it
  back; a crash left raw mode, the alternate screen and mouse reporting on, so
  the backtrace printed as a staircase over the last frame and the shell went
  on receiving mouse coordinates as typed text. SIGSEGV, SIGBUS, SIGILL,
  SIGFPE, SIGTRAP and SIGABRT now restore it first, then go to the handler they
  had before — the Swift backtracer still prints, on the restored screen.
- **Content that gains children is measured again.** A `ForEach` that gained
  elements — and a stack whose children were rebuilt, a split re-laid, an
  overlay or modal added or removed — left the cached sizes above it in place.
  A scroll view sizes its content by measuring it, so a line appended to a log
  was built and never drawn.
- **An environment change reaches views whose inputs did not change.** The
  update walk skips a view whose inputs compare equal, and everything under it —
  so a theme switched by `.environment(\.theme, …)` above an unchanged view never
  reached the views below. `@TerminalEnvironment` now records the value each
  body read, and the bodies whose values changed run again, wherever they sit
  under the skipped view; the others still do not.
- **A view can read whether it holds focus.** `isFocused` and `focusedID` were
  documented environment values that nothing ever set, so no view could tell
  whether keys would reach it. A `.focusable()` view's content now reads
  `@TerminalEnvironment(\.isFocused)` as in SwiftUI — true while the nearest
  focusable above it holds focus — and the runtime binds `focusedID` every
  frame. When focus moves, only the bodies that read either value run again:
  `@TerminalEnvironment` records what each body read.
- **A body rebuilt outside the update walk sees the environment above it.** The
  walk applies each environment modifier on its way down; the two paths that
  evaluate a body without it did not. A body re-run in place after an
  observable changed, and a `GeometryReader`'s content rebuilt during layout,
  saw the frame's bare environment — under `.environment(\.theme, …)` they drew
  with the default theme. Both now resolve the environment from the modifiers
  above them, once.
- **An app's `.actions` answer keys while nothing is focused.** With no focused
  view, dispatch started from the graph root and walked up — past none of the
  scopes an app declares, which all sit below it — so Escape and Ctrl+C always
  reached the framework defaults and an app could not override them. A key with
  no focused view is now addressed to the window: dispatch starts at the
  innermost node wrapping all of it, and meets every scope applied to the app
  as a whole, and none applied to one part.
- **A modifier's child is measured at the width it is laid out at.** Padding, a
  border's drawn edges and a frame's width all narrow the space a child gets,
  but its height was measured at the outer width — so wrapped text inside a
  border reserved too few rows and the box clipped its last line. Measurement
  now asks the same rule layout uses.
- **Measurements follow what they measured.** A changed `Text` invalidated
  cached sizes up through layout containers but stopped at the first modifier,
  whose cached size is its child's — so `Text(…).foreground(…)` kept its old
  width. And width, unlike height, reused cached answers for containers whose
  composite-view content can change without marking them dirty. Both now
  re-measure; a view's width follows its content when it changes.
- **Styled text fills its frame the way plain text does.** A `Text` with any
  styled run wrote only its glyphs, while plain text padded each line to its
  frame — so `.background` behind coloured text stopped where the text did.
  Both now own the rows they write, edge to edge.
- **A vertical scrollbar no longer covers the content's last column.** Content
  that overflows is laid out one column narrower so the bar has its own; the
  last character of a full-width line, or the `…` a truncated line ends on, was
  being painted over.
- **A `Divider` still spans a stack that is centred or trailing-aligned.**
  Alignment measures a child so it can place it, and a `Divider` measures one
  cell while drawing across whatever it is given — so it collapsed to a single
  dash floating mid-stack. Anything that fills its cross axis, including
  `.frame(maxWidth: .infinity)`, keeps the whole width under any alignment.
- **A stack's spacing counts toward its measured size.** The measurer summed
  its children and ignored the gaps, so any parent sizing a spaced stack — a
  centred stack, a border, a frame — under-measured it and clipped the last
  child by exactly the total gap.
- **`swtui ctl` commands reach an app that already has a client attached.** The
  remote-control server accepted a connection only while none was open, so a
  second client's request sat unread in the kernel's backlog — its write
  succeeded, so `swtui ctl kill --pid <N>` reported `status=quit-sent` against
  an app that never heard the command and never exited. Every connection is
  served now, still one request at a time.
- **A stack honours an explicit `.frame` on the axis it does not stack along.**
  A stack handed every child the whole of its cross axis, so
  `.frame(width: 8).border()` in a `VStack` drew its box at the stack's width
  and only the text inside reflowed — the box never resized. A child that asks
  for a size now gets it; a child that asks for nothing still fills the axis,
  which is what `Divider` and every background-filling row rely on.
- **State mutated outside an input event now reaches the screen.** The run
  loop's render gate consulted only `needsRender`, which the event paths set —
  so `Task { model.x = await fetch() }` marked the graph dirty and the frame was
  dropped until the user happened to press a key. `.onDemand` was worse: its
  idle loop had no way to be woken by state at all. Both arms now consult
  `hasDirtyNodes`, the atomic observation tracking already maintains. Idle cost
  is unchanged — one atomic read on a loop that was already polling.

- **Down walks every row of a `Form`.** Arrow navigation stepped over rows and
  stopped partway: the stacks a result builder introduces were dropped from the
  focus walk along with their children, so a `Section` of any size presented one
  destination — and a stack holding arrows at its last child ended the walk at
  the first section boundary.
- **The focus bar draws inside a scroll container.** It was skipped for any node
  with a scroll ancestor, which since `Form` composes a `ScrollView` meant every
  control in every form went unmarked. The bar is now clipped to the viewport
  instead of dropped, so a row scrolled out of view still leaves nothing behind.
- **The arrow cursor visits read-only rows.** `LabeledContent` and `Gauge` are
  rows, so a settings screen's closing section is somewhere the cursor goes;
  Tab still skips them, because a stop where Enter does nothing is worse than
  no stop. They are marked by their own cursor — a lighter `┆` in grey rather
  than the solid cyan `▎` — so "you can read this, not operate it" is stated by
  shape as well as by colour.
- **A list on its last row stops promising more.** The ▼ and the scrollbar
  thumb were derived from the content's *measured* height, which counts rows
  that draw nothing, so a pane padded out by a fixed frame or a trailing spacer
  sat on its last row still advertising content below — and still scrolled,
  into blank space. Both now follow what the content actually drew.
- **Arrows read past the last control.** A form's final rows are routinely the
  ones with nothing to focus — a version string, a gauge, a footer — and
  scroll-to-focused only ever follows focus, so they were laid out, drawn, and
  unreachable from the keyboard. When focus has nowhere left to go, the region
  holding it scrolls instead; a key that changes nothing stays unclaimed.
- **The mouse wheel scrolls past a focusable that ignores it.** A focusable
  under the cursor still gets first refusal — a `List` or `TextArea` scrolls its
  own contents — but refusing now falls through to the deepest scroll region
  rather than ending the search.
- **`Stepper`'s ◂ ▸ take clicks**, like every other affordance the framework
  draws. The label is measured as drawn, so a stepper inside a `Form` reads its
  own padded column correctly.
- **A scrollbar takes clicks.** Its ends step the viewport and the track jumps
  it; the cells belong to the scroll view, so a press does not also activate the
  row painted underneath.

- **`Form` scrolls when its content outgrows the space it is given.** An
  overflowing form was clipped while its off-screen rows stayed focusable, so
  Tab landed on controls the user could not see. `Form` now composes the
  shipped `ScrollView`; the label column is still measured across every row,
  on screen or not, so it does not shift as rows scroll past.
- **A `ScrollView` inside a container that sizes itself to its content —
  `.border()`, `.padding()` — no longer collapses to an empty box.** It now
  reports the size of its content and accepts less, while a stack still hands
  it whatever its siblings leave.

## [1.0.0] — 2026-07-20 — First public release

The package now lives at the repository root, so the documented
`.package(url:)` install resolves, and it is named `TerminalUI` rather than
after the directory it used to sit in.

### Added

- **`TerminalInk`** — zero-dependency styled output: colour model, capability
  detection, ANSI SGR, `StyledString`. Usable for tooling that wants styled
  stdout without a render runtime.
- **`TerminalLog`** — structured logging on top of Ink: levelled coloured
  prefixes, console and file sinks, ANSI stripping for non-TTY targets.
- **`TerminalUIIO`** — opt-in image and media: `ImageBuffer`, decoder seam,
  half-block renderer, sub-cell glyph atlas, and a pure-Swift RFC 1951 inflate.
- **Action graph** — `Action`, `ActionScope`, `.actions { }`, and input
  bindings dispatched by walking the focus chain. Ctrl+C and Escape are
  framework defaults an app can shadow. Exposed over the remote-control socket
  so external tools can enumerate and invoke actions.
- **`ActionContext`** — a mode stack for scoped key bindings, i3-shaped.
- **`SplitView`** — split-pane primitive whose tree is the state, plus the
  `FocusableContainer` protocol that drives directional focus for every
  container kind. Panes are focusable units, so a pane holding nothing
  focusable is still somewhere the user can go.
- **`.alert` / `.confirmationDialog`** — SwiftUI-shaped dialogs with role-tagged
  actions. Escape dismisses and fires the cancel action; Return activates the
  default, which also takes initial focus; a destructive action is never
  focused first.
- **Modal focus containment** — Tab cannot leave a presented dialog.
- **Boundary feedback** — `.onBoundaryHit` fires at a component's edges, with
  `TextInput`, `TextArea` and `PromptInput` emitting.
- **`PromptInput`** — Claude Code-shaped prompt with soft wrap, paste markers,
  and buffer references.
- **`Timeline`** — animation primitive: frame stepper and eased progress.
- Views and modifiers: `.disabled()` with visual dimming, `.flexible()`,
  `.scrollPosition(id:)`, `.onPaste`, `.onHover`, `.focusGranularity(_:)`,
  `.focusBoundaryPolicy(_:)`, scrollbars, syntax highlighting, TextArea
  undo/redo.
- **Diagnostics** — per-process data directories, the `swtui ctl` remote-control
  protocol, and a PTY-driven harness that drives the real apps.
- **CI** — build, test, the warnings-as-errors gate, release build, and the
  visual harness on macOS and Linux.

### Fixed

- **Control characters in user-supplied text reached the terminal.** Cell bytes
  are copied verbatim to the file descriptor, so an escape sequence in any
  string the program did not control — a filename, a chat message, a branch
  name — was executed rather than drawn. Cells now refuse C0, DEL and C1.
- Terminal escape state no longer leaks to the parent shell on signal or abort,
  and mouse tracking no longer survives exit.
- Arrow navigation had two parallel implementations, only one of them reachable;
  they are now one path dispatched through `FocusableContainer`.
- Paste neutralises line terminators per scalar, so a CRLF pair can no longer
  smuggle a newline into a single-line field.
- Wrapping and truncation measure display cells rather than grapheme count.

### Changed

- `GraphContext` moved from `nonisolated(unsafe)` statics to `@TaskLocal`.
- Layout is its own phase: it owns `GeometryReader` rebuilds, and render is
  pure.
- **885 tests across 182 suites**, on macOS and Linux.

## [0.8.0] — 2026-04-17 — Hardened core

Closed core debt before expanding the framework's surface.

- **Test target** stood up: `Tests/TerminalUITests/` — 146 assertions across
  20 suites with Swift Testing (`@Test`, `#expect`). Runs on macOS and Docker
  `swift:6.2` Linux.
- **InputParser → ByteSource** refactor. The state machine now takes
  `inout some ByteSource`, with `StdinByteSource` for runtime and
  `ArrayByteSource` for tests. Behavior unchanged, parser testable without a TTY.
- **Quit hang fixed** via POSIX self-pipe: pressing `q` now exits in
  ~2.4ms (previously ≥100ms because `read(STDIN_FILENO)` blocks cancellation).
- **Focus scopes**: `.focusScope(_ id: String)` groups focusables.
  Arrow keys clamp inside the scope; Tab still crosses (SwiftUI convention).
- Demo grew a "Scopes" tab (12th) demonstrating focus scopes.

## [0.7.2] — 2026-04-12

- FocusEngine API simplification and event routing documentation.

## [0.7.1] — 2026-04-12

- Unified VStack/HStack spacer distribution in a shared helper.

## [0.7.0] — 2026-04-11

- `DotMatrix` components, `MorseStream` demo, `PromptInput`.
- Text wrapping via `writeSpans` at container width; `countWrappedLines` for height.

## [0.6.2] — 2026-04-11

- Myers diff backtrack bug fixed; algorithm selector (Myers + LCS) added to DiffEngine.

## [0.6.1] — 2026-04-11

- DiffView crash fix (replaced buggy Myers with LCS on the hot path).
- TreeView interaction polish.

## [0.6.0] — 2026-04-11

- Six new components: `DiffView`, `HunkDiffView`, `TreeView`, `TextArea`,
  `TabView`, `StatusBar`.
- `ProjectedValue` fix for `@TerminalState` — bindings eagerly capture
  `currentNode`, making them usable in handler closures.

## [0.5.1] — 2026-04-11

- Cross-platform Linux support via `#if canImport(Glibc)` / `#if canImport(Darwin)`.
  Docker `swift:6.2` verified.

## [0.5.0] — 2026-04-11

- AAA-quality hardening pass: concurrency safety (Swift 6 `StrictConcurrency`),
  performance, architecture. `-warnings-as-errors` — 0 errors / 0 warnings policy.

## [0.4] — 2026-04-11

- `TextSpan` per-character styling.
- Render mode fixes (`.uncapped`, `.capped`, `.onDemand`).
- Flicker-free resize.

## [0.3]

- Chart library: `BarChart`, `Sparkline`, `HeatMap`, `BrailleCanvas`.
- Focus system: dual keyboard + mouse focus, `.focusable()`, `.onKeyPress`.
- Mouse support: SGR 1006 — click, drag, move, scroll.
- Interactive controls.

## [0.2]

- Compositor with layer-based rendering for modals and overlays.
- Delta compositor — only recomposite changed regions.
- Hit testing: spatial node lookup from screen coordinates.
- Inspector: in-app node debugger with crosshair.

## [0.1]

- Initial prototype: SwiftUI-paradigm TUI framework for Swift.
- Attribute graph with `@Observable` state, `@TerminalState`, `Binding<Value>`.
- Dev tools: debug overlay, panel, stream protocol.
- Observation-driven frame skip: ~82,000 fps idle, ~700 fps active.

[Unreleased]: https://github.com/dardevelin/terminal-ui/compare/v2.16.0...HEAD
[2.16.0]: https://github.com/dardevelin/terminal-ui/compare/v2.15.0...v2.16.0
[2.15.0]: https://github.com/dardevelin/terminal-ui/compare/v2.14.0...v2.15.0
[2.14.0]: https://github.com/dardevelin/terminal-ui/compare/v2.13.0...v2.14.0
[2.13.0]: https://github.com/dardevelin/terminal-ui/compare/v2.12.0...v2.13.0
[2.12.0]: https://github.com/dardevelin/terminal-ui/compare/v2.11.0...v2.12.0
[2.11.0]: https://github.com/dardevelin/terminal-ui/compare/v2.10.0...v2.11.0
[2.10.0]: https://github.com/dardevelin/terminal-ui/compare/v2.9.0...v2.10.0
[2.9.0]: https://github.com/dardevelin/terminal-ui/compare/v2.8.0...v2.9.0
[2.8.0]: https://github.com/dardevelin/terminal-ui/compare/v2.7.0...v2.8.0
[2.7.0]: https://github.com/dardevelin/terminal-ui/compare/v2.6.1...v2.7.0
[2.6.1]: https://github.com/dardevelin/terminal-ui/compare/v2.6.0...v2.6.1
[2.6.0]: https://github.com/dardevelin/terminal-ui/compare/v2.5.0...v2.6.0
[2.5.0]: https://github.com/dardevelin/terminal-ui/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/dardevelin/terminal-ui/compare/v2.3.2...v2.4.0
[2.3.2]: https://github.com/dardevelin/terminal-ui/compare/v2.3.1...v2.3.2
[2.3.1]: https://github.com/dardevelin/terminal-ui/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/dardevelin/terminal-ui/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/dardevelin/terminal-ui/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/dardevelin/terminal-ui/compare/v2.0.1...v2.1.0
[2.0.1]: https://github.com/dardevelin/terminal-ui/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/dardevelin/terminal-ui/compare/v1.0.0...v2.0.0
[1.0.0]: https://github.com/dardevelin/terminal-ui/compare/v0.8.0...v1.0.0
[0.8.0]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.8.0
[0.7.2]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.7.2
[0.7.1]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.7.1
[0.7.0]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.7.0
[0.6.2]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.6.2
[0.6.1]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.6.1
[0.6.0]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.6.0
[0.5.1]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.5.1
[0.5.0]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.5.0
[0.4]: https://github.com/dardevelin/terminal-ui/releases/tag/v0.4
