import SwiftUI

// Home, where the app opens, as the web's Home page (web/src/pages/Home.tsx,
// web/src/lib/home.ts): a hero that alternates what's on now with library
// picks, then rows. The hero's first slide is a channel with something on
// now (played lately on this device, then the server's recent channels,
// then On now's); then the library's pick and up to two more. Under it
// "On now" (the server's on_now row, or without it the favorite channels,
// or with none the channels played lately), then Continue watching, Up
// next, any "Because you watched" rows, the sources' shelves, Coming soon
// (titles yet to come out, each poster with its date), Today's pick
// and Recently added (Home suggests, the Library lists).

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

/// The signed-in app: Home, Live TV (the guide), the Library of films and
/// series, and Settings.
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
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .environment(\.selectTab, { tab = $0 })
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

/// Home's state: GET /home (favorite channels, continue watching, recently
/// added), the guide's hidden channels, and what's on each shown channel
/// from GET /channels/{ref}/now, a dozen at most, asked again as programs end.
@MainActor
final class HomeModel: ObservableObject {
    /// A hero slide: a channel with something on now, or a title from the library.
    enum Hero: Equatable, Identifiable {
        case live(Channel, Programme)
        case title(HeroPick)

        var id: String {
            switch self {
            case .live(let c, _): return "live-" + c.ref
            case .title(let p): return "title-" + p.item.ref
            }
        }

        /// What VoiceOver says for the slide: "Live, 11 CBS 11, Thursday Night Football".
        var spoken: String {
            switch self {
            case .live(let c, let p): return "Live, \(LiveFormat.name(c)), \(p.title)"
            case .title(let p): return "\(p.resuming ? "Continue watching" : "Recently added"), \(p.item.title)"
            }
        }
    }

    /// A card in the On now row: a channel, and what's on it if the guide knows.
    struct OnNowCard: Identifiable, Equatable {
        let channel: Channel
        let now: Programme?

        var id: String { channel.ref }
    }

    static let onNowMax = 12
    /// Hero slides at most: one live, the rest from the library.
    static let slidesMax = 4
    /// Channels from each recent list tried for the live slide.
    static let liveTries = 3

    @Published private(set) var library: LibraryHome?
    /// GET /home has answered, or failed.
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    /// A refresh after Home had loaded failed: what's shown is from
    /// `lastLoaded`, and Home says so (ServerProblem's words).
    @Published private(set) var refreshError: String?
    /// When GET /home last answered.
    @Published private(set) var lastLoaded: Date?
    /// The favorite channels, for On now's long-press menu: GET /home's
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
    /// The hero has been shown once: from then on it isn't held back for a
    /// channel's answer, so coming back from the player never flashes a skeleton.
    @Published private(set) var heroShown = false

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
    func mayRecord(_ card: OnNowCard) -> Bool {
        guard dvr?.canRecord == true, recordable.contains(card.channel.ref), let p = card.now else { return false }
        return p.recording == nil && p.stop > Date()
    }

