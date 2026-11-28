import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

final class FormatTests: XCTestCase {
    func testClock() {
        XCTAssertEqual(Format.clock(245), "4:05")
        XCTAssertEqual(Format.clock(3723), "1:02:03")
        XCTAssertEqual(Format.clock(59.9), "0:59")
        XCTAssertEqual(Format.clock(-3), "0:00")
        // The engine's time before it knows, and a live stream's length.
        XCTAssertEqual(Format.clock(.nan), "0:00")
        XCTAssertEqual(Format.clock(.infinity), "0:00")
        XCTAssertEqual(Format.clock(-.infinity), "0:00")
    }

    func testRuntime() {
        XCTAssertEqual(Format.runtime(6720), "1h 52m")
        XCTAssertEqual(Format.runtime(2700), "45m")
        XCTAssertEqual(Format.runtime(3600), "1h")
        XCTAssertEqual(Format.runtime(3570), "1h", "totals round up")
        XCTAssertEqual(Format.runtime(10), "1m")
        XCTAssertEqual(Format.runtime(6721), "1h 53m", "time left rounds up")
    }

    /// The web's span(): positions round down, "45s" under a minute.
    func testPosition() {
        XCTAssertEqual(Format.position(ms: 6_299_000), "1h 44m")
        XCTAssertEqual(Format.position(ms: 1_200_000), "20m")
        XCTAssertEqual(Format.position(ms: 7_200_000), "2h")
        XCTAssertEqual(Format.position(ms: 45_500), "45s")
        XCTAssertEqual(Format.position(ms: -5), "0s")
    }

    func testNumbers() {
        XCTAssertEqual(Format.number(4), "4")
        XCTAssertEqual(Format.number(4.1), "4.1")
        XCTAssertNil(Format.number(nil))
        // A source's odd channel number must not trap Int().
        XCTAssertEqual(Format.number(1e20), "1e+20")
        XCTAssertEqual(Format.number(.infinity), "inf")
        let odd = Channel(ref: "c", kind: "channel", title: "C", number: 1e19, image: nil, now: nil)
        XCTAssertNotNil(odd.numberText)
    }

    func testEpisodeAndRatings() {
        XCTAssertEqual(Format.episode(season: 2, number: 3, title: "Pilot"), "S2 · E3 · Pilot")
        XCTAssertEqual(Format.episode(season: nil, number: 3, title: ""), "E3")
        XCTAssertEqual(Format.episode(season: 1, number: nil, title: nil), "S1")
        XCTAssertEqual(Format.ratings(Ratings(imdb: 7.8, rtCritic: 92, rtAudience: 0, tmdb: 6.3)),
                       ["IMDb 7.8", "RT 92%", "TMDb 6.3"])
        XCTAssertEqual(Format.ratings(nil), [])
        XCTAssertFalse(Ratings(imdb: 0, rtCritic: 90).hasScore)
        XCTAssertEqual(Format.decade(1990), "1990s")
        XCTAssertEqual(Format.decade(0), "Older")
    }

    func testLiveName() {
        let c = Channel(ref: "c", kind: "channel", title: "CBS", number: 11, image: nil, now: nil)
        XCTAssertEqual(LiveFormat.name(c), "11 CBS")
        XCTAssertEqual(LiveFormat.name(Channel(ref: "c", kind: "channel", title: "CBS", number: nil, image: nil, now: nil)),
                       "CBS")
    }
}

