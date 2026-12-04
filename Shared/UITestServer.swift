import Foundation

/// The app under test: the UI tests launch it with `argument` (and
/// `signedInArgument` to skip pairing), and the unit tests' host app runs
/// under XCTest. Either way it talks to `FixtureServer`, a canned Reeltinee in
/// the app itself, never to a real server, and keeps its sign-in in
/// memory, never in the Keychain. Debug builds only: a release build is
/// never in this mode.
enum UITestMode {
    static let argument = "-ReeltineeUITest"
    static let signedInArgument = "-ReeltineeUITestSignedIn"
    /// Start at the first run's server address screen.
    static let noServerArgument = "-ReeltineeUITestNoServer"
    /// The canned server says it's a release older than the app needs.
    static let oldServerArgument = "-ReeltineeUITestOldServer"
    static let server = "https://reeltinee.test"

    #if DEBUG
    static let active: Bool = {
        let info = ProcessInfo.processInfo
        return info.arguments.contains(argument) || info.environment["XCTestConfigurationFilePath"] != nil
    }()

    static let signedIn = ProcessInfo.processInfo.arguments.contains(signedInArgument)
    static let noServer = ProcessInfo.processInfo.arguments.contains(noServerArgument)
    static let oldServer = ProcessInfo.processInfo.arguments.contains(oldServerArgument)
    /// Play the launch animation even so (the screenshot tests).
    static let intro = ProcessInfo.processInfo.arguments.contains("-ReeltineeUITestIntro")
    /// The App Store screenshots' fuller, drawn catalog (Shared/StoreFixture.swift).
    static let storeShots = ProcessInfo.processInfo.arguments.contains("-ReeltineeStoreShots")

    /// A client of the canned server, signed in or not.
    static func client(signedIn: Bool = UITestMode.signedIn) -> ReeltineeClient {
        ReeltineeClient(base: URL(string: server)!, tokens: .memory(signedIn ? "fixture-refresh" : nil),
                    protocolClasses: [FixtureServer.self])
    }
    #else
    static let active = false
    static let signedIn = false
    static let noServer = false
    static let oldServer = false
    static let intro = false
    static let storeShots = false
    #endif
}

