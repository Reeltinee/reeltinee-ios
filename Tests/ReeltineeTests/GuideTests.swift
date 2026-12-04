import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// The guide's time maths (Guide.swift, as the web's guide.ts).
final class GuideTimeTests: XCTestCase {
    private func programme(_ start: String, _ stop: String, _ title: String = "P") -> Programme {
        Programme(start: utc(start), stop: utc(stop), title: title, subtitle: nil)
    }

    private func row(_ programmes: [Programme]) -> GuideRow {
        GuideRow(channel: Channel(ref: "ch-1", kind: "channel", title: "News", number: 4, image: nil, now: nil),
                 programmes: programmes)
    }

    func testFloorHalfHour() {
        XCTAssertEqual(GuideTime.floorHalfHour(utc("2026-11-24T18:44:59Z")), utc("2026-11-24T18:30:00Z"))
        XCTAssertEqual(GuideTime.floorHalfHour(utc("2026-11-24T18:30:00Z")), utc("2026-11-24T18:30:00Z"))
        XCTAssertEqual(GuideTime.floorHalfHour(utc("2026-11-24T18:29:59.999Z")), utc("2026-11-24T18:00:00Z"))
    }

    func testWindowStartsHalfAnHourBeforeAndLastsSevenHours() {
        let now = utc("2026-11-24T18:44:00Z")
        let w = GuideTime.window(at: now, now: now)
        XCTAssertEqual(w.start, utc("2026-11-24T18:00:00Z"))
        XCTAssertEqual(w.duration, 7 * 3600)
        // Later in the week, the same rule.
        let later = GuideTime.window(at: utc("2026-11-26T09:10:00Z"), now: now)
        XCTAssertEqual(later.start, utc("2026-11-26T08:30:00Z"))
    }

    func testWindowStaysWithinTheServersWeek() {
        let now = utc("2026-11-24T18:44:00Z")
        let early = GuideTime.window(at: .distantPast, now: now)
        XCTAssertEqual(early.start, utc("2026-11-17T19:00:00Z"), "a half hour inside 7 days back")
        XCTAssertGreaterThan(early.start, now - GuideTime.reach)
        let late = GuideTime.window(at: .distantFuture, now: now)
        XCTAssertEqual(late.start, utc("2026-12-01T11:00:00Z"))
        XCTAssertLessThanOrEqual(late.end, now + GuideTime.reach, "its end within 7 days ahead")
        // Every window is half-hour aligned.
        for t in stride(from: -8.0, through: 8.0, by: 0.37) {
            let w = GuideTime.window(at: now + t * 86400, now: now)
            XCTAssertEqual(w.start, GuideTime.floorHalfHour(w.start))
            XCTAssertGreaterThanOrEqual(w.start, early.start)
            XCTAssertLessThanOrEqual(w.start, late.start)
        }
    }

    func testBlocksAreClippedToTheWindowAndNeverOverlap() {
        let window = DateInterval(start: utc("2026-11-24T18:00:00Z"), end: utc("2026-11-25T01:00:00Z"))
        let r = row([
            programme("2026-11-24T16:00:00Z", "2026-11-24T17:00:00Z", "gone"), // before the window
            programme("2026-11-24T17:30:00Z", "2026-11-24T18:30:00Z", "clipped"), // over its start
            programme("2026-11-24T18:30:00Z", "2026-11-24T18:30:00Z", "empty"), // no length
            programme("2026-11-24T18:30:00Z", "2026-11-24T19:30:00Z", "a"),
            programme("2026-11-24T19:00:00Z", "2026-11-24T20:00:00Z", "overlaps a"),
            programme("2026-11-24T19:10:00Z", "2026-11-24T19:20:00Z", "inside a"),
            programme("2026-11-25T00:30:00Z", "2026-11-25T02:00:00Z", "over the end"),
            programme("2026-11-25T03:00:00Z", "2026-11-25T04:00:00Z", "after"),
        ])
        let blocks = r.blocks(in: window)
        XCTAssertEqual(blocks.map(\.programme.title), ["clipped", "a", "overlaps a", "over the end"])
        XCTAssertEqual(blocks.map(\.index), [0, 1, 2, 3])
        XCTAssertEqual(blocks[0].start, window.start)
        XCTAssertEqual(blocks[0].stop, utc("2026-11-24T18:30:00Z"))
        XCTAssertEqual(blocks[2].start, utc("2026-11-24T19:30:00Z"), "cut where the one before ends")
        XCTAssertEqual(blocks[3].stop, window.end)
        for (a, b) in zip(blocks, blocks.dropFirst()) {
            XCTAssertLessThanOrEqual(a.stop, b.start)
        }
        XCTAssertTrue(r.blocks(in: DateInterval(start: utc("2026-11-30T00:00:00Z"), duration: 3600)).isEmpty)
    }

