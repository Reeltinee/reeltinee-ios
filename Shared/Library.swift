import SwiftUI

// The library: Reeltinee's films and series (server/internal/api/library.go,
// state.go), as the web app's Watch, Library and Detail pages show them.

// MARK: - API

enum LibraryKind: String, Hashable {
    case movie
    case series

    /// The list endpoint: /api/v1/movies or /api/v1/series.
    var path: String { self == .movie ? "movies" : "series" }
    var title: String { self == .movie ? "Movies" : "Series" }
}

/// An item in a list, a search or a home row. Home rows add the position
/// and length of what's being watched (continue_watching).
struct LibraryItem: Decodable, Identifiable, Hashable {
    let ref: String
    let kind: String
    let title: String
    var year: Int?
    /// The episode's number within its season, or the season's number.
    var number: Double?
    var image: String?
    var rating: Double?
    var ratings: Ratings?
    var genres: [String]?
    var parent: String?
    var positionMs: Int64?
    var durationMs: Int64?
    /// Home items and More like this (GET /items/{ref}/similar): from a
    /// media library the server holds (Jellyfin, Emby, Plex), not a stream
    /// (a live or online service). Older servers leave it out.
    var owned: Bool?
    /// The day it comes out, "YYYY-MM-DD"; absent
    /// when unknown. See `releaseDay` and `comingLabel`.
    var released: String?
    /// up_next: the episode's series ref and title, and its season's number.
    var series: String?
    var seriesTitle: String?
    var season: Double?

    var id: String { ref }

    /// How far through it is, 0...1, when a home row says.
    var watched: Double? {
        guard let p = positionMs, let d = durationMs, d > 0, p > 0 else { return nil }
        return min(Double(p) / Double(d), 1)
    }

    /// Films, episodes and recordings play; series and seasons open.
    var playable: Bool { kind == "movie" || kind == "episode" || kind == "recording" }
}

/// GET /items/{ref}: the full description. Episodes have no watched state
/// in lists, so their own details are where it comes from.
struct ItemDetail: Decodable {
    let ref: String
    let kind: String
    let title: String
    var year: Int?
    var number: Double?
    var image: String?
    var backdrop: String?
    var rating: Double?
    var ratings: Ratings?
    var genres: [String]?
    var parent: String?
    /// The trailer on YouTube, a watch URL.
    var trailer: String?
    /// Trailer files the source holds, played like items.
    var localTrailers: [LocalTrailer]?
    var overview: String?
    var directors: [String]?
    var cast: [String]?
    var runtimeSeconds: Int64?
    var resumeSeconds: Int64?
    var played: Bool?
    var favorite: Bool?
    var partial: Bool?
    var source: SourceBrief?
    /// The day it comes out, "YYYY-MM-DD"; absent when unknown.
    var released: String?
}

/// Review sites' scores, each absent when unknown: IMDb and TMDb out of
/// 10, the Rotten Tomatoes critic and audience scores in percent.
struct Ratings: Decodable, Hashable {
    var imdb: Double?
    var rtCritic: Int?
    var rtAudience: Int?
    var tmdb: Double?

    /// IMDb's or TMDb's score stands in for the source's own star rating.
    var hasScore: Bool { (imdb ?? 0) > 0 || (tmdb ?? 0) > 0 }
}

/// A trailer file the item's source holds (the detail's local_trailers).
struct LocalTrailer: Decodable, Hashable {
    let ref: String
    var title: String?
    var durationSeconds: Int64?
}

/// Which source a title comes from ("Jellyfin").
struct SourceBrief: Decodable, Hashable {
    var id: String?
    var name: String?
    var kind: String?
}

/// A page of /movies or /series (next is the cursor), or the items of
/// /search, /seasons and /episodes (no next).
struct ItemPage: Decodable {
    let items: [LibraryItem]
    var next: String?
    /// /search: a source hadn't answered in time; asking
    /// again a few seconds later brings its results. Absent: complete.
    var incomplete: Bool?
}

/// A search's answer: the films and series, and whether a slow source may
/// still add to them.
struct SearchResult: Equatable {
    var items: [LibraryItem]
    var incomplete = false
}

/// Search's wait for slow sources: while the server
/// says its answer is incomplete, ask again up to `retries` times, `delay`
/// apart, adding what comes back after what's shown, so nothing already on
/// screen moves.
enum SearchRetry {
    static let retries = 3
    static let delay: Duration = .seconds(3)

    /// The results shown, then the new ones in the server's order; an item
    /// already shown keeps its place.
    static func merge(_ shown: [LibraryItem], _ fresh: [LibraryItem]) -> [LibraryItem] {
        var seen = Set(shown.map(\.ref))
        var out = shown
        for item in fresh where seen.insert(item.ref).inserted {
            out.append(item)
        }
        return out
    }

