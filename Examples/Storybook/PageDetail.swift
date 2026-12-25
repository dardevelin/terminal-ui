import Foundation
import Observation
import TerminalUI
import TerminalUI3D

// MARK: - Detail pane

/// Renders the currently selected page as:
///   [NAME] bold
///   [SUMMARY] gray
///   ────────────
///   Code:
///     [CODE] boxed
///   Preview:
///     [LIVE VIEW]
///
/// The `@ViewBuilder` switch on `PageID` is the canonical registration point —
/// each component gets one arm returning its concrete preview view.
struct PageDetail: TerminalView {
    let pageID: PageID
    let state: StorybookState

    var body: some TerminalView {
        let info = pageID.info
        return VStack {
            Text(info.name).bold().foreground(.cyan)
            Text(info.summary).foreground(.gray)
            Divider()
            // Code pane: border is the outer frame, ScrollView lives INSIDE
            // the border so the closing ╰─╯ is always visible even for long
            // snippets. The preview takes the height it needs and the code
            // takes the rest, scrolling when it is longer: a fixed height
            // pushed a tall preview off the foot of a short window.
            Text("Code").foreground(.gray).bold()
            ScrollView(.vertical) {
                // CodeView wraps each long line under its own code, at the
                // width the pane actually has; a hand-rolled wrap guessed
                // that width and overflowed it.
                CodeView(info.code, language: "swift")
            }
            .padding()
            .border()
            Text("").foreground(.default)
            Text("Preview").foreground(.gray).bold()
            PreviewPane(pageID: pageID, state: state)
                .padding()
                .border()
        }
    }
}

// MARK: - Preview switch

/// The single switch that maps each `PageID` to its concrete preview view.
/// Intentionally monolithic so the canonical list of components is one
/// readable file. When adding a page, add a case here + a case to `PageID`.
struct PreviewPane: TerminalView {
    let pageID: PageID
    let state: StorybookState

