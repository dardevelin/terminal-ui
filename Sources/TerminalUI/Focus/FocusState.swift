import Observation
import Synchronization

/// Where keyboard focus is, as a value a view reads and writes — SwiftUI's
/// `@FocusState`.
///
/// Bind it to a view with ``TerminalView/focused(_:)``. Reading it says
/// whether keyboard focus is inside that view; writing `true` moves focus
/// there and `false` takes it away, leaving nothing focused until Tab or a
/// click puts it somewhere:
///
/// ```swift
/// struct Search: TerminalView {
///     @TerminalState var query = ""
///     @TerminalFocusState var searching: Bool
///
///     var body: some TerminalView {
///         VStack {
///             TextInput("Search", text: $query).focused($searching)
///             Button("Find") { searching = true }
///         }
///     }
/// }
/// ```
///
/// With an optional `Hashable` value, one wrapper follows several views, each
/// bound with ``TerminalView/focused(_:equals:)`` to the value that names it.
/// The wrapper holds the value of the view focus is in, or `nil` when it is
/// in none of them:
///
/// ```swift
/// enum Field: Hashable { case name, email }
/// @TerminalFocusState var field: Field?
///
/// TextInput("Name", text: $name)
///     .focused($field, equals: .name)
///     .onKeyPress { event in
///         guard event.key == .enter else { return .ignored }
///         field = .email
///         return .handled
///     }
/// TextInput("Email", text: $email).focused($field, equals: .email)
/// ```
///
/// A write moves focus when the graph next settles — the next frame, or
/// before the next key of the same burst of input, so typing straight on
/// reaches the field the write chose. A value none of its views in the tree
/// is bound to then, or one only a disabled view or one under a presented
/// modal holds, moves nothing, and the wrapper returns to where focus is.
/// Focus the user moves is written back at once: a key handler running
/// after Tab reads the field Tab reached. A focused view that leaves the
/// tree leaves the wrapper `false` or `nil`.
///
/// Like ``TerminalState``, the value lives on the declaring view's node, and
/// reads and writes the same in `body` and in the closures it makes. Change
/// it on the main actor.
///
/// The name follows ``TerminalState``: SwiftUI's `@FocusState`, under a name
/// a file importing SwiftUI as well can use unqualified.
@propertyWrapper
public struct TerminalFocusState<Value: Hashable> {
    let location: FocusStateLocation<Value>

    /// A wrapper that is `true` while focus is in the view bound with
    /// ``TerminalView/focused(_:)``. The source-location parameters default
    /// to the call site and key the value's slot on the view's node —
    /// callers never pass them.
    public init(file: String = #file, line: Int = #line, column: Int = #column) where Value == Bool {
        location = FocusStateLocation(key: "\(file):\(line):\(column)", unfocused: false)
    }

    /// A wrapper that holds the value of the view focus is in, among those
    /// bound with ``TerminalView/focused(_:equals:)``, and `nil` when it is
    /// in none. The source-location parameters default to the call site.
    public init<Wrapped: Hashable>(file: String = #file, line: Int = #line, column: Int = #column)
        where Value == Wrapped? {
        location = FocusStateLocation(key: "\(file):\(line):\(column)", unfocused: nil)
    }

    /// Where focus is, as this wrapper's views see it. Setting it asks for
    /// focus to move there, or — `false`, `nil` — away from them.
    public var wrappedValue: Value {
        get { location.value }
        nonmutating set { location.value = newValue }
    }

    /// The binding `.focused($field)` takes, or a child view declares with
    /// `@TerminalFocusState.Binding`.
    public var projectedValue: Binding {
        Binding(location: location)
    }

    /// A focus state handed to a view that does not own it — SwiftUI's
    /// `FocusState.Binding`. Reads and writes reach the owner's value.
    @propertyWrapper
    public struct Binding {
        let location: FocusStateLocation<Value>

        /// Where focus is, as the owning wrapper's views see it.
        public var wrappedValue: Value {
            get { location.value }
            nonmutating set { location.value = newValue }
        }

        /// The binding itself, so `$field` on a `@TerminalFocusState.Binding`
        /// passes it on.
        public var projectedValue: Binding { self }
    }
}

extension TerminalFocusState: Sendable where Value: Sendable {}
extension TerminalFocusState.Binding: Sendable where Value: Sendable {}

extension TerminalFocusState: GraphBoundProperty {}

extension FocusStateLocation: GraphBoundLocation {
    func bind(to node: AttributeNode, in graph: AttributeGraph) {
        bind(to: node, inbox: graph.invalidationInbox)
    }

