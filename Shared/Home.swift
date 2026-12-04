import SwiftUI

// Home, where the app opens, as the web's Home page (web/src/pages/Home.tsx,
// web/src/lib/home.ts; rows the owner picked on 2026-12-01): the header
// every tab shares, then Continue Watching (what you were watching, the next
// episodes, then up to three of your channels live now, one card type),
// Unfinished series (then Start a series), Your channels, Favorites, Top rated
// you haven't seen, New films and New episodes. Never "Because you watched"
// (owner, 2026-11-29). On Apple TV the focused Continue Watching card fills
// the backdrop above the row.

// MARK: - Tabs

/// The signed-in app's tabs. On Apple TV they're the standard bar along
/// the top; Menu from a tab's content goes there.
enum AppTab: String, Hashable {
    case home
    case live
    case library
    case settings
}

private struct SelectTabKey: EnvironmentKey {
    static let defaultValue: (AppTab) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Switches the app's tab: Home's Guide buttons go to Live TV.
    var selectTab: (AppTab) -> Void {
        get { self[SelectTabKey.self] }
        set { self[SelectTabKey.self] = newValue }
    }
}

/// The signed-in app: Home, Live TV (the guide and recordings) and the
/// Library of films and series; Settings is a tab on Apple TV and opens from
/// the header's account button on iPhone and iPad.
struct HomeView: View {
    /// Kept by the scene, so a new theme (which rebuilds the screens) stays on Settings.
    @SceneStorage("tab") private var tab: AppTab = .home
    @ObservedObject private var items = ItemPlayer.shared

    var body: some View {
        TabView(selection: $tab) {
            HomeTab()
                .tabItem { Label("Home", systemImage: "house") }
                .tag(AppTab.home)
            GuideView()
                .tabItem { Label("Live TV", systemImage: "tv") }
                .tag(AppTab.live)
            LibraryView()
                .tabItem { Label("Library", systemImage: "film.stack") }
                .tag(AppTab.library)
            #if os(tvOS)
            // Apple TV keeps Settings in its tab bar; iPhone and iPad open it
            // from the account button in every tab's header (RootHeader).
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
            #endif
        }
        .environment(\.selectTab, { tab = $0 })
        #if os(iOS)
        // A tab kept from before Settings left the tab bar.
        .onAppear { if tab == .settings { tab = .home } }
        #endif
        // Films and episodes play over every tab: Home and the Library both start them.
        .fullScreenCover(isPresented: Binding(
            get: { items.item != nil },
            set: { if !$0 { items.close() } }
        )) {
            ItemPlayerView()
        }
    }
}

// MARK: - Recent channels

/// The channels played lately, newest first, kept on the device per
/// server: Reeltinee keeps no list of channels played (its watch state is for
/// films and episodes), so this is the app's own, as the web's is the
/// browser's.
enum RecentChannels {
    static let limit = 12

    private static func key(_ server: String) -> String { "recentChannels:" + server }

    static func list(server: String) -> [String] {
        let stored = UserDefaults.standard.stringArray(forKey: key(server)) ?? []
        return Array(stored.filter { !$0.isEmpty }.prefix(limit))
    }

    /// The channel goes to the front.
    static func remember(_ ref: String, server: String) {
        guard !ref.isEmpty else { return }
        let next = [ref] + list(server: server).filter { $0 != ref }
        UserDefaults.standard.set(Array(next.prefix(limit)), forKey: key(server))
    }
}

// MARK: - Model

/// Home's state: GET /home (continue watching, up next, favorite and recent
/// channels, recently added), the guide's hidden channels, and what's on each
/// shown channel from GET /channels/{ref}/now, asked again as programs end.
@MainActor
final class HomeModel: ObservableObject {
    /// A channel live now, as a card: the channel, what's on and what's next.
    struct LiveCard: Identifiable, Equatable {
        let channel: Channel
        let now: Programme
        let next: Programme?

        var id: String { channel.ref }
    }

    /// A card in Continue Watching (as the web's
    /// continueCards): a title to resume, the next episode of a series, or a
    /// channel live now.
    enum ContinueCard: Identifiable, Equatable {
        case resume(LibraryItem)
        case next(LibraryItem)
        case live(LiveCard)

        var id: String {
            switch self {
            case .resume(let item): return "resume-" + item.ref
            case .next(let item): return "next-" + item.ref
            case .live(let card): return "live-" + card.id
            }
        }
    }

