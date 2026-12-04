import SwiftUI

/// Sizes of Home's own pieces; the rest are the library's.
enum HomeMetrics {
    #if os(tvOS)
    /// tvOS's smallest text, caption2.
    static let badgeFont: CGFloat = 23
    static let badgeInset: CGFloat = 14
    static let bar: CGFloat = 5
    #else
    static let badgeFont: CGFloat = LibraryMetrics.pad ? 13 : 11
    static let badgeInset: CGFloat = LibraryMetrics.pad ? 10 : 8
    static let bar: CGFloat = LibraryMetrics.pad ? 4 : 3
    #endif
}

/// The Home tab.
struct HomeTab: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        HomeScreen(client: app.client) { Task { await app.signOut() } }
            .id(ObjectIdentifier(app.client))
    }
}

private struct HomeScreen: View {
    @StateObject private var model: HomeModel
    @ObservedObject private var items = ItemPlayer.shared
    @ObservedObject private var live = LivePlayer.shared
    private let client: ReeltineeClient

    init(client: ReeltineeClient, signOut: @escaping () -> Void) {
        self.client = client
        _model = StateObject(wrappedValue: HomeModel(client: client, onSignedOut: signOut))
    }

    var body: some View {
        NavigationStack {
            HomePage(model: model, client: client)
                .navigationDestination(for: LibraryRoute.self) { route in
                    libraryDestination(route, client: client)
                }
        }
        .preferredColorScheme(.dark)
        .task { await model.load() }
        // What's on the shown channels, asked again as programs end.
        .task(id: model.asked) { await model.follow(model.asked) }
        // A channel played: Continue Watching's live cards go by it once the player closes.
        .onChange(of: live.channel == nil) { _, closed in
            if closed { model.readRecent() }
        }
        // What was watched moves to the front of continue watching, once
        // the server has the stop the player sent on closing.
        .onChange(of: items.finished) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                await model.load()
            }
        }
    }
}

private struct HomePage: View {
    @ObservedObject var model: HomeModel
    let client: ReeltineeClient
    @Environment(\.selectTab) private var selectTab
    /// The header has scrolled away: the status bar gets its band.
    @State private var scrolled = false
    /// The Continue Watching card with focus (Apple TV), by its id.
    @FocusState private var focused: String?
    /// The card the backdrop shows: the last one focused in the row, kept
    /// while focus is in a row below.
    @State private var shown: String?
    /// The first card has been given focus once, when the row first came.
    @State private var focusedFirst = false

    /// Apple TV, or an iPhone on its side.
    private static func isWide(_ size: CGSize) -> Bool {
        #if os(tvOS)
        return true
        #else
        return size.width > size.height
        #endif
    }

