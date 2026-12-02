import Observation
import Testing
@testable import TerminalUI

// SwiftUI (iOS 17) passes an `@Observable` model down the tree by its type:
// `.environment(model)` puts it in the environment, `@Environment(Model.self)`
// reads it — trapping when no ancestor put one there, or nil when read as
// `Model?` — and `@Bindable` makes bindings into its properties. Here the
// reader is `@TerminalEnvironment(Model.self)`. A body that reads the object
// runs again when a different object takes its place, not when an equal one
// does — objects are told apart by identity — and what it reads of the
// object is tracked by Observation, as any model's properties are.

@Observable
private final class Profile {
    var name: String
    var count = 0
    var isOn = false
    init(name: String) { self.name = name }
}

/// A second model type: objects are found by their type, each its own entry.
@Observable
private final class Settings {
    var mode = "dark"
}

/// An observable that is also `Equatable` by value. Two of them can be
/// equal and still be different objects, and the view must hold the one in
/// the environment: what it writes goes there.
@Observable
private final class Document: Equatable {
    var title: String
    init(title: String) { self.title = title }
    static func == (lhs: Document, rhs: Document) -> Bool { lhs.title == rhs.title }
}

private struct NameLabel: TerminalView {
    @TerminalEnvironment(Profile.self) var profile
    var body: some TerminalView { Text(profile.name) }
}

private struct MaybeName: TerminalView {
    @TerminalEnvironment(Profile.self) var profile: Profile?
    var body: some TerminalView { Text(profile?.name ?? "none") }
}

private struct MaybeRoot: TerminalView {
    let profile: Profile?
    var body: some TerminalView { MaybeName().environment(profile) }
}

private struct ModeAndName: TerminalView {
    @TerminalEnvironment(Profile.self) var profile
    @TerminalEnvironment(Settings.self) var settings
    var body: some TerminalView { Text("\(settings.mode) \(profile.name)") }
}

/// Holds a reader without reading anything itself, so its inputs never
/// change and the update walk skips it.
private struct Panel: TerminalView {
    var body: some TerminalView {
        VStack(spacing: 0) {
            NameLabel()
            Text("plain")
        }
    }
}

private struct Root: TerminalView {
    let profile: Profile
    var body: some TerminalView {
        Panel().environment(profile)
    }
}

/// Writes through the object it read, from a key handler that runs after
/// the body returned.
private struct Counter: TerminalView {
    @TerminalEnvironment(Profile.self) private var profile

    var body: some TerminalView {
        Text("count \(profile.count)").focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            profile.count += 1
            return .handled
        }
    }
}

/// SwiftUI's idiom for editing an environment object: a `@Bindable` made
/// in the body from the object read.
private struct ProfileToggle: TerminalView {
    @TerminalEnvironment(Profile.self) private var profile

    var body: some TerminalView {
        @Bindable var profile = profile
        Toggle("on", isOn: $profile.isOn)
    }
}

/// A `@Bindable` held as a view's property, passed in by its parent.
private struct NameEditor: TerminalView {
    @Bindable var profile: Profile
    var body: some TerminalView { Text(profile.name) }
}

private struct TitleWriter: TerminalView {
    @TerminalEnvironment(Document.self) private var document

    var body: some TerminalView {
        Text(document.title).focusable().onKeyPress { event in
            guard event.key == .enter else { return .ignored }
            document.title += "+"
            return .handled
        }
    }
}

/// A graph driven as the runtime drives it: each frame updates or drains,
/// lays out, draws and indexes the handlers.
@MainActor
private final class Harness {
    let graph = AttributeGraph()
    let engine = FocusEngine()
    private let width = 24
    private let height = 3
    private(set) var buffer: CellBuffer

    init(_ root: some TerminalView) {
        buffer = CellBuffer(width: width, height: height)
        update(root)
    }

    private func frame(_ work: () -> Void) {
        var environment = EnvironmentValues()
        environment.terminalSize = TerminalSize(cols: width, rows: height)
        let rect = Rect(x: 0, y: 0, width: width, height: height)
        GraphContext.$currentFocusEngine.withValue(engine) {
            GraphContext.$currentEnvironment.withValue(environment) {
                GraphContext.$currentProposedSize.withValue(Size(width: width, height: height)) {
                    work()
                    Layout.measureAndPlace(graph: graph.root!, in: rect)
                    buffer = CellBuffer(width: width, height: height)
                    GraphRenderer.render(graph.root!, into: &buffer, context: RenderContext(rect: rect))
                }
            }
            engine.rebuildIndex(root: graph.root!)
        }
    }

    func update(_ root: some TerminalView) {
        frame { graph.update(from: root) }
        settle()
    }

    /// Drains until nothing is due, as the frame loop would over the frames
    /// that follow a change.
    func settle() {
        var frames = 0
        while graph.hasDirtyNodes && frames < 10 {
            frame { graph.drain() }
            frames += 1
        }
    }

