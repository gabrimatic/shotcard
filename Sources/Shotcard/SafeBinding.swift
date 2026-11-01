import SwiftUI

extension Binding where Value: Sendable {
    /// A binding for a view that reads its value from a snapshot taken in `body`.
    ///
    /// `Binding(get:set:)` inherits the isolation of the code that writes it, and SwiftUI on
    /// macOS 27 can call the getter off the main thread. A getter written inside a main-actor
    /// view then fails the runtime isolation check and the app traps. Even a `{ @Sendable in }`
    /// getter written in the view keeps the view's isolation. Writing the closures here, in a
    /// `nonisolated` function, is what makes them safe to call from any thread.
    ///
    /// The getter returns `value`, which the caller reads on the main actor while building the
    /// view. The setter hops to the main actor and calls `set`, so the toggle responds at once and
    /// the view refreshes the snapshot when `set` changes the state behind it.
    nonisolated static func snapshot(_ value: Value, set: @escaping @MainActor @Sendable (Value) -> Void) -> Binding<Value> {
        Binding(
            get: { @Sendable in value },
            set: { @Sendable newValue in Task { @MainActor in set(newValue) } }
        )
    }
}