    var body: some TerminalView {
        switch pageID {
        // ───── Layout ─────
        case .vstack:
            VStack {
                Text("row 1").foreground(.red)
                Text("row 2").foreground(.yellow)
                Text("row 3").foreground(.green)
            }
        case .hstack:
            HStack {
                Text("A").foreground(.red)
                Text("|").foreground(.gray)
                Text("B").foreground(.green)
                Text("|").foreground(.gray)
                Text("C").foreground(.blue)
            }
        case .zstack:
            // Layered: a multi-line background box with a label painted on top.
            ZStack {
                Text("◼◼◼◼◼◼◼◼◼◼\n◼◼◼◼◼◼◼◼◼◼\n◼◼◼◼◼◼◼◼◼◼")
                    .foreground(.ansi256(238))
                Text(" OVER ").foreground(.cyan).bold()
            }
        case .alignment:
            // Side by side: stacked one under another, the examples ran past
            // the bottom of a 40-row terminal and the last ones never showed.
            VStack(spacing: 1) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("one").foreground(.cyan)
                        Text("three").foreground(.cyan)
                    }
                    HStack(alignment: .bottom, spacing: 2) {
                        Text("tall\nrows\nhere").foreground(.gray)
                        Text("bottom").foreground(.yellow)
                    }
                }
                HStack(alignment: .top, spacing: 4) {
                    Text("centred").frame(width: 18, height: 3, alignment: .center).border()
                    VStack(spacing: 1) {
                        Text("....\n....").foreground(.gray)
                            .overlay(alignment: .topTrailing) { Text("*").foreground(.magenta).bold() }
                        Text("card").frame(width: 10, height: 2)
                            .backgroundView(alignment: .bottomTrailing) { Text("◢") }
                    }
                }
            }
        case .layoutModifiers:
            StorybookLayoutModifiers()
        case .spacer:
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
        case .divider:
            VStack {
                Text("above")
                Divider()
                Text("below")
                HStack(spacing: 1) {
                    Text("left\nside")
                    Divider()
                    Text("right")
                }
            }
        case .scrollview:
            ScrollView(.vertical) {
                VStack {
                    ForEachWithID(Array(0..<20), id: \.self) { i in
                        Text("row \(i)").foreground(i % 2 == 0 ? .cyan : .default)
                    }
                }
            }
            .scrollable()
            .frame(height: 6)
        case .scrollBothWays:
            ScrollView([.horizontal, .vertical]) {
                VStack(spacing: 0) {
                    ForEachWithID(Array(1...30), id: \.self) { row in
                        HStack(spacing: 1) {
                            ForEachWithID(Array("ABCDEFGHIJKL"), id: \.self) { column in
                                Text("\(column)\(row)".padding(toLength: 4, withPad: " ", startingAt: 0))
                                    .foreground(row % 2 == 0 ? .cyan : .default)
                            }
                        }
                    }
                }
            }
            .scrollable()
            .frame(width: 40, height: 8)
        case .geometryreader:
            GeometryReader { size in
                Text("proposed: \(size.width)×\(size.height)")
                    .foreground(.magenta)
            }
            .frame(height: 2)
        case .widthReader:
            VStack(spacing: 0) {
                WidthReader { width in
                    Text("width \(width): a sentence long enough to wrap onto more than one row, "
                         + "so the reader's height comes from its content at this width.")
                        .foreground(.magenta)
                }
                Text("— this line follows the wrapped text —").foreground(.gray)
            }
        case .splitView:
            SplitView(state: state.splitState)
                .frame(height: 6)

        // ───── Primitives ─────
        case .text:
            VStack {
                Text("plain")
                Text("bold").bold()
                Text("colored").foreground(.green)
                Text("both").bold().foreground(.red)
                Text("wide 中文 · emoji 🙂 ⭐ · combining cafe\u{301}").foreground(.cyan)
                Text("Wraps at words by default; lineLimit(2) caps it at two rows, and the cut row ends in an ellipsis.")
                    .lineLimit(2)
                Text("Sources/TerminalUI/Rendering/Compositor.swift")
                    .lineLimit(1).truncationMode(.head)
                Text("multilineTextAlignment(.center)\naligns every row").multilineTextAlignment(.center)
            }
            .frame(width: 44)
        case .gradient:
            VStack {
                Text.gradient("TERMINAL UI", from: .rgb(124, 92, 255), to: .rgb(61, 219, 217)).bold()
                Text.gradient(String(repeating: "╱", count: 28),
                              from: .rgb(124, 92, 255), to: .rgb(36, 35, 48))
                Text.gradient("▶▶▶▶▶▶▶▶▶▶", through: [
                    .rgb(255, 122, 198), .rgb(124, 92, 255), .rgb(61, 219, 217),
                ])
            }
        case .forEach:
            HStack {
                ForEach(["red", "yellow", "green", "cyan", "magenta"], id: \.self) { name in
                    Text("[\(name)]").foreground(.cyan)
                    Text(" ")
                }
            }
        case .anyView:
            StorybookSwitcher()
        case .subCell:
            // Show one glyph per major case so the visual atlas is
            // immediate. Cases left out (eighthVertical other levels,
            // braille, full quadrant set) are documented in the code
            // string for the user to copy-paste.
            VStack {
                Text("Full / halves / quadrants:")
                HStack {
                    Text(String(SubCellGlyph.full.character)).foreground(.cyan)
                    Text(" ")
                    Text(String(SubCellGlyph.halfTop.character)).foreground(.cyan)
                    Text(" ")
                    Text(String(SubCellGlyph.halfBottom.character)).foreground(.cyan)
                    Text(" ")
                    Text(String(SubCellGlyph.halfLeft.character)).foreground(.cyan)
                    Text(" ")
                    Text(String(SubCellGlyph.halfRight.character)).foreground(.cyan)
                    Text(" ")
                    Text(String(SubCellGlyph.quadrant([.topLeft, .bottomRight]).character)).foreground(.cyan)
                    Text(" ")
                    Text(String(SubCellGlyph.quadrant([.topRight, .bottomLeft]).character)).foreground(.cyan)
                }
                Text(" ")
                Text("Eighths (vertical fill):")
                HStack {
                    Text(String(SubCellGlyph.eighthVertical(.oneEighth).character)).foreground(.green)
                    Text(String(SubCellGlyph.eighthVertical(.twoEighths).character)).foreground(.green)
                    Text(String(SubCellGlyph.eighthVertical(.threeEighths).character)).foreground(.green)
                    Text(String(SubCellGlyph.eighthVertical(.fourEighths).character)).foreground(.green)
                    Text(String(SubCellGlyph.eighthVertical(.fiveEighths).character)).foreground(.green)
                    Text(String(SubCellGlyph.eighthVertical(.sixEighths).character)).foreground(.green)
                    Text(String(SubCellGlyph.eighthVertical(.sevenEighths).character)).foreground(.green)
                    Text(String(SubCellGlyph.eighthVertical(.eightEighths).character)).foreground(.green)
                }
                Text(" ")
                Text("Shades:")
                HStack {
                    Text(String(SubCellGlyph.shade(.light).character)).foreground(.yellow)
                    Text(" ")
                    Text(String(SubCellGlyph.shade(.medium).character)).foreground(.yellow)
                    Text(" ")
                    Text(String(SubCellGlyph.shade(.dark).character)).foreground(.yellow)
                }
            }
        case .timelineView:
            TimelineViewDemo()
        case .colorCycle:
            ColorCycleDemo()
        case .timeline:
            // The spinner's frame is the time, read in a TimelineView, which
            // asks for frames only while this page shows. An app-wide timer
            // ticked here once kept the whole Storybook drawing ten frames
            // a second on every page.
            VStack {
                Text("FrameTimeline (frames=8, fps=10):").foreground(.gray)
                TimelineView(.animation(minimumInterval: TimelineDemo.frameInterval)) { _ in
                    let frame = MainActor.assumeIsolated { TimelineDemo.spinner.currentFrame }
                    HStack {
                        Text(TimelineDemo.frames[frame]).foreground(.cyan)
                        Text(" frame=\(frame)").foreground(.gray)
                    }
                }
                Text(" ")
                Text("CurveTimeline (.easeInOut, fixed sample at 0.5):").foreground(.gray)
                Text("progress=\(AnimationCurve.easeInOut.apply(0.5))").foreground(.green)
                Text("(linear=0.50, easeIn=0.25, easeOut=0.75, easeInOut=0.50)")
                    .foreground(.gray)
            }
        case .asyncTask:
            AsyncTaskDemo()
        case .capabilities:
            // Read the framework-level singleton.
            let caps = Runtime.capabilities
            VStack {
                Text("Detected graphics protocol:").foreground(.gray)
                Text(String(describing: caps.graphics)).foreground(.cyan).bold()
                Text(" ")
                Text("Detection log:").foreground(.gray)
                ForEachWithID(caps.detectionLog, id: \.probe) { step in
                    Text("• \(step.probe): \(step.result)")
                }
            }
        case .shapes:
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

        // ───── Input ─────
        case .button:
            VStack {
                Button("OK") { state.buttonMessage = "OK clicked" }
                Button("Cancel") { state.buttonMessage = "Cancel clicked" }
                Text("→ \(state.buttonMessage)").foreground(.gray)
            }
        case .textInput:
            VStack {
                TextInput(text: Binding(get: { state.textInputValue },
                                         set: { state.textInputValue = $0 }),
                          placeholder: "type an email...",
                          validate: { value in
                              if value.isEmpty { return .ok }
                              return value.contains("@")
                                  ? .ok
                                  : TextInputValidation(.error, "missing @")
                          })
                Text("→ \(state.textInputValue)").foreground(.gray)
            }
        case .textArea:
            TextArea(text: Binding(get: { state.textAreaContent },
                                     set: { state.textAreaContent = $0 }),
                     lineNumbers: true,
                     visibleHeight: 6)
        case .toggle:
            VStack {
                Toggle("enabled",
                       isOn: Binding(get: { state.toggleValue },
                                      set: { state.toggleValue = $0 }))
                Text("→ \(state.toggleValue ? "on" : "off")").foreground(.gray)
            }
        case .disclosureGroup:
            VStack {
                DisclosureGroup(isExpanded: Binding(get: { state.disclosureExpanded },
                                                    set: { state.disclosureExpanded = $0 })) {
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
        case .picker:
            Picker("Theme",
                   selection: Binding(get: { state.pickerTheme },
                                       set: { state.pickerTheme = $0 })) {
                ForEach(StorybookTheme.allCases) { theme in
                    Text(theme.title).tag(theme)
                }
            }
            .pickerStyle(.segmented)
        case .slider:
            Slider(value: Binding(get: { state.sliderVolume },
                                   set: { state.sliderVolume = $0 }),
                   in: 0...100, step: 5, label: "Volume")
        case .stepper:
            Stepper("Tab width",
                    value: Binding(get: { state.stepperTabWidth },
                                    set: { state.stepperTabWidth = $0 }),
                    in: 1...16)
        case .gauge:
            Gauge(value: 0.62, label: "Disk")
        case .form:
            Form {
                Section("Appearance") {
                    Picker("Theme",
                           selection: Binding(get: { state.pickerTheme },
                                               set: { state.pickerTheme = $0 })) {
                        ForEach(StorybookTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Dark mode", isOn: Binding(get: { state.formDark },
                                                       set: { state.formDark = $0 }))
                }
                Section("Editor") {
                    Stepper("Tab width",
                            value: Binding(get: { state.stepperTabWidth },
                                            set: { state.stepperTabWidth = $0 }),
                            in: 1...16)
                    Slider(value: Binding(get: { state.formFontScale },
                                           set: { state.formFontScale = $0 }),
                           in: 0.5...2.0, step: 0.1, label: "Font scale")
                }
                Section("Privacy") {
                    Toggle("Telemetry", isOn: Binding(get: { state.formTelemetry },
                                                        set: { state.formTelemetry = $0 }))
                    Toggle("Crash reports", isOn: Binding(get: { state.formCrashReports },
                                                            set: { state.formCrashReports = $0 }))
                }
                Section("Advanced") {
                    Toggle("Autosave", isOn: Binding(get: { state.formAutosave },
                                                       set: { state.formAutosave = $0 }))
                    Stepper("History depth",
                            value: Binding(get: { state.formHistoryDepth },
                                            set: { state.formHistoryDepth = $0 }),
                            in: 5...100, step: 5)
                }
                Section("About") {
                    LabeledContent("Version", value: "1.0.0")
                    Gauge(value: 0.62, label: "Disk")
                }
            }
            // A settings screen is taller than its window — that is this
            // page's subject. Left to itself the form would split the detail
            // column's leftover rows with the trailing spacer and land on a
            // window too short to read; a fixed one keeps the demo legible.
            // An app gives its Form the screen instead.
            .frame(height: 10)
        case .navigationStack:
            NavigationStack(path: Binding(get: { state.navPath },
                                           set: { state.navPath = $0 })) {
                VStack {
                    Text("Pick a section").foreground(.gray)
                    NavigationLink(value: NavItem(id: 1, name: "Fruits", kind: .section)) {
                        Text("Fruits")
                    }
                    NavigationLink(value: NavItem(id: 2, name: "Veg", kind: .section)) {
                        Text("Vegetables")
                    }
                }
                .navigationTitle("Sections")
            }
            .navigationDestination(for: NavItem.self) { item in
                switch item.kind {
                case .section:
                    VStack {
                        Text("Items in \(item.name)").foreground(.gray)
                        NavigationLink(value: NavItem(id: item.id * 10, name: "\(item.name) A", kind: .item)) {
                            Text("\(item.name) A")
                        }
                        NavigationLink(value: NavItem(id: item.id * 10 + 1, name: "\(item.name) B", kind: .item)) {
                            Text("\(item.name) B")
                        }
                    }
                    .navigationTitle(item.name)
                case .item:
                    VStack {
                        Text("Detail of \(item.name)").bold()
                        NavigationLink(value: NavItem(id: item.id * 10, name: "\(item.name) note", kind: .detail)) {
                            Text("More")
                        }
                    }
                    .navigationTitle(item.name)
                case .detail:
                    Text("\(item.name) — Esc to go back")
                        .navigationTitle(item.name)
                }
            }
        case .promptInput:
            VStack {
                PromptInput(
                    text: Binding(get: { state.promptValue },
                                   set: { state.promptValue = $0 }),
                    state: Binding(get: { state.promptState },
                                    set: { state.promptState = $0 }),
                    placeholder: "Ask anything",
                    onSubmit: { submitted in
                        state.promptSubmitted = submitted
                        state.promptValue = ""
                    })
                Text("last submitted: \(state.promptSubmitted)").foreground(.gray)
            }

        // ───── Display ─────
        case .list:
            VStack(spacing: 1) {
                List(Array(demoItems),
                     selection: Binding(get: { state.listSelection },
                                        set: { state.listSelection = $0 }),
                     scroll: Binding(get: { state.listScroll },
                                     set: { state.listScroll = $0 }),
                     visibleCount: 5) { item in
                    Text(item.label).foreground(item.color)
                }
                // Rows of any height: five lines hold two of these.
                List(demoSeasons,
                     selection: Binding(get: { state.seasonSelection },
                                        set: { state.seasonSelection = $0 }),
                     visibleCount: 5) { season in
                    VStack {
                        Text(season.name).bold()
                        Text(season.weather).foreground(.gray)
                    }
                }
            }
        case .listRows:
            VStack(spacing: 1) {
                List(selection: Binding(get: { state.listChosen },
                                        set: { state.listChosen = $0 }),
                     visibleCount: 9) {
                    Text("Colours").bold()
                    ForEach(Array(demoItems.prefix(3))) { item in
                        Text(item.label).foreground(item.color)
                    }
                    Text("Seasons").bold()
                    ForEach(demoSeasons) { season in
                        Text(season.name).tag(100 + season.id)
                    }
                }
                Text("chosen: \(state.listChosen.sorted())")
                    .foreground(.gray)
            }
        case .table:
            Table(Array(demoItems),
                  selection: Binding(get: { state.tableSelection },
                                     set: { state.tableSelection = $0 }),
                  scroll: Binding(get: { state.tableScroll },
                                  set: { state.tableScroll = $0 }),
                  visibleCount: 5,
                  columns: [
                      TableColumn("Name") { $0.label },
                      TableColumn("Color") { "\($0.color)" },
                  ])
        case .tabView:
            StorybookMailTabs()
        case .treeView:
            TreeView(
                demoTreeRoots,
                children: \.children,
                selection: Binding(get: { state.treeSelection },
                                    set: { state.treeSelection = $0 }),
                visibleCount: 8) { node in
                Text(node.label)
            }
        case .diffView:
            DiffView(original: "hello\nworld",
                     modified: "hello\nswift world")
                .frame(height: 6)
        case .hunkDiffView:
            HunkDiffView(
                hunks: demoHunks,
                fileName: state.hunkFileName,
                visibleCount: 8)
        case .progressBar:
            VStack {
                ProgressBar(value: 0.25, label: "25%")
                ProgressBar(value: 0.50, label: "50%")
                ProgressBar(value: 0.75, label: "75%")
                ProgressBar(value: 1.00, label: "done")
            }
        case .statusBar:
            VStack {
                Text("(above-bar content)")
                Spacer()
                StatusBar {
                    StatusBar.Section(.left) {
                        TextSpan("READY", bold: true)
                    }
                    StatusBar.Section(.center) {
                        TextSpan("tab:1/3")
                    }
                    StatusBar.Section(.right) {
                        TextSpan("0.2ms", foreground: .green)
                    }
                }
            }
            .frame(height: 5)

        // ───── Charts ─────
        case .barChart:
            BarChart(items: [
                BarChart.Item(label: "A", value: 3),
                BarChart.Item(label: "B", value: 7),
                BarChart.Item(label: "C", value: 4),
                BarChart.Item(label: "D", value: 9),
                BarChart.Item(label: "E", value: 2),
            ], barWidth: 20)
        case .sparkline:
            Sparkline(data: sineData, width: 40, height: 4, min: -1, max: 1)
        case .heatMap:
            HeatMap(data: heatData)
        case .brailleCanvas:
            // BrailleCanvas is a helper — build it, render to a String,
            // then wrap in Text. This keeps the preview declarative.
            Text(buildBrailleDemo()).foreground(.cyan)
        case .canvas:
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
        case .dotMatrixText:
            VStack(spacing: 1) {
                DotMatrixText("HELLO")
                DotMatrixText("HELLO", mode: .halfBlock)
                    .gradient(from: .rgb(124, 92, 255), to: .rgb(61, 219, 217))
            }
        case .morseTicker:
            MorseTickerDemo()

        // ───── Modifiers ─────
        case .foreground:
            HStack {
                Text("red").foreground(.red)
                Text(" ")
                Text("green").foreground(.green)
                Text(" ")
                Text("blue").foreground(.blue)
            }
        case .bold:
            VStack {
                Text("not bold")
                Text("is bold").bold()
            }
        case .theme:
            VStack {
                Toggle("loud",
                       isOn: Binding(get: { state.loudTheme },
                                      set: { state.loudTheme = $0 }))
                Button("Save") { state.buttonMessage = "themed" }
                Button("Disabled") {}.disabled()
                StorybookSwatch()
            }
            .environment(\.theme, state.loudTheme ? StorybookLoudTheme() as any Theme : DefaultTheme())
        case .border:
            Text(" bordered ").border()
        case .borderEdges:
            VStack(spacing: 1) {
                Text("tinted frame, plain text").border(.rounded, color: .cyan)
                Text("leading rail").border(.heavy, color: .magenta, edges: .leading)
                Text("rule above").border(.rounded, color: .green, edges: .top)
                Text("both rails").border(.rounded, color: .yellow, edges: .horizontal)
                Text("half blocks").border(.halfBlock, color: .cyan)
                Text("thick rail").border(.halfBlock, color: .magenta, edges: .leading)
            }
        case .padding:
            VStack(spacing: 0) {
                Text("all sides").padding().border()
                Text("leading only").padding(.leading, 2).border()
                Text("rail, then room")
                    .padding(.leading, 1)
                    .border(.heavy, color: .magenta, edges: .leading)
                Text("insets").padding(EdgeInsets(top: 0, leading: 3, bottom: 0, trailing: 1)).border()
            }
        case .customModifier:
            VStack(spacing: 1) {
                Text("Saved to disk").modifier(StorybookCard())
                VStack(spacing: 0) {
                    Text("12 files changed").modifier(StorybookCollapsible(title: "Summary"))
                    Text("+340 −12").modifier(StorybookCollapsible(title: "Stats"))
                }
            }
        case .truncate:
            VStack {
                Text("Sources/Rendering/Compositor.swift").wrap(.truncate(.tail))
                Text("Sources/Rendering/Compositor.swift").wrap(.truncate(.head))
                Text("Sources/Rendering/Compositor.swift").wrap(.truncate(.middle))
            }
            .frame(width: 24)
        case .focusable:
            VStack {
                StorybookChoice(title: "press Tab to focus me").focusable()
                StorybookChoice(title: "then me").focusable()
            }
        case .focused:
            StorybookSignUpForm()
        case .frame:
            Text("x").frame(width: 10, height: 3).border()
        case .flexible:
            VStack {
                Text("HStack: fixed | flex 1 | flex 2").foreground(.cyan)
                HStack {
                    Text("fixed").border()
                    Text("flex 1").flexible(.horizontal).border()
                    Text("flex 2").flexible(grow: 2).border()
                }
                Text("Sidebar (28) + content fills remainder").foreground(.cyan)
                HStack {
                    Text("sidebar").frame(width: 14).border()
                    Text("content fills remainder")
                        .frame(maxWidth: .infinity)
                        .border()
                }
            }
        case .onHover:
            VStack {
                Text("hover this row").foreground(.cyan)
                    .onHover { [state] isHovering in
                        state.hoverIndicator = isHovering ? "hovering" : "left"
                    }
                Text("hover indicator: \(state.hoverIndicator)").foreground(.gray)
                // Scroll under a still pointer: the row now beneath it is
                // the one hovered, without the pointer moving.
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEachWithID(0..<12, id: \.self) { row in
                            Text("scrolling row \(row)")
                                .onHover { [state] isHovering in
                                    if isHovering { state.hoveredScrollRow = "row \(row)" }
                                }
                        }
                    }
                }
                .frame(height: 3)
                Text("under the pointer: \(state.hoveredScrollRow)").foreground(.gray)
                // A badge drawn over a card: over the badge, the card under
                // it is not hovered.
                ZStack {
                    Text("card ········\n·············")
                        .onHover { [state] isHovering in
                            if isHovering { state.hoveredLayer = "card" }
                        }
                    Text("[badge]").foreground(.magenta)
                        .onHover { [state] isHovering in
                            if isHovering { state.hoveredLayer = "badge" }
                        }
                }
                .frame(width: 13, height: 2)
                Text("on top: \(state.hoveredLayer)").foreground(.gray)
            }
        case .onTapGesture:
            VStack {
                Text(state.marked ? "[ notes.md ] ✓" : "[ notes.md ]").foreground(.cyan)
                    .gesture(TapGesture().modifiers(.ctrl).onEnded { [state] in state.marked.toggle() })
                    .onTapGesture(count: 2) { [state] in state.opens += 1 }
                    .onTapGesture { [state] in state.taps += 1 }
                Text("taps: \(state.taps)   opens: \(state.opens)   marked: \(state.marked ? "yes" : "no")")
                    .foreground(.gray)
            }
        case .dragGesture:
            VStack {
                HStack(spacing: 0) {
                    Text(String(repeating: "█", count: state.dragWidth)).foreground(.cyan)
                    Text("▐").foreground(.yellow)
                        .gesture(DragGesture()
                            .onChanged { [state] drag in
                                state.dragWidth = max(1, min(60, state.dragStartWidth + drag.translation.width))
                            }
                            .onEnded { [state] _ in state.dragStartWidth = state.dragWidth })
                }
                Text("width: \(state.dragWidth) — drag the ▐ handle").foreground(.gray)
            }
        case .mouseFocusPolicy:
            VStack {
                Text("Outer subtree — default .clickToLock").foreground(.green)
                    .focusable()
                VStack {
                    Text("Inner subtree — .disabled").foreground(.yellow)
                        .focusable()
                }.mouseFocusPolicy(.disabled)
                Text("(hover both — only the outer reports hover state)").foreground(.gray)
            }
        case .markdown:
            MarkdownView("""
                ## What changed

                1. Give the skip its **own flag**
                2. Leave `previousBuffer` meaning one thing

                > The buffer carried two meanings.

                ```swift
                if skippedFrame { return .unchanged }
                ```
                """)
        case .codeView:
            CodeView("""
                    /// Present the frame, or nothing when the loop skipped it.
                    func flush(_ buffer: CellBuffer) -> FrameResult {
                        if skippedFrame { return .unchanged }
                        guard let previous = previousBuffer else {
                            return .fullRepaint(buffer, reason: "first frame, so there is nothing to diff against")
                        }
                        return diff(previous, buffer)
                    }
                    """, language: "swift", lineNumbers: true, firstLineNumber: 305)
                .wrap(.truncate(.tail))
        case .bufferView:
            BufferView(buildBufferDemo())
                .frame(width: 24, height: 4)
                .border()
        case .actions:
            VStack {
                Text("Tab here, then press Ctrl+P to fire the action").foreground(.cyan)
                Text("counter: \(state.actionFired)").foreground(.gray)
            }
            .focusable()
            .actions {
                Action(
                    id: "storybook.demo.fire",
                    title: .literal("Fire Demo Action"),
                    perform: { fireStorybookAction() }
                )
                .bound(to: .keyboard(.character("p"), [.ctrl]))
            }
        case .keyChord:
            VStack {
                Text("Same chord, four styles:").foreground(.gray)
                Text(" automatic (this OS): \(KeyChord(.character("r"), [.alt]).formatted())")
                Text(" symbolic (Mac):      \(KeyChord(.character("r"), [.alt]).formatted(.symbolic))")
                Text(" named (Linux):       \(KeyChord(.character("r"), [.alt]).formatted(.named))")
                Text(" multiple modifiers:")
                Text("    symbolic: \(KeyChord(.tab, [.ctrl, .shift]).formatted(.symbolic))")
                Text("    named:    \(KeyChord(.tab, [.ctrl, .shift]).formatted(.named))")
                Text(" special keys:")
                Text("    \(KeyChord(.escape, []).formatted(.symbolic)) / \(KeyChord(.escape, []).formatted(.named))")
                Text("    \(KeyChord(.enter, []).formatted(.symbolic)) / \(KeyChord(.enter, []).formatted(.named))")
            }
        case .actionContext:
            // Two-pane resize demo: a real container whose shared
            // boundary moves when L / H fire in resize mode. Widths
            // are computed from the rect GeometryReader hands us, so
            // the children always fit inside the available preview
            // pane (no overflow, no escape leak — the previous attempt
            // overflowed because it used fixed widths that didn't
            // account for the parent's actual size).
            VStack {
                Text("Tab here.").foreground(.cyan)
                Text("\(KeyChord(.character("r"), [.ctrl]).formatted()) → enter resize mode  ·  L grows left  ·  H grows right  ·  Esc exits")
                    .foreground(.gray)
                Text("mode: \(state.currentMode.current ?? "default")")
                    .foreground(.yellow).bold()
                // SplitView is purpose-built for this — it honors
                // explicit per-child ratios in its layout phase, so
                // the visible boundary tracks `actionContextLeftFraction`
                // exactly. (HStack with `.frame(width:)` doesn't honor
                // proposed widths inside flex distribution.)
                // Each leaf is bordered so the boundary slide moves
                // visible rectangle edges, not just text.
                SplitView(state: state.actionContextSplit)
                    .frame(height: 5)
                // Discoverability banner. Apple Terminal.app and iTerm2
                // default to using Option as a compose key, so demos
                // built around Option-modified bindings silently break
                // out of the box. We chose Ctrl above to sidestep that;
                // this row teaches users how to enable Option-as-Meta
                // if they want their own apps to use ⌥-chords.
                Text("Note: ⌥ chords need Option-as-Meta — Terminal.app: Settings → Profiles → Keyboard → Use Option as Meta key. iTerm2: Settings → Profiles → Keys → Left/Right Option = Esc+. Kitty: on by default.")
                    .foreground(.gray)
            }
            .focusable()
            .environment(\.actionContext, state.currentMode)
            .actions {
                Action(
                    id: "storybook.context.enter",
                    title: .literal("Enter / Exit Resize Mode"),
                    perform: { enterResizeMode() }
                )
                .bound(to: .keyboard(.character("r"), [.ctrl]))
                Action(
                    id: "storybook.context.grow",
                    title: .literal("Grow Left Pane"),
                    perform: { growLeftPane() }
                )
                .bound(to: .keyboard(.character("l"), []), whenContext: "resize")
                Action(
                    id: "storybook.context.shrink",
                    title: .literal("Shrink Left Pane"),
                    perform: { shrinkLeftPane() }
                )
                .bound(to: .keyboard(.character("h"), []), whenContext: "resize")
                Action(
                    id: "storybook.context.exit",
                    title: .literal("Exit Resize Mode"),
                    perform: { exitResizeMode() }
                )
                .bound(to: .keyboard(.escape, []), whenContext: "resize")
            }
        case .disabled:
            VStack {
                Text("Tab cycles only Live; Dead is skipped").foreground(.gray)
                Button("Live") { state.actionFired += 1 }
                Button("Dead") { state.actionFired += 1 }
                    .disabled()
                Text("counter: \(state.actionFired)").foreground(.gray)
            }
        case .scrollbarStyle:
            HStack(spacing: 2) {
                ScrollbarSample(title: ".thin", style: .thin)
                ScrollbarSample(title: ".block", style: .block)
                ScrollbarSample(title: ".hairline", style: .hairline)
            }
        case .defaultScrollAnchor:
            VStack {
                Button("Append a line") { state.anchoredLines += 1 }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEachWithID(Array(1...state.anchoredLines), id: \.self) { line in
                            Text("line \(line)")
                        }
                    }
                }
                .defaultScrollAnchor(.bottom)
                .frame(width: 24, height: 5)
                Text("wheel up to stay put, back down to follow").foreground(.gray)
            }
        case .scrollPosition:
            VStack {
                HStack(spacing: 2) {
                    Button("Jump to row 25") { state.positionedRow = 25 }
                    Button("Back to the top") { state.positionedRow = 0 }
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEachWithID(Array(0..<30), id: \.self) { row in
                            Text("row \(row)").id(row)
                        }
                    }
                }
                .scrollPosition(id: Binding(get: { state.positionedRow },
                                            set: { state.positionedRow = $0 }),
                                anchor: .top)
                .frame(width: 24, height: 5)
                Text("position: \(state.positionedRow.map(String.init) ?? "none")").foreground(.gray)
            }
        case .scrollTargetVisibility:
            VStack {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEachWithID(Array(0..<30), id: \.self) { row in
                            Text("row \(row)").id(row)
                        }
                    }
                }
                .scrollable()
                .onScrollTargetVisibilityChange(idType: Int.self) { state.visibleRows = $0 }
                .frame(width: 24, height: 5)
                Text("seen: \(state.visibleRows.map(String.init).joined(separator: ", "))").foreground(.gray)
            }
        case .syntaxHighlighter:
            MarkdownView("""
                ```ini
                ; written by the installer
                [server]
                port = 8080
                ```

                ```swift
                let port = 8080
                ```
                """)
                .syntaxHighlighter(IniHighlighter(), for: "ini")
        case .markdownStyle:
            VStack(spacing: 1) {
                MarkdownView("## Kept marker\nRun `swift test` before you push.")
                    .markdownStyle(StorybookMarkdown.marked)
                MarkdownView("Considering the **cache** first — it is the likely cause.")
                    .markdownStyle(StorybookMarkdown.quiet)
            }
        case .promptPrefix:
            PromptInput(
                text: Binding(get: { state.prefixDraft }, set: { state.prefixDraft = $0 }),
                state: Binding(get: { state.prefixPromptState }, set: { state.prefixPromptState = $0 }),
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
        case .boundaryFeedback:
            VStack {
                Text("Type, then Left/Right past the edges").foreground(.gray)
                TextInput(text: Binding(get: { state.boundaryHitValue },
                                         set: { state.boundaryHitValue = $0 }),
                          placeholder: "type then arrow...")
                    .boundaryFeedback(.modal)
                    .onBoundaryHit { reason in
                        recordBoundaryHit(reason)
                    }
                Text("→ \(state.boundaryHitMessage)").foreground(.gray)
                Text("Same walls under .bell — the terminal beeps or flashes").foreground(.gray)
                TextInput(text: Binding(get: { state.boundaryBellValue },
                                         set: { state.boundaryBellValue = $0 }),
                          placeholder: "arrow past an edge...")
                    .boundaryFeedback(.bell)
            }
        case .textKeymap:
            VStack {
                Text("Standard: Ctrl+K kills to the end, Ctrl+A then Ctrl+Y yanks it back").foreground(.gray)
                TextInput(text: Binding(get: { state.keymapLineValue },
                                         set: { state.keymapLineValue = $0 }))
                Text("Rebound: Ctrl+Y redoes here, as it did before yank took it").foreground(.gray)
                TextArea(text: Binding(get: { state.keymapNotesContent },
                                         set: { state.keymapNotesContent = $0 }),
                         state: Binding(get: { state.keymapNotesState },
                                          set: { state.keymapNotesState = $0 }),
                         visibleHeight: 3)
                    .textKeymap(.standard.merging([.keyboard(.character("y"), .ctrl): [.redo]]))
            }
        case .modal:
            VStack {
                Text("Enter on the trigger presents; Tab stays inside").foreground(.gray)
                Text(state.modalPresented ? "  [ reopen ]  " : "  [ open dialog ]  ")
                    .focusable()
                    .onKeyPress { key in
                        switch key.key {
                        case .enter, .activate:
                            state.modalPresented = true
                            return .handled
                        default:
                            return .ignored
                        }
                    }
                Text("background — unreachable while presented").foreground(.gray)
            }
            .modal(isPresented: state.modalPresented) {
                VStack {
                    Text(" Delete this file? ")
                    Text("  [ Cancel ]  ")
                        .focusable()
                        .onKeyPress { key in
                            switch key.key {
                            case .enter, .activate, .escape:
                                state.modalPresented = false
                                return .handled
                            default:
                                return .ignored
                            }
                        }
                    Text("  [ Delete ]  ")
                        .focusable()
                        .onKeyPress { key in
                            switch key.key {
                            case .enter, .activate:
                                state.modalPresented = false
                                return .handled
                            default:
                                return .ignored
                            }
                        }
                }
                .border(.rounded)
            }
        case .inspector:
            VStack {
                Text("Enter on the trigger opens the panel; Esc closes it").foreground(.gray)
                Text("  [ open inspector ]  ")
                    .focusable()
                    .onKeyPress { key in
                        guard key.key == .enter || key.key == .activate else { return .ignored }
                        state.inspectorPresented = true
                        return .handled
                    }
                Text("content — still in view beside the panel").foreground(.gray)
            }
            // The panel is as tall as the view it is declared on.
            .frame(height: 8, alignment: .topLeading)
            .inspector(isPresented: Binding(get: { state.inspectorPresented },
                                            set: { state.inspectorPresented = $0 })) {
                VStack {
                    Text("Inspector").bold()
                    Text("Beside the content.").foreground(.gray)
                    Text("  [ Close ]  ")
                        .focusable()
                        .onKeyPress { key in
                            switch key.key {
                            case .enter, .activate, .escape:
                                state.inspectorPresented = false
                                return .handled
                            default:
                                return .ignored
                            }
                        }
                    Spacer()
                }
                .padding(1)
                .frame(width: 34)
                .border(.halfBlock, edges: .leading)
            }
        case .alert:
            VStack {
                Text("Enter presents; Esc cancels, Return confirms").foreground(.gray)
                Text("  [ delete file ]  ")
                    .focusable()
                    .onKeyPress { key in
                        switch key.key {
                        case .enter, .activate:
                            state.alertPresented = true
                            return .handled
                        default:
                            return .ignored
                        }
                    }
                Text("chose: \(state.alertResult)").foreground(.gray)
            }
            .alert(
                "Delete file?",
                isPresented: Binding(get: { state.alertPresented },
                                     set: { state.alertPresented = $0 }),
                message: "This cannot be undone."
            ) {
                AlertAction("Delete", role: .destructive) { recordAlertChoice("Delete") }
                AlertAction("Cancel", role: .cancel) { recordAlertChoice("Cancel") }
            }
        case .contextMenu:
            VStack {
                Text("notes.md — right-click me").foreground(.cyan)
                    .contextMenu {
                        Button("Open") { [state] in state.menuChoice = "Open" }
                        Button("Duplicate") { [state] in state.menuChoice = "Duplicate" }
                        Button("Delete") { [state] in state.menuChoice = "Delete" }
                    }
                Text("chosen: \(state.menuChoice)").foreground(.gray)
            }
        case .torus3D:
            Scene3DPage(subject: .torus, state: state)
        case .text3D:
            Scene3DPage(subject: .lettering, state: state)
        case .terrain3D:
            Scene3DPage(subject: .terrain, state: state)
        case .confirmationDialog:
            VStack {
                Text("Actions stack vertically — the action-sheet shape").foreground(.gray)
                Text("  [ close editor ]  ")
                    .focusable()
                    .onKeyPress { key in
                        switch key.key {
                        case .enter, .activate:
                            state.confirmPresented = true
                            return .handled
                        default:
                            return .ignored
                        }
                    }
                Text("chose: \(state.confirmResult)").foreground(.gray)
            }
            .confirmationDialog(
                "Discard changes?",
                isPresented: Binding(get: { state.confirmPresented },
                                     set: { state.confirmPresented = $0 })
            ) {
                AlertAction("Discard", role: .destructive) { recordConfirmChoice("Discard") }
                AlertAction("Save draft") { recordConfirmChoice("Save draft") }
                AlertAction("Cancel", role: .cancel) { recordConfirmChoice("Cancel") }
            }
        }
    }
}

