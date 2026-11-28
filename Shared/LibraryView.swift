import Combine
import SwiftUI

enum LibraryRoute: Hashable {
    case item(LibraryItem)
    case grid(TitleQuery)
    /// A landing tile under All: the query's films, then its series.
    case mixed(TitleQuery)
    case collection(LibraryCollection)
    case search
}

/// Where a route goes, wherever in the library it's pushed from.
@MainActor @ViewBuilder
func libraryDestination(_ route: LibraryRoute, client: ReeltineeClient) -> some View {
    switch route {
    case .item(let item) where item.kind == "series":
        SeriesDetailView(item: item, client: client)
    case .item(let item):
        ItemDetailView(item: item, client: client)
    case .grid(let query):
        TitleGridView(query: query, client: client)
    case .mixed(let query):
        MixedTitlesView(query: query, client: client)
    case .collection(let collection):
        CollectionView(collection: collection, client: client)
    case .search:
        SearchView(client: client)
    }
}

struct LibraryView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        LibraryScreen(client: app.client) { Task { await app.signOut() } }
            .id(ObjectIdentifier(app.client))
    }
}

private struct LibraryScreen: View {
    @StateObject private var model: LibraryModel
    @ObservedObject private var player = ItemPlayer.shared
    /// The tab was left for Live TV (not covered by the player).
    @State private var leftTab = false
    private let client: ReeltineeClient

    init(client: ReeltineeClient, signOut: @escaping () -> Void) {
        self.client = client
        _model = StateObject(wrappedValue: LibraryModel(client: client, onSignedOut: signOut))
    }

    var body: some View {
        NavigationStack {
            LibraryHomePage(model: model, client: client)
                .navigationDestination(for: LibraryRoute.self) { route in
                    libraryDestination(route, client: client)
                }
        }
        .preferredColorScheme(.dark)
        // Coming back to the tab starts from All again, as the web does.
        .onAppear {
            if leftTab { model.resetChips() }
            leftTab = false
        }
        .onDisappear { if player.item == nil { leftTab = true } }
        .task { await model.load() }
        // A recording deleted from its page leaves the Recordings row.
        .onReceive(NotificationCenter.default.publisher(for: .reeltineeRecordingsChanged)) { _ in
            Task { await model.load() }
        }
        // What was watched moves to the front of continue watching, once
        // the server has the stop the player sent on closing.
        .onChange(of: player.finished) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                await model.load()
            }
        }
        // The film player is HomeView's, over every tab.
    }
}

// MARK: - Home

/// The library's front page, as the web's Watch page: one title large,
/// the chips, then rows of cards that scroll sideways.
private struct LibraryHomePage: View {
    @ObservedObject var model: LibraryModel
    let client: ReeltineeClient
    /// Bumped by a "See all" that lands on another chip: back to the top.
    @State private var jump = 0
    /// The hero has scrolled away: the status bar gets its band.
    @State private var scrolled = false
    /// The height the hero's text needs at the current text size (HeroFit).
    @State private var heroNeeds: [String: CGFloat] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Apple TV, or an iPhone on its side: text beside the art, not under it.
    static func isWide(_ size: CGSize) -> Bool {
        #if os(tvOS)
        return true
        #else
        return size.width > size.height
        #endif
    }

