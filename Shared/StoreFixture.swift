#if DEBUG
import UIKit

/// The App Store screenshots' canned server (`-ReeltineeStoreShots`, with
/// `-ReeltineeUITest`): a fuller library and guide than the UI tests' own
/// fixtures, every title, channel and picture made up here. Posters, wide
/// art and channel logos are drawn on the device from the brand's colours,
/// so a screenshot never shows anyone else's artwork, logos or titles
/// (README.md, "App Store"). Requests it doesn't answer fall
/// through to `FixtureServer`'s (sign-in, preferences, the DVR, playback).
enum StoreFixture {
    typealias J = [String: Any]

    // MARK: Catalogue

    private struct Title {
        let ref: String
        let kind: String
        let title: String
        let year: Int
        let genre: String
        let overview: String
        let minutes: Int
        let imdb: Double
        /// A palette index and a motif for its drawn poster.
        let art: Int
    }

    private static let films: [Title] = [
        Title(ref: "m-long-light", kind: "movie", title: "The Long Light", year: 2024, genre: "Drama",
              overview: "A lighthouse keeper's last winter on the point, and the letters that keep arriving.",
              minutes: 107, imdb: 7.8, art: 0),
        Title(ref: "m-saltmarsh", kind: "movie", title: "Saltmarsh", year: 2023, genre: "Mystery",
              overview: "A tide-table, a missing skiff and a village that would rather not say.",
              minutes: 98, imdb: 7.1, art: 1),
        Title(ref: "m-starfall", kind: "movie", title: "Starfall Drive-In", year: 2022, genre: "Comedy",
              overview: "One last summer at the drive-in before the lot is sold.",
              minutes: 94, imdb: 7.4, art: 2),
        Title(ref: "m-northbound", kind: "movie", title: "Northbound", year: 2021, genre: "Adventure",
              overview: "Two sisters, one borrowed truck and two thousand miles of road.",
              minutes: 112, imdb: 6.9, art: 3),
        Title(ref: "m-quiet-year", kind: "movie", title: "The Quiet Year", year: 2020, genre: "Drama",
              overview: "A small-town orchestra plays on through a year of empty seats.",
              minutes: 101, imdb: 7.3, art: 4),
        Title(ref: "m-blue-river", kind: "movie", title: "Blue River", year: 2019, genre: "Romance",
              overview: "A ferry pilot and a mapmaker keep missing each other by one crossing.",
              minutes: 96, imdb: 6.8, art: 5),
        Title(ref: "m-kite-clara", kind: "movie", title: "A Kite for Clara", year: 2024, genre: "Family",
              overview: "A girl builds the biggest kite the seaside town has ever seen.",
              minutes: 88, imdb: 7.0, art: 6),
        Title(ref: "m-ninth-signal", kind: "movie", title: "The Ninth Signal", year: 2023, genre: "Thriller",
              overview: "A night-shift radio operator hears a call that hasn't happened yet.",
              minutes: 104, imdb: 7.2, art: 7),
    ]

    private static let shows: [Title] = [
        Title(ref: "s-harbour", kind: "series", title: "Harbour Lights", year: 2023, genre: "Drama",
              overview: "A harbour town's long summer, one family at a time.", minutes: 45, imdb: 8.0, art: 8),
        Title(ref: "s-marigold", kind: "series", title: "Marigold Lane", year: 2024, genre: "Comedy",
              overview: "Neighbours, hedges and a street party nobody planned.", minutes: 30, imdb: 7.6, art: 9),
        Title(ref: "s-night-diner", kind: "series", title: "The Night Shift Diner", year: 2022, genre: "Drama",
              overview: "Midnight to six at the only diner on the highway.", minutes: 42, imdb: 7.9, art: 10),
    ]

    private static var all: [Title] { films + shows }

    private struct Station {
        let ref: String
        let title: String
        /// The logo's short form.
        let mark: String
        let number: Int
        let category: String
        let shows: [String]
        let art: Int
    }