/// Trampoline so the @Sendable action closure can mutate the
/// nonisolated(unsafe) global StorybookState without capturing the
/// non-Sendable instance directly. ActionDispatch fires under
/// @MainActor (the runtime contract), so direct mutation is safe;
/// the @Sendable label is a Swift-6 constraint on the closure type
/// rather than a real concurrency concern at the call site.
@Sendable
private func fireStorybookAction() {
    MainActor.assumeIsolated {
        state.actionFired += 1
    }
}

/// Trampoline for the boundary-feedback page's `.onBoundaryHit`
/// callback. Same pattern as `fireStorybookAction` — the @Sendable
/// closure can't capture the non-Sendable StorybookState directly,
/// so it hops onto MainActor and mutates the global.
@Sendable
private func recordBoundaryHit(_ reason: BoundaryHitReason) {
    MainActor.assumeIsolated {
        state.boundaryHitMessage = "boundary: \(reason)"
    }
}

/// Record which alert action the user chose. The dialog is already gone by
/// the time this is read, so the page reports the choice inline — same
/// trampoline pattern as the callbacks above.
@Sendable
private func recordAlertChoice(_ choice: String) {
    MainActor.assumeIsolated {
        state.alertResult = choice
    }
}

@Sendable
private func recordConfirmChoice(_ choice: String) {
    MainActor.assumeIsolated {
        state.confirmResult = choice
    }
}

