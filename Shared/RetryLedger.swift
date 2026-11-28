import Foundation

/// The film and episode retry rules, apart from the player so tests can drive them.
///
/// The tickets asked for an item at a play's start or after a failure are
/// counted per item (a streamed copy's apart, under its own key) for
/// `window`: at most `perPath` of a kind (as it is, converted) and `total`
/// in all. A retry waits first: none for the first, `backoff` for the
/// second, doubling for each after (0, 2, 4 s).
struct RetryLedger {
    /// The kind of ticket asked for: as it is (the server's choice for the
    /// device profile), or converted.
    enum Path: Equatable { case asIs, convert }

    struct Attempt: Equatable {
        let at: Date
        let path: Path
    }

    struct Limits: Equatable {
        let total: Int
        let perPath: Int
    }

    struct Plan: Equatable {
        let ok: Bool
        let wait: TimeInterval
    }

    /// How long a ticket asked for an item counts against its retries.
    static let window: TimeInterval = 3 * 60
    /// The owned copy's tickets within the window.
    static let owned = Limits(total: 4, perPath: 2)
    /// A streamed copy's own, after the fallback onto it.
    static let streamed = Limits(total: 3, perPath: 2)
    /// The wait before the second retry within the window; it doubles for each after.
    static let backoff: TimeInterval = 2

    private var attempts: [String: [Attempt]] = [:]

    /// The tickets asked for `key` that still count at `now`.
    func history(_ key: String, now: Date) -> [Attempt] {
        (attempts[key] ?? []).filter { now.timeIntervalSince($0.at) < Self.window }
    }

    /// Counts a ticket asked for `key` at `at`.
    mutating func record(_ key: String, path: Path, at: Date) {
        attempts[key] = history(key, now: at) + [Attempt(at: at, path: path)]
    }

    /// Whether one more ticket of kind `path` may be asked for `key` after
    /// a failure at `now`, and how long to wait first.
    func plan(_ key: String, path: Path, limits: Limits, now: Date) -> Plan {
        Self.plan(history(key, now: now), path: path, limits: limits)
    }

    static func plan(_ history: [Attempt], path: Path, limits: Limits) -> Plan {
        let ofPath = history.filter { $0.path == path }.count
        if history.count >= limits.total || ofPath >= limits.perPath { return Plan(ok: false, wait: 0) }
        // The play's first ticket is no retry: the first retry goes at once.
        let retries = max(0, history.count - 1)
        return Plan(ok: true, wait: retries == 0 ? 0 : backoff * Double(1 << (retries - 1)))
    }
}
