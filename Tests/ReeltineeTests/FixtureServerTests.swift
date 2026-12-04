import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// The UI tests' canned server (Shared/UITestServer.swift) answers in the
/// shapes the app reads: a fixture that drifts from the models fails here,
/// not as a blank screen in a UI test.
final class FixtureServerTests: XCTestCase {
    private func client(signedIn: Bool = true) -> ReeltineeClient {
        ReeltineeClient(base: URL(string: UITestMode.server)!, tokens: .memory(signedIn ? "fixture-refresh" : nil),
                    protocolClasses: [FixtureServer.self])
    }

    func testTheHostAppRunsAgainstTheFixtures() {
        XCTAssertTrue(UITestMode.active, "the unit tests' host app never talks to a real server")
    }

    func testPairing() async throws {
        let c = client(signedIn: false)
        let start = try await c.pairStart(deviceName: "Test", deviceKind: "iphone")
        XCTAssertEqual(start.code, FixtureServer.Names.pairCode)
        // Pending until the second poll; a poll before this test's may have counted.
        var me: Me?
        for _ in 0..<3 where me == nil {
            me = try await c.pairPoll(secret: start.deviceSecret)
        }
        XCTAssertEqual(me?.shownName, FixtureServer.Names.user)
        XCTAssertTrue(c.hasRefreshToken)
    }

    func testHomeAndGuide() async throws {
        let c = client()
        let home = try await c.libraryHome()
        XCTAssertEqual(home.rows.map(\.id), ["favorites", "on_now", "continue_watching", "recently_added",
                                              "top_rated", "start_series", "new_films", "new_series"])
        let favorites = try await c.favoriteRefs()
        // Favorites holds a channel and, since the fuller Home, a series.
        XCTAssertEqual(favorites, ["ch-news", "s-harbour"])
        let now = Date()
        let w = GuideTime.window(at: now, now: now)
        let page = try await c.guide(from: w.start, to: w.end, category: nil, cursor: nil)
        XCTAssertEqual(page.channels.map(\.channel.title),
                       [FixtureServer.Names.news, FixtureServer.Names.sports, FixtureServer.Names.classics])
        XCTAssertEqual(page.channels.first?.airing(at: now)?.title, FixtureServer.Names.newsNow)
        XCTAssertEqual(page.channels.first?.recordable, true)
        let news = try await c.guide(from: w.start, to: w.end, category: "news", cursor: nil)
        XCTAssertEqual(news.channels.count, 1)
        let nowNext = try await c.nowNext("ch-sports")
        XCTAssertEqual(nowNext.now?.title, FixtureServer.Names.sportsNow)
        let categories = try await c.channelCategories()
        XCTAssertEqual(categories.map(\.name), ["News"])
        let dvr = try await c.dvr()
        XCTAssertEqual(dvr.canRecord, true)
        let prefs = try await c.preferences()
        XCTAssertEqual(prefs.favoritesFirst, true)
    }

    func testLibrary() async throws {
        let c = client()
        let landing = try await c.landing(nil)
        XCTAssertFalse(landing.isEmpty)
        let genres = try await c.genres(.movie)
        XCTAssertEqual(genres.map(\.name), [FixtureServer.Names.genre])
        let films = try await c.titles(.movie, sort: "added", cursor: nil)
        XCTAssertEqual(films.items.map(\.title), [FixtureServer.Names.film])
        let shows = try await c.titles(.series, sort: "added", cursor: nil)
        XCTAssertEqual(shows.items.map(\.title), [FixtureServer.Names.series])
        let film = try await c.item("m-long-light")
        XCTAssertEqual(Format.ratings(film.ratings), ["IMDb 7.8", "RT 92%"])
        let similar = try await c.similar("m-long-light")
        XCTAssertEqual(similar.map(\.title), [FixtureServer.Names.series])
        let seasons = try await c.seasons("s-harbour")
        let episodes = try await c.episodes("s-harbour", season: seasons[0].ref)
        XCTAssertEqual(episodes.map(\.title), [FixtureServer.Names.episode])
        let next = try await c.nextEpisode("e-pilot")
        XCTAssertNil(next.item)
        let found = try await c.search("long")
        XCTAssertEqual(found.items.map(\.title), [FixtureServer.Names.film])
        XCTAssertFalse(found.incomplete)
        let recordings = try await c.recordings(state: "finished")
        XCTAssertTrue(recordings.isEmpty)
        let rules = try await c.recordingSeries()
        XCTAssertTrue(rules.isEmpty)
    }

    func testPlaybackIsRefused() async {
        await assertThrows(try await client().playItem("m-long-light", startMs: 0)) { error in
            guard case ClientError.server(415, "unplayable", _) = error else { return XCTFail("got \(error)") }
        }
    }
}