/// Toggle "resize" mode on the actionContext stack — invoked by
/// Ctrl+R on the .actionContext page. If "resize" is currently the
/// top of the stack, pop it (exit). Otherwise push (enter). Toggling
/// avoids the "press it twice and now you need 2 pops" bug — Ctrl+R
/// is a single key the user expects to be self-inverse.
@Sendable
private func enterResizeMode() {
    MainActor.assumeIsolated {
        if state.currentMode.current == "resize" {
            state.currentMode.pop()
        } else {
            state.currentMode.push("resize")
        }
    }
}

@Sendable
private func exitResizeMode() {
    MainActor.assumeIsolated {
        // Pop while still in resize mode — guards against accidental
        // multi-pop if some path push'd more than once.
        while state.currentMode.current == "resize" {
            state.currentMode.pop()
        }
    }
}

/// Push the current fraction into the SplitState so SplitView re-
/// renders with new ratios. SplitView's update path replaces the
/// subtree on root reassignment, so we build a fresh root each time.
/// Each leaf is bordered so the visible boundary move is unambiguous
/// (border edges shift, not just text reflow).
@MainActor
private func syncActionContextSplit() {
    let f = state.actionContextLeftFraction
    state.actionContextSplit.root = .split(
        axis: .horizontal,
        children: [
            .leaf(Text("left").foreground(.green).border()),
            .leaf(Text("right").foreground(.cyan).border()),
        ],
        ratios: [f, 1.0 - f])
}

