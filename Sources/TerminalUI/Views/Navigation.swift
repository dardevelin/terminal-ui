import Foundation
import Observation

/// A container that presents a stack of screens, one level at a time, with a
/// back path out the way the user came.
///
/// ```swift
/// NavigationStack(path: $path) {
///     VStack {
///         ForEach(items) { item in
///             NavigationLink(value: item) { Text(item.name) }
///         }
///     }
///     .navigationDestination(for: Item.self) { item in
///         DetailScreen(item: item)
///     }
/// }
/// ```
///
/// A `NavigationLink` (or a programmatic `path.append`) pushes a value; the
/// stack resolves it to a screen through a matching
/// `.navigationDestination(for:)`, written anywhere inside the stack — on its
/// root content, deeper in it, or on a pushed screen for the level below —
/// or on the stack itself. **Esc pops** — the terminal-native
/// counterpart to Enter pushing — and popping restores focus to the link that
/// pushed, so a long list does not lose the user's place.
///
/// In terminal terms a push *replaces* the screen: the pushed content is
/// presented over a blank base with a title row (set via
/// `.navigationTitle(_:)`) above it, so the covered level never bleeds
/// through. Reach for a stack when screens form a drill-down hierarchy;
/// use `.modal` for a transient overlay the user dismisses back to the
/// same screen, and `TabView` for peer screens with no hierarchy.
///
/// Two path modes: the bound initialiser drives display from a caller's
/// `Binding<[D]>` — pushes and Esc write back through it, and mutating the
/// array programmatically navigates. The unbound initialiser lets the
/// stack own its path (a ``NavigationPathStore``) when no outside code
/// needs to steer.
///
/// **Mount policy: only the level shown is mounted** — the root while
/// nothing is pushed, else the top screen. SwiftUI keeps every level
/// mounted. Since only the top screen is ever visible, the difference is
/// invisible except that a covered level's `@Observable` state is
/// reconstructed when the user returns to it rather than preserved; the
/// destinations it registered are kept for it.
///
/// A pushed screen confines focus the same way a presented modal does — the
/// covered parent is unreachable while a child is up — reusing the modal
/// containment machinery rather than a parallel one.
public struct NavigationStack<Root: TerminalView>: TerminalView {
    let root: Root
    /// External path, or nil when the stack owns its path via `store`.
    let boundPath: NavigationPathBinding?

    @TerminalState private var internalStore = NavigationPathStore()
    /// What the views inside this stack register.
    @TerminalState private var registry = NavigationDestinationRegistry()
    /// What is registered on the stack itself, or above it.
    @TerminalEnvironment(\.navigationDestinations) private var destinations

    /// Path-bound: display follows the caller's array and Esc updates it.
    public init<D: Hashable>(path: Binding<[D]>, @TerminalViewBuilder root: () -> Root) {
        self.root = root()
        self.boundPath = NavigationPathBinding(path)
    }

    /// Unbound: the stack owns its path. Links push, Esc pops, no external
    /// binding to thread through.
    public init(@TerminalViewBuilder root: () -> Root) {
        self.root = root()
        self.boundPath = nil
    }

    @_documentation(visibility: internal)
    public var body: some TerminalView {
        let destinations = self.destinations
        let registry = self.registry
        let path = boundPath ?? NavigationPathBinding(store: internalStore)
        let pushAction = NavigationPushAction { value in path.append(value) }
        let elements = path.elements
        let level = registry.levelToShow(for: elements, outer: destinations)

        // The level shown is the screen of the element below it. A
        // registration inside the stack shadows one on it. An unresolved
        // element renders a warning rather than a blank screen — a consumer
        // bug, not an empty state.
        let topScreen: (any TerminalView)? = level == 0 ? nil : {
            let value = elements[level - 1]
            return registry.screen(for: value, pushedFrom: level - 1)
                ?? destinations.screen(for: value)
                ?? Self.unresolved(value)
        }()
        let title = topScreen.map { NavigationTitle.firstTitle(in: $0) }
            ?? NavigationTitle.firstTitle(in: root)

        let host = _NavigationHost(
            root: _TabContentRelay(view: root),
            topScreen: topScreen,
            title: title,
            pop: { path.removeLast() }
        )
        let registrar = NavigationRegistrar(registry: registry, level: level)
        return ModifiedView(content: host, modifier: NavigationLevelModifier(registrar: registrar))
            .environment(\.navigationPush, pushAction)
    }