    func unbound() -> FocusStateLocation { FocusStateLocation(key: key, unfocused: unfocused) }
}

/// Where one `@TerminalFocusState` wrapper reads and writes: the slot on its
/// view's node, once the graph has pointed it there. As `StateLocation`.
///
/// Unchecked because the value it hands out need not be `Sendable`; only
/// `TerminalFocusState`, which is `Sendable` only when its value is, reaches it.
final class FocusStateLocation<Value: Hashable>: @unchecked Sendable {
    /// The slot's key on its node: the wrapper's source location.
    let key: String
    /// The value while focus is in none of the wrapper's views.
    let unfocused: Value
    /// Guards `storage` and `boundNode`, and every read and write through it.
    private let lock = Mutex(())
    private var storage: FocusStateSlot<Value>?
    private weak var boundNode: AttributeNode?

    var node: AttributeNode? { lock.withLock { _ in boundNode } }

    init(key: String, unfocused: Value) {
        self.key = key
        self.unfocused = unfocused
    }

    var value: Value {
        get {
            if let value = read() { return value }
            guard resolve() else { return unfocused }
            return read() ?? unfocused
        }
        set {
            if request(newValue) { return }
            guard resolve() else { return }
            request(newValue)
        }
    }

    /// The slot the location reads, once a body has bound it.
    var slot: FocusStateSlot<Value>? {
        lock.withLock { _ in storage }
    }

    private func read() -> Value? {
        lock.withLock { _ in
            guard let storage else { return nil }
            return storage.storage.value
        }
    }

    @discardableResult
    private func request(_ newValue: Value) -> Bool {
        lock.withLock { _ in
            guard let storage else { return false }
            storage.request(newValue)
            return true
        }
    }

    /// Whether the location has a slot, pointing it at the node whose body
    /// is running when the graph has not — a wrapper nested in another
    /// value.
    private func resolve() -> Bool {
        if slot != nil { return true }
        guard let node = GraphContext.currentNode else { return false }
        bind(to: node, inbox: GraphContext.currentGraph?.invalidationInbox)
        return true
    }

    func bind(to node: AttributeNode, inbox: InvalidationInbox?) {
        let slot: FocusStateSlot<Value>
        if let existing = node.stateSlots[key] as? FocusStateSlot<Value> {
            slot = existing
        } else {
            slot = FocusStateSlot(key: key, unfocused: unfocused, owner: node, inbox: inbox)
            node.stateSlots[key] = slot
        }
        lock.withLock { _ in
            storage = slot
            boundNode = node
        }
    }
}

/// A `@TerminalFocusState` value on its view's node: what the wrapper reads,
/// and whether code wrote it since focus last settled.
final class FocusStateSlot<Value: Hashable>: AnyStateStorage {
    let key: String
    /// The value while focus is in none of the wrapper's views.
    let unfocused: Value
    /// Observed, so a body that reads the wrapper runs again when focus
    /// moves in or out of its views.
    let storage: StateStorage<Value>
    /// Whether `storage` holds a value code wrote, asking focus to follow,
    /// rather than where focus is.
    private(set) var requested = false
    /// The declaring view's node, posted on a write so a frame comes to
    /// carry it out even when no body reads the wrapper.
    private weak var owner: AttributeNode?
    private weak var inbox: InvalidationInbox?