    func testBlockAtCoversElseNearest() {
        let window = DateInterval(start: utc("2026-11-24T18:00:00Z"), duration: 7 * 3600)
        let blocks = row([
            programme("2026-11-24T18:00:00Z", "2026-11-24T19:00:00Z"),
            programme("2026-11-24T19:00:00Z", "2026-11-24T19:30:00Z"),
            // A gap from 19:30 to 21:00.
            programme("2026-11-24T21:00:00Z", "2026-11-24T22:00:00Z"),
        ]).blocks(in: window)
        XCTAssertEqual(GuideTime.blockAt(blocks, utc("2026-11-24T18:59:59Z")), 0)
        XCTAssertEqual(GuideTime.blockAt(blocks, utc("2026-11-24T19:00:00Z")), 1, "a program's start is its own")
        XCTAssertEqual(GuideTime.blockAt(blocks, utc("2026-11-24T19:40:00Z")), 1, "nearer the one before")
        XCTAssertEqual(GuideTime.blockAt(blocks, utc("2026-11-24T20:50:00Z")), 2, "nearer the one after")
        XCTAssertEqual(GuideTime.blockAt(blocks, utc("2026-11-24T17:00:00Z")), 0)
        XCTAssertEqual(GuideTime.blockAt(blocks, utc("2026-11-25T03:00:00Z")), 2)
        XCTAssertEqual(GuideTime.blockAt([], utc("2026-11-25T03:00:00Z")), 0)
    }

    func testAiringAndReplayable() {
        let p = programme("2026-11-24T18:00:00Z", "2026-11-24T19:00:00Z")
        let r = row([p, programme("2026-11-24T19:00:00Z", "2026-11-24T20:00:00Z", "next")])
        XCTAssertEqual(r.airing(at: utc("2026-11-24T18:00:00Z"))?.title, "P")
        XCTAssertEqual(r.airing(at: utc("2026-11-24T19:00:00Z"))?.title, "next", "a stop is the next one's start")
        XCTAssertNil(r.airing(at: utc("2026-11-24T20:00:00Z")))
        var archived = p
        archived.catchup = true
        XCTAssertFalse(archived.replayable(at: utc("2026-11-24T18:30:00Z")), "not while it airs")
        XCTAssertTrue(archived.replayable(at: utc("2026-11-24T19:00:00Z")))
        XCTAssertFalse(p.replayable(at: utc("2026-11-24T19:30:00Z")), "not in the archive")
    }

    /// The phone's now/next list: what's on and after,
    /// and when either changes.
    func testNowNextAndTheNextBoundary() {
        let r = row([programme("2026-11-24T18:00:00Z", "2026-11-24T19:00:00Z", "now"),
                     programme("2026-11-24T19:30:00Z", "2026-11-24T20:00:00Z", "later"),
                     programme("2026-11-24T20:00:00Z", "2026-11-24T21:00:00Z", "last")])
        let on = r.nowNext(at: utc("2026-11-24T18:20:00Z"))
        XCTAssertEqual(on.now?.title, "now")
        XCTAssertEqual(on.next?.title, "later", "after a gap, the next to start")
        XCTAssertEqual(r.boundary(after: utc("2026-11-24T18:20:00Z")), utc("2026-11-24T19:00:00Z"), "what's on ends")
        let gap = r.nowNext(at: utc("2026-11-24T19:10:00Z"))
        XCTAssertNil(gap.now)
        XCTAssertEqual(gap.next?.title, "later")
        XCTAssertEqual(r.boundary(after: utc("2026-11-24T19:10:00Z")), utc("2026-11-24T19:30:00Z"), "the next starts")
        let end = r.nowNext(at: utc("2026-11-24T20:30:00Z"))
        XCTAssertEqual(end.now?.title, "last")
        XCTAssertNil(end.next)
        XCTAssertNil(r.boundary(after: utc("2026-11-24T21:30:00Z")))
    }
}

