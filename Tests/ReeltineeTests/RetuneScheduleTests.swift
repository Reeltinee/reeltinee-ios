import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// A live channel that dropped is asked for again at once,
/// then 3, 5, 10, 20 and every 30 s, never two within 3 s, for 5 minutes
/// (1 minute if it never showed a picture); 30 s of play starts it over.
final class RetuneScheduleTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// Asks as the player does: planned, then made once the wait is over.
    private func retune(_ s: inout RetuneSchedule, at seconds: TimeInterval, hadPicture: Bool = true)
        -> RetuneSchedule.Plan {
        let plan = s.plan(now: t0 + seconds, hadPicture: hadPicture)
        if case .after(let wait) = plan { s.record(at: t0 + seconds + wait) }
        return plan
    }

    func testTheRules() {
        XCTAssertEqual(RetuneSchedule.delays, [0, 3, 5, 10, 20, 30])
        XCTAssertEqual(RetuneSchedule.minimumSpacing, 3)
        XCTAssertEqual(RetuneSchedule.patience, 300)
        XCTAssertEqual(RetuneSchedule.patienceBeforePicture, 60)
        XCTAssertEqual(RetuneSchedule.healthyAfter, 30)
    }

    /// A 50 s upstream stall is ridden out: the retunes keep coming.
    func testAStallOutlastsTheOldThreeRetunes() {
        var s = RetuneSchedule()
        XCTAssertEqual(retune(&s, at: 0), .after(0))     // at once
        XCTAssertEqual(retune(&s, at: 1), .after(2))     // 3 s after the first
        XCTAssertEqual(retune(&s, at: 3), .after(5))     // 5 s after the second, at 8
        XCTAssertEqual(retune(&s, at: 8), .after(10))    // at 18
        XCTAssertEqual(retune(&s, at: 18), .after(20))   // at 38
        XCTAssertEqual(retune(&s, at: 38), .after(30))   // at 68
        XCTAssertEqual(retune(&s, at: 100), .after(0))   // overdue: at once
        XCTAssertEqual(s.attempts, 7)
    }

    func testNeverTwoWithinTheSpacing() {
        var s = RetuneSchedule()
        _ = retune(&s, at: 0)
        guard case .after(let wait) = s.plan(now: t0 + 0.5, hadPicture: true) else { return XCTFail() }
        XCTAssertEqual(wait, 2.5, accuracy: 0.001)
    }

    func testGivesUpAfterFiveMinutesOfTrouble() {
        var s = RetuneSchedule()
        _ = retune(&s, at: 0)
        XCTAssertNotEqual(retune(&s, at: 299), .giveUp)
        XCTAssertEqual(retune(&s, at: 400), .giveUp)
    }

    func testAChannelThatNeverPlayedGivesUpSooner() {
        var s = RetuneSchedule()
        _ = retune(&s, at: 0, hadPicture: false)
        XCTAssertNotEqual(retune(&s, at: 30, hadPicture: false), .giveUp)
        XCTAssertEqual(retune(&s, at: 61, hadPicture: false), .giveUp)
    }

    func testARecoveryStartsOver() {
        var s = RetuneSchedule()
        _ = retune(&s, at: 0)
        _ = retune(&s, at: 1)
        _ = retune(&s, at: 3)
        s.recovered()
        XCTAssertEqual(s, RetuneSchedule())
        XCTAssertEqual(retune(&s, at: 600), .after(0))
        XCTAssertEqual(s.troubleSince, t0 + 600)
    }
}