    /// "See all" for another chip of this page (Favorites).
    private func show(_ f: LibraryFilter) {
        model.show(f)
        jump += 1
    }

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            // The window's own inset: the reader's grows by the search bar for
            // a moment as Search closes, and the header would stay that low.
            let topInset = WindowInsets.top(else: geo.safeAreaInsets.top)
            let wide = Self.isWide(geo.size)
            let hero = HeroFit.height(heroHeight(full: full, safe: full - topInset - geo.safeAreaInsets.bottom,
                                                 topInset: topInset, wide: wide),
                                      needs: heroNeeds.values.max() ?? 0, topInset: topInset)
            let scrimAt = model.hero != nil ? hero - topInset - 8 : 1
            // An iPhone on its side: the art reaches both edges, the rest keeps
            // clear of the notch.
            let side = wide ? max(geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing) : 0
            ZStack(alignment: .top) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            top(topInset: topInset, height: hero, wide: wide, side: side)
                                .id("top")
                                .environment(\.heroNeeds) { id, h in
                                    if abs((heroNeeds[id] ?? 0) - h) > 0.5 { heroNeeds[id] = h }
                                }
                                // Every slide measures again at a new text size.
                                .onChange(of: typeSize) { heroNeeds = [:] }
                            chips
                                .padding(.top, wide ? 0 : 6)
                                .padding(.bottom, wide ? 28 : 18)
                                .padding(.horizontal, side)
                            content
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
                        g.contentOffset.y + g.contentInsets.top > scrimAt
                    } action: { _, now in
                        scrolled = now
                    }
                    #endif
                    .onChange(of: jump) { withAnimation(.easeInOut) { proxy.scrollTo("top", anchor: .top) } }
                }
                #if os(iOS)
                // At the top of the safe area, so it reaches up behind the clock.
                StatusBarScrim(shown: scrolled)
                #endif
            }
        }
        .background(Color.ink.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }

    // MARK: Hero

    @ViewBuilder
    private func top(topInset: CGFloat, height: CGFloat, wide: Bool, side: CGFloat) -> some View {
        if model.home == nil && model.error == nil {
            SkeletonBlock(corner: 0)
                .frame(height: height)
                .overlay(alignment: .topLeading) { topBar(topInset: topInset, wide: wide, side: side) }
        } else if let pick = model.hero {
            HeroView(pick: pick, client: client, height: height, wide: wide, side: side)
                .id(pick.item.ref)
                .overlay(alignment: .topLeading) { topBar(topInset: topInset, wide: wide, side: side) }
        } else {
            topBar(topInset: topInset, wide: false, side: side)
                .padding(.bottom, 16)
        }
    }

    /// The web's clamp(430px, 66svh, 520px) on a phone; most of the screen
    /// on Apple TV. On a phone on its side, down to where the chips still
    /// show above the tab bar (`safe` is the height between the bars).
    private func heroHeight(full: CGFloat, safe: CGFloat, topInset: CGFloat, wide: Bool) -> CGFloat {
        #if os(tvOS)
        return full * 0.8
        #else
        return wide ? max(safe + topInset - 64, 240) : min(max(full * 0.66, 430), LibraryMetrics.heroCap)
        #endif
    }

    /// The wordmark and the search button over the hero's top, on iPhone.
    /// Apple TV has its tab bar there, and search among the chips.
    @ViewBuilder
    private func topBar(topInset: CGFloat, wide: Bool, side: CGFloat) -> some View {
        #if os(iOS)
        HStack {
            // On its side the hero's text reaches up to here: the wordmark gives way.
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

    // MARK: Chips

    /// The kind picker (All, Movies, Shows), then Unwatched, Favorites and the decade.
    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: chipSpacing) {
                    #if os(tvOS)
                    NavigationLink(value: LibraryRoute.search) {
                        Label("Search", systemImage: "magnifyingglass").labelStyle(.iconOnly)
                    }
                    .buttonStyle(ChipButtonStyle(on: false))
                    .id("chip-start")
                    chip(LibraryFilter.all.label, on: model.filter == .all) { model.choose(.all) }
                    #else
                    chip(LibraryFilter.all.label, on: model.filter == .all) { model.choose(.all) }
                        .id("chip-start")
                    #endif
                    chip(LibraryFilter.movies.label, on: model.filter == .movies) { model.choose(.movies) }
                    chip(LibraryFilter.series.label, on: model.filter == .series) { model.choose(.series) }
                    Capsule()
                        .fill(Color.cream.opacity(0.18))
                        .frame(width: 1, height: chipDivider)
                        .accessibilityHidden(true)
                    chip("Unwatched", on: model.unwatched) { model.toggleUnwatched() }
                    chip(LibraryFilter.favorites.label, on: model.filter == .favorites) { model.choose(.favorites) }
                        .id("chip-favorites")
                    decadeMenu
                }
                .scrollTargetLayout()
                #if os(tvOS)
                .padding(.vertical, 20)
                #else
                .padding(.vertical, 4)
                #endif
            }
            // The gutter as a margin, not padding, on both platforms: scrolling
            // back to the start stops at it.
            .contentMargins(.horizontal, LibraryMetrics.gutter, for: .scrollContent)
            .scrollClipDisabled()
            // Back to All (the tab opened again): Apple TV's focus scrolling
            // can leave the row part way, past its gutter. It goes back to
            // its start, which keeps the kinds in view.
            .onChange(of: model.filter == .all && !model.unwatched && model.decade == nil) { _, all in
                if all { withAnimation(.easeInOut) { proxy.scrollTo("chip-start", anchor: .leading) } }
            }
            #if !os(tvOS)
            // Favorites replaces the page, and the row comes back at its
            // start with the chosen chip cut off at the edge: keep it in view.
            .onChange(of: model.filter == .favorites) { _, fav in
                if fav { withAnimation(.easeInOut) { proxy.scrollTo("chip-favorites", anchor: .trailing) } }
            }
            #endif
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private var chipSpacing: CGFloat {
        #if os(tvOS)
        return 20
        #else
        return 8
        #endif
    }

    private var chipDivider: CGFloat {
        #if os(tvOS)
        return 40
        #else
        return 22
        #endif
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(title) {
            withAnimation(.easeInOut(duration: 0.2)) { action() }
        }
        .buttonStyle(ChipButtonStyle(on: on))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The decade: a menu of the landing's decades, "Any decade" first.
    @ViewBuilder
    private var decadeMenu: some View {
        let decades = model.decades
        if !decades.isEmpty {
            let label = decades.first { $0.decade == model.decade }?.title ?? "Decade"
            Menu {
                Picker("Decade", selection: Binding<Int?>(
                    get: { model.decade },
                    set: { d in withAnimation(.easeInOut(duration: 0.2)) { model.choose(decade: d) } }
                )) {
                    Text("Any decade").tag(Int?.none)
                    ForEach(decades) { d in
                        Text(d.title).tag(Int?.some(d.decade))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(label)
                    Image(systemName: "chevron.down").font(.brand(.caption, .bold))
                }
            }
            .menuStyle(.button)
            .buttonStyle(ChipButtonStyle(on: model.decade != nil))
            .accessibilityLabel("Decade")
            .accessibilityValue(model.decade == nil ? "Any" : label)
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if model.home == nil {
            if let error = model.error {
                ErrorPanel(message: error) { Task { await model.load() } }
            } else {
                VStack(alignment: .leading, spacing: LibraryMetrics.rowGap) {
                    SkeletonShelf(wide: true)
                    SkeletonShelf()
                }
            }
        } else if model.empty {
            EmptyPanel(title: "Nothing to watch yet",
                       message: "Films and series show up here once they're added to your Reeltinee server.")
        } else if model.filter == .favorites {
            favorites
        } else if model.narrowed {
            narrowed
        } else {
            LandingSections(model: model, client: client) { show(.favorites) }
        }
    }

    @ViewBuilder
    private var favorites: some View {
        let items = model.favorites
        VStack(alignment: .leading, spacing: 14) {
            Text("Favorites")
                .font(LibraryMetrics.shelfTitle)
                .padding(.horizontal, LibraryMetrics.gutter)
            if items.isEmpty {
                EmptyPanel(title: "No favorites yet",
                           message: "Favorite a film or series on its page and it shows up here.")
            } else {
                PosterGrid(items: items, client: client)
            }
        }
    }

    /// Unwatched or a decade: a grid of the kind's titles that fit, or
    /// under All the first of the films and of the series.
    @ViewBuilder
    private var narrowed: some View {
        if let kind = model.filter.kind {
            let query = model.query(kind)
            FilterGrid(query: query, client: client)
                .id(query)
        } else {
            let movies = model.query(.movie)
            VStack(alignment: .leading, spacing: LibraryMetrics.rowGap) {
                TitleSample(query: movies, client: client)
                TitleSample(query: model.query(.series), client: client)
            }
            .id(movies)
        }
    }
}

// MARK: - Landing

/// What the viewer has (GET /library/landing), for the kind chosen:
/// recordings under All, every film or show, genres, collections, decades
/// and favorites. Tiles open a grid with their filter: one kind's, or
/// under All both kinds'.
private struct LandingSections: View {
    @ObservedObject var model: LibraryModel
    let client: ReeltineeClient
    let showFavorites: () -> Void
    @State private var allGenres = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var kind: LibraryKind? { model.filter.kind }

    /// A tile grid's columns. At the accessibility text sizes a tile is
    /// twice as wide, which on an iPhone is one a row: at 100 pt "movies"
    /// fit on no line of "All movies".
    private func columns(_ minimum: CGFloat) -> [GridItem] {
        LandingTile.columns(typeSize.isAccessibilitySize ? minimum * 2 : minimum)
    }

    /// A tile's grid: the kind's, or under All both kinds'.
    private func route(_ query: TitleQuery) -> LibraryRoute {
        kind == nil ? .mixed(query) : .grid(query)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LibraryMetrics.rowGap) {
            let recordings = model.recordings
            if kind == nil, !recordings.isEmpty {
                ShelfView(shelf: Shelf(id: "recordings",
                                       title: model.home?.rows.first { $0.id == "recordings" }?.title ?? "Recordings",
                                       items: recordings),
                          client: client)
            }
            browse
            if let landing = model.landing {
                genres(landing.genres ?? [])
                collections(landing.collections ?? [])
                comingSoon(landing.comingSoon)
                decades(landing.decades ?? [])
            } else {
                SkeletonShelf()
            }
            let favorites = model.favorites
            if !favorites.isEmpty {
                ShelfView(shelf: Shelf(id: "favorites", title: "Favorites", items: favorites,
                                       more: .filter(.favorites, nil)),
                          client: client) { _, _ in showFavorites() }
            }
        }
    }

    // MARK: Sections

    private func header(_ title: String) -> some View {
        Text(title)
            .font(LibraryMetrics.shelfTitle)
            .foregroundStyle(Color.cream)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, LibraryMetrics.gutter)
    }

    /// Every film, every show: the whole library a grid away.
    private var browse: some View {
        LazyVGrid(columns: columns(LandingTile.decadeMin), spacing: LandingTile.gridSpacing) {
            if kind != .series {
                tile(title: "All movies", symbol: "film", height: LandingTile.decadeHeight,
                     route: .grid(TitleQuery(kind: .movie, sort: "added")))
            }
            if kind != .movie {
                tile(title: "All shows", symbol: "tv", height: LandingTile.decadeHeight,
                     route: .grid(TitleQuery(kind: .series, sort: "added")))
            }
        }
        .padding(.horizontal, LibraryMetrics.gutter)
        #if os(tvOS)
        .focusSection()
        #endif
    }

    @ViewBuilder
    private func genres(_ list: [LandingGenre]) -> some View {
        if !list.isEmpty {
            let shown = allGenres ? list : Array(list.prefix(LandingTile.genresShown))
            VStack(alignment: .leading, spacing: 14) {
                header("Genres")
                LazyVGrid(columns: columns(LandingTile.genreMin), spacing: LandingTile.gridSpacing) {
                    ForEach(shown) { g in
                        tile(title: g.name, count: g.count, image: g.image, height: LandingTile.genreHeight,
                             route: route(TitleQuery(kind: kind ?? .movie, sort: "rating", genre: g.name)))
                    }
                }
                .padding(.horizontal, LibraryMetrics.gutter)
                if list.count > LandingTile.genresShown {
                    Button(allGenres ? "Fewer genres" : "All \(list.count) genres") {
                        withAnimation(.easeInOut(duration: 0.2)) { allGenres.toggle() }
                    }
                    .buttonStyle(ChipButtonStyle(on: false))
                    .padding(.horizontal, LibraryMetrics.gutter)
                    #if os(tvOS)
                    // Room for the lift of a focused tile in the last row.
                    .padding(.top, 16)
                    #endif
                }
            }
            #if os(tvOS)
            .focusSection()
            #endif
        }
    }

    @ViewBuilder
    private func collections(_ list: [LibraryCollection]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                header("Collections")
                ScrollView(.horizontal, showsIndicators: false) {
                    ShelfStack {
                        ForEach(list) { c in
                            CollectionCard(collection: c, client: client)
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
    }

    /// Titles yet to come out, each poster with the day it does, to
    /// favorite ahead of time (the web's library-coming-soon shelf).
    @ViewBuilder
    private func comingSoon(_ row: LibraryHome.Row?) -> some View {
        if let row, !row.items.isEmpty {
            ShelfView(shelf: Shelf(id: "library-coming-soon", title: row.title.isEmpty ? "Coming soon" : row.title,
                                   items: row.items),
                      client: client, badges: true)
        }
    }

    @ViewBuilder
    private func decades(_ list: [LandingDecade]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                header("Decades")
                LazyVGrid(columns: columns(LandingTile.decadeMin), spacing: LandingTile.gridSpacing) {
                    ForEach(list) { d in
                        tile(title: d.title, count: d.count, height: LandingTile.decadeHeight,
                             route: route(TitleQuery(kind: kind ?? .movie, sort: "rating", decade: d.decade)))
                    }
                }
                .padding(.horizontal, LibraryMetrics.gutter)
            }
            #if os(tvOS)
            .focusSection()
            #endif
        }
    }

    private func tile(title: String, count: Int? = nil, image: String? = nil, symbol: String? = nil,
                      height: CGFloat, route: LibraryRoute) -> some View {
        NavigationLink(value: route) {
            LandingTile(title: title, count: count, image: image, symbol: symbol, height: height, client: client)
        }
        .libraryCard()
        .accessibilityLabel(title)
        .accessibilityValue(count.map { $0 == 1 ? "1 title" : "\($0) titles" } ?? "")
    }
}

/// A landing tile: art (a genre's best-rated poster) or the name's tint
/// under a shade, the name, and how many titles.
private struct LandingTile: View {
    let title: String
    var count: Int?
    var image: String?
    var symbol: String?
    let height: CGFloat
    let client: ReeltineeClient

    #if os(tvOS)
    static let genreMin: CGFloat = 340
    static let genreHeight: CGFloat = 190
    static let decadeMin: CGFloat = 260
    static let decadeHeight: CGFloat = 130
    static let gridSpacing: CGFloat = 40
    static let genresShown = 12
    #else
    static let genreMin: CGFloat = 150
    static let genreHeight: CGFloat = 92
    static let decadeMin: CGFloat = 100
    static let decadeHeight: CGFloat = 64
    static let gridSpacing: CGFloat = 10
    static let genresShown = 8
    #endif

    static func columns(_ minimum: CGFloat) -> [GridItem] {
        [GridItem(.adaptive(minimum: minimum), spacing: LibraryMetrics.spacing, alignment: .top)]
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // The tile is `height` tall, or as tall as its text needs: at the
        // accessibility sizes a fixed height cut "All movies" to "All…"
        // and its icon at the top.
        VStack(alignment: .leading, spacing: 2) {
            if let symbol {
                Image(systemName: symbol)
                    .font(countFont.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            Text(title)
                .font(titleFont)
                .foregroundStyle(Color.cream)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            if let count {
                Text(count.formatted())
                    .font(countFont)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(pad)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .background {
            ZStack {
                Color.tint(for: title)
                if let image {
                    ArtworkImage(path: image, client: client, maxPixels: 500, placeholder: .clear)
                }
                LinearGradient(colors: [.black.opacity(image == nil ? 0 : 0.1),
                                        .black.opacity(image == nil ? 0.25 : 0.78)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
        #if os(iOS)
        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
        #endif
    }

    private var titleFont: Font {
        #if os(tvOS)
        return .ui(.headline, .bold)
        #else
        return .ui(.subheadline, .bold)
        #endif
    }

    private var countFont: Font {
        #if os(tvOS)
        return .ui(.callout)
        #else
        return .ui(.caption)
        #endif
    }

    private var pad: CGFloat {
        #if os(tvOS)
        return 20
        #else
        return 10
        #endif
    }
}

/// A collection: its first posters fanned on its tint, its name, and
/// "12 films · 9 owned". Opens the collection's grid.
private struct CollectionCard: View {
    let collection: LibraryCollection
    let client: ReeltineeClient

    private var posters: [String] {
        let list = (collection.images ?? []).filter { !$0.isEmpty }
        if !list.isEmpty { return Array(list.prefix(3)) }
        return collection.image.map { [$0] } ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: LibraryRoute.collection(collection)) {
                PosterStack(paths: posters, title: collection.name, client: client,
                            width: LibraryMetrics.wide, height: LibraryMetrics.wide * 0.7)
                    .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                    #if os(iOS)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    #endif
            }
            .libraryCard()
            .accessibilityLabel(collection.name)
            .accessibilityHint(collection.line)
            VStack(alignment: .leading, spacing: 2) {
                Text(collection.name)
                    .font(.brand(.subheadline, .semibold))
                    .foregroundStyle(Color.cream)
                    .lineLimit(1)
                Text(collection.line).font(.brand(.caption)).foregroundStyle(Color.creamMuted).lineLimit(1)
            }
            .accessibilityHidden(true)
        }
        .frame(width: LibraryMetrics.wide, alignment: .leading)
    }
}

/// Up to three posters side by side, overlapping, the first in front.
private struct PosterStack: View {
    let paths: [String]
    let title: String
    let client: ReeltineeClient
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let ph = height * 0.82
        let pw = ph * 2 / 3
        let n = paths.count
        let step = n > 1 ? min(pw * 0.62, (width * 0.9 - pw) / CGFloat(n - 1)) : 0
        ZStack {
            LinearGradient(colors: [Color.tint(for: title), Color.inkRaised],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if paths.isEmpty {
                Image(systemName: "square.stack.fill")
                    .font(.system(size: ph * 0.3, weight: .light))
                    .foregroundStyle(.white.opacity(0.4))
            }
            ForEach(Array(paths.enumerated()), id: \.offset) { i, path in
                ArtworkImage(path: path, client: client, maxPixels: 400)
                    .frame(width: pw, height: ph)
                    .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner * 0.6, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
                    .offset(x: (CGFloat(i) - CGFloat(n - 1) / 2) * step)
                    .zIndex(Double(n - i))
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// The title the hero shows, after the web's Hero: the art full-bleed
/// under a shade, an eyebrow, the title large, what it is, and Play.
/// Home shows it too, when no channel is on.
struct HeroView: View {
    let pick: HeroPick
    let client: ReeltineeClient
    let height: CGFloat
    let wide: Bool
    /// The notch's side inset on an iPhone on its side.
    var side: CGFloat = 0
    @ObservedObject private var player = ItemPlayer.shared
    @State private var art: HeroArt
    @FocusState private var focus: HeroFocus?
    @Environment(\.heroCarousel) private var carousel
    /// Play/Pause on a series: finding what's up next, so a second press waits.
    @State private var startingSeries = false

    init(pick: HeroPick, client: ReeltineeClient, height: CGFloat, wide: Bool, side: CGFloat = 0) {
        self.pick = pick
        self.client = client
        self.height = height
        self.wide = wide
        self.side = side
        _art = State(initialValue: HeroArt.cached(pick.item.ref) ?? HeroArt(ref: pick.item.ref))
    }

    private var item: LibraryItem { pick.item }
    private var episode: Bool { item.kind == "episode" }

    private var title: String {
        episode ? (art.show?.title ?? item.title) : (art.detail?.title ?? item.title)
    }

    private var poster: String? { art.detail?.image ?? item.image ?? art.show?.image }

    private var meta: String {
        let d = art.detail
        let parts: [String?]
        if episode {
            parts = [
                art.show != nil ? Format.number(item.number).map { "Episode \($0)" } : nil,
                art.show != nil ? item.title : nil,
                d?.runtimeSeconds.flatMap { $0 > 0 ? Format.runtime($0) : nil },
            ]
        } else {
            let rating = d?.rating ?? item.rating
            parts = [
                (d?.year ?? item.year).map { String($0) },
                d?.runtimeSeconds.flatMap { $0 > 0 ? Format.runtime($0) : nil },
                rating.flatMap { $0 > 0 ? "★ " + String(format: "%.1f", $0) : nil },
                (d?.genres ?? item.genres).flatMap { $0.isEmpty ? nil : $0.prefix(2).joined(separator: ", ") },
            ]
        }
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var overview: String? {
        let text = art.detail?.overview ?? art.show?.overview
        return text?.isEmpty == false ? text : nil
    }

    private var resumeMs: Int64 {
        if pick.resuming { return item.positionMs ?? 0 }
        if art.detail?.played == true { return 0 }
        return (art.detail?.resumeSeconds ?? 0) * 1000
    }

    /// The page "More info" opens: the film's, or an episode's series'.
    private var infoTarget: LibraryItem? {
        if item.kind == "movie" || item.kind == "recording" { return item }
        if let show = art.show {
            return LibraryItem(ref: show.ref, kind: "series", title: show.title, year: show.year,
                               image: show.image, rating: show.rating, genres: show.genres)
        }
        return nil
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            BackdropArt(backdrop: art.backdrop, poster: poster, title: title, client: client)
            if wide, art.backdrop == nil, let poster {
                // No backdrop: on a wide screen, the poster itself on the right.
                ArtworkImage(path: poster, client: client, maxPixels: 900)
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .frame(height: height * 0.62)
                    .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, wide ? LibraryMetrics.gutter + 20 + side : 0)
                    .padding(.bottom, height * 0.12)
                    .accessibilityHidden(true)
            }
            HeroShade(wide: wide)
            info
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        // Play/Pause plays (or resumes) the title, as Play does; on a
        // series, what's up next, as the series page's Play does.
        .playPausePlays(playPause)
        .task(id: item.ref) { await loadArt() }
    }

    /// Idempotent, keyed by the item: a task cancelled by leaving the tab,
    /// or one for another item, changes nothing, and details that came
    /// back only in part never replace complete ones. (A cancelled walk
    /// used to blank the hero: no backdrop, no runtime, Play for Resume.)
    private func loadArt() async {
        let ref = item.ref
        if art.ref != ref { art = HeroArt.cached(ref) ?? HeroArt(ref: ref) }
        guard let loaded = await HeroArt.load(item, client: client),
              !Task.isCancelled, loaded.ref == item.ref else { return }
        if loaded.complete || !art.complete { art = loaded }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: wide ? 14 : 10) {
            Text(pick.resuming ? "Continue watching" : "Recently added")
                .eyebrowStyle()
            Text(title)
                .font(.display(size: titleSize * 1.1, .bold, relativeTo: .largeTitle))
                .lineLimit(wide ? 2 : 3)
                .minimumScaleFactor(0.75)
                .foregroundStyle(Color.cream)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
                .accessibilityAddTraits(.isHeader)
            if !meta.isEmpty {
                Text(meta)
                    .font(.brand(.subheadline))
                    .foregroundStyle(Color.overArt)
                    .lineLimit(1)
            }
            if Self.showsOverview, let overview {
                Text(overview)
                    .font(.brand(.callout))
                    .foregroundStyle(Color.overArt)
                    #if os(tvOS)
                    .lineLimit(3)
                    #else
                    .lineLimit(2)
                    #endif
            }
            buttons
                .padding(.top, wide ? 8 : 4)
        }
        .frame(maxWidth: maxInfoWidth, alignment: .leading)
        .padding(.horizontal, LibraryMetrics.gutter + side)
        .padding(.bottom, bottomPad)
        .reportsHeroNeeds("title-" + item.ref)
        .heroDefaultFocus($focus)
        .heroCarouselHooks(carousel, focus: $focus, current: focus,
                           last: item.kind != "series" && infoTarget != nil ? .secondary : .primary)
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private var titleSize: CGFloat {
        #if os(tvOS)
        return title.count > 24 ? 60 : LibraryMetrics.heroTitle
        #else
        return LibraryMetrics.heroTitle
        #endif
    }

    /// The overview fits under the title on Apple TV; a phone's hero is too short.
    static var showsOverview: Bool {
        #if os(tvOS)
        return true
        #else
        return false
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
        return 70
        #else
        return wide ? 36 : 22
        #endif
    }

    @ViewBuilder
    private var buttons: some View {
        HeroButtonRow(wide: wide) {
            if item.kind == "series" {
                NavigationLink(value: LibraryRoute.item(item)) {
                    Label("Episodes", systemImage: "play.fill")
                }
                .buttonStyle(PillButtonStyle(kind: .primary, fill: !wide))
                .heroPrimary($focus)
            } else {
                Button(action: play) {
                    Label(resumeMs > 0 ? "Resume from \(Format.position(ms: resumeMs))" : "Play",
                          systemImage: "play.fill")
                }
                .buttonStyle(PillButtonStyle(kind: .primary, fill: !wide))
                .heroPrimary($focus)
                if let target = infoTarget {
                    NavigationLink(value: LibraryRoute.item(target)) {
                        Text("More info")
                    }
                    .buttonStyle(PillButtonStyle(kind: .glass, fill: !wide))
                    .heroPrimary($focus, .secondary)
                }
            }
        }
    }

    private func playPause() {
        if item.kind == "series" {
            playUpNext()
        } else if (art.detail?.comingLabel ?? item.comingLabel) == nil {
            play()
        }
    }

    /// The series' episode up next, worked out as its page does.
    private func playUpNext() {
        guard !startingSeries else { return }
        startingSeries = true
        Task {
            defer { startingSeries = false }
            let series = SeriesModel(ref: item.ref, client: client)
            await series.load()
            guard series.detail?.comingLabel == nil, let next = series.upNext else { return }
            player.playEpisode(next.episode, series: series.detail?.title ?? title, season: next.season?.number,
                               at: next.resumeMs, detail: series.states[next.episode.ref], client: client)
        }
    }

    private func play() {
        let d = art.detail
        player.play(PlayItem(ref: item.ref, kind: item.kind, title: title,
                             subtitle: episode ? Format.episode(season: nil, number: item.number, title: item.title) : nil,
                             startMs: resumeMs,
                             runtimeMs: item.durationMs ?? d?.runtimeSeconds.map { $0 * 1000 }),
                    client: client)
    }
}

/// A hero's buttons: the primary one (Play, Resume, Episodes or Watch
/// live) and the one after it (More info or Guide).
enum HeroFocus: Hashable { case primary, secondary }

/// What Home's carousel needs from the hero on a slide, on Apple TV. A hero
/// on its own (the Library's) gets the default, which does nothing.
struct HeroCarouselLink {
    /// Focus moved among the hero's buttons, or into or out of them (nil).
    var focused: (HeroFocus?) -> Void = { _ in }
    /// Left past the first button (-1) or right past the last one (+1).
    /// The carousel ignores it when the same press just moved focus: the
    /// focus engine moves first, then the command arrives.
    var page: (Int) -> Void = { _ in }
    /// The slide changed under focus: the new one focuses its primary button.
    var claimFocus = false
}

private struct HeroCarouselKey: EnvironmentKey {
    static let defaultValue: HeroCarouselLink? = nil
}

extension EnvironmentValues {
    var heroCarousel: HeroCarouselLink? {
        get { self[HeroCarouselKey.self] }
        set { self[HeroCarouselKey.self] = newValue }
    }
}

extension View {
    /// Apple TV: Play/Pause on the remote plays (or resumes) what the page
    /// or hero is about, as its Play button does, while focus is inside
    /// it. Title pages and the heroes of Home and the Library share it.
    @ViewBuilder
    func playPausePlays(_ action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        onPlayPauseCommand(perform: action)
        #else
        self
        #endif
    }

    /// Apple TV: marks the hero's primary button, or with `.secondary` the one after it.
    @ViewBuilder
    func heroPrimary(_ focus: FocusState<HeroFocus?>.Binding, _ which: HeroFocus = .primary) -> some View {
        #if os(tvOS)
        focused(focus, equals: which)
        #else
        self
        #endif
    }

    /// Apple TV, in Home's carousel: tells it when the hero's buttons have
    /// focus, pages on left past the first button or right past the last,
    /// and takes focus to the primary button when the slide changed under it.
    @ViewBuilder
    func heroCarouselHooks(_ link: HeroCarouselLink?, focus: FocusState<HeroFocus?>.Binding,
                           current: HeroFocus?, last: HeroFocus) -> some View {
        #if os(tvOS)
        if let link {
            onChange(of: current) { _, now in link.focused(now) }
                .onAppear {
                    guard link.claimFocus else { return }
                    DispatchQueue.main.async { focus.wrappedValue = .primary }
                }
                .onMoveCommand { direction in
                    if direction == .left, current == .primary { link.page(-1) }
                    if direction == .right, current == last { link.page(1) }
                }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Apple TV: coming down into the hero (from the tab bar) focuses its
    /// primary button, not whichever button lies straight below.
    @ViewBuilder
    func heroDefaultFocus(_ focus: FocusState<HeroFocus?>.Binding) -> some View {
        #if os(tvOS)
        defaultFocus(focus, .primary, priority: .userInitiated)
        #else
        self
        #endif
    }
}

// MARK: - Rows

/// A titled row of cards that scrolls sideways, with "See all ›".
struct ShelfView: View {
    let shelf: Shelf
    let client: ReeltineeClient
    /// Posters say whether the server holds the title or streams it (Home's source shelves).
    var badges = false
    /// "See all" that lands on another chip of the front page.
    var onFilter: ((LibraryFilter, String?) -> Void)?
    @ObservedObject private var player = ItemPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(shelf.title)
                    .font(LibraryMetrics.shelfTitle)
                    .foregroundStyle(Color.cream)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                #if os(iOS)
                if let more = shelf.more { seeAll(more) }
                #endif
            }
            .padding(.horizontal, LibraryMetrics.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                ShelfStack {
                    ForEach(shelf.items) { item in
                        if shelf.resume && item.playable {
                            ResumeCard(item: item, client: client) { play(item) }
                        } else if item.kind == "recording" {
                            RecordingCard(item: item, client: client)
                        } else {
                            PosterCard(item: item, client: client, badge: badges)
                                .frame(width: LibraryMetrics.poster)
                        }
                    }
                    #if os(tvOS)
                    if let more = shelf.more { seeAllCard(more) }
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

    private func play(_ item: LibraryItem) {
        player.play(PlayItem(ref: item.ref, kind: item.kind, title: item.title,
                             subtitle: item.kind == "episode" ? Format.number(item.number).map { "E\($0)" } : nil,
                             startMs: item.positionMs ?? 0, runtimeMs: item.durationMs),
                    client: client)
    }

    @ViewBuilder
    private func seeAll(_ more: Shelf.More) -> some View {
        let label = HStack(spacing: 3) {
            Text("See all")
            Image(systemName: "chevron.right").font(.brand(.caption, .bold))
        }
        .font(.brand(.subheadline, .semibold))
        .foregroundStyle(Color.creamMuted)
        .frame(minHeight: LibraryMetrics.minTarget)
        .padding(.leading, 8)
        .contentShape(Rectangle())
        // The row keeps the height it had with the old 32 pt link.
        .padding(.vertical, -6)
        switch more {
        case .grid(let query):
            NavigationLink(value: LibraryRoute.grid(query)) { label }
                .buttonStyle(PressableCardStyle())
                .accessibilityLabel("See all: \(shelf.title)")
        case .filter(let f, let g):
            Button { onFilter?(f, g) } label: { label }
                .buttonStyle(PressableCardStyle())
                .accessibilityLabel("See all: \(shelf.title)")
        }
    }

    /// Apple TV: "See all" is the row's last card.
    @ViewBuilder
    private func seeAllCard(_ more: Shelf.More) -> some View {
        let label = VStack(spacing: 12) {
            Image(systemName: "chevron.right.circle").font(.system(size: 44, weight: .regular))
            Text("See all").font(.brand(.headline))
        }
        .foregroundStyle(.white.opacity(0.85))
        .frame(width: LibraryMetrics.poster, height: shelf.resume ? LibraryMetrics.wide * 9 / 16 : LibraryMetrics.poster * 1.5)
        .background(Color.cream.opacity(0.08))
        switch more {
        case .grid(let query):
            NavigationLink(value: LibraryRoute.grid(query)) { label }.libraryCard()
                .accessibilityLabel("See all: \(shelf.title)")
        case .filter(let f, let g):
            Button { onFilter?(f, g) } label: { label }.libraryCard()
                .accessibilityLabel("See all: \(shelf.title)")
        }
    }
}

/// A row from GET /movies or /series; it leaves itself out when empty or failing.
struct QueryShelf: View {
    let id: String
    let title: String
    let query: TitleQuery
    var exclude: String?
    let client: ReeltineeClient
    @State private var items: [LibraryItem]?

    var body: some View {
        Group {
            if let items {
                if !items.isEmpty {
                    ShelfView(shelf: Shelf(id: id, title: title, items: items, more: .grid(query)), client: client)
                }
            } else {
                SkeletonShelf(title: title)
            }
        }
        .task(id: query) {
            let page = try? await client.titles(query, cursor: nil, limit: 20)
            items = (page?.items ?? []).filter { $0.ref != exclude }
        }
    }
}

/// A poster that opens the item's page: the artwork alone, named by its
/// title for VoiceOver, as the web's PosterCard. With `badge`, a corner
/// says YOURS (a media library the server holds) or STREAM, when the
/// server says. A title yet to come out has the day it does there instead,
/// with or without `badge`.
struct PosterCard: View {
    let item: LibraryItem
    let client: ReeltineeClient
    var badge = false

    var body: some View {
        let coming = item.comingLabel
        NavigationLink(value: LibraryRoute.item(item)) {
            ArtworkImage(path: item.image, client: client, title: item.title)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if let coming {
                        ReleaseBadge(label: coming)
                    } else if badge, let owned = item.owned {
                        SourceBadge(owned: owned)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                #if os(iOS)
                .overlay {
                    RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous)
                        .strokeBorder(Color.cream.opacity(0.06))
                }
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                #endif
        }
        .libraryCard()
        .accessibilityLabel(spoken(coming))
    }

    /// "Title, coming Dec 12", "Title, yours", or the title alone.
    private func spoken(_ coming: String?) -> String {
        if let coming { return "\(item.title), coming \(coming)" }
        if badge, let owned = item.owned { return "\(item.title), \(owned ? "yours" : "stream")" }
        return item.title
    }
}

/// A poster's corner for a title yet to come out: the day it does
/// ("Dec 12"), amber, where YOURS or STREAM would be.
struct ReleaseBadge: View {
    let label: String

    var body: some View {
        Text(label)
            .textCase(.uppercase)
            .font(.display(size: size * 1.25, .bold, relativeTo: .caption2))
            .tracking(size * 0.12)
            .lineLimit(1)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.3)
            .background(Color.reeltineeComing.opacity(0.95),
                        in: RoundedRectangle(cornerRadius: size * 0.45, style: .continuous))
            .padding(size * 0.6)
            .accessibilityHidden(true)
    }

    /// Apple TV: 23 pt text (size × 1.25), tvOS's smallest.
    private var size: CGFloat {
        #if os(tvOS)
        return 18.4
        #else
        return 9
        #endif
    }
}

/// A poster's corner: YOURS for a title the server holds, STREAM for one it streams.
struct SourceBadge: View {
    let owned: Bool

    var body: some View {
        Text(owned ? "Yours" : "Stream")
            .textCase(.uppercase)
            .font(.display(size: size * 1.25, .bold, relativeTo: .caption2))
            .tracking(size * 0.12)
            .foregroundStyle(owned ? Color.ink : Color.cream)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.3)
            .background(owned ? Color.cream.opacity(0.92) : Color.black.opacity(0.55),
                        in: RoundedRectangle(cornerRadius: size * 0.45, style: .continuous))
            .padding(size * 0.6)
            .accessibilityHidden(true)
    }

    /// Apple TV: 23 pt text (size × 1.25), tvOS's smallest.
    private var size: CGFloat {
        #if os(tvOS)
        return 18.4
        #else
        return 9
        #endif
    }
}

/// A finished recording: a wide card with the channel's logo (recordings
/// have no art of their own) that opens its page, where it plays and can
/// be deleted.
private struct RecordingCard: View {
    let item: LibraryItem
    let client: ReeltineeClient

    /// "14m left", or how long it is.
    private var line: String {
        guard let d = item.durationMs, d > 0 else { return "" }
        if let p = item.positionMs, p > 0, d > p { return "\(Format.runtime((d - p) / 1000)) left" }
        return Format.runtime(d / 1000)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: LibraryRoute.item(item)) {
                ZStack {
                    Color(white: 0.12)
                    ChannelImage(path: item.image, client: client)
                        .frame(width: LibraryMetrics.wide * 0.5, height: LibraryMetrics.wide * 9 / 32)
                }
                .frame(width: LibraryMetrics.wide, height: LibraryMetrics.wide * 9 / 16)
                .overlay(alignment: .topLeading) {
                    Circle().fill(Color.red)
                        #if os(tvOS)
                        .frame(width: 16, height: 16)
                        .padding(16)
                        #else
                        .frame(width: 8, height: 8)
                        .padding(10)
                        #endif
                }
                .overlay(alignment: .bottom) {
                    if let f = item.watched { WatchedBar(fraction: f) }
                }
                .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                #if os(iOS)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                #endif
            }
            .libraryCard()
            .accessibilityLabel("Recording: \(item.title)")
            .accessibilityHint(line)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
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

/// Continue watching: a wide card with how far through, that plays on.
private struct ResumeCard: View {
    let item: LibraryItem
    let client: ReeltineeClient
    let play: () -> Void

    /// "E5 · 14m left", or "1h 12m left".
    private var line: String {
        var parts: [String] = []
        if item.kind == "episode", let n = Format.number(item.number) { parts.append("E\(n)") }
        if let p = item.positionMs, let d = item.durationMs, d > p {
            parts.append("\(Format.runtime((d - p) / 1000)) left")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: play) {
                ArtworkImage(path: item.image, client: client, title: item.title, maxPixels: 800)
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
            .accessibilityLabel("Resume \(item.title)")
            .accessibilityHint(line)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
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

/// A row's worth of blocks while it loads.
struct SkeletonShelf: View {
    var title: String?
    var wide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title).font(LibraryMetrics.shelfTitle).foregroundStyle(Color.cream)
            } else {
                SkeletonBlock(corner: 6).frame(width: 150, height: 20)
            }
            HStack(spacing: LibraryMetrics.spacing) {
                ForEach(0..<8, id: \.self) { _ in
                    if wide {
                        SkeletonBlock().frame(width: LibraryMetrics.wide, height: LibraryMetrics.wide * 9 / 16)
                    } else {
                        SkeletonBlock().frame(width: LibraryMetrics.poster, height: LibraryMetrics.poster * 1.5)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .padding(.horizontal, LibraryMetrics.gutter)
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

// MARK: - Grids

private let gridColumns = [GridItem(.adaptive(minimum: LibraryMetrics.poster - 10), spacing: LibraryMetrics.spacing,
                                    alignment: .top)]

/// Posters in a grid, three across on a phone.
struct PosterGrid: View {
    let items: [LibraryItem]
    let client: ReeltineeClient
    var onLast: (() -> Void)?

    var body: some View {
        LazyVGrid(columns: gridColumns, spacing: gridSpacing) {
            ForEach(items) { item in
                PosterCard(item: item, client: client)
                    .onAppear { if item.ref == items.last?.ref { onLast?() } }
            }
        }
        .padding(.horizontal, LibraryMetrics.gutter)
    }

    private var gridSpacing: CGFloat {
        #if os(tvOS)
        return 50
        #else
        return 14
        #endif
    }
}

/// Blocks in the grid's shape while its first page comes.
private struct SkeletonGrid: View {
    var count = 12

    var body: some View {
        LazyVGrid(columns: gridColumns, spacing: LibraryMetrics.spacing) {
            ForEach(0..<count, id: \.self) { _ in
                SkeletonBlock().aspectRatio(2 / 3, contentMode: .fit)
            }
        }
        .padding(.horizontal, LibraryMetrics.gutter)
    }
}

/// The sort choices for a grid: a menu on iPhone, a segmented row on Apple TV.
private struct SortPicker: View {
    @ObservedObject var model: TitleListModel

    var body: some View {
        #if os(tvOS)
        // Chips that change on Select: a segmented picker on tvOS follows
        // focus, which reloaded the grid at each step across it.
        HStack(spacing: 16) {
            ForEach(TitleListModel.sorts, id: \.value) { s in
                Button(s.label) { model.sort = s.value }
                    .buttonStyle(ChipButtonStyle(on: model.sort == s.value))
                    .accessibilityAddTraits(model.sort == s.value ? .isSelected : [])
            }
        }
        .focusSection()
        #else
        Menu {
            Picker("Sort", selection: $model.sort) {
                ForEach(TitleListModel.sorts, id: \.value) { s in Text(s.label).tag(s.value) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(TitleListModel.sorts.first { $0.value == model.sort }?.label ?? "Sort")
                Image(systemName: "chevron.down").font(.brand(.caption, .bold))
            }
            .font(.brand(.subheadline, .semibold))
            .foregroundStyle(Color.cream)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.cream.opacity(0.11), in: Capsule())
        }
        #endif
    }
}

/// A grid's paging body: posters, more as the end comes into view.
private struct TitleGridBody: View {
    @ObservedObject var model: TitleListModel
    let client: ReeltineeClient

    var body: some View {
        if model.starting {
            SkeletonGrid()
        } else if let error = model.error, model.items.isEmpty {
            ErrorPanel(message: error) { model.loadMore() }
        } else if model.items.isEmpty {
            EmptyPanel(title: "Nothing here yet", message: nil, holdsFocus: true)
        } else {
            PosterGrid(items: model.items, client: client) { model.loadMore() }
            if model.loading {
                SkeletonGrid(count: 6).padding(.top, LibraryMetrics.spacing)
            } else if let error = model.error {
                // A later page failed: say so, rather than the grid just ending.
                ErrorPanel(message: error) { model.loadMore() }
            }
        }
    }
}

/// Every film or series (of a genre), loading more as the end comes into view.
struct TitleGridView: View {
    @StateObject private var model: TitleListModel
    private let client: ReeltineeClient

    init(query: TitleQuery, client: ReeltineeClient) {
        self.client = client
        _model = StateObject(wrappedValue: TitleListModel(query: query, client: client))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                #if os(tvOS)
                Text(model.title)
                    .font(.brand(.title2, .bold))
                    .padding(.horizontal, LibraryMetrics.gutter)
                SortPicker(model: model)
                    .padding(.horizontal, LibraryMetrics.gutter)
                #endif
                TitleGridBody(model: model, client: client)
            }
            .padding(.vertical, 16)
        }
        .libraryBottomMargin()
        .background(Color.ink.ignoresSafeArea())
        .navigationTitle(model.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SortPicker(model: model) }
        }
        #endif
        .onAppear { if model.items.isEmpty { model.loadMore() } }
    }
}

/// Movies or Shows with Unwatched or a decade: the titles that fit, best
/// rated first, in a grid right on the front page.
private struct FilterGrid: View {
    @StateObject private var model: TitleListModel
    private let client: ReeltineeClient

    init(query: TitleQuery, client: ReeltineeClient) {
        self.client = client
        _model = StateObject(wrappedValue: TitleListModel(query: query, client: client))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(model.title).font(LibraryMetrics.shelfTitle)
                Spacer()
                #if os(iOS)
                SortPicker(model: model)
                #endif
            }
            .padding(.horizontal, LibraryMetrics.gutter)
            #if os(tvOS)
            SortPicker(model: model).padding(.horizontal, LibraryMetrics.gutter)
            #endif
            TitleGridBody(model: model, client: client)
        }
        .onAppear { if model.items.isEmpty { model.loadMore() } }
    }
}

/// The first of a query's films or series, with "See all" to the grid of
/// every one; it leaves itself out when there are none.
private struct TitleSample: View {
    enum Outcome: Equatable { case items, empty, failed(String) }

    let query: TitleQuery
    let client: ReeltineeClient
    /// Bumped by Try again.
    var attempt = 0
    /// What came back, so the page can say so when neither sample has anything.
    var report: (Outcome) -> Void = { _ in }
    @State private var page: ItemPage?
    @State private var done = false

    var body: some View {
        Group {
            if !done {
                VStack(alignment: .leading, spacing: 14) {
                    SkeletonBlock(corner: 6).frame(width: 180, height: 20).padding(.horizontal, LibraryMetrics.gutter)
                    SkeletonGrid(count: 6)
                }
            } else if let page, !page.items.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(query.title).font(LibraryMetrics.shelfTitle)
                        Spacer()
                        if page.next?.isEmpty == false {
                            NavigationLink(value: LibraryRoute.grid(query)) {
                                HStack(spacing: 3) {
                                    Text("See all")
                                    Image(systemName: "chevron.right").font(.brand(.caption, .bold))
                                }
                                .font(.brand(.subheadline, .semibold))
                                .foregroundStyle(Color.creamMuted)
                            }
                            #if os(tvOS)
                            .buttonStyle(ChipButtonStyle(on: false))
                            #else
                            .buttonStyle(PressableCardStyle())
                            #endif
                            .accessibilityLabel("See all: \(query.title)")
                        }
                    }
                    .padding(.horizontal, LibraryMetrics.gutter)
                    PosterGrid(items: page.items, client: client)
                }
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
        .task(id: [AnyHashable(query), AnyHashable(attempt)]) {
            done = false
            do {
                page = try await client.titles(query, cursor: nil, limit: 18)
                report(page?.items.isEmpty == false ? .items : .empty)
            } catch {
                if Task.isCancelled { return }
                page = nil
                report(.failed(ServerProblem.describe(error, server: client.base)))
            }
            done = true
        }
    }
}

/// A landing tile under All: the films and then the series that fit.
struct MixedTitlesView: View {
    let query: TitleQuery
    let client: ReeltineeClient

    private var title: String { query.filterTitle ?? "Library" }
    @State private var outcomes: [String: TitleSample.Outcome] = [:]
    @State private var attempt = 0

    /// Both samples came back with nothing: why, or that there's nothing.
    @ViewBuilder
    private var nothing: some View {
        let all = [outcomes["movie"], outcomes["series"]]
        if all.allSatisfy({ $0 != nil && $0 != .items }) {
            if case .failed(let message)? = all.compactMap({ $0 }).first(where: { $0 != .empty }) {
                ErrorPanel(message: message) {
                    outcomes = [:]
                    attempt += 1
                }
            } else {
                EmptyPanel(title: "Nothing here yet", message: "No films or series fit this.", holdsFocus: true)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LibraryMetrics.rowGap) {
                #if os(tvOS)
                Text(title)
                    .font(.brand(.title2, .bold))
                    .padding(.horizontal, LibraryMetrics.gutter)
                #endif
                TitleSample(query: query.of(.movie), client: client, attempt: attempt) { outcomes["movie"] = $0 }
                TitleSample(query: query.of(.series), client: client, attempt: attempt) { outcomes["series"] = $0 }
                nothing
            }
            .padding(.vertical, 16)
        }
        .libraryBottomMargin()
        .background(Color.ink.ignoresSafeArea())
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
    }
}

/// A collection's films and series (GET /collections/{ref}), in the source's order.
struct CollectionView: View {
    let collection: LibraryCollection
    let client: ReeltineeClient
    @State private var detail: CollectionDetail?
    @State private var error: String?
    @State private var done = false

    private var summary: LibraryCollection { detail?.summary ?? collection }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                #if os(tvOS)
                Text(summary.name)
                    .font(.brand(.title2, .bold))
                    .padding(.horizontal, LibraryMetrics.gutter)
                #endif
                Text(summary.line)
                    .font(.brand(.subheadline))
                    .foregroundStyle(Color.creamMuted)
                    .padding(.horizontal, LibraryMetrics.gutter)
                if !done {
                    SkeletonGrid()
                } else if let items = detail?.items, !items.isEmpty {
                    PosterGrid(items: items, client: client)
                } else if let error {
                    ErrorPanel(message: error) { Task { await load() } }
                } else {
                    EmptyPanel(title: "Nothing here yet", message: nil, holdsFocus: true)
                }
            }
            .padding(.vertical, 16)
        }
        .libraryBottomMargin()
        .background(Color.ink.ignoresSafeArea())
        .navigationTitle(summary.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .task { if detail == nil { await load() } }
    }

    private func load() async {
        do {
            detail = try await client.collection(collection.ref)
            error = nil
        } catch {
            if Task.isCancelled { return }
            self.error = ServerProblem.describe(error, server: client.base)
        }
        done = true
    }
}

// MARK: - Search

/// Films and series by name, as the web's Search asks (GET
/// /search?kinds=movie,series), a moment after typing stops.
struct SearchView: View {
    let client: ReeltineeClient
    @State private var query = ""
    @State private var results: [LibraryItem] = []
    @State private var busy = false
    @State private var error: String?
    @State private var active = false
    @Environment(\.dismiss) private var dismiss

    private var text: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if text.isEmpty {
                    EmptyPanel(title: "Find films and series", message: "Search by title.", symbol: "magnifyingglass")
                } else if busy && results.isEmpty {
                    SkeletonGrid()
                } else if results.isEmpty {
                    EmptyPanel(title: error == nil ? "No results" : "Search failed",
                               message: error ?? "Nothing matches “\(text)”.", symbol: "magnifyingglass")
                } else {
                    PosterGrid(items: results, client: client)
                }
            }
            .padding(.vertical, 16)
        }
        .background(Color.ink.ignoresSafeArea())
        .navigationTitle("Search")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, isPresented: $active, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text("Films and series"))
        .task {
            // The field opens ready to type.
            try? await Task.sleep(for: .milliseconds(150))
            active = true
        }
        // Cancel goes back to the library rather than leaving an empty
        // page; the field's clear button only clears it.
        .onChange(of: active) { _, now in if !now { dismiss() } }
        .libraryBottomMargin()
        #else
        .searchable(text: $query, prompt: Text("Films and series"))
        #endif
        .task(id: text) {
            guard !text.isEmpty else {
                results = []
                error = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            busy = true
            defer { busy = false }
            do {
                let found = try await client.search(text)
                guard !Task.isCancelled else { return }
                results = found
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                results = []
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - States

/// Sizes of the empty and error panels: larger on Apple TV, read from across the room.
private enum PanelMetrics {
    #if os(tvOS)
    static let icon: CGFloat = 60
    static let burst: CGFloat = 30
    static let width: CGFloat = 900
    static let message = Font.brand(.callout)
    #else
    static let icon: CGFloat = 34
    static let burst: CGFloat = 18
    static let width: CGFloat = 440
    static let message = Font.brand(.subheadline)
    #endif
}

/// A quiet message where there's nothing to show. On a page with nothing
/// else focusable (`holdsFocus`), Apple TV's focus rests on it, rather than
/// going to the tab bar, where Menu leaves the app instead of going back.
struct EmptyPanel: View {
    let title: String
    let message: String?
    var symbol = "film.stack"
    var holdsFocus = false

    var body: some View {
        #if os(tvOS)
        if holdsFocus {
            Button {} label: { panel }
                .buttonStyle(QuietPanelStyle())
                .accessibilityLabel([title, message].compactMap { $0 }.joined(separator: ". "))
        } else {
            panel
        }
        #else
        panel
        #endif
    }

    private var panel: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: PanelMetrics.icon, weight: .light))
                .foregroundStyle(Color.creamMuted)
                .overlay(alignment: .topTrailing) {
                    Starburst().fill(Color.highlight)
                        .frame(width: PanelMetrics.burst, height: PanelMetrics.burst)
                        .offset(x: PanelMetrics.burst - 2, y: -PanelMetrics.burst / 2)
                        .accessibilityHidden(true)
                }
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title).font(.brand(.title3, .semibold))
            if let message {
                Text(message)
                    .font(PanelMetrics.message)
                    .foregroundStyle(Color.creamMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: PanelMetrics.width)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, LibraryMetrics.gutter)
    }
}

#if os(tvOS)
/// EmptyPanel's focus: drawn as it is, no lift or platter.
private struct QuietPanelStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
#endif

/// What went wrong, and a way to try again.
struct ErrorPanel: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: PanelMetrics.icon * 0.9, weight: .light))
                .foregroundStyle(Color.creamMuted)
                .accessibilityHidden(true)
            Text(message)
                .font(PanelMetrics.message)
                .foregroundStyle(Color.creamMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: PanelMetrics.width)
            Button("Try again", action: retry)
                .buttonStyle(PillButtonStyle(kind: .glass))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, LibraryMetrics.gutter)
    }
}
