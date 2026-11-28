import Foundation

/// When a live channel that stopped is asked for again.
///
/// An upstream can stall for 30 to 50 s, often on every provider at once,
/// and then come back by itself. The old rule (three retunes, 20 s apart)
/// ran out inside such a stall and left the viewer to change channels and
/// back. This one keeps trying on a growing interval while the channel is
/// open: at once, then 3, 5, 10, 20 and every 30 s, never two retunes
/// within `minimumSpacing`. It stops after `patience` without a recovery
/// (`patienceBeforePicture` while the channel has never shown a picture,
/// which is a channel that doesn't play rather than one that dropped).
/// Playing for `healthyAfter` counts as recovered and starts it over.
struct RetuneSchedule: Equatable {
    static let delays: [TimeInterval] = [0, 3, 5, 10, 20, 30]
    static let minimumSpacing: TimeInterval = 3
    static let patience: TimeInterval = 5 * 60
    static let patienceBeforePicture: TimeInterval = 60
    static let healthyAfter: TimeInterval = 30

    enum Plan: Equatable {
        /// Retune once this many seconds have passed.
        case after(TimeInterval)
        /// Stop trying; the viewer chooses the channel again.
        case giveUp
    }

    /// Retunes made since the trouble began.
    private(set) var attempts = 0
    /// When the trouble began: the first retune asked for since the last recovery.
    private(set) var troubleSince: Date?
    private(set) var lastRetuneAt: Date?

    /// The plan for a retune asked for at `now`.
    mutating func plan(now: Date, hadPicture: Bool) -> Plan {
        let since = troubleSince ?? now
        troubleSince = since
        if now.timeIntervalSince(since) >= (hadPicture ? Self.patience : Self.patienceBeforePicture) {
            return .giveUp
        }
        guard let last = lastRetuneAt else { return .after(0) }
        let delay = max(Self.delays[min(attempts, Self.delays.count - 1)], Self.minimumSpacing)
        return .after(max(0, last.addingTimeInterval(delay).timeIntervalSince(now)))
    }

    /// A planned retune is being made.
    mutating func record(at now: Date) {
        attempts += 1
        lastRetuneAt = now
        if troubleSince == nil { troubleSince = now }
    }

    /// The channel has played for `healthyAfter`: the next trouble starts afresh.
    mutating func recovered() {
        self = RetuneSchedule()
    }
}
