import Observation
import Synchronization

/// Reactive state for terminal views.
/// Works like SwiftUI's @State: the value is owned by the graph,
/// persists across body re-evaluations, and triggers re-render on mutation.
///
/// The value reads and writes the same anywhere the view's closures run, as
/// in SwiftUI — in `body`, and in the actions, key handlers, `onAppear`,
/// `onChange` and `.task` closures it makes, which run after it returns:
///
/// ```swift
/// struct Counter: TerminalView {
///     @TerminalState var count = 0
///
///     var body: some TerminalView {
///         Button("Count: \(count)") { count += 1 }
///             .onAppear { count = 1 }
///     }
/// }
/// ```
///
/// Change it on the main actor, where bodies and those closures run (see
/// <doc:KnownIssues>).
///
/// ## Storage identity
///
/// The value lives in a slot on the view's node in the attribute graph,
/// keyed by the wrapper's source location (`#file:#line:#column`), so it
/// survives every rebuild of the view value by its parent, and starts again
/// when the view's identity does — a new `.id`, or another branch.
///
/// Each wrapper holds a reference to where it reads from. Before the graph
/// runs a view's body, it points the wrappers of the view value it is about
/// to evaluate at that node's slots. The closures the body makes capture
/// `self`, and with it those references, so they reach the slot whenever
/// they run. A wrapper the graph does not reach — one nested in another
/// value the view holds — is pointed at the slot of the first body that
/// reads it.
///
/// ## Projected value ($binding)
///
/// `$count` returns a ``Binding`` to the same slot, for a child view that
/// edits a value it does not own.
@propertyWrapper
public struct TerminalState<Value> {
    let location: StateLocation<Value>

    /// Creates the wrapper with its initial value. The source-location
    /// parameters default to the call site and form the storage-slot key —
    /// callers never pass them explicitly.
    public init(wrappedValue: Value, file: String = #file, line: Int = #line, column: Int = #column) {
        self.location = StateLocation(key: "\(file):\(line):\(column)", initialValue: wrappedValue)
    }

    /// The current value of the view's slot — the initial value for a view
    /// value the graph has never evaluated.
    public var wrappedValue: Value {
        get { location.value }
        nonmutating set { location.value = newValue }
    }

    /// Projected value: `$myState` returns a Binding<Value> to the same slot.
    public var projectedValue: Binding<Value> {
        let location = location
        if !location.resolve() {
            // The binding reads the initial value and drops writes until a
            // body binds the wrapper: a view value built and used outside
            // the graph.
            #if DEBUG
            DebugStream.shared.emitWarning(
                .bindingProjectedWithoutNode,
                message: "Binding for state '\(location.key)' projected from a view value the graph has not evaluated — it reads the initial value and drops writes until a body binds it."
            )
            #endif
        }
        return Binding(get: { location.value }, set: { location.value = $0 })
    }
}

extension TerminalState: Sendable where Value: Sendable {}

// In an extension, not the type's body: a no-argument `init()` declared in
// the body of a property wrapper makes Swift take the wrapper itself, not
// its value, as the memberwise initializer's argument for a property with no
// initial value, and `View(selection: 3)` stops compiling.
extension TerminalState where Value: ExpressibleByNilLiteral {
    /// Creates the wrapper of an optional, or any value written `nil`,
    /// starting at `nil`, as SwiftUI's `State()` does.
    ///
    /// `@TerminalState var selection: Int?` needs neither this nor `= nil`:
    /// Swift starts a wrapped optional with no initial value at `nil`,
    /// keyed by its declaration. This is the form to write by hand, in an
    /// initializer that assigns the wrapper:
    ///
    /// ```swift
    /// init(items: [Item]) {
    ///     self.items = items
    ///     _selection = TerminalState()
    /// }
    /// ```
    ///
    /// The slot is keyed by where this is called, as
    /// ``init(wrappedValue:file:line:column:)``'s is.
    public init(file: String = #file, line: Int = #line, column: Int = #column) {
        self.init(wrappedValue: nil, file: file, line: line, column: column)
    }
}

/// A view property the graph points at the view's node before each body
/// runs, which is how the closures the body makes reach the node later.
///
/// The property is a single reference to its location, shared by every copy
/// of the view value — what lets the graph find it at a fixed offset in the
/// view's bytes (`AttributeGraph.bindProperties`).
protocol GraphBoundProperty {
    associatedtype Location: GraphBoundLocation
    var location: Location { get }
}

extension GraphBoundProperty {
    /// The location whose address `object` is: a reference this type holds,
    /// read out of a view value that keeps it alive.
    static func location(at object: UnsafeRawPointer) -> any GraphBoundLocation {
        Unmanaged<Location>.fromOpaque(object).takeUnretainedValue()
    }
}

/// Where a wrapper reads and writes, once the graph has pointed it there.
protocol GraphBoundLocation: AnyObject {
    /// The node it points at; nil before a body binds it, and after the
    /// node is gone.
    var node: AttributeNode? { get }
    func bind(to node: AttributeNode, in graph: AttributeGraph)
    /// A location for the same property that points nowhere yet.
    func unbound() -> Self
}

extension TerminalState: GraphBoundProperty {}