final class ReleaseTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    func testReleaseDayParsing() {
        XCTAssertEqual(ReleaseDay("2026-12-12"), ReleaseDay(year: 2026, month: 12, day: 12))
        XCTAssertNil(ReleaseDay("2026-13-01"))
        XCTAssertNil(ReleaseDay("2026-1-01"))
        XCTAssertNil(ReleaseDay("2026-12-12T00:00:00Z"))
        XCTAssertNil(ReleaseDay(nil))
        XCTAssertNil(ReleaseDay("2026-02-30"), "no such day")
        XCTAssertNil(ReleaseDay("2026-04-31"))
        XCTAssertNil(ReleaseDay("2026-02-29"))
        XCTAssertNotNil(ReleaseDay("2028-02-29"), "a leap year")
        XCTAssertNil(ReleaseDay("2100-02-29"), "not a leap year")
        XCTAssertNotNil(ReleaseDay("2000-02-29"))
    }

    func testUnreleasedIsInTheViewersOwnDay() {
        // 11 PM in Chicago on the 24th is the 25th in UTC.
        let now = utc("2026-11-25T05:00:00Z")
        let cal = calendar
        XCTAssertTrue(Release.unreleased(released: "2026-11-25", year: 2026, now: now, calendar: cal))
        XCTAssertFalse(Release.unreleased(released: "2026-11-24", year: 2026, now: now, calendar: cal), "out today")
        XCTAssertTrue(Release.unreleased(released: nil, year: 2027, now: now, calendar: cal))
        XCTAssertFalse(Release.unreleased(released: nil, year: 2026, now: now, calendar: cal))
        XCTAssertFalse(Release.unreleased(released: nil, year: nil, now: now, calendar: cal))
    }

    func testComingLabel() {
        let now = utc("2026-11-24T18:00:00Z")
        let cal = calendar
        XCTAssertNil(Release.label(released: "2026-11-01", year: 2026, now: now, calendar: cal))
        XCTAssertEqual(Release.label(released: nil, year: 2028, now: now, calendar: cal), "2028")
        let thisYear = Release.label(released: "2026-12-12", year: 2026, now: now, calendar: cal)
        XCTAssertNotNil(thisYear)
        XCTAssertTrue(thisYear?.contains("12") == true)
        XCTAssertFalse(thisYear?.contains("2026") == true, "this year's says no year")
        XCTAssertTrue(Release.label(released: "2027-01-03", year: 2027, now: now, calendar: cal)?.contains("2027") == true)
    }
}

final class LibraryModelTests: XCTestCase {
    func testWatchedFraction() {
        var item = LibraryItem(ref: "m", kind: "movie", title: "M")
        XCTAssertNil(item.watched)
        item.positionMs = 1_800_000
        item.durationMs = 6_000_000
        XCTAssertEqual(item.watched ?? 0, 0.3, accuracy: 0.0001)
        item.positionMs = 9_000_000
        XCTAssertEqual(item.watched, 1, "never past the end")
        item.durationMs = 0
        XCTAssertNil(item.watched)
    }

    func testPlayableAndFilters() {
        let film = LibraryItem(ref: "m", kind: "movie", title: "M")
        let episode = LibraryItem(ref: "e", kind: "episode", title: "E")
        let show = LibraryItem(ref: "s", kind: "series", title: "S")
        let channel = LibraryItem(ref: "c", kind: "channel", title: "C")
        XCTAssertTrue(film.playable)
        XCTAssertTrue(episode.playable)
        XCTAssertFalse(show.playable)
        XCTAssertTrue(LibraryFilter.series.fits(episode), "an episode counts as series")
        XCTAssertFalse(LibraryFilter.movies.fits(episode))
        XCTAssertFalse(LibraryFilter.all.fits(channel))
        XCTAssertEqual(LibraryFilter.series.kind, .series)
        XCTAssertNil(LibraryFilter.favorites.kind)
    }

    func testTitleQueryNames() {
        XCTAssertEqual(TitleQuery(kind: .movie).title, "Movies")
        XCTAssertEqual(TitleQuery(kind: .movie, genre: "Comedy", decade: 1990, unwatched: true).title,
                       "Unwatched 1990s Comedy movies")
        XCTAssertEqual(TitleQuery(kind: .series, decade: 0).of(.movie).title, "Older movies")
    }

    func testGenreMerge() {
        let merged = Genre.merge([Genre(name: "Drama", items: 3), Genre(name: "Action", items: 2)],
                                 [Genre(name: "Drama", items: 4), Genre(name: "Comedy", items: 2)])
        XCTAssertEqual(merged.map(\.name), ["Drama", "Action", "Comedy"], "most first, then by name")
        XCTAssertEqual(merged.first?.items, 7)
    }

    func testCollectionLine() {
        XCTAssertEqual(LibraryCollection(ref: "c", name: "C", count: 12, ownedCount: 9).line, "12 films · 9 owned")
        XCTAssertEqual(LibraryCollection(ref: "c", name: "C", count: 1).line, "1 film")
    }