/// The guide's model against a stub server: the rows' order, and the
/// Apple TV remote's cursor.
@MainActor
final class GuideModelTests: XCTestCase {
    private func guideJSON(hidden: [String] = [], favorites: [String] = []) -> (StubServer.Seen) -> StubServer.Reply {
        let start = GuideTime.floorHalfHour(Date()) - 3600
        func stamp(_ d: Date) -> String { d.formatted(.iso8601) }
        func programmes(_ name: String) -> String {
            (0..<8).map { i in
                let a = start + Double(i) * 3600
                return #"{"start":"\#(stamp(a))","stop":"\#(stamp(a + 3600))","title":"\#(name) \#(i)"}"#
            }.joined(separator: ",")
        }
        func row(_ ref: String) -> String {
            #"{"channel":{"ref":"\#(ref)","kind":"channel","title":"\#(ref)"},"programmes":[\#(programmes(ref))]}"#
        }
        let channels = ["a", "b", "c", "d"].map(row).joined(separator: ",")
        let favs = favorites.map { #"{"ref":"\#($0)","kind":"channel","title":"\#($0)"}"# }.joined(separator: ",")
        let hiddenList = hidden.map { #""\#($0)""# }.joined(separator: ",")
        return withRefresh { seen in
            switch seen.path {
            case "/api/v1/guide":
                return .json(#"{"from":"\#(stamp(start))","to":"\#(stamp(start + 7 * 3600))","channels":[\#(channels)]}"#)
            case "/api/v1/me/preferences":
                return .json(#"{"favorites_first":true,"hidden_channels":[\#(hiddenList)]}"#)
            case "/api/v1/home":
                return .json(#"{"rows":[{"id":"favorites","items":[\#(favs)]}]}"#)
            case "/api/v1/categories":
                return .json(#"{"categories":[]}"#)
            default:
                return .error(404, code: "not_found", message: "none")
            }
        }
    }

    private func loaded(_ model: GuideModel) async throws {
        await model.start()
        for _ in 0..<100 where model.rows.isEmpty || model.loading {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(model.rows.isEmpty, "the guide loaded")
    }

    func testHiddenLeftOutAndFavoritesFirst() async throws {
        StubServer.reset(guideJSON(hidden: ["b"], favorites: ["d"]))
        let model = GuideModel(client: StubServer.client().0, onSignedOut: {})
        try await loaded(model)
        XCTAssertEqual(model.rows.map(\.id), ["d", "a", "c"])
        XCTAssertNil(model.dvr, "a server without /dvr records nothing")
        XCTAssertFalse(model.canRecord)

        model.selectCategory(GuideModel.favoritesCategory)
        for _ in 0..<100 where model.loading || model.rows.count != 1 {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.rows.map(\.id), ["d"])
        XCTAssertEqual(model.categoryName, "Favorites")
        XCTAssertEqual(model.chipIndex(of: GuideModel.favoritesCategory), 1)
    }

    func testRemoteMovesKeepTheTime() async throws {
        StubServer.reset(guideJSON())
        let model = GuideModel(client: StubServer.client().0, onSignedOut: {})
        try await loaded(model)
        let airing = { (row: Int) in model.blocks(row)[model.cursor.block].programme.title }
        // The cursor starts on what's on now in the first row.
        XCTAssertEqual(model.cursorRow, 0)
        XCTAssertEqual(airing(0), "a 1")

        model.move(.down)
        XCTAssertEqual(model.cursorRow, 1)
        XCTAssertEqual(airing(1), "b 1", "down keeps the time")

        model.move(.right)
        XCTAssertEqual(airing(1), "b 2")
        model.move(.down)
        XCTAssertEqual(airing(2), "c 2", "the time moved with right")
        model.move(.left)
        XCTAssertEqual(airing(2), "c 1")

        model.move(.up)
        model.move(.up)
        XCTAssertEqual(model.cursorRow, 0)
        model.move(.up)
        XCTAssertEqual(model.area, .chips, "up off the first row is the chips")
        model.move(.down)
        XCTAssertEqual(model.area, .grid)
        XCTAssertEqual(model.cursorRow, 0, "back where it was left")

        model.goNow()
        XCTAssertEqual(airing(0), "a 1")
    }

    func testLeftIntoThePastScrollsTheView() async throws {
        StubServer.reset(guideJSON())
        let model = GuideModel(client: StubServer.client().0, onSignedOut: {})
        try await loaded(model)
        let halfHour = GuideTime.floorHalfHour(Date())
        XCTAssertEqual(model.viewStart, halfHour)
        XCTAssertTrue(model.following)
        // "a 0", an hour ago, is clipped to the window's start: left
        // reveals it, and the view stops following the clock.
        model.move(.left)
        XCTAssertEqual(model.blocks(0)[model.cursor.block].programme.title, "a 0")
        XCTAssertEqual(model.viewStart, halfHour - GuideTime.halfHour)
        XCTAssertFalse(model.following)
        XCTAssertTrue(model.cursor.inGrid)
        model.move(.right)
        XCTAssertEqual(model.blocks(0)[model.cursor.block].programme.title, "a 1")
        model.goNow()
        XCTAssertTrue(model.following)
        XCTAssertEqual(model.viewStart, halfHour)
    }

    /// VoiceOver's Later and Earlier move the view a screenful in half
    /// hours, and stop at the end of what the server serves.
    func testStepViewMovesAScreenfulAndStopsAtTheEdge() async throws {
        StubServer.reset(guideJSON())
        let model = GuideModel(client: StubServer.client().0, onSignedOut: {})
        try await loaded(model)
        let halfHour = GuideTime.floorHalfHour(Date())
        model.span = 2.4 * 3600
        XCTAssertTrue(model.stepView(later: true))
        XCTAssertEqual(model.viewStart, halfHour + 2 * 3600, "two hours: whole half hours of the 2.4 shown")
        XCTAssertFalse(model.following)
        XCTAssertTrue(model.stepView(later: false))
        XCTAssertEqual(model.viewStart, halfHour)
        model.span = 10 * 60
        XCTAssertTrue(model.stepView(later: true))
        XCTAssertEqual(model.viewStart, halfHour + GuideTime.halfHour, "at least half an hour")
        model.span = 3 * 3600
        var steps = 0
        while model.stepView(later: false) { steps += 1; if steps > 1000 { break } }
        XCTAssertLessThan(steps, 1000, "stops")
        XCTAssertEqual(model.viewStart, model.clampView(.distantPast), "at the start of what the server serves")
        XCTAssertFalse(model.stepView(later: false))
        model.goNow()
        XCTAssertEqual(model.viewStart, halfHour)
    }

    /// A cell too narrow for a readable title is left blank, not "Si…"
    /// (App Store screenshot review).
    func testANarrowCellShowsNoTitle() {
        let m = GuideMetrics.current
        XCTAssertFalse(m.showsTitle(width: m.titleSize * 2), "a short film's sliver")
        XCTAssertTrue(m.showsTitle(width: m.points(30 * 60)), "a half-hour program")
    }

    /// A title wraps only at a space: a word too long for the cell keeps the
    /// title to one line.
    func testATitleNeverBreaksMidWord() {
        let m = GuideMetrics.current
        let narrow = m.titleSize * 4 + 20
        XCTAssertEqual(m.titleLines("Caminandes", width: narrow, padding: 10), 1)
        XCTAssertEqual(m.titleLines("Big Buck", width: narrow, padding: 10), 2)
        XCTAssertEqual(m.titleLines("Caminandes", width: m.titleSize * 10, padding: 10), 2)
    }
}