    func press(_ key: Key = .enter) {
        _ = engine.routeKeyEvent(KeyEvent(key: key), root: graph.root!)
        settle()
    }

    var rows: [String] { buffer.rowTexts }
}

@Suite("Observable objects in the environment")
@MainActor
struct EnvironmentObjectTests {

    @Test func aViewReadsTheObjectPutAboveIt() {
        let harness = Harness(NameLabel().environment(Profile(name: "ada")))
        #expect(harness.rows.first == "ada")
    }

    @Test func aChangeToTheObjectRedrawsWhatReadIt() {
        let profile = Profile(name: "ada")
        let harness = Harness(Root(profile: profile))

        profile.name = "grace"
        harness.settle()

        #expect(Array(harness.rows.prefix(2)) == ["grace", "plain"])
    }

    @Test func anotherObjectInItsPlaceRunsOnlyTheBodyThatReadIt() {
        let harness = Harness(Root(profile: Profile(name: "ada")))
        harness.graph.resetFrameStats()

        harness.update(Root(profile: Profile(name: "grace")))

        // Root holds an object, so its inputs never compare equal and it
        // runs; of everything under it, only the reader does.
        #expect(harness.graph.bodyEvaluationCount == 2)
        #expect(Array(harness.rows.prefix(2)) == ["grace", "plain"])
    }

    @Test func theSameObjectAgainRunsNothing() {
        let profile = Profile(name: "ada")
        let harness = Harness(Panel().environment(profile))
        harness.graph.resetFrameStats()

        harness.update(Panel().environment(profile))

        #expect(harness.graph.bodyEvaluationCount == 0)
    }

    @Test func anEqualObjectIsStillAnotherObject() {
        let first = Document(title: "notes")
        let second = Document(title: "notes")
        let harness = Harness(TitleWriter().environment(first))

        // Were the two compared by value, the body would keep watching the
        // first, and the write below would never reach the screen.
        harness.update(TitleWriter().environment(second))
        harness.engine.focusNext()
        harness.press()

        #expect(second.title == "notes+")
        #expect(first.title == "notes")
        #expect(harness.rows.first == "notes+")
    }

    @Test func theInnermostObjectWinsAndStaysInItsSubtree() {
        let harness = Harness(VStack(spacing: 0) {
            NameLabel().environment(Profile(name: "inner"))
            NameLabel()
        }.environment(Profile(name: "outer")))
        #expect(Array(harness.rows.prefix(2)) == ["inner", "outer"])
    }

    @Test func objectsOfDifferentTypesAreSeparate() {
        let harness = Harness(ModeAndName()
            .environment(Profile(name: "ada"))
            .environment(Settings()))
        #expect(harness.rows.first == "dark ada")
    }

    @Test func anOptionalReaderSeesNilWhenNoneIsSet() {
        #expect(Harness(MaybeName()).rows.first == "none")

        let harness = Harness(MaybeRoot(profile: nil))
        #expect(harness.rows.first == "none")
        harness.update(MaybeRoot(profile: Profile(name: "ada")))
        #expect(harness.rows.first == "ada")
        harness.update(MaybeRoot(profile: nil))
        #expect(harness.rows.first == "none")
    }

    @Test func nilTakesTheObjectAwayForASubtree() {
        let harness = Harness(MaybeName()
            .environment(nil as Profile?)
            .environment(Profile(name: "ada")))
        #expect(harness.rows.first == "none")
    }

    @Test func aHandlerWritesThroughTheObjectWhereItsViewIs() {
        let profile = Profile(name: "ada")
        let harness = Harness(Counter().environment(profile))
        harness.engine.focusNext()

        harness.press()
        harness.press()

        #expect(profile.count == 2)
        #expect(harness.rows.first == "count 2")
    }

    @Test func aBindableMadeInTheBodyEditsTheObject() {
        let profile = Profile(name: "ada")
        let harness = Harness(ProfileToggle().environment(profile))
        harness.engine.focusNext()

        harness.press()

        #expect(profile.isOn)
    }

    @Test func aBindableProjectsBindingsToItsObjectsProperties() {
        let profile = Profile(name: "ada")
        let bindable = Bindable(profile)
        let name = bindable.name

        name.wrappedValue = "grace"
        #expect(profile.name == "grace")
        profile.name = "lin"
        #expect(name.wrappedValue == "lin")
        #expect(bindable.wrappedValue === profile)
    }

    @Test func aBindablePropertyIsTheObjectItWasGiven() {
        let profile = Profile(name: "ada")
        let editor = NameEditor(profile: profile)
        #expect(editor.$profile.wrappedValue === profile)

        let harness = Harness(editor)
        profile.name = "grace"
        harness.settle()
        #expect(harness.rows.first == "grace")
    }

    @Test func aMissingObjectStopsTheApp() async {
        await #expect(processExitsWith: .failure) {
            await MainActor.run {
                let graph = AttributeGraph()
                GraphContext.$currentEnvironment.withValue(EnvironmentValues()) {
                    _ = graph.update(from: NameLabel())
                }
            }
        }
    }
}