/// L bound when in resize mode — grow the left pane by ~5% of
/// the available width. The fraction is bounded [0.1, 0.9] so
/// neither pane collapses to zero.
@Sendable
private func growLeftPane() {
    MainActor.assumeIsolated {
        state.actionContextLeftFraction = min(0.9, state.actionContextLeftFraction + 0.05)
        syncActionContextSplit()
    }
}

@Sendable
private func shrinkLeftPane() {
    MainActor.assumeIsolated {
        state.actionContextLeftFraction = max(0.1, state.actionContextLeftFraction - 0.05)
        syncActionContextSplit()
    }
}

/// Build a 24x4 CellBuffer for the BufferView preview. Distinct cells
/// at known positions so a smoke walkthrough can spot-check by reading
/// the rendered preview pane back through the harness. Uses .plain
/// style: Style's custom initializer is internal, so a demo cannot
/// colour individual cells.
func buildBufferDemo() -> CellBuffer {
    var buffer = CellBuffer(width: 24, height: 4)
    buffer.write("BufferView demo", x: 0, y: 0, style: .plain)
    buffer.write("CellBuffer -> blit", x: 0, y: 1, style: .plain)
    buffer.write("\u{2592}\u{2592}\u{2592}\u{2592}\u{2592}", x: 0, y: 2, style: .plain)
    buffer.write("12345 67890", x: 0, y: 3, style: .plain)
    return buffer
}