    init(key: String, unfocused: Value, owner: AttributeNode, inbox: InvalidationInbox?) {
        self.key = key
        self.unfocused = unfocused
        self.storage = StateStorage(unfocused)
        self.owner = owner
        self.inbox = inbox
    }

    func request(_ value: Value) {
        storage.value = value
        requested = true
        if let owner { inbox?.post(owner) }
    }

    /// Writes where focus is, dropping any request. Returns whether the
    /// value changed.
    func settle(_ value: Value) -> Bool {
        requested = false
        guard storage.value != value else { return false }
        storage.value = value
        return true
    }
}

/// What a write to a focus state asks of one view bound to it.
enum FocusStateRequest: Equatable {
    /// Focus this view.
    case focus
    /// Focus another view bound to the same state.
    case focusElsewhere
    /// Take focus away from every view bound to the state.
    case release
}

/// One `.focused` binding, stamped on the node of the view it modifies: what
/// `FocusEngine` reads to move focus where a wrapper asks and to write back
/// where it went, without the wrapper's value type.
protocol FocusStateBinding {
    /// The slot's identity: every view bound to one wrapper shares it.
    var slotID: ObjectIdentifier? { get }
    /// What an unsettled write asks of this view, if anything.
    var request: FocusStateRequest? { get }
    /// Writes to the wrapper whether focus is in this view. Returns whether
    /// its value changed.
    func settle(holdingFocus: Bool) -> Bool
}

/// A `.focused($state, equals: value)` binding: the wrapper holds `value`
/// while focus is in the view.
struct FocusedBinding<Value: Hashable>: FocusStateBinding {
    let location: FocusStateLocation<Value>
    let value: Value

    var slotID: ObjectIdentifier? {
        location.slot.map(ObjectIdentifier.init)
    }

    var request: FocusStateRequest? {
        guard let slot = location.slot, slot.requested else { return nil }
        let wanted = slot.storage.value
        if wanted == slot.unfocused { return .release }
        return wanted == value ? .focus : .focusElsewhere
    }

    func settle(holdingFocus: Bool) -> Bool {
        guard let slot = location.slot else { return false }
        return slot.settle(holdingFocus ? value : slot.unfocused)
    }
}

/// Payload of `.focused(_:)` and `.focused(_:equals:)`: the focus state the
/// view reports to and answers.
public struct FocusedModifier: ViewModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Void
    let binding: any FocusStateBinding
}

extension FocusedModifier: _FocusGraphModifier {
    /// A disabled view reports to its focus state too, and a write to it
    /// moves nothing: the engine finds no focusable it can reach.
    func stampHandler(on node: AttributeNode) {
        node._focusStateBinding = binding
    }
}

extension TerminalView {
    /// Bind this view's focus to `binding`: it reads `true` while keyboard
    /// focus is in the view, and setting it `true` focuses the view — the
    /// first focusable in it, in Tab order — and `false` takes focus away.
    ///
    /// Put it outside what takes focus — on a ``TextInput``, or after
    /// `.focusable()` — since it follows focus within the view it modifies.
    public func focused(_ binding: TerminalFocusState<Bool>.Binding) -> ModifiedView<Self, FocusedModifier> {
        ModifiedView(content: self, modifier: FocusedModifier(
            binding: FocusedBinding(location: binding.location, value: true)))
    }

    /// Bind this view's focus to `binding` under `value`: the state holds
    /// `value` while keyboard focus is in the view, and setting it to
    /// `value` focuses the view — the first focusable in it, in Tab order.
    /// Setting `nil` takes focus away from every view bound to the state.
    public func focused<Value: Hashable>(
        _ binding: TerminalFocusState<Value?>.Binding, equals value: Value
    ) -> ModifiedView<Self, FocusedModifier> {
        ModifiedView(content: self, modifier: FocusedModifier(
            binding: FocusedBinding(location: binding.location, value: Optional(value))))
    }
}