    /// Records what's on the channel, or with `series` ("all" or "new")
    /// every airing of it there, then asks what's on again for its mark.
    func record(_ card: OnNowCard, series: String? = nil) async {
        guard let p = card.now else { return }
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

    /// The On now row's channels: the server's on_now row (favorites, then
    /// the most watched, never empty while there are channels); without it
    /// the favorite channels, or the recent ones when there are none. Less
    /// those hidden from the guide. It waits for GET /home, so it doesn't
    /// show the recent ones and then swap.
    var rowRefs: [String] {
        guard loaded else { return [] }
        let server = (channelRow("on_now") ?? []).filter { !hidden.contains($0) }
        let favs = favoriteChannels.filter { !hidden.contains($0) }
        let refs = !server.isEmpty ? server : !favs.isEmpty ? favs : recent.filter { !hidden.contains($0) }
        return Array(Self.unique(refs).prefix(Self.onNowMax))
    }

    /// The live slide's candidates in order: played lately here, then the
    /// server's recent channels (every device's), then On now's.
    var liveRefs: [String] {
        guard loaded else { return Array(recent.prefix(Self.liveTries)) }
        let server = (channelRow("recent_channels") ?? []).filter { !hidden.contains($0) }
        return Self.unique(Array(recent.prefix(Self.liveTries)) + Array(server.prefix(Self.liveTries)) + rowRefs)
    }

    /// Every channel whose now-and-next Home asks for.
    var asked: [String] { Self.unique(liveRefs + rowRefs) }

    /// The live slide: the first candidate with something on now, once
    /// every candidate before it has answered, so it isn't swapped a moment
    /// later. `decided` is false while that's still unknown.
    private var live: (hero: Hero?, decided: Bool) {
        for ref in liveRefs {
            if let d = nowNext[ref], let p = Self.airing(d.now, at: now) { return (.live(d.channel, p), true) }
            if !settled.contains(ref) { return (nil, false) }
        }
        return (nil, true)
    }

    /// The hero waits for the live slide the first time, so the slides
    /// aren't swapped a moment later.
    var heroKnown: Bool { loaded && (heroShown || live.decided) }

    /// The hero's slides: the live one, then the library's pick and up to
    /// two more, taken in turn from recently added and continue watching so
    /// a long continue watching doesn't fill them all.
    var heroes: [Hero] {
        var picks: [HeroPick] = []
        if let first = HeroPick.pick(library, filter: .all) { picks.append(first) }
        let added = recentlyAdded.map { HeroPick(item: $0, resuming: false) }
        let watching = continueWatching.map { HeroPick(item: $0, resuming: true) }
        for i in 0..<max(added.count, watching.count) {
            if i < added.count { picks.append(added[i]) }
            if i < watching.count { picks.append(watching[i]) }
        }
        var seen = Set<String>()
        let titles = picks.filter { seen.insert($0.item.ref).inserted }.prefix(Self.slidesMax - 1)
        return Array(((live.hero.map { [$0] } ?? []) + titles.map(Hero.title)).prefix(Self.slidesMax))
    }

    /// The first slide.
    var hero: Hero? { heroes.first }

    /// The row's cards in its order: each channel that has answered.
    var cards: [OnNowCard] {
        rowRefs.compactMap { ref in
            nowNext[ref].map { OnNowCard(channel: $0.channel, now: Self.airing($0.now, at: now)) }
        }
    }

    var rowLoading: Bool {
        !loaded || (cards.isEmpty && rowRefs.contains { !settled.contains($0) })
    }

    func row(_ id: String) -> [LibraryItem] {
        (library?.rows.first { $0.id == id }?.items ?? []).filter { $0.kind != "channel" }
    }

    func rowTitle(_ id: String) -> String? { library?.rows.first { $0.id == id }?.title }

    var continueWatching: [LibraryItem] { row("continue_watching") }
    var recentlyAdded: [LibraryItem] { row("recently_added") }
    /// The next episode of each series being watched (up_next), newest aired first.
    var upNext: [LibraryItem] { row("up_next") }

    /// The day's themed pick of films (todays_pick), titled as its theme;
    /// nil when the server sends none.
    var todaysPick: LibraryHome.Row? {
        guard let r = library?.rows.first(where: { $0.id == "todays_pick" }) else { return nil }
        let items = r.items.filter { $0.kind != "channel" }
        return items.isEmpty ? nil : LibraryHome.Row(id: r.id, title: r.title, items: items)
    }

    /// The "Because you watched" rows (because_you_watched, then _2 and on), in the server's order.
    var becauseRows: [LibraryHome.Row] {
        (library?.rows ?? []).filter { $0.id.hasPrefix("because_you_watched") && !$0.items.isEmpty }
    }

    /// The server's own extra rows (shelf_…), in the server's order.
    var shelfRows: [LibraryHome.Row] {
        (library?.rows ?? []).filter { $0.id.hasPrefix("shelf_") && !$0.items.isEmpty }
    }

    /// Titles yet to come out (coming_soon), after the shelves; nil when
    /// the server sends none or it's empty.
    var comingSoon: LibraryHome.Row? {
        guard let r = library?.rows.first(where: { $0.id == "coming_soon" }) else { return nil }
        let items = r.items.filter { $0.kind != "channel" }
        return items.isEmpty ? nil : LibraryHome.Row(id: r.id, title: r.title.isEmpty ? "Coming soon" : r.title, items: items)
    }

    /// Nothing at all to show.
    var empty: Bool {
        loaded && error == nil && hero == nil && cards.isEmpty && !rowLoading
            && continueWatching.isEmpty && upNext.isEmpty && becauseRows.isEmpty && shelfRows.isEmpty
            && comingSoon == nil && todaysPick == nil && recentlyAdded.isEmpty
    }

    /// What's on the channel now, if the guide knows.
    func airingNow(_ ref: String) -> Programme? { Self.airing(nowNext[ref]?.now, at: now) }

    func noteHeroShown() {
        if !heroShown { heroShown = true }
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