// MARK: - Demo data shared across pages

struct DemoItem: Identifiable {
    let id: Int
    let label: String
    let color: Color
}

let demoItems: [DemoItem] = [
    .init(id: 0, label: "alpha",   color: .red),
    .init(id: 1, label: "beta",    color: .yellow),
    .init(id: 2, label: "gamma",   color: .green),
    .init(id: 3, label: "delta",   color: .cyan),
    .init(id: 4, label: "epsilon", color: .magenta),
    .init(id: 5, label: "zeta",    color: .blue),
    .init(id: 6, label: "eta",     color: .white),
    .init(id: 7, label: "theta",   color: .gray),
]

struct DemoSeason: Identifiable {
    let id: Int
    let name: String
    let weather: String
}

let demoSeasons: [DemoSeason] = [
    .init(id: 0, name: "spring",    weather: "rain and thaw"),
    .init(id: 1, name: "summer",    weather: "long light evenings"),
    .init(id: 2, name: "autumn",    weather: "leaves and gales"),
    .init(id: 3, name: "winter",    weather: "frost on the glass"),
    .init(id: 4, name: "monsoon",   weather: "warm torrential rain"),
    .init(id: 5, name: "harmattan", weather: "dust off the Sahara"),
]

let sineData: [Double] = (0..<40).map { i in
    sin(Double(i) * 0.4)
}