    private static let stations: [Station] = [
        Station(ref: "ch-harbor", title: "Harbor 4 News", mark: "H4", number: 4, category: "news",
                shows: ["The Evening Report", "Late Headlines", "Overnight News", "Morning Desk"], art: 11),
        Station(ref: "ch-northside", title: "Northside Sports", mark: "NS", number: 7, category: "sports",
                shows: ["Match of the Week", "Highlights", "Replay", "Sports Desk"], art: 3),
        Station(ref: "ch-cinema", title: "Cinema Classics", mark: "CC", number: 12, category: "movies",
                shows: ["Night Train", "The Quiet Year", "Blue River", "Second Feature"], art: 2),
        Station(ref: "ch-coast", title: "Coastline Weather", mark: "CW", number: 15, category: "news",
                shows: ["Coast Forecast", "Tides Tonight", "Weekend Outlook", "Morning Forecast"], art: 5),
        Station(ref: "ch-garden", title: "Garden & Home", mark: "G&H", number: 21, category: "lifestyle",
                shows: ["Window Boxes", "The Potting Shed", "Small Spaces", "Kitchen Garden"], art: 6),
        Station(ref: "ch-kids", title: "Kite Kids", mark: "KK", number: 30, category: "kids",
                shows: ["Paper Boats", "Story Time", "The Puzzle Club", "Drawing Hour"], art: 9),
        Station(ref: "ch-arts", title: "Stage & Screen", mark: "S&S", number: 34, category: "movies",
                shows: ["Opening Night", "The Rehearsal", "Curtain Call", "Matinee Hour"], art: 1),
    ]

    private static let categories: [(id: String, name: String)] = [
        ("news", "News"), ("sports", "Sports"), ("movies", "Movies"), ("lifestyle", "Lifestyle"), ("kids", "Kids"),
    ]

    // MARK: Answers