    #if DEBUG
    private static func unresolved(_ value: any Hashable) -> any TerminalView {
        DebugStream.shared.emitWarning(
            .navigationNoDestination,
            message: """
                NavigationStack pushed a value of type \(type(of: value)) with no \
                matching .navigationDestination(for: \(type(of: value)).self). The \
                screen cannot be built. Register a destination for that type.
                """
        )
        return UnresolvedDestination(text: "(no destination for \(type(of: value)))")
    }
    #else
    private static func unresolved(_ value: any Hashable) -> any TerminalView {
        UnresolvedDestination(text: "(no destination)")
    }
    #endif
}

/// What a pushed value with no destination shows in place of a screen.
private struct UnresolvedDestination: TerminalView {
    let text: String

    @TerminalEnvironment(\.theme) private var theme

    var body: some TerminalView {
        Text(text).foreground(theme.foregroundMuted)
    }
}

/// Erases the element type of a `NavigationStack`'s path, so the stack can
/// drive display and Esc without carrying `D` through its whole body. Bridges
/// either a caller's `Binding<[D]>` or the stack's own `NavigationPathStore`.
struct NavigationPathBinding {
    private let readElements: () -> [any Hashable]
    private let doAppend: (any Hashable) -> Void
    private let doRemoveLast: () -> Void

    init<D: Hashable>(_ binding: Binding<[D]>) {
        // A path of `AnyHashable` is how a bound stack holds values of
        // several types. Destinations are keyed by the value's own type, so
        // each element is read out of its box.
        readElements = D.self == AnyHashable.self
            ? { binding.get().map { element in (element as AnyHashable).base as! any Hashable } }
            : { binding.get() }
        doAppend = { value in
            guard let typed = value as? D else { return }
            binding.set(binding.get() + [typed])
        }
        doRemoveLast = {
            var array = binding.get()
            guard !array.isEmpty else { return }
            array.removeLast()
            binding.set(array)
        }
    }

    init(store: NavigationPathStore) {
        readElements = { store.elements }
        doAppend = { store.append($0) }
        doRemoveLast = { store.removeLast() }
    }

    var elements: [any Hashable] { readElements() }
    func append(_ value: any Hashable) { doAppend(value) }
    func removeLast() { doRemoveLast() }
}

/// Presents the top screen as a modal over the root.
///
/// Being a presentation like any modal, the covered root is
/// unreachable by Tab, `isContainingFocus` reports a screen is up, and the
/// modal machinery restores focus to the link that pushed on pop. Its base is a
/// full-screen blank while a screen is up, so the root does not bleed through
/// the presented content — navigation *replaces* the screen rather than
/// floating over it. Esc, handled on the presented content, pops.
struct _NavigationHost: TerminalView {
    let root: _TabContentRelay
    let topScreen: (any TerminalView)?
    let title: String?
    let pop: () -> Void

    /// The screen shown as the modal's presented content, wrapped with its
    /// title row. Only built while a screen is pushed.
    private func presentedScreen(_ screen: any TerminalView) -> some TerminalView {
        VStack {
            if let title, !title.isEmpty {
                Text(title).bold()
                Divider()
            }
            _TabContentRelay(view: screen)
        }
    }

    var body: some TerminalView {
        // The pushed screen is a *presented modal* over the root, so it is
        // contained like any presentation: the covered root is unreachable by
        // Tab, `isContainingFocus` is true (protecting Esc from
        // the app's quit default), and the modal machinery restores focus to
        // the link that pushed on pop.
        //
        // The modal *replaces* rather than floats: its base is a full-screen
        // blank while a screen is up, so the root does not bleed through the
        // presented content. Only the title row of the root shows at the base,
        // and the presented screen occludes it.
        let popBox = NavigationPopBox(pop)
        return baseLayer
            .modal(isPresented: topScreen != nil) {
                if let topScreen {
                    presentedScreen(topScreen)
                        .onKeyPress { event in
                            if event.key == .escape { popBox.run(); return .handled }
                            return .ignored
                        }
                }
            }
    }