let heatData: [[Double]] = (0..<5).map { r in
    (0..<20).map { c in
        sin(Double(r) * 0.5) * cos(Double(c) * 0.3) * 0.5 + 0.5
    }
}

// TreeView demo data
struct TreeNode: Identifiable {
    let id: Int
    let label: String
    let children: [TreeNode]?
}

let demoTreeRoots: [TreeNode] = [
    TreeNode(id: 1, label: "Sources", children: [
        TreeNode(id: 2, label: "TerminalUI", children: [
            TreeNode(id: 3, label: "Views", children: [
                TreeNode(id: 4, label: "Text.swift", children: nil),
                TreeNode(id: 5, label: "VStack.swift", children: nil),
            ]),
            TreeNode(id: 6, label: "Core", children: nil),
        ]),
    ]),
    TreeNode(id: 7, label: "Tests", children: [
        TreeNode(id: 8, label: "TerminalUITests", children: nil),
    ]),
]

// HunkDiffView demo data
let demoHunks: [HunkDiff.Hunk] = [
    HunkDiff.Hunk(oldStart: 1, newStart: 1, lines: [
        HunkDiff.Line(type: .context, content: "import Foundation", oldLineNo: 1, newLineNo: 1),
        HunkDiff.Line(type: .remove, content: "let x = 1", oldLineNo: 2, newLineNo: nil),
        HunkDiff.Line(type: .add, content: "let x = 42", oldLineNo: nil, newLineNo: 2),
        HunkDiff.Line(type: .context, content: "print(x)", oldLineNo: 3, newLineNo: 3),
    ]),
]

// BrailleCanvas demo — a sine wave plotted at sub-pixel density.
func buildBrailleDemo() -> String {
    var canvas = BrailleCanvas(width: 40, height: 6)
    let w = 40 * 2          // canvas dot width
    let h = 6 * 4           // canvas dot height
    for x in 0..<w {
        let t = Double(x) / Double(w) * Double.pi * 4
        let y = Int((sin(t) + 1) / 2 * Double(h - 1))
        canvas.set(x: x, y: y)
    }
    return canvas.render()
}


/// The `.task` page's preview: work the view owns, ticking state that nothing
/// else drives. No timer is declared for it and no key is pressed — if the
/// screen advances, the run loop noticed an `@Observable` mutation by itself.
struct AsyncTaskDemo: TerminalView {
    // Reads the app-wide singleton rather than holding a reference: the work
    // outlives a single body evaluation, and `state` is the shape this example
    // already uses for exactly that reason.
    var body: some TerminalView {
        VStack {
            Text("ticks: \(state.asyncTicks)").foreground(.cyan).bold()
            Text("started when the page appeared, cancelled when you leave")
                .foreground(.gray)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(120))
                state.asyncTicks += 1
            }
        }
    }
}


/// The MorseTicker page's preview. The ticker moves only when its offset
/// does, so the page's own work advances it while the page is shown, and
/// stops with it.
struct MorseTickerDemo: TerminalView {
    // Reads the app-wide singleton for the reason `AsyncTaskDemo` does: the
    // work outlives a single body evaluation.
    var body: some TerminalView {
        MorseTicker("SOS",
                    scrollOffset: Binding(get: { state.morseScroll },
                                           set: { state.morseScroll = $0 }),
                    width: 40)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(80))
                    state.morseScroll += 1
                }
            }
    }
}


/// One overflowing pane drawn with a given scrollbar style, for the
/// `.scrollbarStyle` page's side-by-side comparison.
struct ScrollbarSample: TerminalView {
    let title: String
    let style: ScrollbarStyle

    var body: some TerminalView {
        VStack {
            Text(title).foreground(.gray)
            ScrollView(.vertical) {
                VStack {
                    ForEachWithID(Array(0..<20), id: \.self) { row in
                        Text("row \(row)")
                    }
                }
            }
            .scrollbarStyle(style)
            .frame(width: 12, height: 6)
        }
    }
}