    /// The answer to one request, or nil to leave it to `FixtureServer`.
    static func respond(method: String, url: URL) -> (Int, Data)? {
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let ok = { (json: J) -> (Int, Data)? in (200, data(json)) }

        if path.hasPrefix("/fixture-art/") {
            return art(path)
        }
        switch (method, path) {
        case ("POST", "/api/v1/auth/pair/start"):
            return ok(["code": "RLT-4821", "device_secret": "fixture-secret", "expires_in": 600, "interval": 2])
        case ("GET", "/api/v1/home"):
            return ok(home)
        case ("GET", "/api/v1/categories"):
            return ok(["categories": categories.map { ["id": $0.id, "name": $0.name] as J }])
        case ("GET", "/api/v1/guide"):
            let rows = q("category").map { c in stations.filter { $0.category == c } } ?? stations
            return ok(["from": stamp(halfHour), "to": stamp(halfHour + 7 * 3600),
                       "channels": rows.map { ["channel": channel($0), "programmes": programmes($0),
                                               "recordable": true] as J }])
        case ("GET", "/api/v1/library/landing"):
            let pool = q("kind") == "movie" ? films : q("kind") == "series" ? shows : all
            var genres: [String: [Title]] = [:]
            for t in pool { genres[t.genre, default: []].append(t) }
            let genreRows: [J] = genres.keys.sorted().map { name in
                ["name": name, "count": genres[name]!.count, "image": poster(genres[name]![0])]
            }
            let decades: [J] = [["decade": 2020, "label": "2020s", "count": pool.filter { $0.year >= 2020 }.count],
                                ["decade": 2010, "label": "2010s", "count": pool.filter { $0.year < 2020 }.count]]
            let seaside = films.filter { ["m-long-light", "m-saltmarsh", "m-blue-river", "m-kite-clara"].contains($0.ref) }
            let collection: J = ["ref": "c-seaside", "name": "By the Sea", "count": seaside.count,
                                 "owned_count": seaside.count, "image": poster(seaside[0]),
                                 "images": seaside.prefix(3).map(poster)]
            return ok(["genres": genreRows, "decades": decades,
                       "collections": q("kind") == "series" ? [J]() : [collection], "favorites_count": 3])
        case ("GET", "/api/v1/genres"):
            var counts: [String: Int] = [:]
            for t in all { counts[t.genre, default: 0] += 1 }
            return ok(["genres": counts.keys.sorted().map { ["name": $0, "items": counts[$0]!] as J }])
        case ("GET", "/api/v1/movies"):
            return ok(["items": filtered(films, q("genre")).map(item)])
        case ("GET", "/api/v1/series"):
            return ok(["items": filtered(shows, q("genre")).map(item)])
        case ("GET", "/api/v1/search"):
            let text = (q("q") ?? "").lowercased()
            return ok(["items": all.filter { $0.title.lowercased().contains(text) }.map(item)])
        default:
            break
        }

        let parts = path.split(separator: "/").map(String.init)
        // /api/v1/items/{ref}[/similar|/next]
        if parts.count >= 4, parts[2] == "items", method == "GET" {
            let ref = parts[3]
            let rest = parts.count > 4 ? parts[4] : ""
            if rest == "similar", let t = all.first(where: { $0.ref == ref }) {
                return ok(["items": all.filter { $0.ref != ref && $0.kind == t.kind }.prefix(6).map(item)])
            }
            if rest == "", let detail = detail(ref) { return ok(detail) }
        }
        // /api/v1/series/{ref}/seasons[/{season}/episodes]
        if parts.count >= 5, parts[2] == "series", parts[4] == "seasons",
           let show = shows.first(where: { $0.ref == parts[3] }) {
            if parts.count == 5 {
                return ok(["items": [1, 2].map { n in
                    ["ref": "\(show.ref)-s\(n)", "kind": "season", "title": "Season \(n)", "number": n,
                     "parent": show.ref, "image": poster(show)] as J
                }])
            }
            if parts.count == 7, parts[6] == "episodes" {
                let season = parts[5]
                let names = ["Pilot", "High Tide", "The Regatta", "Lamplight", "Fog Bank", "Homecoming"]
                return ok(["items": names.enumerated().map { i, name in
                    ["ref": "\(season)-e\(i + 1)", "kind": "episode", "title": name, "number": i + 1,
                     "parent": season, "image": backdrop(show.art + i)] as J
                }])
            }
        }
        // /api/v1/channels/{ref}/now
        if parts.count == 5, parts[2] == "channels", parts[4] == "now",
           let s = stations.first(where: { $0.ref == parts[3] }) {
            let list = programmes(s)
            let now = Date()
            let index = list.firstIndex { p in
                guard let a = p["start"] as? String, let b = p["stop"] as? String,
                      let start = ReeltineeClient.parseDate(a), let stop = ReeltineeClient.parseDate(b) else { return false }
                return start <= now && now < stop
            }
            var out: J = ["channel": channel(s), "recordable": true]
            if let index {
                out["now"] = list[index]
                if index + 1 < list.count { out["next"] = list[index + 1] }
            }
            return ok(out)
        }
        // Any other channel (one a device remembers from the UI tests'
        // fixtures) isn't in this catalogue: never fall through to those.
        if parts.count >= 3, parts[2] == "channels" {
            return (404, data(["error": ["code": "not_found", "message": "Not in the store catalogue."]]))
        }
        return nil
    }

    // MARK: Shapes

    private static func filtered(_ list: [Title], _ genre: String?) -> [Title] {
        guard let genre, !genre.isEmpty else { return list }
        return list.filter { $0.genre == genre }
    }

    private static func poster(_ t: Title) -> String { "/fixture-art/poster/\(t.art)/\(t.ref)" }
    private static func backdrop(_ art: Int) -> String { "/fixture-art/wide/\(art)" }

    private static func item(_ t: Title) -> J {
        ["ref": t.ref, "kind": t.kind, "title": t.title, "year": t.year, "genres": [t.genre],
         "owned": true, "image": poster(t), "ratings": ["imdb": t.imdb] as J]
    }

