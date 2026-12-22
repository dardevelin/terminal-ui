import TerminalUI

// MARK: - Page metadata

/// Description of a single Storybook page. Pure data — the actual preview
/// is rendered by `PageDetail` via a switch on `id`. This keeps type erasure
/// out of the picture (TerminalView's `some TerminalView` constraint forbids
/// clean `any TerminalView` erasure anyway).
struct PageInfo: Identifiable, Sendable {
    let id: PageID
    let category: Category
    let name: String
    let summary: String
    let code: String

    enum Category: String, Sendable, CaseIterable, Hashable {
        case layout = "Layout"
        case primitives = "Primitives"
        case input = "Input"
        case display = "Display"
        case charts = "Charts"
        case modifiers = "Modifiers"
        case scenes = "3D"
    }
}

/// Stable identifier for each page — used by `PageDetail` to pick the
/// concrete preview view. Adding a component = add a case here + a switch
/// arm in PageDetail + an entry in `allPages`.
enum PageID: String, Sendable, Hashable, CaseIterable {
    // CRITICAL: enum declaration order MUST match the visual sidebar
    // order — `selectedIndex` is incremented linearly by arrow nav
    // (see StorybookApp.swift's onKeyPress) but the sidebar groups
    // by `info.category` for display. If a new case is declared at
    // a different position than its category section in the sidebar,
    // arrow nav skips over it visually. Append within the matching
    // category group below.
    //
    // Layout
    case vstack, hstack, zstack, spacer, divider, scrollview, scrollBothWays, geometryreader, widthReader, splitView, alignment, layoutModifiers
    // Primitives
    case text, gradient, forEach, anyView, subCell, timeline, timelineView, colorCycle, asyncTask, capabilities, shapes
    // Input
    case button, textInput, textArea, toggle, disclosureGroup, picker, slider, stepper, gauge, form, navigationStack, promptInput
    // Display
    case list, listRows, table, tabView, treeView, diffView, hunkDiffView, progressBar, statusBar, bufferView, markdown, codeView
    // Charts
    case barChart, sparkline, heatMap, brailleCanvas, canvas, dotMatrixText, morseTicker
    // Modifiers
    case foreground, bold, theme, border, borderEdges, padding, customModifier, truncate, scrollbarStyle, defaultScrollAnchor, scrollPosition, scrollTargetVisibility, syntaxHighlighter, markdownStyle, promptPrefix, focusable, focused, frame, flexible, onHover, onTapGesture, dragGesture, mouseFocusPolicy, actions, actionContext, keyChord, disabled, boundaryFeedback, textKeymap, modal, inspector, contextMenu, alert, confirmationDialog
    // 3D
    case torus3D, text3D, terrain3D

