import SwiftUI

/// Sizes of Home's own pieces; the rest are the library's.
enum HomeMetrics {
    #if os(tvOS)
    /// An On now card's width (16:9).
    static let card: CGFloat = 390
    /// tvOS's smallest text, caption2.
    static let badgeFont: CGFloat = 23
    static let badgeInset: CGFloat = 14
    static let bar: CGFloat = 5
    #else
    static let card: CGFloat = LibraryMetrics.pad ? 240 : 170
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
            HomePage(model: model, client: client,
                     playerUp: items.item != nil || live.channel != nil, liveUp: live.channel != nil)
                .navigationDestination(for: LibraryRoute.self) { route in
                    libraryDestination(route, client: client)
                }
        }
        .preferredColorScheme(.dark)
        .task { await model.load() }
        // What's on the shown channels, asked again as programs end.
        .task(id: model.asked) { await model.follow(model.asked) }
        // A channel played: the hero and the row go by it once the player closes.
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
    /// A film, episode or channel is playing over Home.
    let playerUp: Bool
    let liveUp: Bool
    @Environment(\.selectTab) private var selectTab
    /// The hero has scrolled away: the status bar gets its band.
    @State private var scrolled = false
    /// The height the hero's text needs at the current text size (HeroFit).
    @State private var heroNeeds: [String: CGFloat] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Apple TV, or an iPhone on its side: text beside the art, not under it.
    private static func isWide(_ size: CGSize) -> Bool {
        #if os(tvOS)
        return true
        #else
        return size.width > size.height
        #endif
    }

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let topInset = WindowInsets.top(else: geo.safeAreaInsets.top)
            let wide = Self.isWide(geo.size)
            let hero = HeroFit.height(heroHeight(full: full, safe: full - topInset - geo.safeAreaInsets.bottom,
                                                 topInset: topInset, wide: wide),
                                      needs: heroNeeds.values.max() ?? 0, topInset: topInset)
            let scrimAt = model.heroKnown && !model.heroes.isEmpty ? hero - topInset - 8 : 1
            let side = wide ? max(geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing) : 0
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        top(topInset: topInset, height: hero, wide: wide, side: side)
                            .environment(\.heroNeeds) { id, h in
                                if abs((heroNeeds[id] ?? 0) - h) > 0.5 { heroNeeds[id] = h }
                            }
                            // Every slide measures again at a new text size.
                            .onChange(of: typeSize) { heroNeeds = [:] }
                        rows
                            .padding(.top, wide ? 8 : 18)
                            .padding(.bottom, 40)
                            .padding(.horizontal, side)
                            .environment(\.homePageSide, side)
                    }
                }
                #if os(tvOS)
                .ignoresSafeArea(edges: [.top, .horizontal])
                #else
                .ignoresSafeArea(edges: wide ? Edge.Set([.top, .horizontal]) : Edge.Set.top)
                .refreshable { await model.load() }
                .libraryBottomMargin()
                .onScrollGeometryChange(for: Bool.self) { g in
                    g.contentOffset.y + g.contentInsets.top > scrimAt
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
    }

    /// As the library's on a phone; on Apple TV about two thirds of the
    /// screen, so the On now row shows under it.
    private func heroHeight(full: CGFloat, safe: CGFloat, topInset: CGFloat, wide: Bool) -> CGFloat {
        #if os(tvOS)
        return full * 0.66
        #else
        return wide ? max(safe + topInset - 64, 240) : min(max(full * 0.66, 430), LibraryMetrics.heroCap)
        #endif
    }

    // MARK: Hero

    @ViewBuilder
    private func top(topInset: CGFloat, height: CGFloat, wide: Bool, side: CGFloat) -> some View {
        if !model.heroKnown {
            SkeletonBlock(corner: 0)
                .frame(height: height)
                .overlay(alignment: .topLeading) { topBar(topInset: topInset, wide: wide, side: side) }
        } else if !model.heroes.isEmpty {
            HeroCarousel(slides: model.heroes, height: height, wide: wide, side: side,
                         playerUp: playerUp, liveUp: liveUp) { hero in
                switch hero {
                case .live(let channel, let programme):
                    LiveHeroView(channel: channel, programme: programme, client: client,
                                 height: height, wide: wide, side: side,
                                 watch: { play(channel) }, guide: { selectTab(.live) })
                case .title(let pick):
                    HeroView(pick: pick, client: client, height: height, wide: wide, side: side)
                }
            }
            .overlay(alignment: .topLeading) { topBar(topInset: topInset, wide: wide, side: side) }
            .onAppear { model.noteHeroShown() }
        } else {
            topBar(topInset: topInset, wide: false, side: side)
                .padding(.bottom, 16)
                .onAppear { model.noteHeroShown() }
        }
    }

    /// The wordmark and the search button over the hero's top, on iPhone.
    /// Apple TV has its tab bar there.
    @ViewBuilder
    private func topBar(topInset: CGFloat, wide: Bool, side: CGFloat) -> some View {
        #if os(iOS)
        HStack {
            if !wide { Wordmark() }
            Spacer()
            SearchButton()
        }
        .padding(.horizontal, LibraryMetrics.gutter + side)
        // The 44 pt search target keeps its circle where the 40 pt one was.
        .padding(.top, topInset + 4)
        #else
        Color.clear.frame(height: 80)
        #endif
    }

    // MARK: Rows

    private var rows: some View {
        rowStack
            // Continue watching and Up next cards' long-press menu.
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
            // before, On now included, and Home says so.
            if let problem = model.refreshError, model.library != nil {
                RefreshNotice(message: problem, since: model.lastLoaded) { Task { await model.load() } }
            }
            if model.rowLoading && !model.rowRefs.isEmpty {
                SkeletonShelf(title: "On now", wide: true)
            } else if !model.cards.isEmpty {
                OnNowRow(model: model, cards: model.cards, client: client, play: play, guide: { selectTab(.live) })
            }
            if !model.loaded {
                SkeletonShelf(title: "Continue watching", wide: true)
            } else {
                if !model.continueWatching.isEmpty {
                    ShelfView(shelf: Shelf(id: "continue_watching", title: "Continue watching",
                                           items: model.continueWatching, resume: true),
                              client: client)
                }
                if !model.upNext.isEmpty {
                    UpNextRow(title: model.rowTitle("up_next") ?? "Up next", items: model.upNext, client: client)
                }
                ForEach(model.becauseRows, id: \.id) { row in
                    ShelfView(shelf: Shelf(id: row.id, title: row.title, items: row.items), client: client)
                }
                // A source's shelves mix what the server holds with streams: each card says which.
                ForEach(model.shelfRows, id: \.id) { row in
                    ShelfView(shelf: Shelf(id: row.id, title: row.title, items: row.items), client: client,
                              badges: true)
                }
                // Titles yet to come out: each poster has its date where YOURS or STREAM would be.
                if let soon = model.comingSoon {
                    ShelfView(shelf: Shelf(id: soon.id, title: soon.title, items: soon.items), client: client,
                              badges: true)
                }
                if let pick = model.todaysPick {
                    TodaysPickPanel(row: pick, client: client)
                }
                if !model.recentlyAdded.isEmpty {
                    ShelfView(shelf: Shelf(id: "recently_added",
                                           title: model.rowTitle("recently_added") ?? "Recently added",
                                           items: model.recentlyAdded,
                                           more: .grid(TitleQuery(kind: .movie, sort: "added"))),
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

    /// Plays a channel live; channel up and down go along the On now row
    /// when it's one of its cards.
    private func play(_ channel: Channel) {
        let lineup = model.cards.map { $0.channel.airing($0.now) }
        let tuned = channel.airing(model.airingNow(channel.ref))
        LivePlayer.shared.play(tuned, client: client,
                               lineup: lineup.contains { $0.ref == channel.ref } ? lineup : [tuned])
    }
}

// MARK: - Hero carousel

/// Home's hero slides, one at a time, with page dots under them. Every 7
/// seconds the next one comes in; iPhone swipes between them, and on Apple
/// TV left of the first button or right of the last one pages. It holds
/// still while the hero is touched or has focus, while a player is up, and
/// with Reduce Motion or VoiceOver on. A single slide has no dots.
private struct HeroCarousel<Slide: View>: View {
    let slides: [HomeModel.Hero]
    let height: CGFloat
    let wide: Bool
    let side: CGFloat
    let playerUp: Bool
    let liveUp: Bool
    @ViewBuilder let slide: (HomeModel.Hero) -> Slide

    @State private var selection: String?
    /// The last slide change, touch or focus change: the next slide comes
    /// 7 seconds after it.
    @State private var lastActivity = Date()
    @State private var heroFocused = false
    /// When focus last moved among the hero's buttons: a press that moved
    /// it doesn't also page.
    @State private var focusMoved = Date.distantPast
    /// A finger is on the hero (TouchDown); cleared when the touch ends or
    /// is cancelled, so it can't stick.
    @State private var touching = false
    /// The slide changed under focus: the new one takes it.
    @State private var claimFocus = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static var interval: Double { 7 }

    private var current: String {
        if let selection, slides.contains(where: { $0.id == selection }) { return selection }
        return slides.first?.id ?? ""
    }

    private var index: Int { slides.firstIndex { $0.id == current } ?? 0 }

    private var paused: Bool { playerUp || reduceMotion || heroFocused || touching || UITestMode.stillHero }

    /// What restarts the auto-advance: the slides, and every reason to hold still.
    private struct Advance: Hashable {
        let ids: [String]
        let paused: Bool
    }

    var body: some View {
        if slides.count < 2 {
            if let only = slides.first { slide(only) }
        } else {
            pages
                .overlay(alignment: wide ? .bottomTrailing : .bottom) { dots }
                .task(id: Advance(ids: slides.map(\.id), paused: paused)) {
                    await advance(paused: paused)
                }
                // Back from a channel: its slide, which leads, shows.
                .onChange(of: liveUp) { _, up in
                    if !up { selection = slides.first?.id }
                }
        }
    }

    @ViewBuilder
    private var pages: some View {
        #if os(tvOS)
        ZStack {
            ForEach(slides.filter { $0.id == current }) { s in
                slide(s)
                    .id(s.id)
                    .transition(.opacity)
            }
        }
        .frame(height: height)
        .animation(.easeInOut(duration: 0.8), value: current)
        .environment(\.heroCarousel, HeroCarouselLink(
            focused: { now in
                heroFocused = now != nil
                if now == nil { claimFocus = false }
                focusMoved = Date()
                lastActivity = Date()
            },
            page: { step in
                guard Date().timeIntervalSince(focusMoved) > 0.25 else { return }
                claimFocus = true
                go(step, announce: true)
            },
            claimFocus: claimFocus))
        #else
        TabView(selection: Binding(get: { current }, set: { id in
            selection = id
            lastActivity = Date()
        })) {
            ForEach(slides) { s in
                slide(s)
                    .ignoresSafeArea()
                    .tag(s.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: height)
        // A finger on the hero holds it still; the next slide comes 7
        // seconds after it lifts.
        .gesture(TouchDown { touching = $0 })
        #endif
    }

    private var dots: some View {
        HStack(spacing: wide ? 10 : 6) {
            ForEach(slides) { s in
                Capsule()
                    .fill(Color.cream.opacity(s.id == current ? 0.95 : 0.4))
                    .frame(width: s.id == current ? dot * 2.5 : dot, height: dot)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: current)
        .padding(.horizontal, wide ? LibraryMetrics.gutter + side : 0)
        .padding(.bottom, dotsBottom)
        .accessibilityElement()
        .accessibilityLabel("Featured")
        .accessibilityValue("\(slides[index].spoken), \(index + 1) of \(slides.count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: go(1, announce: false)
            case .decrement: go(-1, announce: false)
            @unknown default: break
            }
        }
    }

    private var dot: CGFloat {
        #if os(tvOS)
        return 10
        #else
        return 6
        #endif
    }

    /// Under the hero's buttons, inside its bottom padding.
    private var dotsBottom: CGFloat {
        #if os(tvOS)
        return 26
        #else
        return wide ? 16 : 8
        #endif
    }

    /// The next (1) or previous (-1) slide, round the end.
    private func go(_ step: Int, announce: Bool) {
        guard !slides.isEmpty else { return }
        let next = slides[(index + step + slides.count) % slides.count]
        selection = next.id
        lastActivity = Date()
        if announce && UIAccessibility.isVoiceOverRunning {
            AccessibilityNotification.Announcement(next.spoken).post()
        }
    }

    private func advance(paused: Bool) async {
        lastActivity = Date()
        guard !paused else { return }
        while !Task.isCancelled {
            let wait = Self.interval - Date().timeIntervalSince(lastActivity)
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
                continue
            }
            // VoiceOver reads the slide where it is: nothing moves under it.
            if UIAccessibility.isVoiceOverRunning {
                lastActivity = Date()
                continue
            }
            withAnimation(.easeInOut(duration: 0.8)) { go(1, announce: false) }
        }
    }
}

// MARK: - Live hero

/// The hero's live slide, a channel while something is on it: LIVE
/// NOW and the channel, the program large, its times and how far through,
/// Watch live and Guide. The program's backdrop fills it when the server
/// has one; under it (what shows without one, while it comes, or if it
/// fails) the channel's logo stands in: its colours blurred over the
/// channel's tint, and the logo itself large, above the text on a phone and
/// on the right when wide.
struct LiveHeroView: View {
    let channel: Channel
    let programme: Programme
    let client: ReeltineeClient
    let height: CGFloat
    let wide: Bool
    var side: CGFloat = 0
    let watch: () -> Void
    let guide: () -> Void
    @FocusState private var focus: HeroFocus?
    @Environment(\.heroCarousel) private var carousel

    var body: some View {
        // The backdrop is a background so its filled logo never widens the
        // hero past the screen.
        ZStack(alignment: .bottomLeading) {
            HeroShade(wide: wide)
            info
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background { backdrop }
        .clipped()
        // Play/Pause watches the channel, as Watch live does.
        .playPausePlays(watch)
    }

    private var backdrop: some View {
        ZStack {
            Color.ink
            LinearGradient(colors: [Color.tint(for: channel.title), Color.ink],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
            LogoImage(path: channel.image, client: client, fill: true)
                .blur(radius: 60)
                .scaleEffect(1.3)
                .opacity(0.4)
            GeometryReader { geo in
                let w = geo.size.width * (wide ? 0.26 : 0.46)
                let h = geo.size.height * (wide ? 0.36 : 0.2)
                LogoImage(path: channel.image, client: client)
                    .frame(width: w, height: h)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
                    .position(x: wide ? geo.size.width - (LibraryMetrics.gutter + 20 + side) - w / 2 : geo.size.width / 2,
                              y: geo.size.height * (wide ? 0.42 : 0.33))
            }
            if let art = programme.backdrop {
                ArtworkImage(path: art, client: client, maxPixels: 1920, placeholder: .clear)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: wide ? 14 : 10) {
            HStack(spacing: wide ? 10 : 8) {
                Circle()
                    .fill(Color.reeltineeLive)
                    .frame(width: wide ? 10 : 8, height: wide ? 10 : 8)
                Text("Live now · \(LiveFormat.name(channel))")
                    .textCase(.uppercase)
                    .font(.brand(.caption, .bold))
                    .tracking(1)
                    .lineLimit(1)
                    .foregroundStyle(Color.reeltineeLive)
            }
            .accessibilityElement(children: .combine)
            Text(programme.title)
                .font(.display(size: titleSize * 1.1, .bold, relativeTo: .largeTitle))
                .lineLimit(wide ? 2 : 3)
                .minimumScaleFactor(0.75)
                .foregroundStyle(Color.cream)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
                .accessibilityAddTraits(.isHeader)
            Text(line)
                .font(.brand(.subheadline))
                .foregroundStyle(Color.creamMuted)
                .lineLimit(1)
            #if os(tvOS)
            if let text = programme.description, !text.isEmpty {
                Text(text)
                    .font(.brand(.callout))
                    .foregroundStyle(Color.creamMuted)
                    .lineLimit(2)
            }
            #endif
            LiveProgress(programme: programme, height: HomeMetrics.bar)
                .frame(maxWidth: wide ? 420 : CGFloat.infinity)
            buttons
                .padding(.top, wide ? 8 : 4)
        }
        .frame(maxWidth: maxInfoWidth, alignment: .leading)
        .padding(.horizontal, LibraryMetrics.gutter + side)
        .padding(.bottom, bottomPad)
        .reportsHeroNeeds("live-" + channel.ref)
        .heroDefaultFocus($focus)
        .heroCarouselHooks(carousel, focus: $focus, current: focus, last: .secondary)
        #if os(tvOS)
        .focusSection()
        #endif
    }

    /// "Its subtitle · 7:15 – 10:30 PM".
    private var line: String {
        [programme.subtitle, LiveFormat.times(programme)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var titleSize: CGFloat {
        #if os(tvOS)
        return programme.title.count > 24 ? 60 : LibraryMetrics.heroTitle
        #else
        return LibraryMetrics.heroTitle
        #endif
    }

    private var maxInfoWidth: CGFloat {
        #if os(tvOS)
        return 980
        #else
        return wide ? 560 : .infinity
        #endif
    }

    private var bottomPad: CGFloat {
        #if os(tvOS)
        return 60
        #else
        return wide ? 36 : 22
        #endif
    }

    private var buttons: some View {
        HeroButtonRow(wide: wide) {
            Button(action: watch) {
                Label("Watch live", systemImage: "play.fill")
            }
            .buttonStyle(PillButtonStyle(kind: .primary, fill: !wide))
            .heroPrimary($focus)
            Button(action: guide) {
                Text("Guide")
            }
            .buttonStyle(PillButtonStyle(kind: .glass, fill: !wide))
            .heroPrimary($focus, .secondary)
        }
    }
}

// MARK: - On now

/// The favorite (or recent) channels' cards, with "Guide ›".
private struct OnNowRow: View {
    @ObservedObject var model: HomeModel
    let cards: [HomeModel.OnNowCard]
    let client: ReeltineeClient
    let play: (Channel) -> Void
    let guide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("On now")
                    .font(LibraryMetrics.shelfTitle)
                    .foregroundStyle(Color.cream)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                #if os(iOS)
                Button(action: guide) {
                    HStack(spacing: 3) {
                        Text("Guide")
                        Image(systemName: "chevron.right").font(.brand(.caption, .bold))
                    }
                    .font(.brand(.subheadline, .semibold))
                    .foregroundStyle(Color.creamMuted)
                    // A 44 pt target; the row's title keeps its place.
                    .frame(minHeight: LibraryMetrics.minTarget)
                    .padding(.leading, 8)
                    .contentShape(Rectangle())
                    // The row keeps the height it had with the old 32 pt link.
                    .padding(.vertical, -6)
                }
                .buttonStyle(PressableCardStyle())
                .accessibilityLabel("Guide")
                #endif
            }
            .padding(.horizontal, LibraryMetrics.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                ShelfStack {
                    ForEach(cards) { card in
                        ChannelNowCard(card: card, client: client, play: { play(card.channel) }) { menu(card) }
                    }
                    #if os(tvOS)
                    guideCard
                    #endif
                }
                .padding(.horizontal, LibraryMetrics.gutter)
                #if os(tvOS)
                .padding(.vertical, 30)
                #else
                .padding(.vertical, 8)
                #endif
            }
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    /// The Guide's long-press menu for the channel: Record what's on (or
    /// its recording's state), the favorite, and the channel in the Guide.
    @ViewBuilder
    private func menu(_ card: HomeModel.OnNowCard) -> some View {
        Button("Watch Live", systemImage: "play.fill") { play(card.channel) }
        if model.mayRecord(card) {
            Button("Record", systemImage: "record.circle") { Task { await model.record(card) } }
            if model.dvr?.series == true {
                Button("Record Series", systemImage: "record.circle") { Task { await model.record(card, series: "all") } }
                Button("Record New Episodes", systemImage: "record.circle") {
                    Task { await model.record(card, series: "new") }
                }
            }
        } else if let rec = card.now?.recording {
            // Cancelling is the Guide's, where the choices are.
            Button(rec.label, systemImage: "record.circle") { guide() }
        }
        let on = model.favorites.contains(card.channel.ref)
        Button(on ? "Remove from Favorites" : "Add to Favorites", systemImage: on ? "star.slash" : "star") {
            Task { await model.toggleFavorite(card.channel.ref) }
        }
        Button("Open Guide", systemImage: "list.bullet.rectangle") { guide() }
    }

    #if os(tvOS)
    /// Apple TV: the guide is the row's last card.
    private var guideCard: some View {
        Button(action: guide) {
            VStack(spacing: 12) {
                Image(systemName: "chevron.right.circle").font(.system(size: 44, weight: .regular))
                Text("Guide").font(.brand(.headline))
            }
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: LibraryMetrics.poster, height: HomeMetrics.card * 9 / 16)
            .background(Color.cream.opacity(0.08))
        }
        .libraryCard()
    }
    #endif
}

/// A 16:9 card for a channel: its logo on its tint, its number and name,
/// how far through what's on, and the program's title under it. Plays live.
/// When what's on has art (its backdrop, else its image) that fills the
/// card over the logo, with the logo small in the top corner.
private struct ChannelNowCard<MenuItems: View>: View {
    let card: HomeModel.OnNowCard
    let client: ReeltineeClient
    let play: () -> Void
    /// The long-press menu, as the Guide's.
    @ViewBuilder let menu: () -> MenuItems

    private var width: CGFloat { HomeMetrics.card }
    private var height: CGFloat { HomeMetrics.card * 9 / 16 }
    /// What's on's own art, wide first; nil leaves the logo card.
    private var art: String? { card.now?.backdrop ?? card.now?.image }
    /// That art loaded: the corner logo and the shade come with it, so a
    /// failed or slow image leaves the plain logo card.
    @State private var artShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Button(action: play) {
                ZStack {
                    Color.tint(for: card.channel.title)
                    LinearGradient(colors: [.white.opacity(0.1), .black.opacity(0.4)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    LogoImage(path: card.channel.image, client: client)
                        .frame(width: width * 0.5, height: height * 0.5)
                    if let art {
                        ArtworkImage(path: art, client: client, maxPixels: 800, placeholder: .clear,
                                     shown: { artShown = $0 })
                            .frame(width: width, height: height)
                        if artShown {
                            LinearGradient(colors: [.black.opacity(0.3), .clear, .black.opacity(0.5)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    }
                }
                .frame(width: width, height: height)
                .overlay(alignment: .topTrailing) {
                    if art != nil, artShown {
                        LogoImage(path: card.channel.image, client: client)
                            .frame(width: height * 0.22, height: height * 0.22)
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                            .padding(HomeMetrics.badgeInset)
                    }
                }
                .overlay(alignment: .topLeading) {
                    // Clear of the corner logo when there is one.
                    badge.padding(.trailing, art != nil && artShown ? height * 0.22 + HomeMetrics.badgeInset : 0)
                }
                .overlay(alignment: .bottom) {
                    if let now = card.now {
                        LiveProgress(programme: now, height: HomeMetrics.bar)
                            .padding(HomeMetrics.badgeInset)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                #if os(iOS)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                #endif
            }
            .libraryCard()
            .contextMenu(menuItems: menu)
            // What's on is the content; the hint only says what a tap does.
            .accessibilityLabel(card.now.map { "\($0.title), \(LiveFormat.name(card.channel)), live" }
                                ?? "\(LiveFormat.name(card.channel)), live")
            .accessibilityHint("Plays the channel. Touch and hold for more.")
            VStack(alignment: .leading, spacing: 2) {
                Text(card.now?.title ?? card.channel.title)
                    .font(titleFont)
                    .foregroundStyle(Color.cream)
                    .lineLimit(1)
                if card.now == nil {
                    Text("No guide information").font(.brand(.caption)).foregroundStyle(Color.creamMuted).lineLimit(1)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(width: width, alignment: .leading)
    }

    private var badge: some View {
        Text(LiveFormat.name(card.channel))
            .font(.ui(size: HomeMetrics.badgeFont, .bold, relativeTo: .caption))
            .foregroundStyle(Color.cream)
            .lineLimit(1)
            .padding(.horizontal, HomeMetrics.badgeFont * 0.65)
            .padding(.vertical, HomeMetrics.badgeFont * 0.3)
            .background(Color.plate, in: RoundedRectangle(cornerRadius: HomeMetrics.badgeFont * 0.55, style: .continuous))
            .padding(HomeMetrics.badgeInset)
    }

    private var spacing: CGFloat {
        #if os(tvOS)
        return 12
        #else
        return 6
        #endif
    }

    private var titleFont: Font {
        #if os(tvOS)
        return .ui(.callout, .bold)
        #else
        return .ui(.subheadline, .bold)
        #endif
    }
}

// MARK: - Up next

/// The next episode of each series being watched: wide cards with the
/// series' title, then "S2 · Its title". A card plays the episode.
private struct UpNextRow: View {
    let title: String
    let items: [LibraryItem]
    let client: ReeltineeClient
    @ObservedObject private var player = ItemPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(LibraryMetrics.shelfTitle)
                .foregroundStyle(Color.cream)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, LibraryMetrics.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                ShelfStack {
                    ForEach(items) { item in
                        UpNextCard(item: item, client: client) { play(item) }
                    }
                }
                .padding(.horizontal, LibraryMetrics.gutter)
                #if os(tvOS)
                .padding(.vertical, 30)
                #else
                .padding(.vertical, 8)
                #endif
            }
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func play(_ item: LibraryItem) {
        player.play(PlayItem(ref: item.ref, kind: item.kind, title: item.seriesTitle ?? item.title,
                             subtitle: Format.episode(season: item.season, number: item.number, title: item.title),
                             startMs: item.positionMs ?? 0, runtimeMs: item.durationMs),
                    client: client)
    }
}

/// An episode up next: its still (or the series' art) 16:9, the series'
/// title under it, then "S2 · Its title".
private struct UpNextCard: View {
    let item: LibraryItem
    let client: ReeltineeClient
    let play: () -> Void

    private var series: String { item.seriesTitle ?? item.title }

    /// "S2 · Its title", or the title alone when the season isn't known.
    private var line: String {
        [Format.number(item.season).map { "S\($0)" }, item.seriesTitle != nil ? item.title : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: play) {
                ArtworkImage(path: item.image, client: client, title: series, maxPixels: 800)
                    .frame(width: LibraryMetrics.wide, height: LibraryMetrics.wide * 9 / 16)
                    .overlay(alignment: .bottom) {
                        if let f = item.watched { WatchedBar(fraction: f) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                    #if os(iOS)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    #endif
            }
            .libraryCard()
            .homeItemMenu(item, play: play)
            .accessibilityLabel("Play \(series)")
            .accessibilityHint(line)
            VStack(alignment: .leading, spacing: 2) {
                Text(series)
                    .font(.brand(.subheadline, .semibold))
                    .foregroundStyle(Color.cream)
                    .lineLimit(1)
                if !line.isEmpty {
                    Text(line).font(.brand(.caption)).foregroundStyle(Color.creamMuted).lineLimit(1)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(width: LibraryMetrics.wide, alignment: .leading)
    }
}

// MARK: - Today's pick

/// The day's themed pick, set apart from the rows around it: a tinted
/// rounded panel, a small "Today's pick · Changes daily" over the theme's
/// title, and its posters.
private struct TodaysPickPanel: View {
    let row: LibraryHome.Row
    let client: ReeltineeClient
    @Environment(\.homePageSide) private var pageSide

    // A band the width of the screen, not a card: its title and posters
    // keep the page's gutter, lined up with the rows above and below, and
    // the posters scroll off the screen's edge as theirs do.
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: labelGap) {
                Text("Today's pick · Changes daily")
                    .textCase(.uppercase)
                    .font(.brand(.caption, .bold))
                    .tracking(1)
                    .foregroundStyle(Color.reeltineeEyebrow)
                Text(row.title)
                    .font(LibraryMetrics.shelfTitle)
                    .foregroundStyle(Color.cream)
                    .accessibilityAddTraits(.isHeader)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, LibraryMetrics.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                ShelfStack {
                    // Yours and streamed titles mix here, so marked as on the shelves.
                    ForEach(row.items) { item in
                        PosterCard(item: item, client: client, badge: true)
                            .frame(width: LibraryMetrics.poster)
                    }
                }
                .padding(.horizontal, LibraryMetrics.gutter)
                #if os(tvOS)
                .padding(.vertical, 30)
                #else
                .padding(.vertical, 8)
                #endif
            }
            .scrollClipDisabled()
        }
        .padding(.vertical, band)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Rectangle()
                .fill(LinearGradient(colors: [Color.reeltineeEyebrow.opacity(0.12), Color.reeltineeEyebrow.opacity(0.04)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) { hairline }
                .overlay(alignment: .bottom) { hairline }
                // Out over the page's side padding (the safe area when
                // wide: Apple TV, a phone on its side), to the screen's edges.
                .padding(.horizontal, -pageSide)
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private var hairline: some View {
        Rectangle().fill(Color.reeltineeEyebrow.opacity(0.2)).frame(height: 1)
    }

    /// The band's room above the label and below the posters.
    private var band: CGFloat {
        #if os(tvOS)
        return 32
        #else
        return 16
        #endif
    }

    private var labelGap: CGFloat {
        #if os(tvOS)
        return 8
        #else
        return 4
        #endif
    }
}

// MARK: - Pieces

/// Under the hero when a refresh failed after Home had loaded: why, that
/// what's shown (On now included) is from before, and Try again, so stale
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

#if os(iOS)
/// Reports a finger resting on the view without taking the touch, so the
/// page still scrolls and the carousel still pages under it. A SwiftUI
/// DragGesture there, even a simultaneous one, kept Home from scrolling
/// when a drag started on the hero.
private struct TouchDown: UIGestureRecognizerRepresentable {
    let changed: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0
        g.allowableMovement = .greatestFiniteMagnitude
        g.cancelsTouchesInView = false
        g.delaysTouchesBegan = false
        g.delegate = context.coordinator
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        switch g.state {
        case .began: changed(true)
        case .ended, .cancelled, .failed: changed(false)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#endif

extension EnvironmentValues {
    /// Home's side padding around its rows: the safe area when wide, else 0.
    /// A full-width band reaches back out over it.
    @Entry var homePageSide: CGFloat = 0
}