    /// How many live cards Continue Watching ends with at most.
    static let liveInRow = 3
    /// How many channels Your channels asks about at most.
    static let yourChannelsMax = 12

    @Published private(set) var library: LibraryHome?
    /// GET /home has answered, or failed.
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    /// A refresh after Home had loaded failed: what's shown is from
    /// `lastLoaded`, and Home says so (ServerProblem's words).
    @Published private(set) var refreshError: String?
    /// When GET /home last answered.
    @Published private(set) var lastLoaded: Date?
    /// The favorite channels, for the live cards' long-press menu: GET /home's
    /// favorites row, then what the menu changed.
    @Published private(set) var favorites: Set<String> = []
    /// GET /dvr: whether the menu offers Record. Nil on older servers.
    @Published private(set) var dvr: DVRInfo?
    /// What a Record from the menu came back with: an error or a warning.
    @Published var menuMessage: String?
    @Published private(set) var hidden: Set<String> = []
    @Published private(set) var recent: [String] = []
    /// What's on each channel as last seen, by ref.
    @Published private(set) var nowNext: [String: NowNext] = [:]
    /// The channels that have answered, or failed to.
    @Published private(set) var settled: Set<String> = []
    @Published private(set) var now = Date()

    let client: ReeltineeClient
    private let onSignedOut: () -> Void

    init(client: ReeltineeClient, onSignedOut: @escaping () -> Void) {
        self.client = client
        self.onSignedOut = onSignedOut
        recent = RecentChannels.list(server: client.serverKey)
    }

    func load() async {
        readRecent()
        async let h = client.libraryHome()
        async let p = try? client.preferences()
        async let d = try? client.dvr()
        do {
            let value = try await h
            library = value
            error = nil
            refreshError = nil
            lastLoaded = Date()
            favorites = Set(favoriteChannels)
        } catch ClientError.signedOut {
            onSignedOut()
            return
        } catch {
            if Task.isCancelled { return }
            let words = ServerProblem.describe(error, server: client.base)
            // Shown already: Home keeps it, and says it's from before.
            if library == nil { self.error = words } else { refreshError = words }
        }
        let (prefs, dvrInfo) = await (p, d)
        if let prefs { hidden = Set(prefs.hiddenChannels ?? []) }
        if let dvrInfo { dvr = dvrInfo }
        now = Date()
        loaded = true
    }

    // MARK: Long-press actions

    /// Adds or removes the channel (or a title) from the favorites.
    func toggleFavorite(_ ref: String) async {
        let on = !favorites.contains(ref)
        do {
            try await client.setFavorite(ref, on)
            if on { favorites.insert(ref) } else { favorites.remove(ref) }
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            menuMessage = ServerProblem.describe(error, server: client.base)
        }
    }

    /// A title to the favorites: titles in Home's rows carry no favorite
    /// state, so this only adds (PUT is idempotent).
    func addFavorite(_ ref: String) async {
        do {
            try await client.setFavorite(ref, true)
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            menuMessage = ServerProblem.describe(error, server: client.base)
        }
    }

    /// Marks a film or episode played, which takes it off Continue
    /// watching, then loads Home again.
    func markPlayed(_ ref: String) async {
        do {
            try await client.setPlayed(ref, true)
            await load()
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            menuMessage = ServerProblem.describe(error, server: client.base)
        }
    }

    /// What's on the channel may be recorded: the user may record, the
    /// channel records, and it hasn't been already.
    func mayRecord(_ card: LiveCard) -> Bool {
        guard dvr?.canRecord == true, recordable.contains(card.channel.ref) else { return false }
        return card.now.recording == nil && card.now.stop > Date()
    }

    /// Records what's on the channel, or with `series` ("all" or "new")
    /// every airing of it there, then asks what's on again for its mark.
    func record(_ card: LiveCard, series: String? = nil) async {
        let p = card.now
        do {
            let result = try await client.record(channel: card.channel.ref, programme: p, series: series)
            if let d = try? await client.nowNext(card.channel.ref) { take(d) }
            let warnings = (result.warnings ?? []).map(\.message).filter { !$0.isEmpty }
            if !warnings.isEmpty { menuMessage = warnings.joined(separator: "\n") }
            NotificationCenter.default.post(name: .reeltineeRecordingsChanged, object: nil)
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            menuMessage = error is ClientError ? error.localizedDescription
                : ServerProblem.describe(error, server: client.base)
        }
    }