    var body: some View {
        GeometryReader { geo in
            let topInset = WindowInsets.top(else: geo.safeAreaInsets.top)
            let wide = Self.isWide(geo.size)
            let side = wide ? max(geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing) : 0
            let fullWidth = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        top(topInset: topInset, side: side, fullWidth: fullWidth)
                            .onAppear { model.noteShown() }
                        rows
                            .padding(.top, LibraryMetrics.rowGap)
                            .padding(.bottom, 40)
                            .padding(.horizontal, side)
                    }
                }
                #if os(tvOS)
                .ignoresSafeArea(edges: [.top, .horizontal])
                #else
                .ignoresSafeArea(edges: wide ? Edge.Set([.top, .horizontal]) : Edge.Set.top)
                .refreshable { await model.load() }
                .libraryBottomMargin()
                .onScrollGeometryChange(for: Bool.self) { g in
                    g.contentOffset.y + g.contentInsets.top > 1
                } action: { _, now in
                    scrolled = now
                }
                #endif
                #if os(iOS)
                StatusBarScrim(shown: scrolled)
                #endif
            }
        }
        .background(Color.ink.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        #if os(tvOS)
        .onChange(of: focused) { _, id in
            if let id, model.continueCards.contains(where: { $0.id == id }) { shown = id }
        }
        // Home opens on the first Continue Watching card.
        .onChange(of: model.continueCards.first?.id, initial: true) { _, first in
            guard !focusedFirst, let first else { return }
            focusedFirst = true
            focused = first
        }
        #endif
    }

    /// The card the backdrop and the text over it show.
    private var featured: HomeModel.ContinueCard? {
        let cards = model.continueCards
        return cards.first { $0.id == shown } ?? cards.first
    }

    // MARK: Top

    /// The header, then on Apple TV the focused card's title over its wide
    /// art, then Continue Watching.
    @ViewBuilder
    private func top(topInset: CGFloat, side: CGFloat, fullWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RootHeader(topInset: topInset, side: side)
            #if os(tvOS)
            FeaturedInfo(card: featured, client: client)
                .frame(height: 330, alignment: .bottomLeading)
                .padding(.horizontal, LibraryMetrics.gutter + side)
                .padding(.bottom, 24)
            #endif
            continueRow
                .padding(.horizontal, side)
                .padding(.top, 18)
        }
        #if os(tvOS)
        // 16:9 the width of the screen, never a portrait poster; it fades
        // into the page under the row.
        .background(alignment: .top) {
            FeaturedBackdrop(card: featured, client: client)
                .frame(width: fullWidth, height: fullWidth * 9 / 16)
                .allowsHitTesting(false)
        }
        #endif
    }

    @ViewBuilder
    private var continueRow: some View {
        let cards = model.continueCards
        if !model.loaded {
            SkeletonShelf(title: "Continue Watching", wide: true)
        } else if !cards.isEmpty {
            CardRow(title: "Continue Watching") {
                ForEach(cards) { card in
                    ContinueTile(card: card, client: client, action: { open(card) }, focus: $focused) {
                        if case .live(let live) = card { liveMenu(live) }
                    }
                }
            }
        }
    }

    // MARK: Rows

    private var rows: some View {
        rowStack
            // Continue Watching cards' long-press menu.
            .environment(\.homeItemMenu, HomeItemMenu(
                markPlayed: { item in Task { await model.markPlayed(item.ref) } },
                favorite: { ref in Task { await model.addFavorite(ref) } }))
            .alert("Reeltinee", isPresented: Binding(get: { model.menuMessage != nil },
                                                    set: { if !$0 { model.menuMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.menuMessage ?? "")
            }
    }

    private var rowStack: some View {
        VStack(alignment: .leading, spacing: LibraryMetrics.rowGap) {
            if let error = model.error, model.library == nil {
                ErrorPanel(message: error) { Task { await model.load() } }
            }
            // A refresh failed after Home had loaded: what's here is from
            // before, and Home says so.
            if let problem = model.refreshError, model.library != nil {
                RefreshNotice(message: problem, since: model.lastLoaded) { Task { await model.load() } }
            }
            if model.loaded {
                // Owner, 2026-12-01: the next episodes, then Start a series, so the
                // row is never empty while the library has series.
                let series = model.unfinishedSeries
                let starts = model.startSeries
                if !series.isEmpty || !starts.isEmpty {
                    CardRow(title: "Unfinished series") {
                        ForEach(series) { item in UnfinishedCard(item: item, client: client) }
                        ForEach(starts) { item in StartSeriesCard(item: item, client: client) }
                    }
                }
                let channels = model.yourChannels
                if !channels.isEmpty {
                    CardRow(title: "Your channels") {
                        ForEach(channels) { live in
                            ContinueTile(card: .live(live), client: client, action: { play(live.channel) }) {
                                liveMenu(live)
                            }
                        }
                    }
                }
                if !model.favoriteTitles.isEmpty {
                    ShelfView(shelf: Shelf(id: "favorites", title: "Favorites", items: model.favoriteTitles),
                              client: client)
                }
                if !model.topRatedUnseen.isEmpty {
                    ShelfView(shelf: Shelf(id: "top_rated", title: "Top rated you haven't seen",
                                           items: model.topRatedUnseen,
                                           more: .grid(TitleQuery(kind: .movie, sort: "rating", unwatched: true))),
                              client: client)
                }
                if !model.newFilms.isEmpty {
                    ShelfView(shelf: Shelf(id: "new_films", title: "New films", items: model.newFilms,
                                           more: .grid(TitleQuery(kind: .movie, sort: "added"))),
                              client: client)
                }
                if !model.newEpisodes.isEmpty {
                    ShelfView(shelf: Shelf(id: "new_episodes", title: "New episodes", items: model.newEpisodes,
                                           more: .grid(TitleQuery(kind: .series, sort: "added"))),
                              client: client)
                }
            }
            if model.empty {
                EmptyPanel(title: "Nothing to watch yet",
                           message: "Channels and films show up here once they're added to your Reeltinee server.",
                           symbol: "house")
            }
        }
    }

    // MARK: Actions

    private func open(_ card: HomeModel.ContinueCard) {
        switch card {
        case .resume(let item), .next(let item): ItemPlayer.shared.play(Self.playItem(item), client: client)
        case .live(let live): play(live.channel)
        }
    }

    static func playItem(_ item: LibraryItem) -> PlayItem {
        if item.kind == "episode" {
            return PlayItem(ref: item.ref, kind: item.kind, title: item.seriesTitle ?? item.title,
                            subtitle: Format.episode(season: item.season, number: item.number, title: item.title),
                            startMs: item.positionMs ?? 0, runtimeMs: item.durationMs, episodeTitle: item.title)
        }
        return PlayItem(ref: item.ref, kind: item.kind, title: item.title, subtitle: nil,
                        startMs: item.positionMs ?? 0, runtimeMs: item.durationMs,
                        year: item.year, genre: item.genres?.first)
    }

    /// Plays a channel live; channel up and down go along Home's live cards.
    private func play(_ channel: Channel) {
        let lineup = model.lineup.map { $0.channel.airing($0.now) }
        let tuned = channel.airing(model.airingNow(channel.ref))
        LivePlayer.shared.play(tuned, client: client,
                               lineup: lineup.contains { $0.ref == channel.ref } ? lineup : [tuned])
    }

    /// The Guide's long-press menu for a live card: Watch, Record what's on
    /// (or its recording's state), the favorite, and the channel in the Guide.
    @ViewBuilder
    private func liveMenu(_ card: HomeModel.LiveCard) -> some View {
        Button("Watch Live", systemImage: "play.fill") { play(card.channel) }
        if model.mayRecord(card) {
            Button("Record", systemImage: "record.circle") { Task { await model.record(card) } }
            if model.dvr?.series == true {
                Button("Record Series", systemImage: "record.circle") { Task { await model.record(card, series: "all") } }
                Button("Record New Episodes", systemImage: "record.circle") {
                    Task { await model.record(card, series: "new") }
                }
            }
        } else if let rec = card.now.recording {
            // Cancelling is the Guide's, where the choices are.
            Button(rec.label, systemImage: "record.circle") { selectTab(.live) }
        }
        let on = model.favorites.contains(card.channel.ref)
        Button(on ? "Remove from Favorites" : "Add to Favorites", systemImage: on ? "star.slash" : "star") {
            Task { await model.toggleFavorite(card.channel.ref) }
        }
        Button("Open Guide", systemImage: "list.bullet.rectangle") { selectTab(.live) }
    }
}

// MARK: - Rows and cards

/// A titled row of cards that scrolls sideways. On Apple TV a focus
/// section, so Up and Down move between rows and never sideways.
private struct CardRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(LibraryMetrics.shelfTitle)
                .foregroundStyle(Color.cream)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, LibraryMetrics.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                ShelfStack { content }
                    .padding(.horizontal, LibraryMetrics.shelfPadH)
                    .padding(.vertical, LibraryMetrics.shelfPadV)
            }
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