    /// Runs one search with its retries. `update` gets the results so far and
    /// whether to say "Still searching…"; the first answer's error is
    /// thrown, a retry's is let go (the next retry, or the last results,
    /// stand).
    @MainActor
    static func run(fetch: () async throws -> SearchResult,
                    sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                    update: (_ items: [LibraryItem], _ stillSearching: Bool) -> Void) async throws {
        let first = try await fetch()
        var items = first.items
        var incomplete = first.incomplete
        update(items, incomplete)
        var tries = 0
        while incomplete && tries < retries {
            try await sleep(delay)
            tries += 1
            if let again = try? await fetch() {
                items = merge(items, again.items)
                incomplete = again.incomplete
            }
            update(items, incomplete && tries < retries)
        }
    }
}

struct LibraryHome: Decodable {
    struct Row: Decodable {
        let id: String
        let title: String
        let items: [LibraryItem]
        /// A "Because you watched" row's film or series.
        var because: LibraryItem?
    }
    let rows: [Row]
}

/// GET /genres?kind=: a genre and how many titles have it.
struct Genre: Decodable, Hashable {
    let name: String
    var items: Int?

    /// Films' and series' genres as one list, most titles first: a genre
    /// both kinds have counts the titles of both (the web's mergeGenres).
    static func merge(_ lists: [Genre]...) -> [Genre] {
        var by: [String: Int] = [:]
        for list in lists { for g in list { by[g.name, default: 0] += g.items ?? 0 } }
        return by.map { Genre(name: $0.key, items: $0.value) }
            .sorted { ($0.items ?? 0, $1.name) > ($1.items ?? 0, $0.name) }
    }
}

struct GenreList: Decodable {
    var genres: [Genre]?
}

/// GET /library/landing?kind=: what the viewer has, by genre, decade and
/// collection, with how many favorites. No recommendations.
struct LibraryLanding: Decodable {
    var genres: [LandingGenre]?
    var decades: [LandingDecade]?
    var collections: [LibraryCollection]?
    var favoritesCount: Int?
    /// Titles yet to come out (coming_soon), to favorite ahead of time;
    /// absent when there are none.
    var comingSoon: LibraryHome.Row?

    /// Nothing in it at all.
    var isEmpty: Bool {
        (genres ?? []).isEmpty && (decades ?? []).isEmpty && (collections ?? []).isEmpty
            && (comingSoon?.items ?? []).isEmpty
    }
}

/// A genre on the landing page, with the poster of its best-rated title.
struct LandingGenre: Decodable, Hashable, Identifiable {
    let name: String
    var count: Int?
    var image: String?

    var id: String { name }
}

/// A decade on the landing page: its first year (1990), or 0 for every
/// title before 1970 ("Older"), which is the lists' decade parameter.
struct LandingDecade: Decodable, Hashable, Identifiable {
    let decade: Int
    var label: String?
    var count: Int?

    var id: Int { decade }
    var title: String { label ?? Format.decade(decade) }
}

/// A collection (a Jellyfin or Emby BoxSet): how many titles in it the
/// viewer sees, how many of those the server holds files for, its own
/// poster and its first three titles' posters.
struct LibraryCollection: Decodable, Hashable, Identifiable {
    let ref: String
    let name: String
    var count: Int?
    var ownedCount: Int?
    var image: String?
    var images: [String]?
    var source: SourceBrief?

    var id: String { ref }

    /// "12 films · 9 owned".
    var line: String {
        let n = count ?? 0
        var parts = [n == 1 ? "1 film" : "\(n) films"]
        if let owned = ownedCount { parts.append("\(owned) owned") }
        return parts.joined(separator: " · ")
    }
}

/// GET /collections/{ref}: the collection and its titles, in the source's order.
struct CollectionDetail: Decodable {
    let ref: String
    let name: String
    var count: Int?
    var ownedCount: Int?
    var image: String?
    var images: [String]?
    var source: SourceBrief?
    var items: [LibraryItem]?

    var summary: LibraryCollection {
        LibraryCollection(ref: ref, name: name, count: count, ownedCount: ownedCount, image: image,
                          images: images, source: source)
    }
}

/// GET /items/{ref}/next: absent item after the last episode.
struct NextEpisode: Decodable {
    var item: LibraryItem?
    var season: Double?
}

