import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// At most 2 tickets of a kind and 4 in all per item within 3
/// minutes, a retry waiting 0, 2 and 4 s; a streamed copy's own 3.
final class RetryLedgerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// Asks as the player does: a retry is planned first, then counted.
    private func retry(_ ledger: inout RetryLedger, _ path: RetryLedger.Path, at seconds: TimeInterval,
                       key: String = "m-1", limits: RetryLedger.Limits = RetryLedger.owned) -> RetryLedger.Plan {
        let now = t0 + seconds
        let plan = ledger.plan(key, path: path, limits: limits, now: now)
        if plan.ok { ledger.record(key, path: path, at: now) }
        return plan
    }

    func testTheRulesAreTheWebsAndTheREADMEs() {
        XCTAssertEqual(RetryLedger.window, 180)
        XCTAssertEqual(RetryLedger.owned, .init(total: 4, perPath: 2))
        XCTAssertEqual(RetryLedger.streamed, .init(total: 3, perPath: 2))
        XCTAssertEqual(RetryLedger.backoff, 2)
    }

    func testRefusedThenConvertedThenSeekFailures() {
        var ledger = RetryLedger()
        ledger.record("m-1", path: .asIs, at: t0) // the play's first ticket
        // Refused before a frame: the same converted, at once.
        XCTAssertEqual(retry(&ledger, .convert, at: 1), .init(ok: true, wait: 0))
        // A failed server seek on the converted copy: after 2 s.
        XCTAssertEqual(retry(&ledger, .convert, at: 20), .init(ok: true, wait: 2))
        // A third converted ticket is one too many of a kind.
        XCTAssertEqual(retry(&ledger, .convert, at: 40), .init(ok: false, wait: 0))
        // As it is, the fourth in all, after 4 s.
        XCTAssertEqual(retry(&ledger, .asIs, at: 41), .init(ok: true, wait: 4))
        // Four in all: no more of either kind.
        XCTAssertFalse(retry(&ledger, .asIs, at: 42).ok)
        XCTAssertFalse(retry(&ledger, .convert, at: 42).ok)
    }

    func testTwoOfAKind() {
        var ledger = RetryLedger()
        ledger.record("m-1", path: .asIs, at: t0)
        XCTAssertEqual(retry(&ledger, .asIs, at: 5), .init(ok: true, wait: 0))
        XCTAssertFalse(retry(&ledger, .asIs, at: 6).ok, "two as it is already")
        XCTAssertTrue(retry(&ledger, .convert, at: 7).ok)
    }

    func testTheWindowForgetsOldTickets() {
        var ledger = RetryLedger()
        ledger.record("m-1", path: .asIs, at: t0)
        XCTAssertTrue(retry(&ledger, .asIs, at: 10).ok)
        XCTAssertFalse(retry(&ledger, .asIs, at: 179).ok, "the first still counts at 179 s")
        // At 180 s the first has gone: one as it is left in the window.
        XCTAssertEqual(retry(&ledger, .asIs, at: 180), .init(ok: true, wait: 0))
        XCTAssertEqual(ledger.history("m-1", now: t0 + 180).count, 2)
        // Long after, nothing counts.
        XCTAssertTrue(ledger.history("m-1", now: t0 + 1000).isEmpty)
        XCTAssertEqual(retry(&ledger, .asIs, at: 1000), .init(ok: true, wait: 0))
    }

    func testItemsAndStreamedCopiesCountApart() {
        var ledger = RetryLedger()
        for (i, path) in [RetryLedger.Path.asIs, .convert, .asIs, .convert].enumerated() {
            ledger.record("m-1", path: path, at: t0 + Double(i))
        }
        XCTAssertFalse(retry(&ledger, .asIs, at: 5).ok)
        XCTAssertTrue(retry(&ledger, .asIs, at: 5, key: "m-2").ok, "another item has its own")
        // The fallback onto a streamed copy: its own key and its own 3.
        let streamed = "m-1\u{0}streamed"
        XCTAssertEqual(retry(&ledger, .asIs, at: 6, key: streamed, limits: RetryLedger.streamed), .init(ok: true, wait: 0))
        XCTAssertEqual(retry(&ledger, .convert, at: 7, key: streamed, limits: RetryLedger.streamed), .init(ok: true, wait: 0))
        XCTAssertEqual(retry(&ledger, .convert, at: 8, key: streamed, limits: RetryLedger.streamed), .init(ok: true, wait: 2))
        XCTAssertFalse(retry(&ledger, .asIs, at: 9, key: streamed, limits: RetryLedger.streamed).ok, "3 in all")
    }

    func testPlanFromHistoryAlone() {
        let at = t0
        func h(_ paths: RetryLedger.Path...) -> [RetryLedger.Attempt] { paths.map { .init(at: at, path: $0) } }
        XCTAssertEqual(RetryLedger.plan([], path: .asIs, limits: RetryLedger.owned), .init(ok: true, wait: 0))
        XCTAssertEqual(RetryLedger.plan(h(.asIs), path: .convert, limits: RetryLedger.owned), .init(ok: true, wait: 0))
        XCTAssertEqual(RetryLedger.plan(h(.asIs, .convert), path: .asIs, limits: RetryLedger.owned), .init(ok: true, wait: 2))
        XCTAssertEqual(RetryLedger.plan(h(.asIs, .convert, .asIs), path: .convert, limits: RetryLedger.owned),
                       .init(ok: true, wait: 4))
        XCTAssertEqual(RetryLedger.plan(h(.asIs, .convert, .asIs, .convert), path: .convert, limits: RetryLedger.owned),
                       .init(ok: false, wait: 0))
        // A looser limit than the app's: the wait keeps doubling.
        XCTAssertEqual(RetryLedger.plan(h(.asIs, .asIs, .asIs, .asIs), path: .asIs, limits: .init(total: 9, perPath: 9)),
                       .init(ok: true, wait: 8))
    }
}