    private static func detail(_ ref: String) -> J? {
        guard let t = all.first(where: { $0.ref == ref }) else { return nil }
        var out = item(t)
        out["overview"] = t.overview
        out["backdrop"] = backdrop(t.art)
        out["favorite"] = false
        out["directors"] = ["Ana Ruiz"]
        out["cast"] = ["Sam Okafor", "Lena Marsh", "Theo Brandt"]
        if t.kind == "movie" {
            out["runtime_seconds"] = t.minutes * 60
            out["played"] = false
        }
        return out
    }

    private static func channel(_ s: Station) -> J {
        ["ref": s.ref, "kind": "channel", "title": s.title, "number": s.number,
         "image": "/fixture-art/logo/\(s.ref)"]
    }

    /// The half hour now falls in, the guide's grid start.
    private static var halfHour: Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 1800).rounded(.down) * 1800)
    }

    /// An hour earlier (in the archive), then the station's shows: the
    /// first started 20 minutes ago, the rest an hour each.
    private static func programmes(_ s: Station) -> [J] {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 600).rounded(.down) * 600) - 20 * 60 - 3600
        // Eight hours ahead, so the guide never runs out across the screen.
        let titles = ["Earlier Today"] + s.shows + s.shows.map { $0 + " (Encore)" }
        return titles.enumerated().map { i, title in
            let a = start + Double(i) * 3600
            var p: J = ["start": stamp(a), "stop": stamp(a + 3600), "title": title,
                        "backdrop": backdrop(s.art + i), "image": backdrop(s.art + i)]
            if i == 0 { p["catchup"] = true }
            return p
        }
    }

    private static var home: J {
        let channels = stations.prefix(5).map { channel($0) }
        func watching(_ t: Title, _ fraction: Double) -> J {
            var out = item(t)
            out["duration_ms"] = t.minutes * 60_000
            out["position_ms"] = Int(Double(t.minutes * 60_000) * fraction)
            return out
        }
        let rows: [J] = [
            ["id": "favorites", "title": "Favorites", "items": Array(channels.prefix(2))],
            ["id": "on_now", "title": "On now", "items": Array(channels)],
            ["id": "continue_watching", "title": "Continue watching",
             "items": [watching(films[0], 0.3), watching(films[3], 0.6), watching(films[5], 0.15)]],
            ["id": "because_you_watched", "title": "Because you watched The Long Light", "because": item(films[0]),
             "items": [films[1], films[4], films[6], films[2]].map(item)],
            ["id": "recently_added", "title": "Recently added",
             "items": [films[7], shows[1], films[2], shows[0], films[6], shows[2]].map(item)],
        ]
        return ["rows": rows]
    }

    // MARK: Pictures

    /// Brand-coloured pairs (Branding/tokens/reeltinee.json): sky, then ground.
    private static let palettes: [(UInt32, UInt32)] = [
        (0x1F4E5A, 0xE9705C), (0x2B1E3F, 0xF2A65A), (0x0F2F38, 0xF3E3C3), (0x40284A, 0xE9705C),
        (0x16404A, 0x8FC1B5), (0x3A2340, 0xF6C177), (0x245B63, 0xF3E3C3), (0x1B1A2E, 0xE9705C),
        (0x2F5D62, 0xF2A65A), (0x4A2C40, 0x8FC1B5), (0x13262F, 0xF6C177), (0x1F4E5A, 0xF3E3C3),
    ]

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// /fixture-art/poster/{art}/{ref}, /fixture-art/wide/{art} or /fixture-art/logo/{ref}, as PNG.
    private static func art(_ path: String) -> (Int, Data)? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 3 else { return nil }
        switch parts[1] {
        case "poster":
            let index = Int(parts[2]) ?? 0
            let title = parts.count > 3 ? all.first(where: { $0.ref == parts[3] })?.title : nil
            return (200, scene(index, size: CGSize(width: 600, height: 900), title: title))
        case "wide":
            return (200, scene(Int(parts[2]) ?? 0, size: CGSize(width: 1280, height: 720), title: nil))
        case "logo":
            guard let s = stations.first(where: { $0.ref == parts[2] }) else { return nil }
            return (200, logo(s.mark))
        default:
            return nil
        }
    }

    /// A drawn poster or wide picture: a dusk sky, a low sun with rays, and
    /// a horizon; a poster also carries its title.
    private static func scene(_ index: Int, size: CGSize, title: String?) -> Data {
        let pair = palettes[abs(index) % palettes.count]
        let sky = color(pair.0)
        let glow = color(pair.1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            let cg = context.cgContext
            let colors = [sky.cgColor, glow.withAlphaComponent(0.85).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            let horizon = size.height * (title == nil ? 0.68 : 0.58)
            let sun = CGPoint(x: size.width * (0.3 + 0.4 * CGFloat(abs(index) % 3) / 2), y: horizon)
            let radius = min(size.width, size.height) * 0.22
            // Rays.
            cg.saveGState()
            glow.withAlphaComponent(0.18).setFill()
            for k in 0..<12 {
                let angle = CGFloat(k) * .pi / 12 + .pi
                let path = UIBezierPath()
                path.move(to: sun)
                path.addLine(to: CGPoint(x: sun.x + cos(angle - 0.06) * size.width * 1.5,
                                         y: sun.y + sin(angle - 0.06) * size.width * 1.5))
                path.addLine(to: CGPoint(x: sun.x + cos(angle + 0.06) * size.width * 1.5,
                                         y: sun.y + sin(angle + 0.06) * size.width * 1.5))
                path.close()
                path.fill()
            }
            cg.restoreGState()
            glow.setFill()
            UIBezierPath(ovalIn: CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2)).fill()
            // Ground, with two bands.
            sky.withAlphaComponent(0.92).setFill()
            UIBezierPath(rect: CGRect(x: 0, y: horizon, width: size.width, height: size.height - horizon)).fill()
            glow.withAlphaComponent(0.35).setFill()
            for (i, y) in [0.06, 0.13].enumerated() {
                let band = CGRect(x: size.width * (0.1 + 0.15 * CGFloat(i)), y: horizon + size.height * y,
                                  width: size.width * (0.8 - 0.3 * CGFloat(i)), height: size.height * 0.012)
                UIBezierPath(roundedRect: band, cornerRadius: band.height / 2).fill()
            }
            if let title {
                let font = UIFont(name: "BarlowCondensed-Bold", size: size.width * 0.13)
                    ?? UIFont.systemFont(ofSize: size.width * 0.12, weight: .heavy)
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                let text = NSAttributedString(string: title.uppercased(), attributes: [
                    .font: font, .foregroundColor: UIColor(red: 0.95, green: 0.89, blue: 0.76, alpha: 1),
                    .paragraphStyle: style,
                ])
                let box = CGRect(x: size.width * 0.08, y: size.height * 0.72, width: size.width * 0.84, height: size.height * 0.24)
                text.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
        }
    }

    /// A channel logo: its short form in cream on a clear ground (the app
    /// puts logos on a dark plate).
    private static func logo(_ mark: String) -> Data {
        let size = CGSize(width: 240, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            let font = UIFont(name: "BarlowCondensed-Bold", size: 96) ?? UIFont.systemFont(ofSize: 88, weight: .heavy)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let text = NSAttributedString(string: mark, attributes: [
                .font: font, .foregroundColor: UIColor(red: 0.95, green: 0.89, blue: 0.76, alpha: 1),
                .paragraphStyle: style,
            ])
            let height = text.boundingRect(with: size, options: [.usesLineFragmentOrigin], context: nil).height
            text.draw(with: CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height),
                      options: [.usesLineFragmentOrigin], context: nil)
        }
    }

    // MARK: Plumbing

    private static func stamp(_ d: Date) -> String { d.formatted(.iso8601) }

    private static func data(_ json: J) -> Data {
        (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
    }
}
#endif
