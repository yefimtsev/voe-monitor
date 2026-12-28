import Foundation

/// A disconnection queue (group) identifier, e.g. `2.1`.
///
/// Vinnytsia region has 12 queues: `1.1` through `6.2`.
public struct Queue: Identifiable, Hashable, Sendable {
    /// Queue number, e.g. `"2.1"`.
    public let id: String

    public init(id: String) {
        self.id = id
    }

    /// Localized display name for the UI.
    public var displayName: String {
        String(localized: "settings.queue") + " \(id)"
    }

    /// Whether `id` is one of the 12 known Vinnytsia queues.
    public static func isValid(_ id: String) -> Bool {
        all.contains { $0.id == id }
    }

    /// All 12 available queues.
    public static let all: [Self] = [
        Self(id: "1.1"), Self(id: "1.2"),
        Self(id: "2.1"), Self(id: "2.2"),
        Self(id: "3.1"), Self(id: "3.2"),
        Self(id: "4.1"), Self(id: "4.2"),
        Self(id: "5.1"), Self(id: "5.2"),
        Self(id: "6.1"), Self(id: "6.2")
    ]
}