extension StateLocation: GraphBoundLocation {
    func bind(to node: AttributeNode, in graph: AttributeGraph) { bind(to: node) }
    func unbound() -> StateLocation { StateLocation(key: key, initialValue: initialValue) }
}

/// Where one `@TerminalState` wrapper reads and writes: the slot on its
/// view's node, once the graph has pointed it there.
///
/// A class, so every copy of the view value — the one the graph keeps, and
/// each one a closure its body made captured — shares it. Unchecked
/// because the value it hands out need not be `Sendable`; only
/// `TerminalState`, which is `Sendable` only when its value is, reaches it.
final class StateLocation<Value>: @unchecked Sendable {
    /// The slot's key on its node: the wrapper's source location.
    let key: String
    private let initialValue: Value
    /// Guards `storage` and `boundNode`, and every read and write through it. Nothing done
    /// while it is held takes it again: the observers a write calls only
    /// post a node to its graph's inbox.
    private let lock = Mutex(())
    private var storage: StateStorage<Value>?
    private weak var boundNode: AttributeNode?

    var node: AttributeNode? { lock.withLock { _ in boundNode } }

    init(key: String, initialValue: Value) {
        self.key = key
        self.initialValue = initialValue
    }

    var value: Value {
        get {
            if let value = read() { return value }
            guard resolve() else { return initialValue }
            return read() ?? initialValue
        }
        set {
            if write(newValue) { return }
            guard resolve() else { return }
            write(newValue)
        }
    }

    private func read() -> Value? {
        lock.withLock { _ in
            guard let storage else { return nil }
            return storage.value
        }
    }

    @discardableResult
    private func write(_ newValue: Value) -> Bool {
        lock.withLock { _ in
            guard let storage else { return false }
            storage.value = newValue
            return true
        }
    }

    /// Whether the location has a slot, pointing it at the node whose body
    /// is running when the graph has not.
    func resolve() -> Bool {
        if lock.withLock({ _ in storage != nil }) { return true }
        guard let node = GraphContext.currentNode else { return false }
        bind(to: node)
        return true
    }

    /// Points the location at `node`'s slot for its key, made with the
    /// initial value the first time the node is asked for it.
    func bind(to node: AttributeNode) {
        let slot: StateSlot<Value>
        if let existing = node.stateSlots[key] as? StateSlot<Value> {
            slot = existing
        } else {
            slot = StateSlot(key: key, initialValue: initialValue)
            node.stateSlots[key] = slot
        }
        lock.withLock { _ in
            storage = slot.storage
            boundNode = node
        }
    }
}

/// A two-way reference to state owned elsewhere.
///
/// The value never lives in the binding: every read calls ``get`` and every
/// write calls ``set``, so the binding stays truthful no matter who mutates
/// the underlying storage. Controls take bindings for the values they edit.
/// `@TerminalState`'s projected value (`$count`) produces one; one can also
/// be built directly over any storage the caller owns:
///
/// ```swift
/// Toggle("Telemetry", isOn: Binding(
///     get: { model.telemetry }, set: { model.telemetry = $0 }
/// ))
/// ```
///
/// As in SwiftUI, a child view that edits a value it does not own declares it
/// `@Binding`, a binding to one property of a value is derived with `.`, and
/// `.constant(_:)` stands in where nothing should change:
///
/// ```swift
/// struct VolumeRow: TerminalView {
///     @Binding var settings: Settings
///     var body: some TerminalView {
///         Toggle("Muted", isOn: $settings.isMuted)
///     }
/// }
///
/// VolumeRow(settings: $settings)
/// Toggle("Locked", isOn: .constant(true))
/// ```
@propertyWrapper
@dynamicMemberLookup
public struct Binding<Value> {
    /// Reads the current value from the owning storage.
    public let get: () -> Value
    /// Writes a new value back to the owning storage.
    public let set: (Value) -> Void

    /// Creates a binding from explicit accessor closures over storage the
    /// caller owns.
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        self.get = get
        self.set = set
    }

    /// Initialises `@Binding` storage from another binding — what
    /// `self._value = $value` and the `$value` argument label resolve to.
    public init(projectedValue: Binding<Value>) {
        self = projectedValue
    }

    /// The referenced value: reading calls ``get``, assigning calls ``set``.
    public var wrappedValue: Value {
        get { get() }
        nonmutating set { set(newValue) }
    }

    /// The binding itself, so `$value` on a `@Binding` property passes it on.
    public var projectedValue: Binding<Value> { self }

    /// A binding to one property of the bound value: reads go through this
    /// binding, and a write reads the whole value, changes that property, and
    /// writes the whole value back.
    public subscript<Subject>(dynamicMember keyPath: WritableKeyPath<Value, Subject>) -> Binding<Subject> {
        Binding<Subject>(
            get: { self.get()[keyPath: keyPath] },
            set: { newValue in
                var whole = self.get()
                whole[keyPath: keyPath] = newValue
                self.set(whole)
            }
        )
    }

    /// A binding that always reads `value` and ignores writes — for a control
    /// that must show a state it cannot change, a preview, or a test.
    public static func constant(_ value: Value) -> Binding<Value> {
        Binding(get: { value }, set: { _ in })
    }
}