/// What a Continue Watching card is, in words: its label, title and line.
private enum CardText {
    static func label(_ card: HomeModel.ContinueCard) -> String {
        switch card {
        case .resume: return "Resume"
        case .next: return "Next episode"
        case .live: return "Live"
        }
    }

    static func title(_ card: HomeModel.ContinueCard) -> String {
        switch card {
        case .resume(let item): return item.kind == "episode" ? (item.seriesTitle ?? item.title) : item.title
        case .next(let item): return item.seriesTitle ?? item.title
        case .live(let live): return live.now.title
        }
    }

    /// "S1 · E2 · Its title · 14m left", "Ends 5:00 PM · next The Film".
    static func line(_ card: HomeModel.ContinueCard) -> String {
        switch card {
        case .resume(let item), .next(let item):
            var parts: [String] = []
            if item.kind == "episode" {
                if let s = Format.number(item.season) { parts.append("S\(s)") }
                if let n = Format.number(item.number) { parts.append("E\(n)") }
                if item.seriesTitle != nil { parts.append(item.title) }
            }
            if let p = item.positionMs, let d = item.durationMs, d > p, p > 0 {
                parts.append("\(Format.runtime((d - p) / 1000)) left")
            }
            return parts.joined(separator: " · ")
        case .live(let live):
            var parts = ["Ends \(live.now.stop.formatted(date: .omitted, time: .shortened))"]
            if let next = live.next { parts.append("next \(next.title)") }
            return parts.joined(separator: " · ")
        }
    }
}

