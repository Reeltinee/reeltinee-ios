import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// Home's rows, as the owner picked them on 2026-12-01 ("A +
/// favourites, top rated"; labels in American English):
/// Continue Watching, Unfinished series then Start a series, Your channels,
/// Favorites, Top rated you haven't seen, New films, New episodes. Never
/// "Because you watched" (2026-11-29). The web's tests are
/// web/src/pages/Home.test.tsx and web/src/lib/home.test.ts.
final class HomeRowsTests: XCTestCase {
    private func home(_ rows: [[String: Any]]) throws -> LibraryHome {
        let data = try JSONSerialization.data(withJSONObject: ["rows": rows])
        return try ReeltineeClient.decoder.decode(LibraryHome.self, from: data)
    }

    private func row(_ id: String, _ items: [[String: Any]]) -> [String: Any] {
        ["id": id, "title": id, "items": items]
    }

    private func channel(_ ref: String) -> [String: Any] { ["ref": ref, "kind": "channel", "title": ref] }
    private func film(_ ref: String) -> [String: Any] { ["ref": ref, "kind": "movie", "title": ref] }
    private func show(_ ref: String, rating: Double? = nil) -> [String: Any] {
        var out: [String: Any] = ["ref": ref, "kind": "series", "title": ref]
        if let rating { out["rating"] = rating }
        return out
    }

    /// Your channels: favorites first, then the channels watched most
    /// (recent_channels), then the most watched (on_now), once each.
    func testYourChannelsFallBackToWatchedMostThenMostWatched() throws {
        let h = try home([
            row("favorites", [channel("f1"), film("m1")]),
            row("recent_channels", [channel("r1"), channel("f1")]),
            row("on_now", [channel("f1"), channel("p1"), channel("r1")]),
        ])
        let refs = HomeRows.yourChannelCandidates(h)
        var seen = Set<String>()
        XCTAssertEqual(refs.filter { seen.insert($0).inserted }, ["f1", "r1", "p1"])
        // No favorites: still filled.
        let none = try home([row("favorites", []), row("on_now", [channel("p1")])])
        XCTAssertEqual(HomeRows.yourChannelCandidates(none), ["p1"])
    }

    /// Unfinished series: the next episodes, then Start a series, less a
    /// series already unfinished; never empty while there are series.
    func testUnfinishedSeriesThenStartASeries() throws {
        let next: [String: Any] = ["ref": "e2", "kind": "episode", "title": "Two", "series": "s1", "series_title": "One"]
        let h = try home([
            row("up_next", [next]),
            row("start_series", [show("s1", rating: 9.1), show("s2", rating: 8.5), show("s3")]),
        ])
        XCTAssertEqual(HomeRows.unfinishedSeries(h).map(\.ref), ["e2"])
        XCTAssertEqual(HomeRows.startSeries(h).map(\.ref), ["s2", "s3"])
        let fresh = try home([row("up_next", []), row("start_series", [show("s2", rating: 8.5)])])
        XCTAssertTrue(HomeRows.unfinishedSeries(fresh).isEmpty)
        XCTAssertEqual(HomeRows.startSeries(fresh).map(\.ref), ["s2"], "the row isn't empty")
    }

    /// A Start a series card says "Start S1 E1 · ★ x.x".
    func testStartLine() throws {
        let h = try home([row("start_series", [show("a", rating: 8.5), show("b", rating: 9), show("c")])])
        XCTAssertEqual(HomeRows.startSeries(h).map(HomeRows.startLine),
                       ["Start S1 E1 · ★ 8.5", "Start S1 E1 · ★ 9.0", "Start S1 E1"])
    }

    /// Favorites are the favorites row's films and shows; its channels lead Your channels.
    func testFavoritesAreTitlesOnly() throws {
        let h = try home([row("favorites", [channel("c1"), film("m1"), show("s1")])])
        XCTAssertEqual(HomeRows.titles(h, "favorites")?.map(\.ref), ["m1", "s1"])
    }

    /// Top rated you haven't seen: top_rated, less anything in Continue Watching.
    func testTopRatedUnseen() throws {
        let h = try home([row("continue_watching", [film("m1")]), row("top_rated", [film("m1"), film("m2")])])
        XCTAssertEqual(HomeRows.topRatedUnseen(h).map(\.ref), ["m2"])
    }

    /// New films and New episodes come from new_films and new_series; an
    /// older server's recently_added is split by kind.
    func testNewFilmsAndNewEpisodes() throws {
        let old = try home([row("recently_added", [film("m1"), show("s1"), film("m2")])])
        XCTAssertEqual(HomeRows.newTitles(old).films.map(\.ref), ["m1", "m2"])
        XCTAssertEqual(HomeRows.newTitles(old).series.map(\.ref), ["s1"])
        let new = try home([row("recently_added", [film("m1")]), row("new_films", [film("m9")]), row("new_series", [show("s9")])])
        XCTAssertEqual(HomeRows.newTitles(new).films.map(\.ref), ["m9"])
        XCTAssertEqual(HomeRows.newTitles(new).series.map(\.ref), ["s9"])
    }
}