    /// What sits under a presented screen: the root when nothing is pushed, an
    /// empty full-screen fill when something is — so the root never shows
    /// through the modal.
    @TerminalViewBuilder private var baseLayer: some TerminalView {
        if topScreen == nil {
            VStack {
                if let title, !title.isEmpty {
                    Text(title).bold()
                    Divider()
                }
                root
            }
        } else {
            // A blank base the presented screen fully covers.
            Text("")
        }
    }
}

/// Bridges the non-Sendable pop closure across an `Action`'s `@Sendable`
/// perform boundary, running it back on the main actor where it is safe.
final class NavigationPopBox: @unchecked Sendable {
    private let pop: () -> Void
    init(_ pop: @escaping () -> Void) { self.pop = pop }
    func run() { MainActor.assumeIsolated { pop() } }
}

/// Recovers the `navigationTitle` a screen declares, so the host can show it.
enum NavigationTitle {
    static func firstTitle(in value: Any) -> String? {
        if let titled = value as? any _NavigationTitleSource { return titled.navigationTitle }
        for child in ViewTree.children(of: value) {
            if let title = firstTitle(in: child) { return title }
        }
        return nil
    }
}

protocol _NavigationTitleSource {
    var navigationTitle: String { get }
}

extension NavigationTitleView: _NavigationTitleSource {
    var navigationTitle: String { title }
}

/// Modifier that registers one navigation destination, by one of two routes.
///
/// Written on a stack or above it, the environment carries the registration
/// down to the stack. `apply(to:)` **merges** rather than replaces: it adds
/// this type's builder to the registry an ancestor already published, so
/// several `.navigationDestination` calls on the same stack accumulate,
/// where a plain `.environment(_:_:)` set would let the outermost win and
/// drop the rest.
///
/// Written inside a stack, it is below the stack, which the environment
/// never reaches back up to. There it registers with the registry the stack
/// published, each time its node is built or updated, and withdraws when
/// the node leaves the tree.
public struct NavigationDestinationModifier<Data: Hashable, Destination: TerminalView>: ViewModifier, _AnyEnvironmentModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Void
    let build: (Data) -> Destination

    /// Merges this modifier's builder into the inherited destination
    /// registry — accumulating with, not replacing, ancestors' entries.
    public func apply(to env: inout EnvironmentValues) {
        env.navigationDestinations = env.navigationDestinations.adding(Data.self, screen(for:))
    }
}

/// A registration as a stack's registry keeps it: the modifier itself, whose
/// one closure fits an existential's inline buffer, so keeping it allocates
/// nothing.
protocol NavigationDestinationBuilding {
    func screen(for value: any Hashable) -> (any TerminalView)?
}

extension NavigationDestinationModifier: NavigationDestinationBuilding {
    func screen(for value: any Hashable) -> (any TerminalView)? {
        (value as? Data).map(build)
    }
}

extension NavigationDestinationModifier: _LifecycleModifier {
    func onConstructOrUpdate(node: AttributeNode) {
        guard let registrar = GraphContext.currentEnvironment?.navigationRegistrar else { return }
        let type = ObjectIdentifier(Data.self)
        registrar.registry.register(self, for: type, owner: node.id, level: registrar.level)
        // Set once: a node's identity and type never change, and a fresh
        // closure on every update would allocate on every frame.
        if node.onDisappearAction == nil {
            let registry = registrar.registry
            let owner = node.id
            node.onDisappearAction = { registry.withdraw(type, owner: owner) }
        }
    }
}

