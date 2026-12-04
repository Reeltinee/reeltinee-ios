import Foundation

enum ClientError: LocalizedError {
    case server(status: Int, code: String, message: String)
    case busy(retryAfter: TimeInterval)
    case signedOut
    case badResponse

    var errorDescription: String? {
        switch self {
        case .server(_, _, let message): message
        case .busy: "Your server is busy starting another channel for you. Trying again…"
        case .signedOut: "You're signed out."
        case .badResponse: "Your server sent an answer the app doesn't understand."
        }
    }
}

/// Where a client keeps its refresh token: the Keychain, or (tests and the
/// UI tests' canned server) memory.
struct TokenStore: Sendable {
    var read: @Sendable () -> String?
    var write: @Sendable (String?) -> Void

    private static let account = "refresh_token"

    static let keychain = TokenStore(read: { Keychain.read(TokenStore.account) },
                                     write: { Keychain.write(TokenStore.account, $0) })

    /// A token kept in memory only, starting as `initial`.
    static func memory(_ initial: String? = nil) -> TokenStore {
        let box = MemoryToken(initial)
        return TokenStore(read: { box.value }, write: { box.value = $0 })
    }

    private final class MemoryToken: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?

        init(_ value: String?) { stored = value }

        var value: String? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }
}

/// Talks to one Reeltinee server: bearer tokens, refreshed before they lapse
/// (access tokens last 15 minutes, refresh tokens 30 days and rotate on use).
actor ReeltineeClient {
    let base: URL
    private let tokens: TokenStore
    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private var refreshTask: Task<Void, Error>?
    /// Bumped by signOut: a refresh begun before it stores nothing.
    private var authEpoch = 0
    private let session: URLSession
    /// For calls that wait on FFmpeg: starting a program from the archive
    /// or restarting it elsewhere can take 20 s and more.
    private let slowSession: URLSession

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        // Go writes RFC 3339 with fractional seconds only when there are any.
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
            }
            return date
        }
        return d
    }()

    /// An RFC 3339 time as Go writes it: fractional seconds only when there
    /// are any, and "Z" or an offset ("-06:00", as a guide's source may
    /// keep its own).
    static func parseDate(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        // The format style's defaults read no colon in an offset. Made once:
        // a guide page parses thousands of times.
        if let date = isoPlain.date(from: text) { return date }
        return isoFractional.date(from: text)
    }

    // ISO8601DateFormatter is thread-safe once configured.
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    /// `protocolClasses` answer the client's requests in place of the
    /// network (tests, and the UI tests' canned server).
    init(base: URL, tokens: TokenStore = .keychain, protocolClasses: [AnyClass]? = nil) {
        self.base = base
        self.tokens = tokens
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        let slowConfig = URLSessionConfiguration.default
        slowConfig.timeoutIntervalForRequest = 90
        if let protocolClasses {
            config.protocolClasses = protocolClasses
            slowConfig.protocolClasses = protocolClasses
        }
        session = URLSession(configuration: config)
        slowSession = URLSession(configuration: slowConfig)
    }

    nonisolated var hasRefreshToken: Bool { tokens.read() != nil }

    /// The server, as a key for what the device keeps per server.
    nonisolated var serverKey: String { base.absoluteString }

    /// The server's path as a URL. A path the server sent that isn't a valid
    /// URL as it stands (an image path with a stray character) is escaped
    /// rather than crashing the app; one that still won't parse asks the
    /// server's root, which answers with an error the caller handles.
    func url(_ path: String) -> URL {
        if let url = URL(string: path, relativeTo: base) { return Self.web(url.absoluteURL) ?? base }
        let allowed = CharacterSet.urlPathAllowed.union(CharacterSet(charactersIn: "?&=%"))
        if let escaped = path.addingPercentEncoding(withAllowedCharacters: allowed),
           let url = URL(string: escaped, relativeTo: base) {
            return Self.web(url.absoluteURL) ?? base
        }
        return base
    }

    /// `url` if it is http or https. A server's path never names a local
    /// file or another scheme for the player to open.
    static func web(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    // MARK: Server

    /// The server's name, release and API version, asked without a token.
    func serverInfo() async throws -> ServerInfo {
        try await send("GET", "/api/v1/server", auth: false)
    }

    /// Whether the server is one this app can use. Throws when it can't be
    /// reached (or answers 5xx), so a caller can tell "too old" from "offline".
    func compatibility() async throws -> ServerCompat.Verdict {
        do {
            return ServerCompat.check(try await serverInfo())
        } catch ClientError.badResponse {
            return .notReeltinee
        } catch ClientError.server(let status, _, _) where (400..<500).contains(status) {
            return .notReeltinee
        }
    }

    // MARK: Pairing

    func pairStart(deviceName: String, deviceKind: String) async throws -> PairStart {
        try await send("POST", "/api/v1/auth/pair/start",
                       body: ["device_name": deviceName, "device_kind": deviceKind], auth: false)
    }

    /// nil while pending; the signed-in user once approved.
    func pairPoll(secret: String) async throws -> Me? {
        let poll: PairPoll = try await send("POST", "/api/v1/auth/pair/poll",
                                            body: ["device_secret": secret], auth: false)
        guard poll.status == "approved", let access = poll.accessToken, let refresh = poll.refreshToken else {
            return nil
        }
        store(access: access, refresh: refresh, expiresIn: poll.expiresIn ?? 900)
        return poll.user
    }

    /// Approves another device's pairing code as this signed-in viewer
    /// (Settings › Set Up Apple TV).
    /// The TV a code belongs to, as the server knows it; throws for a code
    /// no TV is waiting with (404) or one that expired (410).
    func pairLookup(code: String) async throws -> PairDevice {
        try await send("POST", "/api/v1/auth/pair/lookup", body: ["code": code])
    }

    /// Ends a pending code (server 1.4.0): it lasts only while the TV shows
    /// it (owner). Best effort: an older server
    /// without the call keeps its ten-minute limit.
    func pairCancel(secret: String) async {
        let _: Empty? = try? await send("POST", "/api/v1/auth/pair/cancel", body: ["device_secret": secret], auth: false)
    }

    func pairApprove(code: String) async throws {
        let _: Empty = try await send("POST", "/api/v1/auth/pair/approve", body: ["code": code])
    }

    func signOut() async {
        // A refresh in flight finishes first, so the token signed out is the
        // newest; the epoch then stops any later one from storing tokens
        // again.
        if let refreshTask { _ = try? await refreshTask.value }
        authEpoch += 1
        if let refresh = tokens.read() {
            let _: Empty? = try? await send("POST", "/api/v1/auth/logout",
                                            body: ["refresh_token": refresh], auth: false)
        }
        accessToken = nil
        accessExpiry = .distantPast
        tokens.write(nil)
        // Again: a refresh begun while the logout was in flight stores nothing.
        authEpoch += 1
    }

    // MARK: Library and playback

    /// One page of the guide: up to `limit` channels with their programs from..to.
    func guide(from: Date, to: Date, category: String?, cursor: String?, limit: Int = 100) async throws -> GuidePage {
        var path = "/api/v1/guide?from=\(Self.query(from.formatted(.iso8601)))&to=\(Self.query(to.formatted(.iso8601)))&limit=\(limit)"
        if let category, !category.isEmpty { path += "&category=\(Self.query(category))" }
        if let cursor, !cursor.isEmpty { path += "&cursor=\(Self.query(cursor))" }
        return try await send("GET", path)
    }

    func channelCategories() async throws -> [Category] {
        let list: CategoryList = try await send("GET", "/api/v1/categories?kind=channel")
        return list.categories
    }

    /// The refs of the user's newest favorites, as the web guide knows them.
    func favoriteRefs() async throws -> Set<String> {
        let home: Home = try await send("GET", "/api/v1/home")
        return Set(home.rows.first { $0.id == "favorites" }?.items.map(\.ref) ?? [])
    }

    /// What's on a channel now and next (GET /channels/{ref}/now).
    func nowNext(_ ref: String) async throws -> NowNext {
        try await send("GET", "/api/v1/channels/\(Self.query(ref))/now")
    }

    func preferences() async throws -> Preferences {
        try await send("GET", "/api/v1/me/preferences")
    }

    func setFavorite(_ ref: String, _ on: Bool) async throws {
        let _: Empty = try await send(on ? "PUT" : "DELETE", "/api/v1/items/\(Self.query(ref))/favorite")
    }

    /// Escapes a value for a query or one path segment (refs and cursors are opaque).
    /// `value` as one path segment: escaped as a query value is, and never
    /// the dot segments URL resolution would climb out with.
    static func segment(_ value: String) -> String {
        switch query(value) {
        case ".": return "%2E"
        case "..": return "%2E%2E"
        case let escaped: return escaped
        }
    }

    static func query(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// A channel live, or with `catchup` a past program of it from `startMs` in.
    /// `raw: false` asks for a live channel's own HLS in Safari's profile
    /// without the raw ingest: what AVPlayer plays, and so hands an AirPlay
    /// receiver (AirPlayPicture.swift).
    func play(_ ref: String, catchup: Programme? = nil, startMs: Int64 = 0, raw: Bool = true) async throws -> Ticket {
        guard let catchup else {
            return try await send("POST", "/api/v1/playback", body: PlayRequest(item: ref, raw: raw), slow: true)
        }
        // The raw ingest is a live channel's; a program from the archive is a
        // finite HLS session like a film's.
        return try await send("POST", "/api/v1/playback",
                              body: PlayRequest(item: ref, raw: false, startMs: startMs, catchup: CatchupRequest(catchup)),
                              slow: true)
    }

    /// A ticket for a Cast receiver: Chrome's profile, as the web casts what
    /// Chrome plays (H.264 and AAC as an MP4 file or fMP4 HLS), never the
    /// raw ingest or a file only the engine decodes. A film's or episode's
    /// names the version and the carried start as `playItem` does; never
    /// low data, which is the phone's own data, not the receiver's.
    func castTicket(_ ref: String, catchup: Programme? = nil, startMs: Int64 = 0, startDurationMs: Int64? = nil,
                    trailer: Bool = false, version: String? = nil, versionAuto: Bool = false,
                    streamedFallback: Bool = false, owned: Bool = false) async throws -> Ticket {
        try await send("POST", "/api/v1/playback",
                       body: PlayRequest(item: ref, profile: "chrome", raw: false, startMs: startMs,
                                         catchup: catchup.map { CatchupRequest($0) }, trailer: trailer ? true : nil,
                                         startDurationMs: startMs > 0 && (startDurationMs ?? 0) > 0 ? startDurationMs : nil,
                                         version: version,
                                         versionAuto: version != nil && versionAuto ? true : nil,
                                         streamedFallback: version != nil && streamedFallback ? true : nil,
                                         owned: owned ? true : nil),
                       slow: true)
    }

    func progress(_ ticket: String, positionMs: Int64, paused: Bool) async throws {
        let _: Empty = try await send("POST", "/api/v1/playback/\(Self.segment(ticket))/progress",
                                      body: PositionRequest(positionMs: positionMs, paused: paused))
    }

    /// Moves a catch-up session on the server: its playlist holds only what
    /// has been written, so a seek past that must start the archive there.
    func seek(_ ticket: String, positionMs: Int64) async throws -> SeekResult {
        try await send("POST", "/api/v1/playback/\(Self.segment(ticket))/seek", body: SeekRequest(positionMs: positionMs), slow: true)
    }

    func stop(_ ticket: String) async {
        let _: Empty? = try? await send("DELETE", "/api/v1/playback/\(Self.segment(ticket))")
    }

    // MARK: Recordings

    /// GET /dvr. Older servers lack it: the caller then shows no Record.
    func dvr() async throws -> DVRInfo {
        try await send("GET", "/api/v1/dvr")
    }

    /// Records a program of a channel, or with `series` ("all" or "new")
    /// every airing of it there.
    func record(channel: String, programme: Programme, series: String? = nil) async throws -> ScheduleResult {
        try await send("POST", "/api/v1/recordings",
                       body: ScheduleRequest(channel: channel, start: programme.start.formatted(.iso8601), series: series),
                       slow: true)
    }

    /// state is "finished", "scheduled" or "all".
    func recordings(state: String) async throws -> [Recording] {
        let list: RecordingList = try await send("GET", "/api/v1/recordings?state=\(Self.query(state))")
        return list.recordings ?? []
    }

    func recording(_ id: String) async throws -> Recording {
        try await send("GET", "/api/v1/recordings/\(Self.query(id))")
    }

    /// Cancels a scheduled recording, or stops or deletes one, file included.
    func deleteRecording(_ id: String) async throws {
        let _: Empty = try await send("DELETE", "/api/v1/recordings/\(Self.query(id))", slow: true)
    }

    func recordingSeries() async throws -> [RecordingSeries] {
        let list: RecordingSeriesList = try await send("GET", "/api/v1/recording-series")
        return list.series ?? []
    }

    /// Removes a series rule; its upcoming airings go, finished ones stay.
    func deleteSeries(_ id: String) async throws {
        let _: Empty = try await send("DELETE", "/api/v1/recording-series/\(Self.query(id))", slow: true)
    }

    // MARK: Films and series

    /// GET /home with its film and series rows (continue watching first).
    func libraryHome() async throws -> LibraryHome {
        try await send("GET", "/api/v1/home")
    }

    /// One page of films or series, as the web's Library grids ask for them:
    /// `decade` is a decade's first year (1990), 0 for every year before
    /// 1970; `unwatched` leaves out what the viewer has finished.
    func titles(_ kind: LibraryKind, sort: String, genre: String? = nil, decade: Int? = nil,
                unwatched: Bool = false, cursor: String?, limit: Int = 60) async throws -> ItemPage {
        var path = "/api/v1/\(kind.path)?sort=\(sort)&limit=\(limit)"
        if let genre, !genre.isEmpty { path += "&genre=\(Self.query(genre))" }
        if let decade { path += "&decade=\(decade)" }
        if unwatched { path += "&unwatched=true" }
        if let cursor, !cursor.isEmpty { path += "&cursor=\(Self.query(cursor))" }
        return try await send("GET", path)
    }

    /// A page of a query's films or series.
    func titles(_ q: TitleQuery, cursor: String?, limit: Int = 60) async throws -> ItemPage {
        try await titles(q.kind, sort: q.sort, genre: q.genre, decade: q.decade, unwatched: q.unwatched,
                         cursor: cursor, limit: limit)
    }

    /// GET /library/landing: genres, decades, collections and how many
    /// favorites, of one kind or (nil) both. Older servers lack it.
    func landing(_ kind: LibraryKind?) async throws -> LibraryLanding {
        try await send("GET", "/api/v1/library/landing" + (kind.map { "?kind=\($0.rawValue)" } ?? ""))
    }

    /// GET /collections/{ref}: a collection with its films and series.
    func collection(_ ref: String) async throws -> CollectionDetail {
        try await send("GET", "/api/v1/collections/\(Self.query(ref))")
    }

    /// GET /genres?kind=: the kind's genres, most titles first. Older
    /// servers lack it; the library then shows no genre chips or rows.
    func genres(_ kind: LibraryKind) async throws -> [Genre] {
        let list: GenreList = try await send("GET", "/api/v1/genres?kind=\(kind.rawValue)")
        return list.genres ?? []
    }

    func setPlayed(_ ref: String, _ on: Bool) async throws {
        let _: Empty = try await send(on ? "PUT" : "DELETE", "/api/v1/items/\(Self.query(ref))/played")
    }

    func search(_ text: String, limit: Int = 60) async throws -> SearchResult {
        let page: ItemPage = try await send("GET", "/api/v1/search?q=\(Self.query(text))&kinds=movie,series&limit=\(limit)")
        // Channels play from Live TV.
        return SearchResult(items: page.items.filter { $0.kind == "movie" || $0.kind == "series" },
                            incomplete: page.incomplete ?? false)
    }

    func item(_ ref: String) async throws -> ItemDetail {
        try await send("GET", "/api/v1/items/\(Self.query(ref))")
    }

    /// GET /items/{ref}/similar: "More like this" for a film or series,
    /// empty when the server's recommendations are off.
    func similar(_ ref: String, limit: Int = 20) async throws -> [LibraryItem] {
        let page: ItemPage = try await send("GET", "/api/v1/items/\(Self.query(ref))/similar?limit=\(limit)")
        return page.items.filter { $0.kind == "movie" || $0.kind == "series" }
    }

    func seasons(_ series: String) async throws -> [LibraryItem] {
        let page: ItemPage = try await send("GET", "/api/v1/series/\(Self.query(series))/seasons")
        return page.items
    }

    func episodes(_ series: String, season: String) async throws -> [LibraryItem] {
        let page: ItemPage = try await send("GET", "/api/v1/series/\(Self.query(series))/seasons/\(Self.query(season))/episodes")
        return page.items
    }

    func nextEpisode(_ ref: String) async throws -> NextEpisode {
        try await send("GET", "/api/v1/items/\(Self.query(ref))/next")
    }

    /// A film or an episode from `startMs` in, with the app's device profile.
    /// A trailer file asks Reeltinee to keep no watch state for it. `version`
    /// plays that version (`versionAuto`: the player chose it, and with
    /// `streamedFallback` a streamed copy because the owned one failed);
    /// `convert` asks for it converted. `lowData` holds it to low data
    /// mode's cap (the request's and the profile's); `owned` asks for the
    /// owned copy, never a streamed one the server would prefer; `maxHeight`
    /// is the Quality pick (0 for Auto).
    func playItem(_ ref: String, startMs: Int64, startDurationMs: Int64? = nil, trailer: Bool = false, version: String? = nil,
                  versionAuto: Bool = false, streamedFallback: Bool = false, convert: Bool = false,
                  lowData: Bool = false, owned: Bool = false, maxHeight: Int = 0) async throws -> Ticket {
        try await send("POST", "/api/v1/playback",
                       body: ItemPlayRequest(item: ref, startMs: max(startMs, 0),
                                             startDurationMs: startMs > 0 && (startDurationMs ?? 0) > 0 ? startDurationMs : nil,
                                             profile: lowData ? DeviceProfile.aether.lowData : DeviceProfile.aether,
                                             trailer: trailer ? true : nil,
                                             version: version,
                                             versionAuto: version != nil && versionAuto ? true : nil,
                                             streamedFallback: version != nil && streamedFallback ? true : nil,
                                             convert: convert ? true : nil,
                                             maxHeight: QualitySetting.maxHeight(pick: maxHeight, lowData: lowData),
                                             lowData: lowData ? true : nil,
                                             owned: owned ? true : nil),
                       slow: true)
    }

    /// Ends a film's or episode's ticket where it got to, which is what
    /// Reeltinee keeps for resume and watched.
    func stop(_ ticket: String, positionMs: Int64) async {
        let _: Empty? = try? await send("DELETE", "/api/v1/playback/\(Self.segment(ticket))",
                                        body: StopRequest(positionMs: max(positionMs, 0)))
    }

    func imageData(_ path: String) async throws -> Data {
        try await raw("GET", path, body: nil, auth: true).0
    }

    // MARK: Plumbing

    /// Whether two URLs share scheme, host and port (the default port when absent).
    nonisolated static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ u: URL) -> Int? { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : u.scheme?.lowercased() == "http" ? 80 : nil) }
        return a.scheme?.lowercased() == b.scheme?.lowercased()
            && a.host?.lowercased() == b.host?.lowercased()
            && port(a) == port(b)
    }

    private struct Empty: Decodable {}

    private func store(access: String, refresh: String, expiresIn: Int) {
        accessToken = access
        // A minute's margin so a request never leaves with a token about to lapse.
        accessExpiry = Date().addingTimeInterval(TimeInterval(max(expiresIn - 60, 30)))
        tokens.write(refresh)
    }

    private func validAccessToken() async throws -> String {
        if let accessToken, accessExpiry > Date() { return accessToken }
        try await refresh()
        guard let accessToken else { throw ClientError.signedOut }
        return accessToken
    }

    /// One refresh at a time: a rotated refresh token reused past the
    /// server's 30 s grace ends the session.
    private func refresh() async throws {
        if let refreshTask { return try await refreshTask.value }
        let epoch = authEpoch
        let task = Task {
            guard let token = self.tokens.read() else { throw ClientError.signedOut }
            do {
                let t: Tokens = try await self.send("POST", "/api/v1/auth/refresh",
                                                    body: ["refresh_token": token], auth: false)
                guard self.authEpoch == epoch else { throw ClientError.signedOut }
                self.store(access: t.accessToken, refresh: t.refreshToken, expiresIn: t.expiresIn)
            } catch ClientError.server(let status, _, _) where status == 401 {
                self.tokens.write(nil)
                throw ClientError.signedOut
            }
        }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }

    private func send<T: Decodable>(_ method: String, _ path: String, body: (any Encodable)? = nil,
                                    auth: Bool = true, slow: Bool = false) async throws -> T {
        var (data, response, sent) = try await raw(method, path, body: body, auth: auth, slow: slow)
        if response.statusCode == 401, auth {
            // The access token was revoked or lapsed early: refresh once and retry.
            // Only the token this request sent is dropped: another request may
            // have refreshed it meanwhile.
            if accessToken == sent { accessToken = nil }
            (data, response, _) = try await raw(method, path, body: body, auth: auth, slow: slow)
        }
        if response.statusCode == 429 {
            let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 5
            throw ClientError.busy(retryAfter: wait)
        }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401, auth { throw ClientError.signedOut }
            if let e = try? Self.decoder.decode(APIErrorBody.self, from: data) {
                throw ClientError.server(status: response.statusCode, code: e.error.code, message: e.error.message)
            }
            throw ClientError.server(status: response.statusCode, code: "http",
                                     message: "Your server answered \(response.statusCode).")
        }
        if T.self == Empty.self { return Empty() as! T }
        do { return try Self.decoder.decode(T.self, from: data) } catch { throw ClientError.badResponse }
    }

    private func raw(_ method: String, _ path: String, body: (any Encodable)?,
                     auth: Bool, slow: Bool = false) async throws -> (Data, HTTPURLResponse, String?) {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = try Self.encoder.encode(body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // The token goes to the chosen server only: an absolute URL it hands back
        // (an image on another host) is asked for without it.
        var sent: String?
        if auth, let target = req.url, Self.sameOrigin(target, base) {
            let token = try await validAccessToken()
            sent = token
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await (slow ? slowSession : session).data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ClientError.badResponse }
        return (data, http, sent)
    }
}