/// One card type for everything in Continue Watching (and Your channels):
/// 16:9 art with a RESUME, NEXT EPISODE or LIVE label, a bar for how far
/// you are (or, live, how far through the program), and the title and a
/// line under it. A live card names the channel and ticks with the clock.
private struct ContinueTile<MenuItems: View>: View {
    let card: HomeModel.ContinueCard
    let client: ReeltineeClient
    let action: () -> Void
    /// Apple TV: the focus Home follows for its backdrop.
    var focus: FocusState<String?>.Binding? = nil
    /// A live card's long-press menu, as the Guide's.
    @ViewBuilder let menu: () -> MenuItems

    private var width: CGFloat { LibraryMetrics.wide }
    private var height: CGFloat { LibraryMetrics.wide * 9 / 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: LibraryMetrics.titleGap) {
            Group {
                if case .live = card {
                    focusedButton.contextMenu(menuItems: menu)
                } else if case .resume(let item) = card {
                    focusedButton.homeItemMenu(item, play: action)
                } else if case .next(let item) = card {
                    focusedButton.homeItemMenu(item, play: action)
                }
            }
            .accessibilityLabel(spoken)
            .accessibilityHint(CardText.line(card))
            VStack(alignment: .leading, spacing: 2) {
                Text(CardText.title(card))
                    .font(.brand(.subheadline, .semibold))
                    .foregroundStyle(Color.cream)
                    .lineLimit(1)
                let line = CardText.line(card)
                if !line.isEmpty {
                    Text(line).font(.brand(.caption)).foregroundStyle(Color.creamMuted).lineLimit(1)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(width: width, alignment: .leading)
    }

    /// What VoiceOver reads: a live card leads with what's on, as the
    /// Guide's cells do; the others with what pressing does.
    private var spoken: String {
        switch card {
        case .resume: return "Resume \(CardText.title(card))"
        case .next: return "Next episode, \(CardText.title(card))"
        case .live(let live): return "\(live.now.title), \(LiveFormat.name(live.channel)), live"
        }
    }

    @ViewBuilder
    private var focusedButton: some View {
        #if os(tvOS)
        if let focus { button.focused(focus, equals: card.id) } else { button }
        #else
        button
        #endif
    }

    private var button: some View {
        Button(action: action) {
            art
                .frame(width: width, height: height)
                .overlay(alignment: .topLeading) { badge }
                .overlay(alignment: .bottom) { bar }
                .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                #if os(iOS)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                #endif
        }
        .libraryCard()
    }

    @ViewBuilder
    private var art: some View {
        switch card {
        case .resume(let item), .next(let item):
            ArtworkImage(path: item.image, client: client, title: CardText.title(card), maxPixels: 800)
        case .live(let live):
            ZStack {
                Color.tint(for: live.channel.title)
                LogoImage(path: live.channel.image, client: client)
                    .frame(width: width * 0.45, height: height * 0.45)
                if let art = live.now.backdrop ?? live.now.image {
                    ArtworkImage(path: art, client: client, maxPixels: 800, placeholder: .clear)
                }
                LinearGradient(colors: [.black.opacity(0.25), .clear, .black.opacity(0.55)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private var badge: some View {
        let live: Bool = { if case .live = card { return true } else { return false } }()
        var text = CardText.label(card)
        if case .live(let l) = card { text += " · " + LiveFormat.name(l.channel) }
        return Text(text.uppercased())
            .font(.ui(size: HomeMetrics.badgeFont, .bold, relativeTo: .caption))
            .tracking(0.6)
            .foregroundStyle(live ? Color.liveText : Color.cream)
            .lineLimit(1)
            .padding(.horizontal, HomeMetrics.badgeFont * 0.65)
            .padding(.vertical, HomeMetrics.badgeFont * 0.3)
            .background(live ? Color.reeltineeLive : Color.plate,
                        in: RoundedRectangle(cornerRadius: HomeMetrics.badgeFont * 0.55, style: .continuous))
            .padding(HomeMetrics.badgeInset)
    }

    @ViewBuilder
    private var bar: some View {
        switch card {
        case .resume(let item), .next(let item):
            if let f = item.watched { WatchedBar(fraction: f) }
        case .live(let live):
            LiveProgress(programme: live.now, height: HomeMetrics.bar)
                .padding(HomeMetrics.badgeInset)
        }
    }
}

/// An unfinished series: the series' art 16:9, its title, and the episode
/// up next. It opens the series' page, as the web's card does.
private struct UnfinishedCard: View {
    let item: LibraryItem
    let client: ReeltineeClient

    private var series: String { item.seriesTitle ?? item.title }

    private var target: LibraryItem {
        LibraryItem(ref: item.series ?? item.ref, kind: "series", title: series)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LibraryMetrics.titleGap) {
            NavigationLink(value: LibraryRoute.item(target)) {
                ArtworkImage(path: item.image, client: client, title: series, maxPixels: 800)
                    .frame(width: LibraryMetrics.wide, height: LibraryMetrics.wide * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                    #if os(iOS)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    #endif
            }
            .libraryCard()
            .accessibilityLabel(series)
            .accessibilityHint("Next: " + CardText.line(.next(item)))
            VStack(alignment: .leading, spacing: 2) {
                Text(series)
                    .font(.brand(.subheadline, .semibold))
                    .foregroundStyle(Color.cream)
                    .lineLimit(1)
                Text("Next: " + CardText.line(.next(item)))
                    .font(.brand(.caption)).foregroundStyle(Color.creamMuted).lineLimit(1)
            }
            .accessibilityHidden(true)
        }
        .frame(width: LibraryMetrics.wide, alignment: .leading)
    }
}

/// Start a series: an unwatched series' art 16:9, its title, and
/// "Start S1 E1 · ★ 8.5". It opens the series' page.
private struct StartSeriesCard: View {
    let item: LibraryItem
    let client: ReeltineeClient

    var body: some View {
        let line = HomeRows.startLine(item)
        VStack(alignment: .leading, spacing: LibraryMetrics.titleGap) {
            NavigationLink(value: LibraryRoute.item(item)) {
                ArtworkImage(path: item.image, client: client, title: item.title, maxPixels: 800)
                    .frame(width: LibraryMetrics.wide, height: LibraryMetrics.wide * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                    #if os(iOS)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    #endif
            }
            .libraryCard()
            .accessibilityLabel(item.title)
            .accessibilityHint(line)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.brand(.subheadline, .semibold))
                    .foregroundStyle(Color.cream)
                    .lineLimit(1)
                Text(line)
                    .font(.brand(.caption)).foregroundStyle(Color.creamMuted).lineLimit(1)
            }
            .accessibilityHidden(true)
        }
        .frame(width: LibraryMetrics.wide, alignment: .leading)
    }
}

#if os(tvOS)
/// Over the backdrop on Apple TV: the focused card's label, its title
/// large, its line, and its bar.
private struct FeaturedInfo: View {
    let card: HomeModel.ContinueCard?
    let client: ReeltineeClient

    var body: some View {
        if let card {
            VStack(alignment: .leading, spacing: 10) {
                Text(eyebrow(card).uppercased())
                    .font(BrandType.eyebrow)
                    .tracking(2)
                    .foregroundStyle(Color.reeltineeEyebrow)
                Text(CardText.title(card))
                    .font(.display(size: 76, .bold, relativeTo: .largeTitle))
                    .foregroundStyle(Color.cream)
                    .lineLimit(2)
                    .accessibilityIdentifier("home.featured.title")
                let line = CardText.line(card)
                if !line.isEmpty {
                    Text(line).font(.ui(.callout)).foregroundStyle(Color.creamMuted).lineLimit(1)
                }
                progress(card).frame(width: 520)
            }
            .frame(maxWidth: 1100, alignment: .leading)
            .animation(.easeOut(duration: 0.2), value: card.id)
        } else {
            Color.clear
        }
    }

    private func eyebrow(_ card: HomeModel.ContinueCard) -> String {
        if case .live(let l) = card { return "Live · " + LiveFormat.name(l.channel) }
        return CardText.label(card)
    }

    @ViewBuilder
    private func progress(_ card: HomeModel.ContinueCard) -> some View {
        switch card {
        case .resume(let item), .next(let item):
            if let f = item.watched { WatchedBar(fraction: f) }
        case .live(let live):
            LiveProgress(programme: live.now, height: HomeMetrics.bar)
        }
    }
}

/// The focused card's wide art the width of the screen, shaded into the
/// page: a title's backdrop (its series' for an episode), a program's
/// backdrop, or without one the card's tint. Never a portrait poster.
private struct FeaturedBackdrop: View {
    let card: HomeModel.ContinueCard?
    let client: ReeltineeClient
    @State private var backdrop: String?

    var body: some View {
        ZStack {
            Color.ink
            if let card {
                BackdropArt(backdrop: backdrop, poster: nil, title: CardText.title(card), client: client)
                    .id(card.id)
                    .transition(.opacity)
            }
            HeroShade(wide: true)
        }
        .animation(.easeOut(duration: 0.3), value: card?.id)
        .task(id: card?.id) { await load() }
    }

    private func load() async {
        guard let card else { backdrop = nil; return }
        switch card {
        case .live(let live):
            backdrop = live.now.backdrop
        case .resume(let item), .next(let item):
            if let cached = HeroArt.cached(item.ref) { backdrop = cached.backdrop; return }
            backdrop = nil
            if let art = await HeroArt.load(item, client: client), !Task.isCancelled { backdrop = art.backdrop }
        }
    }
}
#endif

// MARK: - Pieces

/// Over the rows when a refresh failed after Home had loaded: why, that
/// what's shown (the live cards included) is from before, and Try again, so stale
/// rows never pass for current ones.
private struct RefreshNotice: View {
    let message: String
    let since: Date?
    let retry: () -> Void

    private var stale: String {
        guard let since else { return "What's shown may be out of date." }
        return "What's shown is from \(since.formatted(date: .omitted, time: .shortened))."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.accentText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn't refresh Home")
                    .font(.brand(.subheadline, .bold))
                    .foregroundStyle(Color.cream)
                Text("\(message) \(stale)")
                    .font(.brand(.footnote))
                    .foregroundStyle(Color.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again", action: retry)
                    .buttonStyle(PillButtonStyle(kind: .glass))
                    .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.inkRaised, in: RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous)
                .strokeBorder(Color.accentText.opacity(0.5), lineWidth: 1)
        }
        .padding(.horizontal, LibraryMetrics.gutter)
        .accessibilityElement(children: .contain)
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

/// How far through a program is: white on translucent white, moved on
/// every half minute.
struct LiveProgress: View {
    let programme: Programme
    var height: CGFloat = 3

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let fraction = LiveFormat.fraction(programme, at: context.date)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.cream.opacity(0.25))
                    Capsule().fill(Color.cream).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: height)
            .accessibilityElement()
            .accessibilityLabel("Program progress")
            .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
        }
    }
}

/// A channel's logo from the server's image endpoint (it needs the bearer
/// token), fitted to its frame, or with `fill` filling it.
struct LogoImage: View {
    let path: String?
    let client: ReeltineeClient
    var fill = false
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                if fill {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(uiImage: image).resizable().scaledToFit()
                }
            } else {
                Color.clear
            }
        }
        .task(id: path) { await load() }
    }

    private func load() async {
        guard let path else {
            image = nil
            return
        }
        let key = "\(path)@logo" as NSString
        if let hit = ArtworkCache.images.object(forKey: key) {
            image = hit
            return
        }
        guard let data = try? await client.imageData(path), let logo = UIImage(data: data) else { return }
        ArtworkCache.images.setObject(logo, forKey: key)
        if !Task.isCancelled { image = logo }
    }
}