extension TerminalView {
    /// Register a screen for values of type `data` pushed onto a
    /// `NavigationStack`. Mirrors SwiftUI: the stack looks the builder up by
    /// the pushed value's type.
    ///
    /// Write it inside the stack — on its root content, deeper in it, or on a
    /// pushed screen for the pushes made from there — or on the stack itself.
    /// Registrations accumulate, and for the same type an inner one shadows
    /// an outer: one on a pushed screen shadows one on the root content,
    /// which shadows one on the stack.
    public func navigationDestination<D: Hashable, V: TerminalView>(
        for data: D.Type,
        @TerminalViewBuilder destination: @escaping (D) -> V
    ) -> ModifiedView<Self, NavigationDestinationModifier<D, V>> {
        ModifiedView(content: self, modifier: NavigationDestinationModifier(build: destination))
    }

    /// Set the title shown for the current screen. Rendered by
    /// `NavigationStack` in a title row above the content.
    public func navigationTitle(_ title: String) -> some TerminalView {
        NavigationTitleView(content: self, title: title)
    }
}

/// Carries a screen title up to the enclosing `NavigationStack`.
struct NavigationTitleView<Content: TerminalView>: TerminalView {
    let content: Content
    let title: String

    var body: some TerminalView { content }
}

/// The screens a `NavigationStack` can push, keyed by value type.
///
/// A value rather than a class: it rides in `EnvironmentValues`, so each
/// `.navigationDestination` produces a new registry with one more entry and
/// leaves ancestors' copies untouched.
public struct NavigationDestinations: @unchecked Sendable {
    // `@unchecked` for the same reason `EnvironmentValues`'s other closure
    // values are: the builders are only ever read on the main thread during
    // body evaluation, matching the framework's main-thread-by-convention rule.
    private var builders: [ObjectIdentifier: (any Hashable) -> (any TerminalView)?]

    /// Creates an empty registry — no types are pushable until
    /// `.navigationDestination(for:)` adds builders.
    public init() { builders = [:] }

    /// A copy with `type`'s builder added. A later add for a type already
    /// present shadows it — matching SwiftUI's innermost-wins.
    func adding<D: Hashable>(
        _ type: D.Type,
        _ build: @escaping (any Hashable) -> (any TerminalView)?
    ) -> NavigationDestinations {
        var copy = self
        copy.builders[ObjectIdentifier(type)] = build
        return copy
    }

    /// Whether a screen is registered for `type`.
    public func hasDestination<D: Hashable>(for type: D.Type) -> Bool {
        builders[ObjectIdentifier(type)] != nil
    }

    /// Whether a screen is registered for `value`'s type.
    func hasDestination(for value: any Hashable) -> Bool {
        builders[ObjectIdentifier(type(of: value))] != nil
    }

    /// The screen for `value`, or nil when its type has no registration.
    public func screen(for value: any Hashable) -> (any TerminalView)? {
        builders[ObjectIdentifier(type(of: value))]?(value)
    }
}

/// The destinations registered inside one `NavigationStack`, by the level
/// of the stack whose view registered them: 0 for the root content, `n` for
/// the screen of the path's `n`th element.
///
/// SwiftUI's stack collects every `.navigationDestination` in its subtree,
/// with every level mounted. Here only the level shown is, so a level's
/// registrations are kept while a screen covers it — that screen was pushed
/// through them, and the next may be — and dropped once the element the
/// level belongs to leaves the path. A registering view that leaves the
/// tree while its level shows withdraws.
///
/// A level's registrations are known only once it has been built. When an
/// element on the path resolves through nothing the stack knows while a
/// level below it is unbuilt — a deep link at launch, several values
/// appended at once, destinations registered inside — the stack shows the
/// lowest unbuilt level for a frame so its registrations are made, and goes
/// on from there. A path that resolves through what is known shows its top
/// at once.
///
/// Touched only on its stack's graph thread, while the graph updates;
/// `@unchecked` only so it can ride in the environment.
@Observable
final class NavigationDestinationRegistry: @unchecked Sendable {
    /// Moves once a level shown only to learn its registrations has been
    /// built. The stack's body reads it, so the stack runs again and moves
    /// on.
    private var revision = 0