    /// The channels whose programs the user may record (NowNext's `recordable`).
    @Published private(set) var recordable: Set<String> = []

    private func take(_ d: NowNext) {
        nowNext[d.channel.ref] = d
        if d.recordable == true { recordable.insert(d.channel.ref) } else { recordable.remove(d.channel.ref) }
    }

    /// The recent channels again, after the player has closed.
    func readRecent() {
        let list = RecentChannels.list(server: client.serverKey)
        if list != recent { recent = list }
    }

    // MARK: Choices

    /// A row's channels, or nil when GET /home has no such row (older servers).
    private func channelRow(_ id: String) -> [String]? {
        library?.rows.first { $0.id == id }.map { $0.items.filter { $0.kind == "channel" }.map(\.ref) }
    }

    var favoriteChannels: [String] { channelRow("favorites") ?? [] }

    /// refs less the hidden ones and repeats, at most max.
    private func keep(_ refs: [String], max: Int) -> [String] {
        Array(Self.unique(refs.filter { !$0.isEmpty && !hidden.contains($0) }).prefix(max))
    }

    /// The channels Continue Watching's live cards may come from: played
    /// lately here, then the server's recent_channels (every device's); with
    /// none, the server's on_now row. Twice liveInRow are asked about, as
    /// some will have nothing on.
    var liveRowRefs: [String] {
        let watched = keep(recent + (channelRow("recent_channels") ?? []), max: Self.liveInRow * 2)
        guard loaded else { return watched }
        return watched.isEmpty ? keep(channelRow("on_now") ?? [], max: Self.liveInRow * 2) : watched
    }

    /// Your channels (owner, 2026-12-01): the favorite channels, then
    /// the ones watched most (the server's recent_channels), then the most
    /// watched (on_now's order), so the row stays filled; less the hidden ones.
    var yourChannelRefs: [String] {
        keep(HomeRows.yourChannelCandidates(library), max: Self.yourChannelsMax)
    }

    /// Every channel whose now-and-next Home asks for.
    var asked: [String] { Self.unique(liveRowRefs + yourChannelRefs) }

    /// The channels of refs with something on now, in refs' order, at most max.
    private func liveCards(_ refs: [String], max: Int) -> [LiveCard] {
        var out: [LiveCard] = []
        for ref in refs where out.count < max {
            if let d = nowNext[ref], let on = Self.airing(d.now, at: now) {
                out.append(LiveCard(channel: d.channel, now: on, next: d.next))
            }
        }
        return out
    }

    /// Continue Watching: the server's continue_watching row in its order
    /// (what was played last first), then its up_next episodes not already
    /// there, then up to liveInRow channels live now.
    var continueCards: [ContinueCard] {
        let cont = continueWatching
        var out = cont.map(ContinueCard.resume)
        let seen = Set(cont.map(\.ref))
        out += upNext.filter { !seen.contains($0.ref) }.map(ContinueCard.next)
        return out + liveCards(liveRowRefs, max: Self.liveInRow).map(ContinueCard.live)
    }

    /// The live cards in Continue Watching.
    private var rowLive: [LiveCard] { liveCards(liveRowRefs, max: Self.liveInRow) }

    /// Unfinished series, made from up_next: the next episode of each series
    /// started and not finished, one card per series (the web's unfinishedSeries).
    var unfinishedSeries: [LibraryItem] { HomeRows.unfinishedSeries(library) }

    /// Start a series, after the unfinished ones in the same row.
    var startSeries: [LibraryItem] { HomeRows.startSeries(library) }

    /// Your channels live now. A channel live in Continue Watching stays
    /// here too (owner, 2026-12-01).
    var yourChannels: [LiveCard] { liveCards(yourChannelRefs, max: Self.yourChannelsMax) }

    /// Every live card on Home, for channel up and down in the player.
    var lineup: [LiveCard] {
        var seen = Set<String>()
        return (rowLive + yourChannels).filter { seen.insert($0.id).inserted }
    }

    /// The live cards are still coming: some asked channel hasn't answered.
    var liveLoading: Bool { asked.contains { !settled.contains($0) } }

    func row(_ id: String) -> [LibraryItem] {
        (library?.rows.first { $0.id == id }?.items ?? []).filter { $0.kind != "channel" }
    }

    func rowTitle(_ id: String) -> String? { library?.rows.first { $0.id == id }?.title }