    func testLowDataCapsTheProfile() {
        let capped = DeviceProfile.aether.lowData
        XCTAssertEqual(capped.maxHeight, 720)
        XCTAssertEqual(capped.maxBitrate, 4_000_000)
        var tall = DeviceProfile.aether
        tall.maxHeight = 480
        tall.maxBitrate = 10_000_000
        XCTAssertEqual(tall.lowData.maxHeight, 480, "a lower cap stays")
        XCTAssertEqual(tall.lowData.maxBitrate, 4_000_000)
        XCTAssertNil(DeviceProfile.aether.maxHeight, "the full profile has no cap")
    }

    func testTicketDecodes() throws {
        let json = #"""
        {"id":"t1","method":"hls","url":"/p/t1.m3u8","live":false,"start_offset_ms":30000,"duration_ms":6000000,
         "start_ms":61000,"streamed":true,"streamed_preferred":true,
         "segments":[{"type":"intro","start_ms":0,"end_ms":45000},{"type":"credits","start_ms":5800000,"end_ms":6000000}],
         "versions":[{"id":"v1","label":"1080p"},{"id":"s1","label":"Streamed · 4K","selected":true,"streamed":true}],
         "something_new":{"the server adds":"fields freely"}}
        """#
        let t = try ReeltineeClient.decoder.decode(Ticket.self, from: Data(json.utf8))
        XCTAssertEqual(t.startOffsetMs, 30_000)
        XCTAssertEqual(t.startMs, 61_000)
        XCTAssertEqual(t.streamedPreferred, true)
        XCTAssertEqual(t.segments?.first?.skipLabel, "Skip Intro")
        XCTAssertEqual(t.versions?.first { $0.selected == true }?.id, "s1")
        XCTAssertNil(t.rawUrl)
    }

    func testDetailDecodes() throws {
        let json = #"""
        {"ref":"m1","kind":"movie","title":"M","year":2024,"ratings":{"imdb":7.8,"rt_critic":92},
         "local_trailers":[{"ref":"t1","duration_seconds":120}],"runtime_seconds":6420,"resume_seconds":0,
         "source":{"name":"Jellyfin"},"released":"2026-12-12"}
        """#
        let d = try ReeltineeClient.decoder.decode(ItemDetail.self, from: Data(json.utf8))
        XCTAssertEqual(d.ratings?.rtCritic, 92)
        XCTAssertEqual(d.localTrailers?.first?.durationSeconds, 120)
        XCTAssertEqual(d.source?.name, "Jellyfin")
    }

    func testRecordingLabels() {
        XCTAssertEqual(ProgrammeRecording(state: "series").label, "Series recording")
        XCTAssertEqual(ProgrammeRecording(state: "stopped").label, "Recorded (stopped early)")
        XCTAssertEqual(ProgrammeRecording(state: "new-state").label, "Recording")
    }
}

/// The app has no built-in server: what the first run's address field
/// accepts.
final class ServerAddressTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(AppModel.normalize("reeltinee.example.com"), "https://reeltinee.example.com")
        XCTAssertEqual(AppModel.normalize("  https://reeltinee.example.com/ "), "https://reeltinee.example.com")
        XCTAssertEqual(AppModel.normalize("http://192.168.1.20:8080"), "http://192.168.1.20:8080")
        XCTAssertEqual(AppModel.normalize("Reeltinee.Example.com/tv"), "https://Reeltinee.Example.com/tv")
        XCTAssertNil(AppModel.normalize(""))
        XCTAssertNil(AppModel.normalize("   "))
        XCTAssertNil(AppModel.normalize("ftp://reeltinee.example.com"))
        XCTAssertNil(AppModel.normalize("https://"))
    }
}

/// Guide categories show their own names, never the channel list's.
final class CategoryLabelTests: XCTestCase {
    func testLabels() {
        let a = Category(id: "1", name: "News", source: .init(id: "s1", name: "Provider One"))
        let b = Category(id: "2", name: "Sports", source: .init(id: "s1", name: "Provider One"))
        let c = Category(id: "3", name: "News", source: .init(id: "s2", name: "Provider Two"))
        let all = [a, b, c]
        XCTAssertEqual(all.map { GuideModel.label($0, in: all) }, ["News", "Sports", "News 2"])
    }
}