    // The `code` string must reproduce the exact `PreviewPane` output.
    // Paste-and-run contract: if it doesn't match the preview, it's a bug.
    var info: PageInfo {
        switch self {
        // ───── Layout ─────
        case .vstack: return PageInfo(id: self, category: .layout, name: "VStack",
            summary: "Stack children vertically.",
            code: """
                VStack {
                    Text("row 1").foreground(.red)
                    Text("row 2").foreground(.yellow)
                    Text("row 3").foreground(.green)
                }
                """)
        case .hstack: return PageInfo(id: self, category: .layout, name: "HStack",
            summary: "Stack children horizontally.",
            code: """
                HStack {
                    Text("A").foreground(.red)
                    Text("|").foreground(.gray)
                    Text("B").foreground(.green)
                    Text("|").foreground(.gray)
                    Text("C").foreground(.blue)
                }
                """)
        case .zstack: return PageInfo(id: self, category: .layout, name: "ZStack",
            summary: "Layer children on top of each other. Later children draw over earlier ones, each at its own size, so the block shows beside the label on top of it.",
            code: """
                ZStack {
                    Text("◼◼◼◼◼◼◼◼◼◼\\n◼◼◼◼◼◼◼◼◼◼\\n◼◼◼◼◼◼◼◼◼◼")
                        .foreground(.ansi256(238))
                    Text(" OVER ").foreground(.cyan).bold()
                }
                """)
        case .alignment: return PageInfo(id: self, category: .layout, name: "Alignment & spacing",
            summary: "Stacks take alignment: and spacing:, frames, overlays and backgrounds take alignment:. Defaults are .leading/.top rather than SwiftUI's .center — every layout here was written against top-left placement, so centring by default would move all of them. Ask and you get it.",
            code: """
                VStack(alignment: .trailing, spacing: 1) {
                    Text("one")
                    Text("three")
                }

                HStack(alignment: .bottom, spacing: 2) {
                    Text("tall\\nrows\\nhere")
                    Text("bottom")
                }

                Text("badge")
                    .frame(width: 18, height: 3, alignment: .center)
                    .border()

                Text("....\\n....")
                    .overlay(alignment: .topTrailing) { Text("*") }

                Text("card")
                    .frame(width: 10, height: 2)
                    .backgroundView(alignment: .bottomTrailing) { Text("◢") }
                """)
        case .layoutModifiers: return PageInfo(id: self, category: .layout, name: "Layout modifiers",
            summary: ".offset draws a view moved and keeps its slot; click it where it is. .hidden keeps the space and lets clicks through. .fixedSize runs past a narrow slot instead of wrapping. .layoutPriority(1) keeps the status whole when the row is short.",
            code: """
                struct LayoutModifiers: TerminalView {
                    @TerminalState var moved = 0
                    @TerminalState var under = 0
                    @TerminalState var hidden = 0

                    var body: some TerminalView {
                        VStack {
                            Text(".offset(x: 6)").foreground(.cyan)
                            HStack(spacing: 1) {
                                Text("slot:")
                                Text("[ moved ]").offset(x: 6).onTapGesture { moved += 1 }
                            }
                            Text(".hidden()").foreground(.cyan)
                            ZStack {
                                Text("[ under ]").onTapGesture { under += 1 }
                                Text("[ hidden! ]").hidden().onTapGesture { hidden += 1 }
                            }
                            Text("moved: \\(moved)   under: \\(under)   hidden: \\(hidden)")
                                .foreground(.gray)
                            Text(".fixedSize()").foreground(.cyan)
                            Text("a long status line").frame(width: 10)
                            Text("a long status line").fixedSize().frame(width: 10)
                            Text(".layoutPriority(1)").foreground(.cyan)
                            HStack(spacing: 1) {
                                Text("a label too long for this row")
                                Text("[OK]")
                            }
                            .frame(width: 24)
                            HStack(spacing: 1) {
                                Text("a label too long for this row")
                                Text("[OK]").layoutPriority(1)
                            }
                            .frame(width: 24)
                        }
                    }
                }

                LayoutModifiers()
                """)
        case .spacer: return PageInfo(id: self, category: .layout, name: "Spacer",
            summary: "Flexible empty space that consumes available axis room.",
            code: """
                VStack(spacing: 1) {
                    HStack {
                        Text("[left]").foreground(.yellow)
                        Spacer()
                        Text("[right]").foreground(.yellow)
                    }
                    VStack {
                        Text("squeezed to 10 cells:").foreground(.gray)
                        HStack {
                            Text("Save")
                            Spacer()
                            Text("ctrl-s")
                        }.frame(width: 10)
                        HStack {
                            Text("Save")
                            Spacer(minLength: 2)
                            Text("ctrl-s")
                        }.frame(width: 10).wrap(.none)
                    }
                }
                """)
        case .divider: return PageInfo(id: self, category: .layout, name: "Divider",
            summary: "Rule separator: across a VStack, down an HStack.",
            code: """
                VStack {
                    Text("above")
                    Divider()
                    Text("below")
                    HStack(spacing: 1) {
                        Text("left\\nside")
                        Divider()
                        Text("right")
                    }
                }
                """)
        case .scrollview: return PageInfo(id: self, category: .layout, name: "ScrollView",
            summary: "Scrollable viewport for content taller or wider than the container.",
            code: """
                ScrollView(.vertical) {
                    VStack {
                        ForEachWithID(Array(0..<20), id: \\.self) { i in
                            Text("row \\(i)")
                                .foreground(i % 2 == 0 ? .cyan : .default)
                        }
                    }
                }
                .frame(height: 6)
                """)
        case .scrollBothWays: return PageInfo(id: self, category: .layout, name: "Scroll both ways",
            summary: "ScrollView([.horizontal, .vertical]) lays its content out at its natural size and scrolls it either way: ←/→ and Shift+wheel move across; ↑/↓, the wheel, PageUp/PageDown and Home/End move down. Each axis that overflows gets a bar of its own, and the corner where they meet stays blank.",
            code: """
                ScrollView([.horizontal, .vertical]) {
                    VStack(spacing: 0) {
                        ForEachWithID(Array(1...30), id: \\.self) { row in
                            HStack(spacing: 1) {
                                ForEachWithID(Array("ABCDEFGHIJKL"), id: \\.self) { column in
                                    Text("\\(column)\\(row)".padding(toLength: 4, withPad: " ", startingAt: 0))
                                        .foreground(row % 2 == 0 ? .cyan : .default)
                                }
                            }
                        }
                    }
                }
                .scrollable()
                .frame(width: 40, height: 8)
                """)
        case .geometryreader: return PageInfo(id: self, category: .layout, name: "GeometryReader",
            summary: "Fills the space it is given and hands that size to its content — greedy, as in SwiftUI. Measured by a content-sized parent, it claims nothing: give it a frame or a flexible slot.",
            code: """
                GeometryReader { size in
                    Text("proposed: \\(size.width)×\\(size.height)")
                        .foreground(.magenta)
                }
                .frame(height: 2)
                """)
        case .widthReader: return PageInfo(id: self, category: .layout, name: "WidthReader",
            summary: "Hands its content the width it is given and is as tall as that content turns out to be — for text that wraps, rows that truncate, a prompt that grows. The content cannot read the height it decides.",
            code: """
                WidthReader { width in
                    Text("width \\(width): " + longSentence)
                }
                Text("— this line follows the wrapped text —")
                """)
        case .splitView: return PageInfo(id: self, category: .layout, name: "SplitView",
            summary: "Resizable split-pane container. Tree-as-state — declare a SplitNode tree with per-child ratios; SplitView renders it with a 1-cell divider between siblings (`│` horizontal, `─` vertical). Mutation API + i3 hotkeys ship in later slices.",
            code: """
                let split = SplitState(root: .split(
                    axis: .horizontal,
                    children: [
                        .leaf(Text("left pane").foreground(.cyan)),
                        .split(
                            axis: .vertical,
                            children: [
                                .leaf(Text("top right").foreground(.green)),
                                .leaf(Text("bottom right").foreground(.yellow)),
                            ],
                            ratios: [0.5, 0.5]),
                    ],
                    ratios: [0.4, 0.6]))

                SplitView(state: split)
                    .frame(height: 6)
                """)

        // ───── Primitives ─────
        case .text: return PageInfo(id: self, category: .primitives, name: "Text",
            summary: "Styled text — bold, foreground, italic, per-character spans. Wide glyphs take two columns, and a combining mark draws on the letter before it. Text wraps at words; .lineLimit caps the rows, .truncationMode places the ellipsis a cut leaves, and .multilineTextAlignment lines the rows up.",
            code: """
                VStack {
                    Text("plain")
                    Text("bold").bold()
                    Text("colored").foreground(.green)
                    Text("both").bold().foreground(.red)
                    Text("wide 中文 · emoji 🙂 ⭐ · combining cafe\\u{301}").foreground(.cyan)
                    Text("Wraps at words by default; lineLimit(2) caps it at two rows, and the cut row ends in an ellipsis.")
                        .lineLimit(2)
                    Text("Sources/TerminalUI/Rendering/Compositor.swift")
                        .lineLimit(1).truncationMode(.head)
                    Text("multilineTextAlignment(.center)\\naligns every row")
                        .multilineTextAlignment(.center)
                }
                .frame(width: 44)
                """)
        case .gradient: return PageInfo(id: self, category: .primitives, name: "Text.gradient",
            summary: "Sweep a colour ramp across a run of text, one step per character. Blending happens in Oklab so the middle of the ramp stays colourful instead of going grey. Costs one span per character — for wordmarks and rules, not paragraphs.",
            code: """
                VStack {
                    Text.gradient("TERMINAL UI", from: .rgb(124, 92, 255), to: .rgb(61, 219, 217)).bold()
                    Text.gradient(String(repeating: "╱", count: 28),
                                  from: .rgb(124, 92, 255), to: .rgb(36, 35, 48))
                    Text.gradient("▶▶▶▶▶▶▶▶▶▶", through: [
                        .rgb(255, 122, 198), .rgb(124, 92, 255), .rgb(61, 219, 217),
                    ])
                }
                """)
        case .forEach: return PageInfo(id: self, category: .primitives, name: "ForEach",
            summary: "Render a view per element of a collection: Identifiable elements, an id key path, a range of Int, or bindings to each element.",
            code: """
                HStack {
                    ForEach(["red", "yellow", "green", "cyan", "magenta"], id: \\.self) { name in
                        Text("[\\(name)]").foreground(.cyan)
                        Text(" ")
                    }
                }
                """)
        case .anyView: return PageInfo(id: self, category: .primitives, name: "AnyView",
            summary: "A view of any type behind one type, as SwiftUI's AnyView. The wrapped type is its identity: while it stays the same the view keeps its state; when it changes the old view leaves and the new one starts afresh. Tap the counter, then switch to the note and back.",
            code: """
                struct TapCounter: TerminalView {
                    @TerminalState var taps = 0
                    var body: some TerminalView {
                        Button("tapped \\(taps) times") { taps += 1 }
                    }
                }

                struct Switcher: TerminalView {
                    @TerminalState var showsCounter = true

                    var content: AnyView {
                        showsCounter
                            ? AnyView(TapCounter())
                            : AnyView(Text("a note, another type").foreground(.gray))
                    }

                    var body: some TerminalView {
                        VStack(alignment: .leading) {
                            Button(showsCounter ? "Show the note" : "Show the counter") {
                                showsCounter.toggle()
                            }
                            content
                        }
                    }
                }

                Switcher()
                """)
        case .subCell: return PageInfo(id: self, category: .primitives, name: "SubCellGlyph",
            summary: "Sub-cell precision atlas: full / halves / quadrants / eighths / shade / braille glyphs. Used by Image circle clip + chart precision + .disabled() alpha overlay.",
            code: """
                // Full atlas of glyph classes:
                Text(String(SubCellGlyph.full.character))                            // █
                Text(String(SubCellGlyph.halfTop.character))                         // ▀
                Text(String(SubCellGlyph.halfBottom.character))                      // ▄
                Text(String(SubCellGlyph.quadrant([.topLeft, .bottomRight]).character)) // ▚
                Text(String(SubCellGlyph.eighthVertical(.fourEighths).character))    // ▄
                Text(String(SubCellGlyph.shade(.medium).character))                  // ▒
                """)
        case .timeline: return PageInfo(id: self, category: .primitives, name: "Timeline",
            summary: "Animation primitive — FrameTimeline (frame-step at fps) + CurveTimeline (eased 0..1 progress). @Observable so view bodies reactively re-render.",
            code: """
                // Frame timeline: cycle 0..<8 at 10fps, the frame
                // worked out from the clock when read
                let spinner = FrameTimeline(frames: 8, fps: 10)
                spinner.start()
                // A TimelineView redraws it, only while it shows
                TimelineView(.animation(minimumInterval: 0.1)) { _ in
                    Text(frames[spinner.currentFrame])
                }

                // Curve timeline: 500ms ease-out
                let curve = CurveTimeline(duration: .milliseconds(500), curve: .easeOut)
                curve.start()
                // ... view reads `curve.progress` (0..1) ...
                """)
        case .timelineView: return PageInfo(id: self, category: .primitives, name: "TimelineView",
            summary: "A view rebuilt on a schedule: every frame with .animation, or at the dates of .periodic and .everyMinute. Only its own body runs again, and a paused or absent timeline costs nothing.",
            code: """
                VStack {
                    TimelineView(.animation) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate
                        let length = Int(((sin(phase * 2) + 1) * 12).rounded())
                        Text("[" + String(repeating: "=", count: length)
                             + String(repeating: " ", count: 24 - length) + "]").foreground(.cyan)
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("ticks once a second: \\(Int(context.date.timeIntervalSinceReferenceDate) % 60)")
                            .foreground(.gray)
                    }
                }
                """)
        case .colorCycle: return PageInfo(id: self, category: .primitives, name: ".colorCycle",
            summary: "Colours moving through a view while its characters stay: a shimmer over a whole label, or a glow in the one colour given. Only the drawing runs again, and a held or absent one costs nothing.",
            code: """
                Text("Reading the whole repository, one file at a time")
                    .colorCycle(through: [theme.foregroundMuted, theme.foregroundMuted, theme.accent],
                                paused: paused)
                HStack(spacing: 0) {
                    Text("~~~~~~~~~~~~").foreground(theme.info)
                    Text(" harbour ").foreground(theme.foreground)
                    Text("~~~~~~~~~~~~").foreground(theme.info)
                }
                .colorCycle(theme.info, through: [theme.info, theme.accent], wavelength: 8, paused: paused)
                """)
        case .asyncTask: return PageInfo(id: self, category: .primitives, name: ".task",
            summary: "Async work owned by a view: started when it appears, cancelled when it leaves. Mutating @Observable state from inside wakes the render loop, so the screen follows the work with no key press and no timer. `.task(id:)` restarts when the id changes.",
            code: """
                Text("ticks: \\(model.ticks)")
                    .task {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .milliseconds(120))
                            model.ticks += 1
                        }
                    }
                """)
        case .capabilities: return PageInfo(id: self, category: .primitives, name: "TerminalCapabilities",
            summary: "Detected terminal graphics protocol via env-sniff (TERM, TERM_PROGRAM, NO_COLOR). Read Runtime.capabilities.graphics to know which renderer to use.",
            code: """
                // Read the framework-level singleton:
                let caps = Runtime.capabilities
                Text("Graphics: \\(caps.graphics)")
                  .foreground(.cyan)

                // Detection log shows each step:
                ForEachWithID(caps.detectionLog, id: \\.probe) { step in
                    Text("• \\(step.probe): \\(step.result)")
                }
                """)
        case .shapes: return PageInfo(id: self, category: .primitives, name: "Colour and shapes",
            summary: "A Color is a view that fills what it is offered. Shapes fill on half cells; a stroke stays inside the frame, in box glyphs where the edges lie on cells and in braille dots elsewhere. A shape with no colour takes the foreground.",
            code: """
                VStack(spacing: 1) {
                    HStack(spacing: 2) {
                        Rectangle().stroke().frame(width: 8, height: 3)
                        RoundedRectangle(cornerRadius: 1).stroke(.cyan).frame(width: 8, height: 3)
                        Rectangle().stroke(.yellow, style: .double).frame(width: 8, height: 3)
                        Ellipse().stroke(.magenta).frame(width: 12, height: 3)
                    }
                    HStack(spacing: 2) {
                        Rectangle().frame(width: 8, height: 3)
                        Circle().foreground(.yellow).frame(width: 8, height: 3)
                        RoundedRectangle(cornerRadius: 1).fill(.blue).frame(width: 8, height: 3)
                        Capsule().fill(.green).frame(width: 12, height: 2)
                    }
                    HStack(spacing: 1) {
                        Text("Color.gray takes the rest:")
                        Color.gray
                    }
                    .frame(height: 1)
                }
                """)

        // ───── Input ─────
        case .button: return PageInfo(id: self, category: .input, name: "Button",
            summary: "Clickable action. Enter/Space activate when focused.",
            code: """
                @Observable final class S { var msg = "(nothing yet)" }
                let s = S()

                VStack {
                    Button("OK")     { s.msg = "OK clicked" }
                    Button("Cancel") { s.msg = "Cancel clicked" }
                    Text("→ \\(s.msg)").foreground(.gray)
                }
                """)
        case .textInput: return PageInfo(id: self, category: .input, name: "TextInput",
            summary: "Single-line text field. Add `validate:` to colour the box and surface a warning when the value fails validation.",
            code: """
                VStack {
                    TextInput(text: $value, placeholder: "type an email...",
                              validate: { v in
                                  v.isEmpty || v.contains("@")
                                      ? .ok
                                      : TextInputValidation(.error, "missing @")
                              })
                    Text("→ \\(value)").foreground(.gray)
                }
                """)
        case .textArea: return PageInfo(id: self, category: .input, name: "TextArea",
            summary: "Multi-line text editor with cursor and selection. Like SwiftUI's `TextEditor(text:)`, it keeps its caret, selection, scroll and undo history itself; bind a `TextAreaState` with `state:` to read or set them.",
            code: """
                TextArea(text: $content,
                         lineNumbers: true,
                         visibleHeight: 6)
                """)
        case .toggle: return PageInfo(id: self, category: .input, name: "Toggle",
            summary: "Boolean on/off switch. Space toggles when focused.",
            code: """
                VStack {
                    Toggle("enabled", isOn: $flag)
                    Text("→ \\(flag ? "on" : "off")").foreground(.gray)
                }
                """)
        case .disclosureGroup: return PageInfo(id: self, category: .input, name: "DisclosureGroup",
            summary: "A label that folds its content away. Enter, Space or a click flips it; → opens, ← closes. Closed, the content takes no rows and what follows moves up — a pane of a stacked panel folds with one. Without a binding it keeps its own state and starts closed.",
            code: """
                VStack {
                    DisclosureGroup(isExpanded: $showsFiles) {
                        Text("  Sources/App.swift      +3 −1")
                        Text("  README.md              +2 −0")
                    } label: {
                        Text("2 files changed")
                    }
                    Text("— below: moves up when the group folds —").foreground(.gray)
                    DisclosureGroup("Notes") {
                        Text("  Keeps its own state; starts closed.")
                    }
                }
                """)
        case .picker: return PageInfo(id: self, category: .input, name: "Picker",
            summary: "Pick one of several options. `.pickerStyle` chooses inline, segmented, or dropdown; options are tagged content, so ForEach works.",
            code: """
                Picker("Theme", selection: $theme) {
                    ForEach(Theme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
                """)
        case .slider: return PageInfo(id: self, category: .input, name: "Slider",
            summary: "Choose a value from a continuous range. Left/Right adjust by step (1% of the range when nil); Home/End jump to the bounds; clicking the track jumps the thumb. Dragging awaits an .onDrag primitive.",
            code: """
                Slider(value: $volume, in: 0...100, step: 5, label: "Volume")
                """)
        case .stepper: return PageInfo(id: self, category: .input, name: "Stepper",
            summary: "Adjust a value in discrete steps. Left/Right or -/+ adjust; the affordance at a bound dims so the limit is visible before you press into it.",
            code: """
                Stepper("Tab width", value: $tabWidth, in: 1...16)
                """)
        case .gauge: return PageInfo(id: self, category: .input, name: "Gauge",
            summary: "Read-only value within a range. Distinct from ProgressBar: a ProgressBar means \"task completing\", a Gauge means \"value within a range\" — disk, battery, memory. Not focusable.",
            code: """
                Gauge(value: 0.62, label: "Disk")
                """)
        case .form: return PageInfo(id: self, category: .input, name: "Form",
            summary: "Settings-screen layout. Every row's control starts at one column, computed from the widest label in the form — that alignment is the feature. Sections group rows with an uppercase header and a divider between them. A form taller than its window scrolls, and Tab past the fold brings the next row into view.",
            code: """
                Form {
                    Section("Appearance") {
                        Picker("Theme", selection: $theme) {
                            ForEach(Theme.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Toggle("Dark mode", isOn: $dark)
                    }
                    Section("Editor") {
                        Stepper("Tab width", value: $tabWidth, in: 1...16)
                        Slider(value: $fontScale, in: 0.5...2.0, step: 0.1, label: "Font scale")
                    }
                    Section("Privacy") {
                        Toggle("Telemetry", isOn: $telemetry)
                        Toggle("Crash reports", isOn: $crashReports)
                    }
                    Section("Advanced") {
                        Toggle("Autosave", isOn: $autosave)
                        Stepper("History depth", value: $historyDepth, in: 5...100, step: 5)
                    }
                    Section("About") {
                        LabeledContent("Version", value: "1.0.0")
                        Gauge(value: 0.62, label: "Disk")
                    }
                }
                """)
        case .navigationStack: return PageInfo(id: self, category: .input, name: "NavigationStack",
            summary: "Drill through screens with a path binding. A NavigationLink pushes; Esc pops; focus is confined to the pushed screen and restored to the row you came from. Destinations register by value type.",
            code: """
                NavigationStack(path: $path) {
                    VStack {
                        ForEach(items) { item in
                            NavigationLink(value: item) { Text(item.name) }
                        }
                    }
                    .navigationTitle("Items")
                }
                .navigationDestination(for: Item.self) { item in
                    Text("Detail of \\(item.name)")
                        .navigationTitle(item.name)
                }
                """)
        case .promptInput: return PageInfo(id: self, category: .input, name: "PromptInput",
            summary: "Chat-style input. Enter submits; Option/Shift+Enter = newline. The cursor shows while it holds focus; the placeholder while it is empty.",
            code: """
                VStack {
                    PromptInput(
                        text: $value,
                        state: $promptState,
                        placeholder: "Ask anything",
                        onSubmit: { submitted in
                            lastSubmitted = submitted
                            value = ""
                        })
                    Text("last submitted: \\(lastSubmitted)")
                        .foreground(.gray)
                }
                """)

        // ───── Display ─────
        case .list: return PageInfo(id: self, category: .display, name: "List",
            summary: "Scrollable, selectable list of items.",
            code: """
                VStack(spacing: 1) {
                    List(Array(items),
                         selection: $selectedID,
                         scroll: $scrollOffset,
                         visibleCount: 5) { item in
                        Text(item.label).foreground(item.color)
                    }
                    // Rows of any height:
                    List(seasons, selection: $season,
                         visibleCount: 5) { season in
                        VStack {
                            Text(season.name).bold()
                            Text(season.weather)
                                .foreground(.gray)
                        }
                    }
                }
                """)
        case .listRows: return PageInfo(id: self, category: .display, name: "List rows",
            summary: "Rows written in a builder, headings among them, several to select: ↑↓ select one row, Shift extends, Ctrl+↑↓ moves the cursor alone and Space adds or removes its row; Ctrl+click adds a row.",
            code: """
                VStack(spacing: 1) {
                    List(selection: $chosen, visibleCount: 9) {
                        Text("Colours").bold()
                        ForEach(Array(items.prefix(3))) { item in
                            Text(item.label).foreground(item.color)
                        }
                        Text("Seasons").bold()
                        ForEach(seasons) { season in
                            Text(season.name).tag(100 + season.id)
                        }
                    }
                    Text("chosen: \\(chosen.sorted())")
                        .foreground(.gray)
                }
                """)
        case .table: return PageInfo(id: self, category: .display, name: "Table",
            summary: "Tabular data with columns, and rows to select.",
            code: """
                Table(Array(items),
                      selection: $selectedID,
                      scroll: $scrollOffset,
                      visibleCount: 5,
                      columns: [
                          TableColumn("Name")  { $0.label },
                          TableColumn("Color") { "\\($0.color)" },
                      ])
                """)
        case .tabView: return PageInfo(id: self, category: .display, name: "TabView",
            summary: "Pages chosen from a tab bar: ←→, Home/End, a digit or a click. The selection names a tab by its value, or its .tag(_:); an if puts a tab in, and the selection stays on its tab as one before it comes and goes.",
            code: """
                struct MailTabs: TerminalView {
                    enum Mailbox: Hashable { case inbox, drafts, sent }
                    @TerminalState var mailbox = Mailbox.sent
                    @TerminalState var showsDrafts = false

                    var body: some TerminalView {
                        VStack(spacing: 1) {
                            TabView(selection: $mailbox) {
                                Tab("Inbox", value: Mailbox.inbox) {
                                    Text("3 unread messages")
                                }
                                if showsDrafts {
                                    Tab("Drafts", value: Mailbox.drafts) {
                                        Text("1 unsent reply")
                                    }
                                }
                                Tab("Sent", value: Mailbox.sent) {
                                    Text("12 sent messages")
                                }
                            }
                            .frame(height: 3)
                            Toggle("Show drafts", isOn: $showsDrafts)
                            Text("selection: \\(mailbox)").foreground(.gray)
                        }
                    }
                }
                """)
        case .treeView: return PageInfo(id: self, category: .display, name: "TreeView",
            summary: "Collapsible hierarchical tree. Node type must be Identifiable, with a key path to an optional children collection.",
            code: """
                TreeView(
                    roots,
                    children: \\.children,
                    selection: $selection,
                    visibleCount: 8
                ) { node in
                    Text(node.label)
                }
                """)
        case .diffView: return PageInfo(id: self, category: .display, name: "DiffView",
            summary: "Line-level diff viewer (unified or side-by-side).",
            code: """
                DiffView(original: "hello\\nworld",
                         modified: "hello\\nswift world")
                    .frame(height: 6)
                """)
        case .hunkDiffView: return PageInfo(id: self, category: .display, name: "HunkDiffView",
            summary: "GitHub-style hunk review with selection + comments.",
            code: """
                HunkDiffView(
                    hunks: hunks,
                    fileName: "example.swift",
                    visibleCount: 8)
                """)
        case .progressBar: return PageInfo(id: self, category: .display, name: "ProgressBar",
            summary: "Determinate progress indicator.",
            code: """
                VStack {
                    ProgressBar(value: 0.25, label: "25%")
                    ProgressBar(value: 0.50, label: "50%")
                    ProgressBar(value: 0.75, label: "75%")
                    ProgressBar(value: 1.00, label: "done")
                }
                """)
        case .statusBar: return PageInfo(id: self, category: .display, name: "StatusBar",
            summary: "Fixed bottom bar with sections separated by dividers.",
            code: """
                VStack {
                    Text("(above-bar content)")
                    Spacer()
                    StatusBar {
                        StatusBar.Section(.left)   { TextSpan("READY", bold: true) }
                        StatusBar.Section(.center) { TextSpan("tab:1/3") }
                        StatusBar.Section(.right)  { TextSpan("0.2ms",
                                                               foreground: .green) }
                    }
                }
                .frame(height: 5)
                """)

        // ───── Charts ─────
        case .barChart: return PageInfo(id: self, category: .charts, name: "BarChart",
            summary: "Vertical bar chart for labeled scalar data.",
            code: """
                BarChart(items: [
                    BarChart.Item(label: "A", value: 3),
                    BarChart.Item(label: "B", value: 7),
                    BarChart.Item(label: "C", value: 4),
                    BarChart.Item(label: "D", value: 9),
                    BarChart.Item(label: "E", value: 2),
                ], barWidth: 20)
                """)
        case .sparkline: return PageInfo(id: self, category: .charts, name: "Sparkline",
            summary: "Inline mini line chart for trends.",
            code: "Sparkline(data: sineData, width: 40, height: 4, min: -1, max: 1)")
        case .heatMap: return PageInfo(id: self, category: .charts, name: "HeatMap",
            summary: "2D grid visualization with color scale.",
            code: "HeatMap(data: heatData)")
        case .brailleCanvas: return PageInfo(id: self, category: .charts, name: "BrailleCanvas",
            summary: "Sub-pixel pixel-art canvas via 2×4 braille dots. Not a view — it renders to a String you wrap in Text.",
            code: """
                var canvas = BrailleCanvas(width: 40, height: 6)
                for x in 0..<(40 * 2) {
                    let t = Double(x) / Double(40 * 2) * .pi * 4
                    let y = Int((sin(t) + 1) / 2 * Double(6 * 4 - 1))
                    canvas.set(x: x, y: y)
                }
                Text(canvas.render()).foreground(.cyan)
                """)
        case .canvas: return PageInfo(id: self, category: .charts, name: "Canvas",
            summary: "Draw paths, fills and text, as SwiftUI's Canvas. Fills land on half cells, strokes on braille dots with one colour to a cell (the road clears the river's dots where it crosses), text on whole cells over both.",
            code: """
                Canvas { context, size in
                    var field = Path()
                    field.addLines([CanvasPoint(x: 0, y: 3.5), CanvasPoint(x: 40, y: 1.5),
                                    CanvasPoint(x: 40, y: 8), CanvasPoint(x: 0, y: 8)])
                    field.closeSubpath()
                    context.fill(field, with: .color(.rgb(46, 96, 52)))

                    var lake = Path(ellipseIn: CanvasRect(x: 21, y: 3.5, width: 16, height: 4))
                    lake.addEllipse(in: CanvasRect(x: 27, y: 5, width: 4, height: 1))
                    context.fill(lake, with: .color(.rgb(40, 70, 140)), style: FillStyle(eoFill: true))

                    var river = Path()
                    river.move(to: CanvasPoint(x: 0, y: 7.5))
                    river.addCurve(to: CanvasPoint(x: 22, y: 5.5),
                                   control1: CanvasPoint(x: 8, y: 4), control2: CanvasPoint(x: 14, y: 8))
                    context.stroke(river, with: .color(.rgb(120, 200, 255)))

                    var road = Path()
                    road.addLines([CanvasPoint(x: 6, y: 2.5), CanvasPoint(x: 14, y: 8)])
                    context.stroke(road, with: .color(.rgb(240, 200, 80)), lineWidth: 0.5)

                    context.stroke(Path(ellipseIn: CanvasRect(x: 3, y: 0.25, width: 4, height: 2)),
                                   with: .color(.rgb(255, 220, 120)))
                    context.draw(Text("lake"), at: CanvasPoint(x: 29, y: 4))
                }
                .frame(width: 40, height: 8)
                """)
        case .dotMatrixText: return PageInfo(id: self, category: .charts, name: "DotMatrixText",
            summary: "Large text rendered as dot-matrix LED panels, or as solid half-block letterforms.",
            code: """
                DotMatrixText("HELLO")
                DotMatrixText("HELLO", mode: .halfBlock)
                    .gradient(from: .rgb(124, 92, 255), to: .rgb(61, 219, 217))
                """)
        case .morseTicker: return PageInfo(id: self, category: .charts, name: "MorseTicker",
            summary: "Animated Morse code signal visualizer. It moves when its offset does: here the page's own .task advances it.",
            code: """
                MorseTicker("SOS", scrollOffset: $offset, width: 40)
                    .task {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .milliseconds(80))
                            offset += 1
                        }
                    }
                """)

        // ───── Modifiers ─────
        case .foreground: return PageInfo(id: self, category: .modifiers, name: ".foreground",
            summary: "Set the foreground color.",
            code: """
                HStack {
                    Text("red").foreground(.red)
                    Text(" ")
                    Text("green").foreground(.green)
                    Text(" ")
                    Text("blue").foreground(.blue)
                }
                """)
        case .bold: return PageInfo(id: self, category: .modifiers, name: ".bold",
            summary: "Render text in bold.",
            code: """
                VStack {
                    Text("not bold")
                    Text("is bold").bold()
                }
                """)
        case .theme: return PageInfo(id: self, category: .modifiers, name: ".environment(\\.theme)",
            summary: "Components ask the theme for semantic roles — accent, foregroundMuted, error — instead of literal colors, so one swap restyles the lot. A theme states a handful and the rest are mixed toward the ground they sit on; a role stated explicitly always wins, and derivation: .off borrows instead of mixing for palettes pinned to a spec.",
            code: """
                struct Loud: Theme {
                    var accent: Color = .magenta
                    var foregroundMuted: Color = .rgb(120, 90, 140)
                }

                struct Swatch: TerminalView {
                    @TerminalEnvironment(\\.theme) var theme
                    var body: some TerminalView {
                        Text("■ accent is \\(theme.accent)")
                            .foreground(theme.accent)
                    }
                }

                VStack {
                    Toggle("loud", isOn: $loud)
                    Button("Save") {}
                    Button("Disabled") {}.disabled()
                    Swatch()
                }
                .environment(\\.theme, loud ? Loud() as any Theme : DefaultTheme())
                """)
        case .border: return PageInfo(id: self, category: .modifiers, name: ".border",
            summary: "Draw a border around the view.",
            code: "Text(\" bordered \").border()")
        case .borderEdges: return PageInfo(id: self, category: .modifiers, name: ".border(color:edges:)",
            summary: "State the frame separately from its content, and draw only the sides you want. A drawn edge costs one cell; an undrawn one costs nothing. Corners appear only where two drawn edges meet, so a lone .top is an unbroken rule. .halfBlock leans each edge toward the content, so on the leading edge alone it is a thick rail.",
            code: """
                VStack(spacing: 1) {
                    Text("tinted frame, plain text").border(.rounded, color: .cyan)
                    Text("leading rail").border(.heavy, color: .magenta, edges: .leading)
                    Text("rule above").border(.rounded, color: .green, edges: .top)
                    Text("both rails").border(.rounded, color: .yellow, edges: .horizontal)
                    Text("half blocks").border(.halfBlock, color: .cyan)
                    Text("thick rail").border(.halfBlock, color: .magenta, edges: .leading)
                }
                """)
        case .padding: return PageInfo(id: self, category: .modifiers, name: ".padding",
            summary: "Add empty space around the view — on every side, or only the sides you name. Leading-only padding is how a message keeps a column of room beside its rail without blank rows above and below it.",
            code: """
                Text("all sides").padding().border()
                Text("leading only").padding(.leading, 2).border()
                Text("rail, then room")
                    .padding(.leading, 1)
                    .border(.heavy, color: .magenta, edges: .leading)
                Text("insets").padding(EdgeInsets(top: 0, leading: 3,
                                                  bottom: 0, trailing: 1)).border()
                """)
        case .customModifier: return PageInfo(id: self, category: .modifiers, name: ".modifier(_:)",
            summary: "Write your own modifier, as SwiftUI's ViewModifier: body(content:) places the view it is applied to wherever it belongs. A modifier may hold @TerminalState, and each place it is applied keeps its own — press Enter on either heading and only that one folds.",
            code: """
                struct Card: ViewModifier {
                    func body(content: Content) -> some TerminalView {
                        content.padding(.horizontal, 1).border(.rounded)
                    }
                }

                struct Collapsible: ViewModifier {
                    let title: String
                    @TerminalState private var isOpen = true

                    func body(content: Content) -> some TerminalView {
                        VStack {
                            Button((isOpen ? "▾ " : "▸ ") + title) { isOpen.toggle() }
                            if isOpen { content.padding(.leading, 2) }
                        }
                    }
                }

                Text("Saved to disk").modifier(Card())
                Text("12 files changed").modifier(Collapsible(title: "Summary"))
                Text("+340 −12").modifier(Collapsible(title: "Stats"))
                """)
        case .truncate: return PageInfo(id: self, category: .modifiers, name: ".wrap(.truncate)",
            summary: "Keep an over-long line to one row and mark the elision with an ellipsis. .tail keeps the start, .head the end, .middle both. Works across styled spans, so each surviving run keeps its own color.",
            code: """
                VStack {
                    Text("Sources/Rendering/Compositor.swift").wrap(.truncate(.tail))
                    Text("Sources/Rendering/Compositor.swift").wrap(.truncate(.head))
                    Text("Sources/Rendering/Compositor.swift").wrap(.truncate(.middle))
                }
                .frame(width: 24)
                """)
        case .focusable: return PageInfo(id: self, category: .modifiers, name: ".focusable",
            summary: "Participate in Tab-order focus navigation. The view's content reads `isFocused` to know when it holds focus — only bodies that read it run again when focus moves.",
            code: """
                struct Choice: TerminalView {
                    let title: String
                    @TerminalEnvironment(\\.isFocused) var isFocused

                    var body: some TerminalView {
                        Text((isFocused ? "▸ " : "  ") + title)
                            .foreground(isFocused ? .cyan : .gray)
                    }
                }

                VStack {
                    Choice(title: "press Tab to focus me").focusable()
                    Choice(title: "then me").focusable()
                }
                """)
        case .focused: return PageInfo(id: self, category: .modifiers, name: ".focused",
            summary: "Move focus from code with @TerminalFocusState, SwiftUI's @FocusState. Each field is bound to a value; Return writes the next one and focus follows on the next frame. Tab and clicks write back where focus went, so `field` always says which field holds it.",
            code: """
                struct SignUpForm: TerminalView {
                    enum Field: Hashable { case name, email }
                    @TerminalState var name = ""
                    @TerminalState var email = ""
                    @TerminalFocusState var field: Field?

                    var body: some TerminalView {
                        VStack(alignment: .leading) {
                            TextInput("Name:  ", text: $name)
                                .focused($field, equals: .name)
                                .onKeyPress { event in
                                    guard event.key == .enter else { return .ignored }
                                    field = .email
                                    return .handled
                                }
                            TextInput("Email: ", text: $email)
                                .focused($field, equals: .email)
                                .onKeyPress { event in
                                    guard event.key == .enter else { return .ignored }
                                    field = .name
                                    return .handled
                                }
                            Text("field: \\(field.map { "\\($0)" } ?? "nil")").foreground(.gray)
                        }
                    }
                }

                SignUpForm()
                """)
        case .frame: return PageInfo(id: self, category: .modifiers, name: ".frame",
            summary: "Constrain size via width/height/min/max.",
            code: "Text(\"x\").frame(width: 10, height: 3).border()")
        case .flexible: return PageInfo(id: self, category: .modifiers, name: ".flexible",
            summary: "Opt into flex distribution along an axis. .flexible(.horizontal) inside HStack splits remainder by grow weight (default 1). .frame(maxWidth: .infinity) is the SwiftUI alias.",
            code: """
                HStack {
                    Text("fixed").border()
                    Text("flex 1").flexible(.horizontal).border()
                    Text("flex 2").flexible(grow: 2).border()
                }
                """)
        case .onHover: return PageInfo(id: self, category: .modifiers, name: ".onHover",
            summary: "SwiftUI-style hover callback. Fires true on rect enter, false on leave; intra-rect movement does NOT re-fire.",
            code: """
                Text("hover me")
                    .onHover { isHovering in
                        state.hoverIndicator = isHovering ? "yes" : "no"
                    }
                """)
        case .onTapGesture: return PageInfo(id: self, category: .modifiers, name: ".onTapGesture",
            summary: "Taps, double taps and taps with modifiers, as SwiftUI's TapGesture. Declare the double tap before the single one, or the single takes both clicks. Ctrl+click reaches the app in every terminal; most keep Shift+click for selecting text.",
            code: """
                Text("[ notes.md ]")
                    .gesture(TapGesture().modifiers(.ctrl).onEnded { marked.toggle() })
                    .onTapGesture(count: 2) { opens += 1 }
                    .onTapGesture { taps += 1 }
                """)
        case .dragGesture: return PageInfo(id: self, category: .modifiers, name: ".gesture(DragGesture)",
            summary: "Follow a press, the motion with the button held, and its release, as SwiftUI's DragGesture. The drag belongs to the view pressed and follows the pointer anywhere until the button comes up; locations are cells from where the view was at the press.",
            code: """
                Text("▐")
                    .gesture(DragGesture()
                        .onChanged { drag in
                            width = startWidth + drag.translation.width
                        }
                        .onEnded { _ in startWidth = width })
                """)
        case .mouseFocusPolicy: return PageInfo(id: self, category: .modifiers, name: ".mouseFocusPolicy",
            summary: "Pick how mouse events steer keyboard focus per subtree. Four cases: .clickToLock (default), .hoverFollows, .clickOnly, .disabled.",
            code: """
                VStack {
                    Text("outer — default policy")
                    Text("inner — disabled")
                }
                .mouseFocusPolicy(.disabled)
                """)
        case .markdown: return PageInfo(id: self, category: .display, name: "MarkdownView",
            summary: "Renders a CommonMark subset — headings, lists, fenced code, quotes, emphasis, inline code, links — styled entirely from Theme roles. Quotes take a border rail so the mark covers wrapped lines; list continuations hang under their own text.",
            code: """
                MarkdownView(\"""
                    ## What changed

                    1. Give the skip its **own flag**
                    2. Leave `previousBuffer` meaning one thing

                    > The buffer carried two meanings.

                    ```swift
                    if skippedFrame { return .unchanged }
                    ```
                    \""")
                """)
        case .codeView: return PageInfo(id: self, category: .display, name: "CodeView",
            summary: "Read-only source: highlighted by language, numbered from any line so an excerpt keeps its file's numbering. Colours come from Theme.syntax; long lines follow .wrap(_:). Takes no focus.",
            code: """
                CodeView(excerpt, language: "swift",
                         lineNumbers: true, firstLineNumber: 305)
                    .wrap(.truncate(.tail))
                """)
        case .bufferView: return PageInfo(id: self, category: .display, name: "BufferView",
            summary: "Render a pre-populated CellBuffer into the view's rect. SwiftUI analog: Image(decorative:).",
            code: """
                var buffer = CellBuffer(width: 20, height: 4)
                buffer.write("Hello, world!", x: 0, y: 0, style: ...)
                BufferView(buffer)
                """)
        case .actions: return PageInfo(id: self, category: .modifiers, name: ".actions",
            summary: "Attach an action graph to a view. Bindings dispatch from any input device; bare actions reach by ID via MCP / scripting / debugger.",
            code: """
                Text("press Ctrl+P to fire")
                    .actions {
                        Action(id: "demo.fire", title: .literal("Fire")) {
                            state.actionFired += 1
                        }
                        .bound(to: .keyboard(.character("p"), [.ctrl]))
                    }
                """)
        case .keyChord: return PageInfo(id: self, category: .modifiers, name: "KeyChord",
            summary: "Render keyboard chords using platform conventions: Apple symbols (⌥R, ⌃⇧Tab) on macOS, spelled-out names (Alt+R, Ctrl+Shift+Tab) on Linux. Default reads the platform; override per subtree via .modifierLabelStyle(.named) / .symbolic.",
            code: """
                let chord = KeyChord(.character("r"), [.alt])

                // Platform default — symbolic on macOS, named on Linux:
                Text(chord.formatted())                  // ⌥R or Alt+R

                // Forced styles:
                Text(chord.formatted(.symbolic))         // ⌥R
                Text(chord.formatted(.named))            // Alt+R

                // Override per subtree via env:
                Text(chord.formatted(in: env))
                  .modifierLabelStyle(.named)            // forces named regardless of OS
                """)
        case .actionContext: return PageInfo(id: self, category: .modifiers, name: ".actionContext",
            summary: "Stack-based 'mode' system — i3 in spirit, sparse predicate in code. Bindings declared with .bound(to:whenContext:) only fire when the runtime ActionContext stack matches. Lets resize-mode / move-mode hotkeys live alongside default bindings without a global state machine.",
            code: """
                // bindings in scope. Ctrl, not Option: Apple Terminal /
                // iTerm2 default to Option-as-compose, so Option+R
                // emits ® instead of the modifier+key pair the binding
                // expects. Ctrl is universally passed through.
                Action(id: "enter.resize", title: .literal("Resize Mode")) {
                    env.actionContext.push("resize")
                }
                .bound(to: .keyboard(.character("r"), [.ctrl]))

                Action(id: "resize.right", title: .literal("Grow Right")) {
                    state.width += 1
                }
                .bound(to: .keyboard(.character("l"), []), whenContext: "resize")

                Action(id: "exit.resize", title: .literal("Done")) {
                    env.actionContext.pop()
                }
                .bound(to: .keyboard(.escape, []), whenContext: "resize")
                """)
        case .disabled: return PageInfo(id: self, category: .modifiers, name: ".disabled",
            summary: "Turn an interactive subtree off. Tab order skips it, key/click handlers don't fire. SwiftUI parity: most-restrictive wins (descendants can't re-enable).",
            code: """
                VStack {
                    Button("Live") { fired += 1 }
                    Button("Dead") { fired += 1 }.disabled()
                }
                """)
        case .scrollbarStyle: return PageInfo(id: self, category: .modifiers, name: ".scrollbarStyle",
            summary: "The glyphs a ScrollView's bar is drawn with, per subtree: .thin (default), .block, .hairline (no edge markers), or your own. Colour comes from the theme — borderActive for the thumb, separator for the track.",
            code: """
                ScrollView { rows }.scrollbarStyle(.thin)
                ScrollView { rows }.scrollbarStyle(.block)
                ScrollView { rows }.scrollbarStyle(.hairline)

                var quiet = ScrollbarStyle.thin
                quiet.edgeMarkers = nil   // keep the bar, drop ▲ ▼
                """)
        case .defaultScrollAnchor: return PageInfo(id: self, category: .modifiers, name: ".defaultScrollAnchor",
            summary: "Where a ScrollView opens, and what it keeps in view as its content changes size. .bottom is a transcript's tail: it opens on the latest line and follows new ones in. Scroll away and it stays where you left it while lines arrive; scroll back to the end and it follows again.",
            code: """
                ScrollView {
                    VStack(spacing: 0) {
                        ForEachWithID(lines, id: \\.self) { Text($0) }
                    }
                }
                .defaultScrollAnchor(.bottom)
                .frame(height: 5)
                """)
        case .scrollPosition: return PageInfo(id: self, category: .modifiers, name: ".scrollPosition",
            summary: "Bind a ScrollView's position to the .id of a view in it, both ways. Set the binding and that view scrolls into sight, at the anchor; scroll, and the binding is set to the view now at the anchor. The view is moved only when the binding changes, so the reader can scroll away from it.",
            code: """
                @State var position: Int? = 0

                ScrollView {
                    VStack(spacing: 0) {
                        ForEachWithID(0..<30, id: \\.self) { row in
                            Text("row \\(row)").id(row)
                        }
                    }
                }
                .scrollPosition(id: $position, anchor: .top)
                .frame(height: 5)

                Button("Jump to row 25") { position = 25 }
                Text("position: \\(position ?? -1)")
                """)
        case .scrollTargetVisibility: return PageInfo(id: self, category: .modifiers, name: ".onScrollTargetVisibilityChange",
            summary: "Learn which tagged views in a ScrollView the reader can see, whenever that changes. A view counts once the threshold share of it is in the viewport, half by default. Reported once a frame is drawn, so a transcript can keep its selection on screen as the reader scrolls.",
            code: """
                @State var visible: [Int] = []

                ScrollView {
                    VStack(spacing: 0) {
                        ForEachWithID(0..<30, id: \\.self) { row in
                            Text("row \\(row)").id(row)
                        }
                    }
                }
                .onScrollTargetVisibilityChange(idType: Int.self) { visible = $0 }
                .frame(height: 5)

                Text("seen: \\(visible)")
                """)
        case .syntaxHighlighter: return PageInfo(id: self, category: .modifiers, name: ".syntaxHighlighter",
            summary: "Register a lexer for a language. Every view handed that language — CodeView, MarkdownView fences — uses it. Adds to the lexers inherited from above: Swift stays highlighted beside the new one.",
            code: """
                struct IniHighlighter: SyntaxHighlighter { … }

                MarkdownView(notes)
                    .syntaxHighlighter(IniHighlighter(), for: "ini")
                """)
        case .markdownStyle: return PageInfo(id: self, category: .modifiers, name: ".markdownStyle",
            summary: "Restyle markdown elements per subtree. A MarkdownStyle states only what it changes; unset fields keep the theme default. A level (h2) beats every heading, which beats the document (text), which beats the default.",
            code: """
                var style = MarkdownStyle()
                style.h2.prefix = "## "
                style.inlineCode = .init(foreground: .red, background: .ansi256(236),
                                         prefix: " ", suffix: " ")
                MarkdownView(reply).markdownStyle(style)

                var quiet = MarkdownStyle()
                quiet.text = .init(foreground: .gray, background: .ansi256(235))
                MarkdownView(thinking).markdownStyle(quiet)
                """)
        case .promptPrefix: return PageInfo(id: self, category: .modifiers, name: ".promptPrefix",
            summary: "Replace a PromptInput's prompt glyph with a column of your own, drawn per row and for focus. Crush's composer: `>` on the first row while focused, `:::` on the rest, dimmed when focus is elsewhere — three rows even when empty.",
            code: """
                PromptInput(
                    text: $draft,
                    state: $promptState,
                    placeholder: "Ask anything, or / for commands",
                    minimumHeight: 3)
                    .promptPrefix(PromptPrefix(width: 4) { row in
                        switch (row.index, row.isFocused) {
                        case (0, true):
                            [TextSpan("  > ", foreground: row.theme.success, bold: true)]
                        case (_, true):
                            [TextSpan("::: ", foreground: row.theme.successSubtle)]
                        default:
                            [TextSpan("::: ", foreground: row.theme.foregroundMuted)]
                        }
                    })
                """)
        case .boundaryFeedback: return PageInfo(id: self, category: .modifiers, name: ".boundaryFeedback",
            summary: "TextInput emits .leftEdge / .rightEdge when the cursor hits a wall. The default, .bounce, lights the cursor for a moment; pair .modal with .onBoundaryHit { ... } to react in app code, or ring the terminal bell with .bell.",
            code: """
                TextInput(text: $value)
                    .boundaryFeedback(.modal)
                    .onBoundaryHit { reason in
                        message = "boundary: \\(reason)"
                    }
                TextInput(text: $other)
                    .boundaryFeedback(.bell)
                """)
        case .textKeymap: return PageInfo(id: self, category: .modifiers, name: ".textKeymap",
            summary: "Every text input edits with readline's keys — Ctrl+A/E line ends, Alt+B/F words, Ctrl+K/U/W kill, Ctrl+Y yank, Ctrl+P/N rows then history, Enter sends or breaks a line, Ctrl+Z/Ctrl+Shift+Z undo/redo. A subtree rebinds any of them; macOS terminals send Cmd+Left as Ctrl+A.",
            code: """
                TextInput(text: $line)            // the standard keymap
                TextArea(text: $notes, state: $notesState)
                    .textKeymap(.standard.merging([
                        .keyboard(.character("y"), .ctrl): [.redo],
                    ]))
                """)
        case .modal: return PageInfo(id: self, category: .modifiers, name: ".modal",
            summary: "Presents a floating panel over the screen and confines keyboard focus to it — Tab cycles inside the dialog and cannot reach the dimmed content behind it.",
            code: """
                VStack {
                    Text("background").focusable()
                }
                .modal(isPresented: showDialog) {
                    VStack {
                        Text("Delete this file?")
                        Text("[ Cancel ]").focusable()
                        Text("[ Delete ]").focusable()
                    }
                }
                """)
        case .inspector: return PageInfo(id: self, category: .modifiers, name: ".inspector",
            summary: "Presents a panel along the trailing edge, full height, beside the content rather than over a dimmed screen. It holds the keyboard while it is up — Tab stays inside — and Escape, bound in its content, closes it.",
            code: """
                Text("content").focusable()
                    .inspector(isPresented: $showInspector) {
                        VStack {
                            Text("Inspector").bold()
                            Text("[ Close ]").focusable()
                        }
                        .frame(width: 30)
                    }
                """)
        case .alert: return PageInfo(id: self, category: .modifiers, name: ".alert",
            summary: "Presents an alert with role-tagged actions. Esc always dismisses and fires the .cancel action; Return fires the .default one, which also takes initial focus. A .destructive action renders in the theme's error colour and is never focused first.",
            code: """
                Text("trigger").focusable()
                    .alert("Delete file?",
                           isPresented: $showAlert,
                           message: "This cannot be undone.") {
                        AlertAction("Delete", role: .destructive) { delete() }
                        AlertAction("Cancel", role: .cancel) { }
                    }
                """)
        case .contextMenu: return PageInfo(id: self, category: .modifiers, name: ".contextMenu",
            summary: "A menu where the view is right-clicked, as SwiftUI's contextMenu. It holds the keyboard while open; choosing an item runs it and closes the menu, and Escape or a press outside closes it alone.",
            code: """
                Text("notes.md")
                    .contextMenu {
                        Button("Open") { chosen = "Open" }
                        Button("Duplicate") { chosen = "Duplicate" }
                        Button("Delete") { chosen = "Delete" }
                    }
                """)
        case .confirmationDialog: return PageInfo(id: self, category: .modifiers, name: ".confirmationDialog",
            summary: "Same vocabulary as .alert, stacked vertically — SwiftUI's action-sheet shape. Use it when the actions are choices rather than a confirm/cancel pair.",
            code: """
                Text("trigger").focusable()
                    .confirmationDialog("Discard changes?",
                                        isPresented: $showConfirm) {
                        AlertAction("Discard", role: .destructive) { discard() }
                        AlertAction("Save draft") { save() }
                        AlertAction("Cancel", role: .cancel) { }
                    }
                """)

        // ───── 3D ─────
        case .torus3D: return PageInfo(id: self, category: .scenes, name: "SceneView: torus",
            summary: "TerminalUI3D: a lit torus on a turntable — eased turns, a wobble, a highlight that slides as it turns — framed to fill the view. s or ←→ switches the shading style, t the theme, space pauses.",
            code: """
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    var scene = Scene3D(camera: Camera3D(position: Vector3(0, 0.6, 4)))
                    let turn = Turntable().rotation(at: time) * standing
                    scene.add(.torus(minorRadius: 0.42), transform: turn.matrix,
                              materials: [Material(theme.accent, specular: 0.9, shininess: 36)])
                    SceneView(scene).framing(.fit(padding: 1))
                }
                """)
        case .text3D: return PageInfo(id: self, category: .scenes, name: "Text3D",
            summary: "Lettering extruded into a solid from the dot-matrix font, faces and sides in two materials, turning on a turntable and framed to fit.",
            code: """
                let title = Text3D("TERMINAL\\nUI", depth: 4)
                var scene = Scene3D(camera: Camera3D(position: Vector3(0, 0, 80),
                                                     projection: .perspective(fieldOfView: .pi / 9)))
                scene.add(title.mesh, transform: Turntable(period: 4.8).rotation(at: time).matrix,
                          materials: [Material(theme.accent), Material(theme.primary)])
                SceneView(scene).framing(.fit(padding: 1))
                """)
        case .terrain3D: return PageInfo(id: self, category: .scenes, name: "Height field",
            summary: "A 10,000-triangle terrain coloured by height along a gradient material, lakes a material of their own, fogged with distance and flown over along a CameraTour. Peak labels hide behind the hills.",
            code: """
                let ground = Mesh.heightField(columns: 71, rows: 71, spacing: 0.2, heights: heights)
                var scene = Scene3D(camera: flyover.camera(at: time))  // a CameraTour
                scene.fog = Fog3D(start: 6, end: 17, density: 0.8)
                scene.add(ground, materials: [
                    Material(gradient: [theme.info, theme.success, theme.foregroundMuted, theme.foregroundEmphasis]),
                    Material(theme.info, specular: 0.9),
                ])
                scene.add(Label3D("Summit", at: summit))
                SceneView(scene)
                """)
        }
    }
}

/// Registry: every page in display order. Grouped by category.
/// Adding a component = add a case to `PageID` + a switch arm in `PageDetail`.
enum Storybook {
    static let allPages: [PageID] = PageID.allCases
}