    var continueWatching: [LibraryItem] { row("continue_watching") }
    /// Favorites' films and series (its channels lead Your channels).
    var favoriteTitles: [LibraryItem] { HomeRows.titles(library, "favorites") ?? [] }
    var topRatedUnseen: [LibraryItem] { HomeRows.topRatedUnseen(library) }
    var newFilms: [LibraryItem] { HomeRows.newTitles(library).films }
    var newEpisodes: [LibraryItem] { HomeRows.newTitles(library).series }
    /// The next episode of each series being watched (up_next), newest aired first.
    var upNext: [LibraryItem] { row("up_next") }

    /// Nothing at all to show.
    var empty: Bool {
        loaded && error == nil && !liveLoading && continueCards.isEmpty && unfinishedSeries.isEmpty
            && startSeries.isEmpty && yourChannels.isEmpty && favoriteTitles.isEmpty && topRatedUnseen.isEmpty
            && newFilms.isEmpty && newEpisodes.isEmpty
    }

    /// What's on the channel now, if the guide knows.
    func airingNow(_ ref: String) -> Programme? { Self.airing(nowNext[ref]?.now, at: now) }

    /// Home has shown: the launch intro may finish.
    func noteShown() {
        LaunchGate.shared.settle()
    }

    // MARK: Now and next