    private struct Registration {
        let owner: NodeID
        let builder: any NavigationDestinationBuilding
    }

    private struct Level {
        /// The path element whose screen this level is; nil for the root.
        let element: (any Hashable)?
        var registrations: [ObjectIdentifier: Registration] = [:]
    }

    /// Indexed by level; nil for one not built since its element joined
    /// the path.
    @ObservationIgnored private var levels: [Level?] = []
    @ObservationIgnored private var shownLevel = 0
    /// The level shown only so it is built, until it has been.
    @ObservationIgnored private var levelBeingLearned: Int?

    /// The level the stack shows for `path`: the top, unless an element
    /// resolves through nothing known while a level is unbuilt — then the
    /// lowest unbuilt one. Forgets the levels whose element has left the
    /// path or been replaced. `outer` is what is registered on the stack.
    func levelToShow(for path: [any Hashable], outer: NavigationDestinations) -> Int {
        _ = revision
        // A level is kept while the element it is the screen of is still
        // at its place on the path.
        var kept = min(levels.count, path.count + 1)
        for level in 1..<max(kept, 1) {
            if let element = levels[level]?.element, !Self.same(element, path[level - 1]) {
                kept = level
                break
            }
        }
        levels.removeSubrange(kept...)
        levels.append(contentsOf: repeatElement(nil, count: path.count + 1 - levels.count))

        // Building a level can resolve only the elements pushed from it or
        // above it.
        var level = path.count
        if let unbuilt = levels.firstIndex(where: { $0 == nil }), unbuilt < path.count,
           (unbuilt..<path.count).contains(where: { index in
               registration(for: path[index], pushedFrom: index) == nil && !outer.hasDestination(for: path[index])
           }) {
            level = unbuilt
        }
        if levels[level] == nil {
            levels[level] = Level(element: level == 0 ? nil : path[level - 1])
        }
        shownLevel = level
        levelBeingLearned = level < path.count ? level : nil
        return level
    }

    /// The shown level's content has been built.
    func levelBuilt(_ level: Int) {
        guard levelBeingLearned == level else { return }
        levelBeingLearned = nil
        revision &+= 1
    }

    func register(_ builder: any NavigationDestinationBuilding, for type: ObjectIdentifier,
                  owner: NodeID, level: Int) {
        guard levels.indices.contains(level) else { return }
        levels[level]?.registrations[type] = Registration(owner: owner, builder: builder)
    }

    /// A registering view left the tree. Its registration stays when a
    /// screen now covers its level — that is how a covered level leaves —
    /// and goes when its level is the one shown, or was popped.
    func withdraw(_ type: ObjectIdentifier, owner: NodeID) {
        for level in levels.indices where level >= shownLevel
            && levels[level]?.registrations[type]?.owner == owner {
            levels[level]?.registrations[type] = nil
        }
    }

    /// The screen for `value` pushed from `level`, or nil when nothing
    /// inside the stack registers its type.
    func screen(for value: any Hashable, pushedFrom level: Int) -> (any TerminalView)? {
        registration(for: value, pushedFrom: level)?.builder.screen(for: value)
    }

    /// The registration at `level` or the nearest built level below it, so
    /// an inner one shadows an outer.
    private func registration(for value: any Hashable, pushedFrom level: Int) -> Registration? {
        let type = ObjectIdentifier(Swift.type(of: value))
        for candidate in stride(from: min(level, levels.count - 1), through: 0, by: -1) {
            if let registration = levels[candidate]?.registrations[type] { return registration }
        }
        return nil
    }

    /// Compares two path elements without boxing either in `AnyHashable`.
    private static func same(_ lhs: any Hashable, _ rhs: any Hashable) -> Bool {
        func compare<Element: Hashable>(_ lhs: Element) -> Bool { (rhs as? Element) == lhs }
        return compare(lhs)
    }
}

/// Where a view inside a `NavigationStack` registers its destinations: the
/// stack's registry, at the level shown.
struct NavigationRegistrar: Sendable {
    let registry: NavigationDestinationRegistry
    let level: Int
}