#if DEBUG
/// A canned Reeltinee for the UI tests: a few channels with a guide around
/// now, a film, a series with one season, and a pairing code approved on
/// its second poll. Playback is refused (415 "unplayable"): the simulator
/// gets no stream, and the player says so.
final class FixtureServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == URL(string: UITestMode.server)?.host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, body) = Self.respond(method: request.httpMethod ?? "GET", url: request.url!)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    // MARK: Fixtures

    /// The names the UI tests look for.
    enum Names {
        static let pairCode = "KLG-4821"
        static let user = "Test Viewer"
        static let news = "Reeltinee News"
        static let sports = "Northside Sports"
        static let classics = "Classic Films"
        static let newsNow = "The Evening Report"
        static let sportsNow = "Match of the Week"
        static let film = "The Long Light"
        static let series = "Harbor Lights"
        static let episode = "Pilot"
        static let genre = "Drama"
        static let topRated = "The Quiet Hours"
    }

    private static let polls = Counter()
    private static let slowSearches = Counter()

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }

    typealias J = [String: Any]

    /// The answer to one request: its status and JSON.
    static func respond(method: String, url: URL) -> (Int, Data) {
        if UITestMode.storeShots, let answer = StoreFixture.respond(method: method, url: url) { return answer }
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let ok = { (json: J) in (200, data(json)) }

        switch (method, path) {
        case ("GET", "/api/v1/server"):
            let version = UITestMode.oldServer ? "v0.20.0" : "v" + ServerCompat.minimumVersion
            return ok(["name": "Reeltinee", "version": version, "api_version": "1", "sign_in": ["pairing"]])
        case ("POST", "/api/v1/auth/pair/start"):
            return ok(["code": Names.pairCode, "device_secret": "fixture-secret", "expires_in": 600, "interval": 2])
        case ("POST", "/api/v1/auth/pair/poll"):
            // Pending once, so the code stays on screen a moment.
            if polls.next() < 2 { return ok(["status": "pending", "interval": 2]) }
            return ok(tokens(status: "approved"))
        case ("POST", "/api/v1/auth/pair/cancel"):
            return (204, Data())
        case ("POST", "/api/v1/auth/refresh"):
            return ok(tokens(status: nil))
        case ("POST", "/api/v1/auth/logout"):
            return ok(J())
        case ("GET", "/api/v1/home"):
            return ok(home)
        case ("GET", "/api/v1/me/preferences"):
            return ok(["favorites_first": true, "hidden_channels": [String](), "guide_category": ""])
        case ("GET", "/api/v1/categories"):
            let news: J = ["id": "news", "name": "News", "source": ["id": "antenna", "name": "Antenna"]]
            return ok(["categories": [news]])
        case ("GET", "/api/v1/dvr"):
            return ok(["enabled": true, "can_record": true, "series": true, "retention_days": 30])
        case ("GET", "/api/v1/guide"):
            let rows = q("category") == "news" ? channels.filter { $0.ref == "ch-news" } : channels
            return ok(["from": stamp(now), "to": stamp(now + 7 * 3600),
                       "channels": rows.map { ["channel": channel($0), "programmes": programmes($0),
                                               "recordable": $0.ref == "ch-news"] as J }])
        case ("GET", "/api/v1/library/landing"):
            let genre: J = ["name": Names.genre, "count": 2]
            let decade: J = ["decade": 2020, "label": "2020s", "count": 2]
            return ok(["genres": [genre], "decades": [decade], "collections": [J](), "favorites_count": 0])
        case ("GET", "/api/v1/genres"):
            let genre: J = ["name": Names.genre, "items": 2]
            return ok(["genres": [genre]])
        case ("GET", "/api/v1/movies"):
            return ok(["items": [film]])
        case ("GET", "/api/v1/series"):
            return ok(["items": [series]])
        case ("GET", "/api/v1/search"):
            let text = (q("q") ?? "").lowercased()
            // "slow": a source late on the first answer,
            // in time for the next, as the search UI test needs.
            if text == "slow" {
                return slowSearches.next() < 3 ? ok(["items": [film], "incomplete": true])
                                               : ok(["items": [film, series]])
            }
            return ok(["items": [film, series].filter { ($0["title"] as? String ?? "").lowercased().contains(text) }])
        case ("GET", "/api/v1/recordings"):
            return ok(["recordings": [J]()])
        case ("GET", "/api/v1/recording-series"):
            return ok(["series": [J]()])
        case ("POST", "/api/v1/playback"):
            return (415, data(["error": ["code": "unplayable", "message": "No stream in the UI tests."]]))
        default:
            break
        }

        let parts = path.split(separator: "/").map(String.init)
        // /api/v1/items/{ref}[/similar|/next|/favorite|/played]
        if parts.count >= 4, parts[2] == "items" {
            let ref = parts[3]
            let rest = parts.count > 4 ? parts[4] : ""
            switch (method, rest) {
            case ("GET", ""):
                if let detail = detail(ref) { return ok(detail) }
            case ("GET", "similar"):
                return ok(["items": [film, series].filter { ($0["ref"] as? String) != ref }])
            case ("GET", "next"):
                return ok(J())
            case ("PUT", _), ("DELETE", _):
                return ok(J())
            default:
                break
            }
        }
        // /api/v1/series/{ref}/seasons[/{season}/episodes]
        if parts.count >= 5, parts[2] == "series", parts[3] == "s-harbour", parts[4] == "seasons" {
            if parts.count == 5 { return ok(["items": [season]]) }
            if parts.count == 7, parts[6] == "episodes" { return ok(["items": [episode]]) }
        }
        // /api/v1/channels/{ref}/now
        if parts.count == 5, parts[2] == "channels", parts[4] == "now",
           let c = channels.first(where: { $0.ref == parts[3] }) {
            let list = programmes(c)
            let onNow = list.first { p in
                guard let a = p["start"] as? String, let b = p["stop"] as? String,
                      let start = ReeltineeClient.parseDate(a), let stop = ReeltineeClient.parseDate(b) else { return false }
                return start <= Date() && Date() < stop
            }
            var out: J = ["channel": channel(c), "recordable": c.ref == "ch-news"]
            if let onNow { out["now"] = onNow }
            return ok(out)
        }
        // /api/v1/playback/{id}/... and anything else.
        return (404, data(["error": ["code": "not_found", "message": "Not in the UI tests' fixtures: \(path)"]]))
    }

    // MARK: Data

    private struct FixtureChannel {
        let ref: String
        let title: String
        let number: Int
        /// What's on now, then the titles after it, each an hour.
        let shows: [String]
    }

    private static let channels = [
        FixtureChannel(ref: "ch-news", title: Names.news, number: 4,
                       shows: [Names.newsNow, "Late Headlines", "Overnight News", "Morning Desk"]),
        FixtureChannel(ref: "ch-sports", title: Names.sports, number: 7,
                       shows: [Names.sportsNow, "Highlights", "Replay", "Sports Desk"]),
        FixtureChannel(ref: "ch-classics", title: Names.classics, number: 12,
                       shows: ["Night Train", "The Quiet Year", "Blue River", "Second Feature"]),
    ]

    /// The half hour now falls in, the guide's grid start.
    private static var now: Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 1800).rounded(.down) * 1800)
    }

    private static func channel(_ c: FixtureChannel) -> J {
        ["ref": c.ref, "kind": "channel", "title": c.title, "number": c.number]
    }

    /// Two past hours (the first in the archive), then the shows, an hour each from now.
    private static func programmes(_ c: FixtureChannel) -> [J] {
        let start = now - 2 * 3600
        let titles = ["Earlier Today", "Afternoon Edition"] + c.shows
        return titles.enumerated().map { i, title in
            let a = start + Double(i) * 3600
            var p: J = ["start": stamp(a), "stop": stamp(a + 3600), "title": title]
            if i == 0 { p["catchup"] = true }
            return p
        }
    }

    private static let film: J = [
        "ref": "m-long-light", "kind": "movie", "title": Names.film, "year": 2024,
        "genres": [Names.genre], "owned": true, "ratings": ["imdb": 7.8, "rt_critic": 92] as J,
    ]

    private static let series: J = [
        "ref": "s-harbour", "kind": "series", "title": Names.series, "year": 2023,
        "genres": [Names.genre], "owned": true,
    ]

    private static let season: J = [
        "ref": "season-1", "kind": "season", "title": "Season 1", "number": 1, "parent": "s-harbour",
    ]

    private static let episode: J = [
        "ref": "e-pilot", "kind": "episode", "title": Names.episode, "number": 1, "parent": "season-1",
    ]

    private static func detail(_ ref: String) -> J? {
        switch ref {
        case "m-long-light":
            return film.merging([
                "overview": "A lighthouse keeper's last winter.", "runtime_seconds": 6420,
                "directors": ["Ana Ruiz"], "cast": ["Sam Okafor"], "played": false, "favorite": false,
            ]) { $1 }
        case "s-harbour":
            return series.merging(["overview": "A harbor town's long summer.", "favorite": false]) { $1 }
        case "e-pilot":
            return episode.merging(["runtime_seconds": 2700, "played": false]) { $1 }
        default:
            return nil
        }
    }

    private static var home: J {
        let news = channel(channels[0])
        let sports = channel(channels[1])
        // Top rated you haven't seen needs a film not in Continue Watching.
        let topRated = film.merging(["ref": "m-top-rated", "title": Names.topRated, "rating": 8.7]) { $1 }
        var watching = film
        watching["position_ms"] = 1_800_000
        watching["duration_ms"] = 6_420_000
        let rows: [J] = [
            ["id": "favorites", "title": "Favorites", "items": [news, series]],
            ["id": "on_now", "title": "On now", "items": [news, sports]],
            ["id": "continue_watching", "title": "Continue watching", "items": [watching]],
            ["id": "recently_added", "title": "Recently added", "items": [film, series]],
            // Home's rows since 2026-12-01: a series to start, and
            // recently added split by kind.
            ["id": "top_rated", "title": "Top rated you haven't seen", "items": [topRated]],
            ["id": "start_series", "title": "Start a series", "items": [series.merging(["rating": 8.4]) { $1 }]],
            ["id": "new_films", "title": "New films", "items": [film]],
            ["id": "new_series", "title": "New episodes", "items": [series]],
        ]
        return ["rows": rows]
    }

    private static func tokens(status: String?) -> J {
        var out: J = [
            "access_token": "fixture-access", "refresh_token": "fixture-refresh", "expires_in": 900,
            "user": ["id": "u1", "username": "viewer", "display_name": Names.user],
        ]
        if let status { out["status"] = status }
        return out
    }

    private static func stamp(_ d: Date) -> String { d.formatted(.iso8601) }

    private static func data(_ json: J) -> Data {
        (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
    }
}
#endif
