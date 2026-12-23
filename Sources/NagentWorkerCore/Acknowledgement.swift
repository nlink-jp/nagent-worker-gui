import Foundation

/// Which past events the operator has acknowledged (detailed design §5.1).
/// Kept by the event's id, never written to nagent.
public struct Acknowledgements: Equatable, Sendable {
    /// When the app was first launched: earlier events count as acknowledged.
    public let baseline: Date
    /// The ids, with the times of their events.
    public private(set) var events: [String: Date]

    /// Longer than nagent keeps a failure (90 days).
    public static let keptDays = 100.0

    /// Takes what was stored. A baseline that is missing or in the future
    /// becomes now; events that cannot be read are none, which shows
    /// acknowledged ones again rather than hiding a new one.
    public init(storedBaseline: Date?, storedEvents: Data?, now: Date) {
        baseline = storedBaseline.flatMap { $0 <= now ? $0 : nil } ?? now
        events = storedEvents.flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
        prune(now: now)
    }

    public var stored: Data { (try? JSONEncoder().encode(events)) ?? Data() }

    public mutating func acknowledge(_ items: [PastEvent], now: Date) {
        for item in items { events[item.id] = item.at }
        prune(now: now)
    }

    /// Whether an event still counts as a problem.
    public func isOpen(_ event: PastEvent) -> Bool {
        event.at >= baseline && events[event.id] == nil
    }

    private mutating func prune(now: Date) {
        events = events.filter { now.timeIntervalSince($0.value) <= Self.keptDays * 86400 }
    }
}

/// A failure or a missed schedule, as acknowledgements know it.
public struct PastEvent: Equatable, Hashable, Sendable {
    public let id: String
    public let at: Date

    /// A failure with no attempt left. One without its id or its end is no
    /// event that could be acknowledged.
    public init?(failure entry: LedgerEntry) {
        guard let id = entry.failureID, let at = entry.finishedAt else { return nil }
        self.id = "failure:" + id
        self.at = at.date
    }

    public init?(missed event: Event) {
        guard event.event == "trigger.missed" else { return nil }
        id = "missed:" + event.id
        at = event.at.date
    }
}