/// Publishes the stack's registrar to the level shown, and tells the
/// registry once that level is built: the graph runs a modifier's lifecycle
/// hook after the subtree beneath it.
struct NavigationLevelModifier: ViewModifier, _AnyEnvironmentModifier, _LifecycleModifier {
    typealias ModifierType = Void
    let registrar: NavigationRegistrar

    func apply(to env: inout EnvironmentValues) {
        env.navigationRegistrar = registrar
    }

    func onConstructOrUpdate(node: AttributeNode) {
        registrar.registry.levelBuilt(registrar.level)
    }
}

/// The push handler a `NavigationStack` installs for the links beneath it.
///
/// A reference type so it can ride in `EnvironmentValues` (which must be
/// `Sendable`) without making the raw closure sendable, and so a link captured
/// in a handler closure calls back into the live stack rather than a copy.
public final class NavigationPushAction: @unchecked Sendable {
    private let push: (any Hashable) -> Void
    init(_ push: @escaping (any Hashable) -> Void) { self.push = push }
    func callAsFunction(_ value: any Hashable) { push(value) }
}

/// A control that pushes a value onto the enclosing `NavigationStack` when
/// activated.
///
/// ```swift
/// NavigationLink(value: item) { Text(item.name) }
/// ```
///
/// The link renders its label and joins the Tab order via the framework's
/// `.focusable` machinery; Enter, Space, or a click pushes, and the stack
/// resolves the value to a screen through a matching
/// `.navigationDestination(for:)`. When the pushed screen pops (Esc), focus
/// returns to this link. Used with no stack in scope it renders its label
/// and does nothing on activation — a link is a valid leaf view, not an
/// error. Reach for ``Button`` when activation should run an action on the
/// *current* screen rather than navigate.
public struct NavigationLink<Label: TerminalView>: TerminalView {
    let value: any Hashable
    let label: Label

    @TerminalEnvironment(\.navigationPush) private var push
    @TerminalEnvironment(\.isEnabled) private var isEnabled

    /// Creates a link that pushes `value` when activated.
    ///
    /// - Parameters:
    ///   - value: Pushed onto the stack's path on activation; its type
    ///     selects the `.navigationDestination(for:)` that builds the screen.
    ///   - label: The link's visible content.
    public init(value: some Hashable, @TerminalViewBuilder label: () -> Label) {
        self.value = value
        self.label = label()
    }

    @_documentation(visibility: internal)
    public var body: some TerminalView {
        let value = self.value
        let push = self.push
        return label
            .focusable()
            .onKeyPress { event in
                guard isEnabled else { return .ignored }
                if event.key == .enter || event.key == .character(" ") || event.key == .activate {
                    push?(value)
                    return .handled
                }
                return .ignored
            }
    }
}

/// Mutable navigation path for the unbound `NavigationStack` initialiser.
///
/// The bound initialiser drives display from a caller's `Binding<[…]>`
/// instead; this backs the form where the stack owns its own path.
@Observable
public final class NavigationPathStore {
    /// The pushed values, root-first; the last element's screen is shown.
    /// Empty means the stack is at its root content.
    public private(set) var elements: [any Hashable] = []

    /// Creates an empty path — the stack starts at its root content.
    public init() {}

    /// `true` when the stack is at its root (nothing pushed).
    public var isEmpty: Bool { elements.isEmpty }
    /// Number of pushed screens (0 at the root).
    public var count: Int { elements.count }
    /// The element whose screen is currently shown, or nil at the root.
    public var top: (any Hashable)? { elements.last }

    /// Pushes a value; the stack resolves its screen via the matching
    /// `.navigationDestination(for:)` registration.
    public func append(_ value: any Hashable) { elements.append(value) }

    /// Pop one level. A no-op on an empty path — popping past the root is a
    /// normal thing to attempt (Esc at the root), not an error.
    public func removeLast() {
        guard !elements.isEmpty else { return }
        elements.removeLast()
    }

}