/// The two looks the `.markdownStyle` page shows side by side: a reply that
/// keeps its heading markers and chips its code, and a muted thinking block.
enum StorybookMarkdown {
    static let marked: MarkdownStyle = {
        var style = MarkdownStyle()
        style.h2.prefix = "## "
        style.inlineCode = .init(foreground: .red, background: .ansi256(236), prefix: " ", suffix: " ")
        return style
    }()

    static let quiet: MarkdownStyle = {
        var style = MarkdownStyle()
        style.text = .init(foreground: .gray, background: .ansi256(235))
        return style
    }()
}

/// A lexer for INI files — the `.syntaxHighlighter` page's example of an
/// app teaching the framework a language. Comments, `[section]` headers and
/// `key = value` pairs are the whole grammar.
struct IniHighlighter: SyntaxHighlighter {
    func tokenize(line: String) -> [SyntaxSpan] {
        let trimmed = line.drop { $0 == " " }
        if trimmed.hasPrefix(";") || trimmed.hasPrefix("#") {
            return [SyntaxSpan(range: trimmed.startIndex..<line.endIndex, token: .comment)]
        }
        if trimmed.hasPrefix("[") {
            return [SyntaxSpan(range: trimmed.startIndex..<line.endIndex, token: .type)]
        }
        guard let equals = line.firstIndex(of: "=") else { return [] }
        let valueStart = line.index(after: equals)
        return [
            SyntaxSpan(range: line.startIndex..<equals, token: .keyword),
            SyntaxSpan(range: equals..<valueStart, token: .operatorToken),
            SyntaxSpan(range: valueStart..<line.endIndex, token: .string),
        ]
    }
}

/// A deliberately loud theme for the `.environment(\.theme)` page — the point
/// is that nothing on the page names a color, yet everything changes.
struct StorybookLoudTheme: Theme {
    var accent: Color = .magenta
    var foregroundMuted: Color = .rgb(120, 90, 140)
}

/// Draws with the theme and takes nothing else, so nothing but the theme can
/// make it draw differently — the `.environment(\.theme)` page's proof that a
/// switch reaches a view whose inputs never change.
struct StorybookSwatch: TerminalView {
    @TerminalEnvironment(\.theme) var theme

    var body: some TerminalView {
        Text("■ accent is \(theme.accent)").foreground(theme.accent)
    }
}

/// A row that knows when it holds focus — the `.focusable` page's example of
/// reading `isFocused`.
struct StorybookChoice: TerminalView {
    let title: String
    @TerminalEnvironment(\.isFocused) var isFocused

    var body: some TerminalView {
        Text((isFocused ? "▸ " : "  ") + title)
            .foreground(isFocused ? .cyan : .gray)
    }
}

/// The `.modifier(_:)` page's look, written once as a modifier.
struct StorybookCard: ViewModifier {
    func body(content: Content) -> some TerminalView {
        content.padding(.horizontal, 1).border(.rounded)
    }
}

/// The `.modifier(_:)` page's modifier with state of its own: each place it
/// is applied folds on its own.
struct StorybookCollapsible: ViewModifier {
    let title: String
    @TerminalState private var isOpen = true

    func body(content: Content) -> some TerminalView {
        VStack {
            Button((isOpen ? "▾ " : "▸ ") + title) { isOpen.toggle() }
            if isOpen { content.padding(.leading, 2) }
        }
    }
}

/// The AnyView page's counter, which keeps its taps in its own state.
struct StorybookTapCounter: TerminalView {
    @TerminalState var taps = 0
    var body: some TerminalView {
        Button("tapped \(taps) times") { taps += 1 }
    }
}

/// The AnyView page's content: a counter or a note behind one type, so
/// switching between them replaces the view and the counter starts again.
struct StorybookSwitcher: TerminalView {
    @TerminalState var showsCounter = true

    var content: AnyView {
        showsCounter
            ? AnyView(StorybookTapCounter())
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

/// The TabView page's preview: tabs chosen by value, one an `if` puts in.
struct StorybookMailTabs: TerminalView {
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
            Text("selection: \(mailbox)").foreground(.gray)
        }
    }
}

/// The `.focused` page's form: Return in a field moves focus to the next by
/// writing the focus state, and the last line reads it back.
struct StorybookSignUpForm: TerminalView {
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
            Text("field: \(field.map { "\($0)" } ?? "nil")").foreground(.gray)
        }
    }
}

/// The Layout modifiers page's preview: a view drawn moved and clicked where
/// it is, a hidden view a click passes through, a text that runs past its
/// slot, and a status a short row keeps whole.
struct StorybookLayoutModifiers: TerminalView {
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
            Text("moved: \(moved)   under: \(under)   hidden: \(hidden)")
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

/// The TimelineView page's preview: a bar swinging every frame, and a clock
/// that ticks once a second — two schedules, nothing else driving them.
struct TimelineViewDemo: TerminalView {
    var body: some TerminalView {
        VStack {
            TimelineView(.animation) { context in
                let phase = context.date.timeIntervalSinceReferenceDate
                let length = Int(((sin(phase * 2) + 1) * 12).rounded())
                Text("[" + String(repeating: "=", count: length)
                     + String(repeating: " ", count: 24 - length) + "]").foreground(.cyan)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("ticks once a second: \(Int(context.date.timeIntervalSinceReferenceDate) % 60)")
                    .foreground(.gray)
            }
        }
    }
}

/// The colorCycle page's preview: a label whose every character the colours
/// move through, and a row where they replace one. Space holds them, and the
/// app is then idle.
struct ColorCycleDemo: TerminalView {
    @TerminalState var paused = false
    @TerminalEnvironment(\.theme) var theme

    var body: some TerminalView {
        let theme = theme
        return VStack(alignment: .leading) {
            Text(paused ? "held · space moves them" : "moving · space holds them")
                .focusable()
                .onKeyPress { key in
                    guard key.key == .character(" ") || key.key == .activate else { return .ignored }
                    paused.toggle()
                    return .handled
                }
            Text("Reading the whole repository, one file at a time")
                .colorCycle(through: [theme.foregroundMuted, theme.foregroundMuted, theme.accent], paused: paused)
            HStack(spacing: 0) {
                Text("~~~~~~~~~~~~").foreground(theme.info)
                Text(" harbour ").foreground(theme.foreground)
                Text("~~~~~~~~~~~~").foreground(theme.info)
            }
            .colorCycle(theme.info, through: [theme.info, theme.accent], wavelength: 8, paused: paused)
        }
    }
}

/// The Timeline page's spinner: a `FrameTimeline` of eight braille frames
/// at ten a second, which works its frame out from the clock when read, and
/// a `TimelineView` on the page that reads it each tenth of a second while
/// the page shows.
enum TimelineDemo {
    static let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧"]
    static let framesPerSecond = 10
    static let frameInterval = 1 / Double(framesPerSecond)

    @MainActor static let spinner: FrameTimeline = {
        let timeline = FrameTimeline(frames: frames.count, fps: framesPerSecond)
        timeline.start()
        return timeline
    }()
}
