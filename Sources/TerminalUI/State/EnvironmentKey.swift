import Observation

/// A key for a value an app adds to the environment, as in SwiftUI.
///
/// The key's type names the value, and ``defaultValue`` is what a view reads
/// where no view above it set one. A property in an extension of
/// ``EnvironmentValues`` makes it read and set like the framework's own
/// values:
///
/// ```swift
/// private struct AccentNameKey: EnvironmentKey {
///     static let defaultValue = "plain"
/// }
///
/// extension EnvironmentValues {
///     var accentName: String {
///         get { self[AccentNameKey.self] }
///         set { self[AccentNameKey.self] = newValue }
///     }
/// }
///
/// // Set for a subtree, read in a view:
/// Header().environment(\.accentName, "loud")
/// @TerminalEnvironment(\.accentName) var accentName
/// ```
///
/// A body that read the value runs again when the value it sits in changes,
/// and only then — told by `==` for an `Equatable` value, and by identity for
/// an object.
///
/// SwiftUI's `@Entry` macro writes the key and the property from one line.
/// A macro needs the swift-syntax package to build, and this framework
/// depends on nothing, so here they are written out.
///
/// The value is `Sendable`, as every value in ``EnvironmentValues`` is. To
/// pass an `@Observable` model down the tree, which usually is not, put it
/// in with ``TerminalView/environment(_:)`` and read it by its type.
public protocol EnvironmentKey {
    /// The type of the value the key names.
    associatedtype Value: Sendable

    /// The value a view reads where no view above it set one.
    static var defaultValue: Value { get }
}

extension EnvironmentValues {
    /// The value of an app's own key `key`: the one the nearest
    /// `.environment` above set, or the key's ``EnvironmentKey/defaultValue``.
    public subscript<Key: EnvironmentKey>(key: Key.Type) -> Key.Value {
        get { entries[ObjectIdentifier(key)].flatMap { $0 as? Key.Value } ?? Key.defaultValue }
        set { entries[ObjectIdentifier(key)] = newValue }
    }
}

// MARK: - Observable objects

/// The entry an object of type `Object` is kept under: a type of its own for
/// each object type, which no app key can be.
private enum ObservableObjectKey<Object: AnyObject> {}

/// An observable object as the environment holds it.
///
/// Unchecked because the object is usually not `Sendable`: an app's
/// `@Observable` model is a plain class. The environment hands it out only
/// through `@TerminalEnvironment`, which is not `Sendable`, to the bodies
/// and closures of the views beneath it — so it reaches no thread a view
/// holding the object as a stored property would not.
struct EnvironmentObjectReference: @unchecked Sendable {
    let object: AnyObject
}

extension EnvironmentValues {
    /// The object kept under `key`, or nil when no view above put one in.
    /// A subscript, so that a read of it has a key path to be recorded by.
    subscript(objectAt key: ObjectIdentifier) -> AnyObject? {
        (entries[key] as? EnvironmentObjectReference)?.object
    }

    /// Where an object of type `Object` is read from.
    static func objectKeyPath<Object: AnyObject>(for type: Object.Type) -> KeyPath<EnvironmentValues, AnyObject?> {
        \EnvironmentValues.[objectAt: ObjectIdentifier(ObservableObjectKey<Object>.self)]
    }

    /// Puts `object` in as its type's object, or with nil takes that type's
    /// object away.
    mutating func setObject<Object: AnyObject>(_ object: Object?) {
        entries[ObjectIdentifier(ObservableObjectKey<Object>.self)] = object.map(EnvironmentObjectReference.init)
    }

    static func missingObject<Object>(_ type: Object.Type) -> Never {
        fatalError("""
            No \(Object.self) in the environment: a view reads one with \
            @TerminalEnvironment(\(Object.self).self), and no view above it puts one in \
            with .environment(_:). Read it as \(Object.self)? where there may be none.
            """)
    }
}

/// Modifier that puts an observable object in the environment for a subtree.
public struct EnvironmentObjectModifier<Object: AnyObject & Observable>: ViewModifier, _AnyEnvironmentModifier {
    @_documentation(visibility: internal)
    public typealias ModifierType = Object?
    /// The object descendants read by its type, or nil to take away the one
    /// an outer modifier put in.
    public let object: Object?

    /// Puts ``object`` in the in-flight environment as its type's object.
    public func apply(to env: inout EnvironmentValues) {
        env.setObject(object)
    }
}

extension TerminalView {
    /// Put an `@Observable` object in the environment for this view and
    /// every descendant, which read it by its type — SwiftUI's
    /// `View.environment(_:)` for an object:
    ///
    /// ```swift
    /// @Observable final class Library { var books: [Book] = [] }
    ///
    /// Shelf().environment(library)
    ///
    /// struct Shelf: TerminalView {
    ///     @TerminalEnvironment(Library.self) var library
    ///     var body: some TerminalView { Text("\(library.books.count) books") }
    /// }
    /// ```
    ///
    /// Objects are kept by their type, one of each: a nested `.environment`
    /// with another object of the same type shadows this one for its own
    /// subtree, and `nil` takes it away. A body that read the object runs
    /// again when a different object takes its place; what the body reads
    /// of the object is tracked by observation, as for any model.
    public func environment<Object: AnyObject & Observable>(_ object: Object?)
        -> ModifiedView<Self, EnvironmentObjectModifier<Object>> {
        ModifiedView(content: self, modifier: EnvironmentObjectModifier(object: object))
    }
}
