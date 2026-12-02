import Observation

/// Bindings to the properties of an `@Observable` object, as SwiftUI's
/// `Bindable` makes them.
///
/// A control edits a value through a ``Binding``; `$model.property` makes one
/// into the object's property, which reads and writes the object itself:
///
/// ```swift
/// struct NameField: TerminalView {
///     @Bindable var profile: Profile
///     var body: some TerminalView {
///         TextInput("Name", text: $profile.name)
///     }
/// }
/// ```
///
/// An object read from the environment is made bindable in the body:
///
/// ```swift
/// @TerminalEnvironment(Profile.self) var profile
///
/// var body: some TerminalView {
///     @Bindable var profile = profile
///     Toggle("Notifications", isOn: $profile.notifies)
/// }
/// ```
///
/// Observation ships no `Bindable`: SwiftUI's is SwiftUI's own, so this is
/// TerminalUI's, as ``Binding`` is. In a file that imports both frameworks,
/// name it `TerminalUI.Bindable`.
@propertyWrapper
@dynamicMemberLookup
public struct Bindable<Value> {
    /// The object the bindings read and write.
    public var wrappedValue: Value

    /// The wrapper itself, whose members are the bindings: `$profile.name`.
    public var projectedValue: Bindable<Value> { self }

    /// Makes bindings into `wrappedValue`'s properties — what
    /// `@Bindable var profile = profile` calls.
    public init(wrappedValue: Value) where Value: AnyObject & Observable {
        self.wrappedValue = wrappedValue
    }

    /// Makes bindings into `wrappedValue`'s properties:
    /// `Bindable(profile).name`.
    public init(_ wrappedValue: Value) where Value: AnyObject & Observable {
        self.wrappedValue = wrappedValue
    }

    /// Initialises `@Bindable` storage from another wrapper — what a
    /// `$profile` argument resolves to.
    public init(projectedValue: Bindable<Value>) {
        self = projectedValue
    }

    /// A binding to one property of the object: each read and write goes to
    /// the object, so the binding is never stale and a write is observed.
    public subscript<Subject>(dynamicMember keyPath: ReferenceWritableKeyPath<Value, Subject>) -> Binding<Subject> {
        let object = wrappedValue
        return Binding(get: { object[keyPath: keyPath] }, set: { object[keyPath: keyPath] = $0 })
    }
}

extension Bindable: Sendable where Value: Sendable {}