struct ItemPlayRequest: Encodable {
    let item: String
    let startMs: Int64
    /// The length of the copy startMs was measured in: the duration_ms of
    /// the ticket the position is carried from (another version, a
    /// fallback, a retry). The server scales startMs to the new copy's
    /// length when the two differ by more than 1%, and the ticket's
    /// start_ms says where it starts. Left out on a play's
    /// first ticket and for a start at 0.
    var startDurationMs: Int64?
    var profile = DeviceProfile.aether
    /// A trailer file: Reeltinee keeps no watch state for it (left out when nil).
    var trailer: Bool?
    /// A version from the ticket's versions: the viewer's pick, or the
    /// streamed copy the player fell back on.
    var version: String?
    /// With version: the player chose it, not the viewer.
    var versionAuto: Bool?
    /// With a streamed copy's version and versionAuto: asked for because
    /// the owned copy failed after its retries.
    var streamedFallback: Bool?
    /// Converted, even what the profile says the device plays as it is.
    var convert: Bool?
    /// The tallest picture to ask for: with low data mode, its cap.
    var maxHeight: Int?
    /// Low data mode: the server holds the play to its cap
    /// whatever the profile says, and prefers a streamed copy within it
    /// to converting the owned one.
    var lowData: Bool?
    /// The owned copy, never a streamed one the server would prefer: asked
    /// for after a preferred streamed copy failed here.
    var owned: Bool?
}

struct StopRequest: Encodable {
    let positionMs: Int64
}

/// What the app tells Reeltinee it plays. AetherEngine demuxes and decodes
/// with FFmpeg, so most files play as they are (a direct ticket: the file
/// itself, read with Range, seeking on the device); Reeltinee converts only
/// what's left out. Dolby Vision without an HDR10 base stays out: Reeltinee
/// would tone-map it rather than send a stream the panel shows in the
/// wrong colors (as the web's deviceProfile.ts reasons).
struct DeviceProfile: Encodable {
    struct Video: Encodable {
        let codec: String
        var maxBitDepth: Int?
        var hdr: [String]?
    }
    struct Audio: Encodable {
        let codec: String
        var maxChannels: Int?
    }

    let name: String
    let containers: [String]
    let video: [Video]
    let audio: [Audio]
    var hls = true
    var fmp4 = true
    /// The tallest picture and the highest bitrate (bits a second) the
    /// device asks for; none when nil.
    var maxHeight: Int?
    var maxBitrate: Int64?

    /// This profile held to low data mode's cap (LowDataCap).
    var lowData: DeviceProfile {
        var p = self
        p.maxHeight = min(maxHeight.flatMap { $0 > 0 ? $0 : nil } ?? LowDataCap.height, LowDataCap.height)
        p.maxBitrate = min(maxBitrate.flatMap { $0 > 0 ? $0 : nil } ?? LowDataCap.bitrate, LowDataCap.bitrate)
        return p
    }

    static let aether = DeviceProfile(
        name: "reeltinee-ios (aether)",
        containers: ["mp4", "mov", "mkv", "webm", "ts", "hls"],
        video: [
            Video(codec: "h264", maxBitDepth: 10),
            Video(codec: "hevc", maxBitDepth: 10, hdr: ["hdr10", "hlg"]),
            Video(codec: "av1", maxBitDepth: 10, hdr: ["hdr10", "hlg"]),
            Video(codec: "vp9", maxBitDepth: 10),
            Video(codec: "vp8"),
            Video(codec: "mpeg2video"),
            Video(codec: "mpeg4"),
            Video(codec: "vc1"),
        ],
        audio: ["aac", "ac3", "eac3", "mp3", "flac", "alac", "opus", "vorbis", "dts", "truehd"]
            .map { Audio(codec: $0, maxChannels: 8) }
    )
}

// MARK: - Release dates