    /// Asks what's on each of refs, and again just after the first program
    /// ends; until the task is cancelled (refs changed, or Home left).
    func follow(_ refs: [String]) async {
        guard !refs.isEmpty else { return }
        let client = self.client
        while !Task.isCancelled {
            let got: [(String, NowNext?)] = await withTaskGroup(of: (String, NowNext?).self) { group in
                for ref in refs {
                    group.addTask { (ref, try? await client.nowNext(ref)) }
                }
                var out: [(String, NowNext?)] = []
                for await result in group { out.append(result) }
                return out
            }
            if Task.isCancelled { return }
            now = Date()
            var answers: [NowNext] = []
            for (ref, d) in got {
                // A failed ask keeps what was seen: what's on is checked against the clock.
                if let d {
                    take(d)
                    answers.append(d)
                }
                settled.insert(ref)
            }
            let wait = answers.isEmpty ? 60 : Self.refreshIn(answers, now: now)
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    /// Just after the first program on now ends (or the next begins),
    /// within 5 seconds and 10 minutes; sooner while a guide still loads.
    static func refreshIn(_ list: [NowNext], now: Date) -> TimeInterval {
        var wait: TimeInterval = 600
        for d in list {
            if let ends = d.now?.stop ?? d.next?.start {
                wait = min(wait, ends.timeIntervalSince(now) + 1)
            }
            if d.incomplete == true { wait = min(wait, 30) }
        }
        return max(wait, 5)
    }

    /// The program, if it's on at `now`.
    static func airing(_ p: Programme?, at now: Date) -> Programme? {
        guard let p, p.start <= now, now < p.stop else { return nil }
        return p
    }

    private static func unique(_ refs: [String]) -> [String] {
        var seen = Set<String>()
        return refs.filter { seen.insert($0).inserted }
    }
}

// MARK: - Rows

/// Home's rows from GET /home, apart from any UI, as the web's lib/home.ts
/// (owner, 2026-12-01): what each row holds, and what an older
/// server without the newer rows gets instead.
enum HomeRows {
    /// A row's films and series (no channels), or nil when the server didn't send it.
    static func titles(_ home: LibraryHome?, _ id: String) -> [LibraryItem]? {
        home?.rows.first { $0.id == id }.map { $0.items.filter { $0.kind != "channel" } }
    }

    /// A row's channels, or nil when the server didn't send it.
    static func channels(_ home: LibraryHome?, _ id: String) -> [String]? {
        home?.rows.first { $0.id == id }.map { $0.items.filter { $0.kind == "channel" }.map(\.ref) }
    }

    /// Your channels, before the hidden ones and repeats are dropped:
    /// favorites, then recent_channels (watched most), then on_now (the most
    /// watched).
    static func yourChannelCandidates(_ home: LibraryHome?) -> [String] {
        (channels(home, "favorites") ?? []) + (channels(home, "recent_channels") ?? [])
            + (channels(home, "on_now") ?? [])
    }

    /// The next episode of each series in progress (up_next), once per series.
    static func unfinishedSeries(_ home: LibraryHome?) -> [LibraryItem] {
        var seen = Set<String>()
        return (titles(home, "up_next") ?? []).filter { item in
            guard let series = item.series, !series.isEmpty else { return false }
            return seen.insert(series).inserted
        }
    }

    /// Start a series: the server's start_series row (unwatched series from
    /// the libraries, best rated first), less any already unfinished.
    static func startSeries(_ home: LibraryHome?) -> [LibraryItem] {
        let begun = Set(unfinishedSeries(home).compactMap(\.series))
        return (titles(home, "start_series") ?? []).filter { !begun.contains($0.ref) }
    }

    /// A Start a series card's line: "Start S1 E1 · ★ 8.5", the rating left out when unknown.
    static func startLine(_ item: LibraryItem) -> String {
        guard let r = item.rating, r > 0 else { return "Start S1 E1" }
        return "Start S1 E1 · ★ " + String(format: "%.1f", r)
    }

    /// Top rated you haven't seen: the server's top_rated (which leaves out
    /// what was started or finished), less anything in Continue Watching.
    static func topRatedUnseen(_ home: LibraryHome?) -> [LibraryItem] {
        let cont = Set((titles(home, "continue_watching") ?? []).map(\.ref))
        return (titles(home, "top_rated") ?? []).filter { !cont.contains($0.ref) }
    }

    /// New films and New episodes: new_films and new_series; from an older
    /// server without them, recently_added split by kind.
    static func newTitles(_ home: LibraryHome?) -> (films: [LibraryItem], series: [LibraryItem]) {
        let recent = titles(home, "recently_added") ?? []
        return (titles(home, "new_films") ?? recent.filter { $0.kind == "movie" },
                titles(home, "new_series") ?? recent.filter { $0.kind == "series" })
    }
}

// MARK: - Server problems

/// What to tell the viewer when the server can't be reached or fails, in
/// place of the system's words ("The request timed out."): which server,
/// and what to check.
enum ServerProblem {
    /// The server as the viewer typed it: its host, and the port if any.
    static func name(_ server: URL) -> String {
        let host = server.host(percentEncoded: false) ?? server.absoluteString
        return server.port.map { "\(host):\($0)" } ?? host
    }

    @MainActor
    static func describe(_ error: Error, server: URL) -> String {
        let at = name(server)
        let model = UIDevice.current.model
        let device = "this \(model)"
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return "This \(model) is offline. Connect to Wi-Fi, then try again."
            case .cannotFindHost, .dnsLookupFailed:
                return "Can't find your Reeltinee server at \(at). Check the address in Settings, and that \(device) is on the server's network."
            case .cannotConnectToHost, .timedOut, .networkConnectionLost:
                return "Can't reach your Reeltinee server at \(at). Check that the server is on, and that \(device) is on its network."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
                return "Can't make a secure connection to your Reeltinee server at \(at). Check the server's certificate."
            default:
                return "Can't reach your Reeltinee server at \(at). Check that the server is on, then try again."
            }
        }
        if let e = error as? ClientError {
            switch e {
            case .server(let status, _, _) where status >= 500:
                return "Your Reeltinee server at \(at) ran into a problem (\(status)). Try again in a moment."
            case .badResponse:
                return "Your Reeltinee server at \(at) sent an answer this app doesn't understand. It may need updating."
            default:
                return e.localizedDescription
            }
        }
        return "Something went wrong talking to your Reeltinee server at \(at). Try again."
    }
}

// MARK: - Formatting

enum LiveFormat {
    /// "7:15 – 10:30 PM": the start's AM or PM left out when the stop's is the same.
    static func times(_ p: Programme) -> String {
        let cal = Calendar.current
        let samePeriod = cal.isDate(p.start, inSameDayAs: p.stop)
            && (cal.component(.hour, from: p.start) < 12) == (cal.component(.hour, from: p.stop) < 12)
        let start = samePeriod
            ? p.start.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
            : p.start.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(p.stop.formatted(date: .omitted, time: .shortened))"
    }

    /// The channel as the guide names it: its number, then its name.
    static func name(_ c: Channel) -> String {
        [c.numberText, c.title].compactMap { $0 }.joined(separator: " ")
    }

    /// How far through the program is at `date`, 0...1.
    static func fraction(_ p: Programme, at date: Date) -> Double {
        let total = p.stop.timeIntervalSince(p.start)
        guard total > 0 else { return 0 }
        return min(max(date.timeIntervalSince(p.start) / total, 0), 1)
    }
}