/// A calendar day as the server writes it ("2026-12-12": an item's
/// released), in no time zone: it is compared with the viewer's own today.
struct ReleaseDay: Hashable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    /// nil for anything but YYYY-MM-DD.
    init?(_ text: String?) {
        guard let text else { return nil }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...Self.days(year: y, month: m)).contains(d) else { return nil }
        year = y
        month = m
        day = d
    }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in the calendar (the viewer's own by default).
    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 0, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// The days in a month of the Gregorian calendar: "2026-02-30" is no day.
    static func days(year: Int, month: Int) -> Int {
        switch month {
        case 2: return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    static func < (a: ReleaseDay, b: ReleaseDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// Noon of the day in the calendar, for formatting.
    func date(calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }
}

/// Titles yet to come out, as the web's comingLabel (web/src/lib/format.ts).
enum Release {
    /// Not out yet: its released day is after today, or with no day, its
    /// year is after this one.
    static func unreleased(released: String?, year: Int?, now: Date = Date(),
                           calendar: Calendar = .current) -> Bool {
        if let day = ReleaseDay(released) { return day > ReleaseDay(now, calendar: calendar) }
        guard let year else { return false }
        return year > calendar.component(.year, from: now)
    }

    /// When a title yet to come out does: "Dec 12" this year, "Jan 3, 2027"
    /// in another; with no day, the year alone ("2028"). nil for a title
    /// that is out (released today or before) or not known to be coming.
    static func label(released: String?, year: Int?, now: Date = Date(),
                      calendar: Calendar = .current) -> String? {
        guard unreleased(released: released, year: year, now: now, calendar: calendar) else { return nil }
        guard let day = ReleaseDay(released) else { return year.map { String($0) } }
        guard let date = day.date(calendar: calendar) else { return String(day.year) }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if day.year != calendar.component(.year, from: now) { style = style.year() }
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

extension LibraryItem {
    /// Not out yet (Release.unreleased).
    var unreleased: Bool { Release.unreleased(released: released, year: year) }
    /// "Dec 12", "Jan 3, 2027" or "2028" for a title yet to come out; nil when it's out.
    var comingLabel: String? { Release.label(released: released, year: year) }
}

extension ItemDetail {
    var unreleased: Bool { Release.unreleased(released: released, year: year) }
    var comingLabel: String? { Release.label(released: released, year: year) }
}

// MARK: - Formatting

enum Format {
    /// 1:02:03 or 4:05; 0:00 for a time the engine doesn't know yet (NaN,
    /// or an endless stream's infinite length), which Int() would trap on.
    /// Seconds as whole milliseconds; 0 for a time the engine doesn't know
    /// yet (NaN, infinite), which Int64() would trap on.
    static func ms(_ seconds: Double) -> Int64 {
        seconds.isFinite ? Int64(min(max(seconds, -1e12), 1e12) * 1000) : 0
    }

    static func clock(_ seconds: Double) -> String {
        let s = seconds.isFinite ? Int(min(max(seconds, 0), 1e9)) : 0
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// A length the way Reeltinee's web writes it everywhere (web
    /// src/lib/format.ts span): "1h 45m", "20m", "2h" (whole hours drop
    /// the minutes), "45s" under a minute. Positions (`up` false) round
    /// down; totals and time left (`up` true) round up, to 1m at least.
    /// Clocks are for the player's scrubber only.
    static func span(_ seconds: Int64, up: Bool) -> String {
        let s = max(seconds, 0)
        if !up && s < 60 { return "\(s)s" }
        let minutes = up ? max(Int((s + 59) / 60), 1) : Int(s / 60)
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// A title's or recording's length, or the time left: "1h 52m", "45m".
    static func runtime(_ seconds: Int64) -> String { span(seconds, up: true) }

    /// A resume point in milliseconds: "1h 45m", "20m", "45s".
    static func position(ms: Int64) -> String { span(ms / 1000, up: false) }

    /// "4", or "4.1"; a whole number too large for Int as it is, never a trap.
    static func number(_ n: Double?) -> String? {
        guard let n else { return nil }
        return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
    }

    /// Text labels for review scores, as the web's: "IMDb 7.8", "RT 92%".
    static func ratings(_ r: Ratings?) -> [String] {
        guard let r else { return [] }
        var out: [String] = []
        if let v = r.imdb, v > 0 { out.append("IMDb " + String(format: "%.1f", v)) }
        if let v = r.rtCritic, v > 0 { out.append("RT \(v)%") }
        if let v = r.rtAudience, v > 0 { out.append("Audience \(v)%") }
        if let v = r.tmdb, v > 0 { out.append("TMDb " + String(format: "%.1f", v)) }
        return out
    }

    /// "1990s", or "Older" for decade 0 (every title before 1970).
    static func decade(_ d: Int) -> String { d <= 0 ? "Older" : "\(d)s" }

    /// "S2 · E3 · Title", leaving out what isn't known.
    static func episode(season: Double?, number: Double?, title: String?) -> String {
        [Self.number(season).map { "S\($0)" }, Self.number(number).map { "E\($0)" }, title]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Models

/// The kind picker and the Favorites chip under the hero.
enum LibraryFilter: String, CaseIterable, Hashable {
    case all
    case movies
    case series
    case favorites

    var label: String {
        switch self {
        case .all: return "All"
        case .movies: return "Movies"
        case .series: return "Shows"
        case .favorites: return "Favorites"
        }
    }

    var kind: LibraryKind? {
        switch self {
        case .movies: return .movie
        case .series: return .series
        default: return nil
        }
    }

    /// Whether a home row's item belongs under the chip: an episode counts as series.
    func fits(_ item: LibraryItem) -> Bool {
        switch self {
        case .movies: return item.kind == "movie"
        case .series: return item.kind == "series" || item.kind == "episode"
        default: return item.kind != "channel"
        }
    }
}

/// A list of films or series: a kind, a sort, and maybe a genre, a decade
/// (its first year, 0 for Older) and only what hasn't been watched.
struct TitleQuery: Hashable {
    let kind: LibraryKind
    var sort = "added"
    var genre: String?
    var decade: Int?
    var unwatched = false

    /// What narrows the list, kind left out: "Unwatched 1990s Comedy", or nil.
    var filterTitle: String? {
        var parts: [String] = []
        if unwatched { parts.append("Unwatched") }
        if let decade { parts.append(Format.decade(decade)) }
        if let genre, !genre.isEmpty { parts.append(genre) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// "Comedy movies", "1990s series", or "Movies".
    var title: String {
        guard let filterTitle else { return kind.title }
        return "\(filterTitle) \(kind.title.lowercased())"
    }

    /// The same filters for another kind.
    func of(_ kind: LibraryKind) -> TitleQuery {
        TitleQuery(kind: kind, sort: sort, genre: genre, decade: decade, unwatched: unwatched)
    }
}

/// A row of cards that scrolls sideways (the library's title pages, Home).
struct Shelf: Identifiable {
    enum More: Hashable {
        /// A grid of every film or series that fits.
        case grid(TitleQuery)
        /// Another chip on the library's front page (Favorites).
        case filter(LibraryFilter, String?)
    }

    let id: String
    let title: String
    let items: [LibraryItem]
    /// Continue watching: wide cards that play from where they were.
    var resume = false
    /// Where "See all" leads.
    var more: More?
}

/// The title the hero shows: the newest one being watched, else the newest added.
struct HeroPick: Equatable {
    let item: LibraryItem
    let resuming: Bool
}

extension HeroPick {
    /// The newest title being watched that fits the chip, else the newest
    /// added (the web's pickHero). Favorites picks as All does.
    static func pick(_ home: LibraryHome?, filter: LibraryFilter) -> HeroPick? {
        let f: LibraryFilter = filter == .favorites ? .all : filter
        func row(_ id: String) -> [LibraryItem] {
            (home?.rows.first { $0.id == id }?.items ?? []).filter { $0.kind != "channel" }
        }
        if let item = row("continue_watching").first(where: f.fits) { return HeroPick(item: item, resuming: true) }
        if let item = row("recently_added").first(where: f.fits) { return HeroPick(item: item, resuming: false) }
        return nil
    }
}

/// The library's front page: what the viewer has, with no recommendations
/// (the server decides suggestions). A hero, the kind picker (All, Movies, Shows) with
/// Unwatched, Favorites and a decade; then the landing: genres, collections,
/// decades and favorites (GET /library/landing). Unwatched or a decade
/// turns the page into a grid of what fits. Channels belong to Live TV.
@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var home: LibraryHome?
    /// The landing page per kind: "" for both, else the kind's raw value.
    @Published private(set) var landings: [String: LibraryLanding] = [:]
    @Published private(set) var filter: LibraryFilter = .all
    /// Only titles not yet watched.
    @Published private(set) var unwatched = false
    /// Only titles of this decade: its first year, 0 for Older.
    @Published private(set) var decade: Int?
    @Published private(set) var loading = false
    @Published private(set) var error: String?

    let client: ReeltineeClient
    private let onSignedOut: () -> Void

    init(client: ReeltineeClient, onSignedOut: @escaping () -> Void) {
        self.client = client
        self.onSignedOut = onSignedOut
    }

    func load() async {
        loading = true
        defer { loading = false }
        let kind = filter.kind
        async let h = client.libraryHome()
        async let l = fetchLanding(kind)
        do {
            let value = try await h
            home = value
            error = nil
        } catch ClientError.signedOut {
            onSignedOut()
            return
        } catch {
            if Task.isCancelled { return }
            if home == nil { self.error = ServerProblem.describe(error, server: client.base) }
            return
        }
        if let value = await l { landings[Self.key(kind)] = value }
    }

    private static func key(_ kind: LibraryKind?) -> String { kind?.rawValue ?? "" }

    /// The landing page for a kind (both when nil). A server without it
    /// gets genre tiles from GET /genres, without art; nil when neither answers.
    private func fetchLanding(_ kind: LibraryKind?) async -> LibraryLanding? {
        if let value = try? await client.landing(kind) { return value }
        if Task.isCancelled { return nil }
        let genres: [Genre]
        if let kind {
            guard let list = try? await client.genres(kind) else { return nil }
            genres = list
        } else {
            async let m = try? client.genres(.movie)
            async let s = try? client.genres(.series)
            let (movies, series) = await (m, s)
            guard movies != nil || series != nil else { return nil }
            genres = Genre.merge(movies ?? [], series ?? [])
        }
        return LibraryLanding(genres: genres.map { LandingGenre(name: $0.name, count: $0.items) })
    }

    /// The kind's landing page, asked for when it isn't known yet.
    private func loadLanding() {
        let kind = filter.kind
        guard landings[Self.key(kind)] == nil else { return }
        Task {
            if let value = await fetchLanding(kind) { landings[Self.key(kind)] = value }
        }
    }

    // MARK: Chips

    /// A kind toggles back to All; Favorites toggles, and leaves Unwatched
    /// and the decade, which it can't be narrowed by.
    func choose(_ f: LibraryFilter) {
        switch f {
        case .all:
            filter = .all
        case .favorites:
            filter = filter == .favorites ? .all : .favorites
            if filter == .favorites {
                unwatched = false
                decade = nil
            }
        case .movies, .series:
            filter = filter == f ? .all : f
        }
        loadLanding()
    }

    func toggleUnwatched() {
        if filter == .favorites { filter = .all }
        unwatched.toggle()
    }

    /// A decade, or nil for any.
    func choose(decade d: Int?) {
        if filter == .favorites { filter = .all }
        decade = d
    }

    /// Back to All, as the web's Watch page is when it's opened again.
    func resetChips() {
        guard filter != .all || unwatched || decade != nil else { return }
        filter = .all
        unwatched = false
        decade = nil
    }

    /// "See all" that lands on another chip (Favorites).
    func show(_ f: LibraryFilter) {
        filter = f
        if f == .favorites {
            unwatched = false
            decade = nil
        }
        loadLanding()
    }

    var hero: HeroPick? { HeroPick.pick(home, filter: filter) }

    /// The chosen kind's landing page; nil until it comes.
    var landing: LibraryLanding? { landings[Self.key(filter.kind)] }

    /// The decades to choose from: the kind's, else both kinds'.
    var decades: [LandingDecade] {
        let list = landing?.decades ?? landings[Self.key(nil)]?.decades ?? []
        if let decade, !list.contains(where: { $0.decade == decade }) {
            return list + [LandingDecade(decade: decade)]
        }
        return list
    }

    /// Unwatched or a decade: the page is a grid of what fits.
    var narrowed: Bool { filter != .favorites && (unwatched || decade != nil) }

    /// The grid's query for a kind, with the chips' filters.
    func query(_ kind: LibraryKind) -> TitleQuery {
        TitleQuery(kind: kind, sort: "rating", decade: decade, unwatched: unwatched)
    }

    /// The viewer's favorites that fit the kind.
    var favorites: [LibraryItem] { row("favorites").filter(filter.fits) }

    /// Finished recordings (servers with a DVR).
    var recordings: [LibraryItem] { row("recordings") }

    /// Nothing anywhere: no source has been added yet.
    var empty: Bool {
        guard let home else { return false }
        let rows = home.rows.allSatisfy { $0.items.allSatisfy { $0.kind == "channel" } }
        return rows && (landings[Self.key(nil)]?.isEmpty ?? true)
    }

    func row(_ id: String) -> [LibraryItem] {
        (home?.rows.first { $0.id == id }?.items ?? []).filter { $0.kind != "channel" }
    }
}

/// The hero's details: the title's own, and for an episode its series',
/// walking up through parents (an episode's may be its season) for a
/// backdrop when the title has none, as the web's useArt does.
struct HeroArt {
    /// The item these are for; the details alone are nil until they come.
    var ref: String?
    var detail: ItemDetail?
    var show: ItemDetail?
    var backdrop: String?
    /// Every step of the walk answered. A fetch that failed or was
    /// canceled part way leaves it false, and such details are neither
    /// cached nor allowed to replace complete ones.
    var complete = false

    private static var cache: [String: HeroArt] = [:]

    static func cached(_ ref: String) -> HeroArt? { cache[ref] }

    /// The details, or nil when the task was canceled or nothing came
    /// back: the caller then keeps what it shows rather than blanking it.
    @MainActor static func load(_ item: LibraryItem, client: ReeltineeClient) async -> HeroArt? {
        var chain: [ItemDetail] = []
        var next: String? = item.ref
        var failed = false
        while let ref = next, chain.count < 3 {
            guard !Task.isCancelled, let d = try? await client.item(ref) else {
                failed = true
                break
            }
            chain.append(d)
            let found = chain.contains { $0.backdrop?.isEmpty == false }
                && (item.kind != "episode" || chain.contains { $0.kind == "series" })
            next = found ? nil : (d.parent ?? (chain.count == 1 ? item.parent : nil))
        }
        if Task.isCancelled || chain.isEmpty { return nil }
        let art = HeroArt(ref: item.ref, detail: chain.first, show: chain.first { $0.kind == "series" },
                          backdrop: chain.first { $0.backdrop?.isEmpty == false }?.backdrop,
                          complete: !failed)
        if art.complete {
            if cache.count >= 50 { cache.removeAll() }
            cache[item.ref] = art
        }
        return art
    }
}

/// Every film or series (of a genre, a decade, unwatched), a page at a
/// time, for "See all" and the landing's tiles.
@MainActor
final class TitleListModel: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published var sort: String {
        didSet { if sort != oldValue { reset() } }
    }

    static let sorts: [(value: String, label: String)] = [
        ("added", "Newest"), ("title", "A–Z"), ("rating", "Rating"), ("year", "Year"),
    ]

    let kind: LibraryKind
    let genre: String?
    let decade: Int?
    let unwatched: Bool
    private let client: ReeltineeClient
    private var next: String?
    private var done = false
    private var generation = 0

    init(query: TitleQuery, client: ReeltineeClient) {
        self.kind = query.kind
        self.genre = query.genre
        self.decade = query.decade
        self.unwatched = query.unwatched
        self.sort = query.sort
        self.client = client
    }

    var query: TitleQuery { TitleQuery(kind: kind, sort: sort, genre: genre, decade: decade, unwatched: unwatched) }

    var title: String { query.title }

    /// Whether the first page is still on its way.
    var starting: Bool { items.isEmpty && (loading || (!done && error == nil)) }

    func loadMore() {
        guard !loading, !done else { return }
        loading = true
        let gen = generation
        Task {
            defer { if gen == generation { loading = false } }
            do {
                let page = try await client.titles(query, cursor: next, limit: 60)
                guard gen == generation else { return }
                // A page boundary can repeat an item; ForEach needs each once.
                let seen = Set(items.map(\.ref))
                items += page.items.filter { !seen.contains($0.ref) }
                next = page.next
                done = page.next?.isEmpty ?? true
                error = nil
            } catch {
                if gen == generation { self.error = ServerProblem.describe(error, server: client.base) }
            }
        }
    }

    private func reset() {
        generation += 1
        items = []
        next = nil
        done = false
        loading = false
        error = nil
        loadMore()
    }
}

/// The episode a series' Play button offers: the one being watched, else
/// the one after the last watched (the next season's first when a season
/// is done), else the first.
struct UpNext: Equatable {
    let episode: LibraryItem
    let season: LibraryItem?
    var resumeMs: Int64 = 0
    var totalMs: Int64?
    /// Every episode has been watched: this is the first, to watch again.
    var again = false
}

/// A series' page: its details, seasons, the chosen season's episodes,
/// what's been watched of each, and what to play next.
@MainActor
final class SeriesModel: ObservableObject {
    @Published private(set) var detail: ItemDetail?
    @Published private(set) var seasons: [LibraryItem] = []
    @Published private(set) var season: LibraryItem?
    @Published private(set) var episodes: [LibraryItem] = []
    /// Each episode's own details, by ref: played, resume, runtime, overview.
    @Published private(set) var states: [String: ItemDetail] = [:]
    /// The episode being watched, from continue watching.
    @Published private(set) var resume: LibraryItem?
    @Published private(set) var upNext: UpNext?
    /// Whether upNext has been worked out (it stays nil without episodes).
    @Published private(set) var upNextReady = false
    @Published private(set) var loadingEpisodes = false
    @Published private(set) var error: String?

    let ref: String
    let client: ReeltineeClient
    /// Someone chose a season: it stays, rather than following what's next.
    private var picked = false

    init(ref: String, client: ReeltineeClient) {
        self.ref = ref
        self.client = client
    }

    /// Try again after the series failed to load.
    func retry() async {
        error = nil
        upNextReady = false
        await load()
    }

    func load() async {
        async let d = client.item(ref)
        async let s = client.seasons(ref)
        async let h = client.libraryHome()
        do {
            detail = try await d
        } catch {
            if !Task.isCancelled, detail == nil { self.error = ServerProblem.describe(error, server: client.base) }
        }
        let list = (try? await s) ?? []
        seasons = list
        // The episode being watched belongs to the series or one of its seasons.
        let mine = Set([ref] + list.map(\.ref))
        resume = (try? await h)?.rows.first { $0.id == "continue_watching" }?.items
            .first { item in item.kind == "episode" && item.parent.map { mine.contains($0) } == true }
        let current = list.first { $0.ref == season?.ref }
        if picked, current != nil {
            // Stays on the season someone chose.
        } else {
            season = list.first { $0.ref == resume?.parent } ?? current ?? list.first
        }
        await loadEpisodes()
    }

    func select(_ s: LibraryItem) {
        guard s.ref != season?.ref else { return }
        picked = true
        season = s
        Task { await loadEpisodes() }
    }

    private func loadEpisodes() async {
        guard let season else {
            episodes = []
            upNext = nil
            upNextReady = true
            return
        }
        loadingEpisodes = true
        let list = (try? await client.episodes(ref, season: season.ref)) ?? []
        guard self.season?.ref == season.ref else { return }
        episodes = list
        loadingEpisodes = false
        await loadStates(list)
        guard self.season?.ref == season.ref else { return }
        await findUpNext(in: season, list)
    }

    /// Continue watching's episode first; else this season's episode in
    /// progress; else the one after its last watched, asking the server
    /// for the next season's first when the season is done.
    private func findUpNext(in season: LibraryItem, _ list: [LibraryItem]) async {
        defer { upNextReady = true }
        if let r = resume {
            upNext = UpNext(episode: r, season: seasons.first { $0.ref == r.parent }, resumeMs: r.positionMs ?? 0,
                            totalMs: r.durationMs)
            return
        }
        guard let first = list.first else {
            upNext = nil
            return
        }
        let played = { (ep: LibraryItem) in self.states[ep.ref]?.played == true }
        if let ep = list.first(where: { !played($0) && (states[$0.ref]?.resumeSeconds ?? 0) > 0 }) {
            let st = states[ep.ref]
            upNext = UpNext(episode: ep, season: season, resumeMs: (st?.resumeSeconds ?? 0) * 1000,
                            totalMs: st?.runtimeSeconds.map { $0 * 1000 })
            return
        }
        guard let last = list.lastIndex(where: played) else {
            upNext = UpNext(episode: first, season: season, totalMs: states[first.ref]?.runtimeSeconds.map { $0 * 1000 })
            return
        }
        if last + 1 < list.count {
            let ep = list[last + 1]
            upNext = UpNext(episode: ep, season: season, totalMs: states[ep.ref]?.runtimeSeconds.map { $0 * 1000 })
            return
        }
        // The season is done: the next one's first episode.
        if let next = try? await client.nextEpisode(list[last].ref), let ep = next.item {
            guard self.season?.ref == season.ref else { return }
            let s = seasons.first { $0.ref == ep.parent } ?? seasons.first { next.season != nil && $0.number == next.season }
            upNext = UpNext(episode: ep, season: s)
            // Unless someone chose this season, show the one up next.
            if !picked, let s, s.ref != season.ref {
                self.season = s
                await loadEpisodes()
            }
            return
        }
        // All watched: from the top again.
        upNext = UpNext(episode: first, season: season, again: true)
    }

    /// Four at a time, so a long season doesn't flood the source.
    private func loadStates(_ list: [LibraryItem]) async {
        let client = self.client
        var start = 0
        while start < list.count, !Task.isCancelled {
            let chunk = Array(list[start..<min(start + 4, list.count)])
            start += chunk.count
            let found: [(String, ItemDetail)] = await withTaskGroup(of: (String, ItemDetail?).self) { group in
                for ep in chunk {
                    group.addTask { (ep.ref, try? await client.item(ep.ref)) }
                }
                var out: [(String, ItemDetail)] = []
                for await result in group {
                    if let d = result.1 { out.append((result.0, d)) }
                }
                return out
            }
            for (ref, d) in found { states[ref] = d }
        }
    }
}

// MARK: - Artwork

/// Posters already fetched, so a row scrolled back into view doesn't ask again.
enum ArtworkCache {
    static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()
}

/// An item's image from the server's image endpoint (it needs the bearer
/// token, as ChannelImage does), filling its frame. Images are scaled down
/// to `maxPixels` on their long side: sources send full-size posters.
struct ArtworkImage: View {
    let path: String?
    let client: ReeltineeClient
    var title: String = ""
    var maxPixels: CGFloat = 600
    /// What shows until the image comes (and without one).
    var placeholder: Color = Color.white.opacity(0.06)
    /// Told whether the image is showing, as it comes or goes.
    var shown: ((Bool) -> Void)? = nil
    @State private var image: UIImage?

    var body: some View {
        placeholder
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .transition(.opacity)
                } else if !title.isEmpty {
                    Text(title)
                        .font(.brand(.footnote, .semibold))
                        // The card's size doesn't grow with the text: past
                        // xxxLarge a word no longer fits a poster's width and
                        // breaks mid-word ("Harb/our").
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(Color.creamMuted)
                        .padding(10)
                }
            }
            .animation(.easeOut(duration: 0.25), value: image != nil)
            .clipped()
            .task(id: path) { await load() }
            .onChange(of: image != nil, initial: true) { _, showing in shown?(showing) }
    }

    private func load() async {
        guard let path else {
            image = nil
            return
        }
        let key = "\(path)@\(Int(maxPixels))" as NSString
        if let hit = ArtworkCache.images.object(forKey: key) {
            image = hit
            return
        }
        // A new path: the old image goes, so a failed load never leaves
        // another item's (an earlier program's) art showing.
        image = nil
        guard let data = try? await client.imageData(path), let full = UIImage(data: data) else { return }
        let long = max(full.size.width, full.size.height)
        var shown = full
        if long > maxPixels, long > 0 {
            let scale = maxPixels / long
            let size = CGSize(width: full.size.width * scale, height: full.size.height * scale)
            shown = await full.byPreparingThumbnail(ofSize: size) ?? full
        }
        ArtworkCache.images.setObject(shown, forKey: key)
        if !Task.isCancelled { image = shown }
    }
}

/// How far through, as a thin bar along the bottom of a card (the web's
/// Progress: red on translucent white).
struct WatchedBar: View {
    let fraction: Double
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.25))
                Rectangle().fill(Color.reeltineeProgress).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Watch progress")
        .accessibilityValue("\(Int((min(max(fraction, 0), 1) * 100).rounded())) percent")
    }
}
