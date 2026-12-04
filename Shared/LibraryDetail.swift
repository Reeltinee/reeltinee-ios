import SwiftUI

// Film and series pages, after the web's Detail.tsx: the backdrop with the
// title over its foot, what it is, a large Resume (or Play) with how far
// through it is, review scores, the story and who's in it, Favorite, Mark
// played and Trailer; for a series the season chips over that season's
// episodes; then more like it (the server's suggestions, else more of the
// same genre). A title yet to come out has "Coming Dec 12" and a big
// Favorite where Play would be, and no Mark played.

/// The text under a title: year, length, rating, genres.
func libraryMeta(_ d: ItemDetail?, item: LibraryItem, perEpisode: Bool = false) -> String {
    var parts: [String] = []
    if let year = d?.year ?? item.year { parts.append(String(year)) }
    if let rt = d?.runtimeSeconds, rt > 0 { parts.append(Format.runtime(rt) + (perEpisode ? " per episode" : "")) }
    // The source's own star, unless review sites' scores stand in for it.
    if !((d?.ratings ?? item.ratings)?.hasScore ?? false), let r = d?.rating ?? item.rating, r > 0 {
        parts.append("★ " + String(format: "%.1f", r))
    }
    if let g = d?.genres ?? item.genres, !g.isEmpty { parts.append(g.prefix(3).joined(separator: ", ")) }
    return parts.joined(separator: " · ")
}

/// "More like this": GET /items/{ref}/similar, or when that's empty (the
/// server's recommendations off, an older server) the best rated of the
/// title's first genre, as the web's SimilarShelf. Nothing when neither
/// has anything.
private struct SimilarShelf: View {
    let item: LibraryItem
    let kind: LibraryKind
    let genre: String?
    /// The title's details have come, so its genre is known.
    let known: Bool
    let client: ReeltineeClient
    @State private var shelf: Shelf?
    @State private var loaded = false

    private static let title = "More like this"

    var body: some View {
        Group {
            if let shelf {
                // The server's suggestions mix what it holds with streams: each poster says which.
                ShelfView(shelf: shelf, client: client, badges: true)
            } else if known && !loaded {
                SkeletonShelf(title: Self.title)
            }
        }
        .task(id: "\(known)\n\(item.ref)\n\(genre ?? "")") {
            guard known else { return }
            let ref = item.ref
            let similar = ((try? await client.similar(ref)) ?? []).filter { $0.ref != ref }
            if Task.isCancelled { return }
            if !similar.isEmpty {
                shelf = Shelf(id: "more-like-this", title: Self.title, items: similar)
            } else if let genre {
                let query = TitleQuery(kind: kind, sort: "rating", genre: genre)
                let page = try? await client.titles(kind, sort: "rating", genre: genre, cursor: nil, limit: 20)
                if Task.isCancelled { return }
                let items = (page?.items ?? []).filter { $0.ref != ref }
                shelf = items.isEmpty ? nil : Shelf(id: "more-like-this", title: Self.title, items: items, more: .grid(query))
            } else {
                shelf = nil
            }
            loaded = true
        }
    }
}

/// The page around a title: the backdrop, the title block over its foot
/// (beside the poster on Apple TV and a wide screen), then what the kind
/// adds below and more like it.
private struct TitlePage<Play: View, Below: View>: View {
    let item: LibraryItem
    let detail: ItemDetail?
    let client: ReeltineeClient
    var series = false
    @ViewBuilder let play: () -> Play
    @ViewBuilder let below: () -> Below
    /// The backdrop has scrolled away: the navigation bar gets its background.
    @State private var scrolled = false

    private var title: String { detail?.title ?? item.title }

    /// When it comes out, for a title yet to: the details' say once they've
    /// come, the list item's until then.
    private var coming: String? {
        if let detail { return detail.comingLabel }
        return item.comingLabel
    }

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let wide = Self.isWide(geo.size)
            let backdrop = backdropHeight(full: full, wide: wide)
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack {
                            BackdropArt(backdrop: detail?.backdrop, poster: detail?.image ?? item.image,
                                        title: title, client: client)
                            HeroShade(wide: wide, detail: true, strong: Self.isTV)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: backdrop)
                        .clipped()
                        info(wide: wide, width: geo.size.width)
                            .padding(.horizontal, LibraryMetrics.gutter)
                            .padding(.top, -overlap(full: full, wide: wide))
                        below()
                            .padding(.top, 36)
                        SimilarShelf(item: item, kind: series ? .series : .movie,
                                     genre: detail?.genres?.first, known: detail != nil, client: client)
                            .padding(.top, 40)
                    }
                    .padding(.bottom, 48)
                }
                #if os(tvOS)
                .ignoresSafeArea(edges: [.top, .horizontal])
                #else
                .ignoresSafeArea(edges: .top)
                .libraryBottomMargin()
                .onScrollGeometryChange(for: Bool.self) { g in
                    g.contentOffset.y + g.contentInsets.top > backdrop - geo.safeAreaInsets.top - 8
                } action: { _, now in
                    scrolled = now
                }
                #endif
                #if os(iOS)
                // The same dark band as the front page's, behind the clock and
                // the back button, once the backdrop has scrolled away.
                StatusBarScrim(shown: scrolled)
                #endif
            }
        }
        .background(Color.ink.ignoresSafeArea())
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
    }

    static var isTV: Bool {
        #if os(tvOS)
        return true
        #else
        return false
        #endif
    }

    static func isWide(_ size: CGSize) -> Bool {
        #if os(tvOS)
        return true
        #else
        return size.width > size.height
        #endif
    }

    private func backdropHeight(full: CGFloat, wide: Bool) -> CGFloat {
        #if os(tvOS)
        return full * 0.75
        #else
        return wide ? full * 0.85 : min(max(full * 0.34, 280), 340)
        #endif
    }

    /// How far the title block rises over the backdrop's foot.
    private func overlap(full: CGFloat, wide: Bool) -> CGFloat {
        #if os(tvOS)
        return full * 0.42
        #else
        return wide ? full * 0.45 : 36
        #endif
    }

    /// The title block. On Apple TV it keeps to the left 55% of the screen,
    /// over the dark side of the shade, as the Apple TV app's pages do.
    private func info(wide: Bool, width: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 48) {
            VStack(alignment: .leading, spacing: wide ? 16 : 12) {
                Text(title)
                    .font(.display(size: titleSize * 1.1, .bold, relativeTo: .largeTitle))
                    .foregroundStyle(Color.cream)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                let meta = libraryMeta(detail, item: item, perEpisode: series)
                if !meta.isEmpty {
                    metaRow(meta)
                } else if detail == nil {
                    SkeletonBlock(corner: 6).frame(width: 200, height: 16)
                }
                RatingBadges(labels: Format.ratings(detail?.ratings ?? item.ratings))
                if let coming {
                    // Not out yet: when it is, and Favorite to keep it for then.
                    ComingBlock(label: coming, detail: detail, client: client)
                        .padding(.vertical, 6)
                } else {
                    play()
                        .padding(.vertical, 6)
                }
                // Favorite and Mark played right under Play, as the Apple TV
                // app has them, so they never start behind the tab bar.
                if let detail {
                    MarksRow(detail: detail, client: client, series: series, title: title, coming: coming != nil)
                        .id(detail.ref)
                        #if os(tvOS)
                        .focusSection()
                        #endif
                }
                if let overview = detail?.overview, !overview.isEmpty {
                    OverviewText(text: overview, title: title)
                } else if detail == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBlock(corner: 4).frame(height: 13)
                        SkeletonBlock(corner: 4).frame(height: 13)
                        SkeletonBlock(corner: 4).frame(width: 180, height: 13)
                    }
                }
                people
                if detail?.partial == true {
                    Label("Some details couldn't be loaded right now.",
                          systemImage: "exclamationmark.triangle")
                        .font(.brand(.caption)).foregroundStyle(Color.highlight)
                }
            }
            .frame(maxWidth: Self.isTV ? width * 0.55 - LibraryMetrics.gutter : maxWidth, alignment: .leading)
            #if os(tvOS)
            Spacer(minLength: 0)
            #endif
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    /// The meta line. The name the server gives the library or service a
    /// title comes from never shows.
    private func metaRow(_ meta: String) -> some View {
        Text(meta).foregroundStyle(.white.opacity(0.75))
            .font(.brand(.subheadline)).fixedSize(horizontal: false, vertical: true)
    }

    private var titleSize: CGFloat {
        #if os(tvOS)
        return title.count > 28 ? 52 : 64
        #else
        return 32
        #endif
    }

    private var maxWidth: CGFloat {
        #if os(tvOS)
        return 1000
        #else
        return 640
        #endif
    }

    @ViewBuilder
    private var people: some View {
        let cast = detail?.cast ?? []
        let directors = detail?.directors ?? []
        if !cast.isEmpty || !directors.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !cast.isEmpty {
                    (Text("Starring ") + Text(cast.prefix(6).joined(separator: ", ")).foregroundStyle(Color.cream))
                }
                if !directors.isEmpty {
                    (Text(directors.count > 1 ? "Directors " : "Director ")
                        + Text(directors.joined(separator: ", ")).foregroundStyle(Color.cream))
                }
            }
            .font(.brand(.footnote))
            .foregroundStyle(Color.creamMuted)
        }
    }
}

/// A title yet to come out, where Play would be: "Coming Dec 12", and
/// Favorite as the one big button, to keep it for then (the web's
/// ComingBlock). On Apple TV Favorite takes the page's first focus, as
/// Play does on a title that's out.
private struct ComingBlock: View {
    let label: String
    let detail: ItemDetail?
    let client: ReeltineeClient

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Coming \(label)")
                .font(.brand(.title3, .bold))
                .foregroundStyle(Color.reeltineeComingText)
            if let detail {
                ComingFavorite(detail: detail, client: client)
                    .id(detail.ref)
            } else {
                PlaySkeleton(width: 220)
            }
        }
    }
}

/// ComingBlock's Favorite, starting from the details.
private struct ComingFavorite: View {
    let client: ReeltineeClient
    private let ref: String
    @State private var favorite: Bool
    @State private var busy = false
    @State private var error: String?

    init(detail: ItemDetail, client: ReeltineeClient) {
        self.client = client
        self.ref = detail.ref
        _favorite = State(initialValue: detail.favorite == true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: toggle) {
                Label("Favorite", systemImage: favorite ? "checkmark" : "plus")
            }
            .buttonStyle(PillButtonStyle(kind: .primary, fill: stretchButtons))
            .disabled(busy)
            .accessibilityAddTraits(favorite ? .isSelected : [])
            .landsFocus()
            .frame(maxWidth: stretchButtons ? 420 : nil, alignment: .leading)
            if favorite {
                Text("In your favorites, for when it comes out.")
                    .font(.brand(.caption))
                    .foregroundStyle(Color.creamMuted)
            }
            if let error {
                Text(error).font(.brand(.caption)).foregroundStyle(Color.accentText)
            }
        }
    }

    private func toggle() {
        guard !busy else { return }
        busy = true
        error = nil
        let on = !favorite
        Task {
            do {
                try await client.setFavorite(ref, on)
                favorite = on
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Favorite (and for a film, Mark played), each starting from the details;
/// for a title yet to come out only Trailer, its Favorite being ComingBlock's.
private struct MarksRow: View {
    /// The actions' icons: read from across the room on Apple TV.
    #if os(tvOS)
    static let icon: CGFloat = 32
    #else
    static let icon: CGFloat = 20
    #endif
    let client: ReeltineeClient
    let series: Bool
    let coming: Bool
    @State private var favorite: Bool
    @State private var played: Bool
    @State private var busy = false
    @State private var error: String?
    private let ref: String
    private let title: String
    private let trailer: String?
    private let localTrailer: LocalTrailer?

    init(detail: ItemDetail, client: ReeltineeClient, series: Bool, title: String, coming: Bool = false) {
        self.client = client
        self.series = series
        self.coming = coming
        self.ref = detail.ref
        self.title = title
        self.trailer = detail.trailer
        self.localTrailer = detail.localTrailers?.first
        _favorite = State(initialValue: detail.favorite == true)
        _played = State(initialValue: detail.played == true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if !coming {
                    mark("Favorite", symbol: favorite ? "checkmark" : "plus", on: favorite) {
                        let on = !favorite
                        try await client.setFavorite(ref, on)
                        favorite = on
                    }
                }
                if !series && !coming {
                    mark(played ? "Played" : "Mark played", symbol: played ? "checkmark.circle.fill" : "checkmark.circle",
                         on: played) {
                        let on = !played
                        try await client.setPlayed(ref, on)
                        played = on
                    }
                }
                TrailerButton(title: title, youtube: trailer, local: localTrailer, client: client)
            }
            if let error {
                Text(error).font(.brand(.caption)).foregroundStyle(Color.accentText)
            }
        }
        #if os(tvOS)
        .padding(.leading, -10)
        #endif
    }
    private func mark(_ title: String, symbol: String, on: Bool,
                      action: @escaping () async throws -> Void) -> some View {
        Button {
            guard !busy else { return }
            busy = true
            error = nil
            Task {
                do { try await action() } catch { self.error = error.localizedDescription }
                busy = false
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: Self.icon, weight: .semibold))
                    .foregroundStyle(on && !series && symbol.hasSuffix("fill") ? Color.green : Color.cream)
                    .frame(height: Self.icon + 4)
                Text(title).font(.brand(.caption, .medium))
            }
            .foregroundStyle(on ? Color.cream : Color.cream.opacity(0.75))
            #if os(tvOS)
            .frame(minWidth: 76)
            #else
            // On a phone the actions share the page's width, as the web's do.
            .frame(maxWidth: .infinity)
            #endif
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(corner: 12))
        .disabled(busy)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Review sites' scores as text badges under the meta line: "IMDb 7.8", "RT 92%".
private struct RatingBadges: View {
    let labels: [String]

    var body: some View {
        if !labels.isEmpty {
            HStack(spacing: 6) {
                ForEach(labels, id: \.self) { label in
                    Text(label)
                        #if os(tvOS)
                        .font(.brand(.caption, .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        #else
                        .font(.brand(.caption2, .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        #endif
                        .foregroundStyle(.white.opacity(0.9))
                        .background(Color.cream.opacity(0.12), in: Capsule())
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Ratings: " + labels.joined(separator: ", "))
        }
    }
}

/// Play's place while the details load. On Apple TV it holds focus, so a
/// page opens with focus in it: with nothing focusable it goes to the tab
/// bar, where Menu leaves the app instead of going back.
private struct PlaySkeleton: View {
    let width: CGFloat

    var body: some View {
        let block = SkeletonBlock(corner: LibraryMetrics.buttonHeight / 2)
            .frame(width: width, height: LibraryMetrics.buttonHeight)
        #if os(tvOS)
        Button {} label: { block }
            .buttonStyle(Bare())
            .accessibilityLabel("Loading")
        #else
        block
        #endif
    }

    /// Drawn as it is: no focus lift or highlight.
    private struct Bare: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label }
    }
}

/// Apple TV: the page's first Play or Resume takes focus as it appears
/// (from PlaySkeleton, or from the tab bar if focus went there), once: not
/// again when the page comes back into view from a title opened from it.
private struct LandsFocus: ViewModifier {
    @FocusState private var focused: Bool
    @State private var landed = false

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .focused($focused)
            .onAppear {
                guard !landed else { return }
                landed = true
                focused = true
            }
        #else
        content
        #endif
    }
}

extension View {
    fileprivate func landsFocus() -> some View { modifier(LandsFocus()) }
}

/// The big Resume, how far through and how long is left, and Play from the start.
private struct ResumeBlock: View {
    let label: String
    let atMs: Int64
    let totalMs: Int64?
    /// An episode's title, under the button.
    var caption: String?
    let resume: () -> Void
    let restart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: resume) {
                Label(label, systemImage: "play.fill")
            }
            .buttonStyle(PillButtonStyle(kind: .primary, fill: stretchButtons))
            .landsFocus()
            if let caption, !caption.isEmpty {
                Text(caption).font(.brand(.caption)).foregroundStyle(Color.creamMuted).lineLimit(1)
            }
            if let totalMs, totalMs > atMs {
                HStack(spacing: 10) {
                    WatchedBar(fraction: Double(atMs) / Double(totalMs))
                        .clipShape(Capsule())
                    Text("\(Format.runtime((totalMs - atMs) / 1000)) left")
                        .font(.brand(.caption))
                        .foregroundStyle(Color.creamMuted)
                        .fixedSize()
                }
                .frame(maxWidth: 420)
            }
            Button(action: restart) {
                Label("Play from the start", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(PillButtonStyle(kind: .glass, fill: stretchButtons))
        }
        .frame(maxWidth: stretchButtons ? 420 : nil, alignment: .leading)
    }
}

/// Buttons stretch across a phone's page (up to a point); on Apple TV they fit their label.
private var stretchButtons: Bool {
    #if os(tvOS)
    return false
    #else
    return true
    #endif
}

/// A film (or an episode opened from a row): Play, or Resume from mm:ss
/// with Play from the start.
struct ItemDetailView: View {
    let item: LibraryItem
    let client: ReeltineeClient
    @ObservedObject private var player = ItemPlayer.shared
    @State private var detail: ItemDetail?
    @State private var error: String?
    /// For a recording: its DVR side, for when it's deleted and by whom.
    @State private var recording: Recording?
    @State private var confirmDelete = false
    @State private var deleting = false
    @Environment(\.dismiss) private var dismiss

    private var isRecording: Bool { (detail?.kind ?? item.kind) == "recording" }

    var body: some View {
        TitlePage(item: item, detail: detail, client: client) {
            actions
        } below: {
            EmptyView()
        }
        // Play/Pause plays (or resumes), as Play does.
        .playPausePlays {
            guard let d = detail, d.comingLabel == nil else { return }
            play(at: d.played == true ? 0 : (d.resumeSeconds ?? 0) * 1000)
        }
        .task { await load() }
        .confirmationDialog("Delete this recording?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Recording", role: .destructive) { deleteRecording() }
        } message: {
            Text("It's deleted for everyone who can see it.")
        }
        // Back from the player: the resume point has moved, once the
        // server has the stop the player sent.
        .onChange(of: player.finished) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                await load()
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        let resume = detail?.played == true ? 0 : detail?.resumeSeconds ?? 0
        VStack(alignment: .leading, spacing: 10) {
            if detail == nil && error == nil {
                PlaySkeleton(width: 220)
            } else if resume > 0 {
                ResumeBlock(label: "Resume from \(Format.position(ms: resume * 1000))", atMs: resume * 1000,
                            totalMs: detail?.runtimeSeconds.map { $0 * 1000 },
                            resume: { play(at: resume * 1000) }, restart: { play(at: 0) })
            } else {
                Button { play(at: 0) } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(PillButtonStyle(kind: .primary, fill: stretchButtons))
                .landsFocus()
                .frame(maxWidth: stretchButtons ? 420 : nil, alignment: .leading)
                if detail?.played == true {
                    Label("Watched", systemImage: "checkmark.circle.fill")
                        .font(.brand(.caption)).foregroundStyle(.green)
                }
            }
            if let recording {
                recordingInfo(recording)
            }
            if let error {
                Text(error).font(.brand(.caption)).foregroundStyle(Color.accentText)
                if detail == nil {
                    Button { Task { await load() } } label: {
                        Label("Try again", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(PillButtonStyle(kind: .glass, fill: stretchButtons))
                    .frame(maxWidth: stretchButtons ? 420 : nil, alignment: .leading)
                }
            }
        }
    }

    private func play(at ms: Int64) {
        let d = detail
        let isEpisode = (d?.kind ?? item.kind) == "episode"
        player.play(PlayItem(ref: item.ref, kind: d?.kind ?? item.kind, title: d?.title ?? item.title,
                             subtitle: isEpisode ? Format.episode(season: nil, number: d?.number ?? item.number, title: nil) : nil,
                             startMs: ms, runtimeMs: d?.runtimeSeconds.map { $0 * 1000 },
                             year: d?.year ?? item.year, genre: (d?.genres ?? item.genres)?.first),
                    client: client)
    }

    private func load() async {
        do {
            detail = try await client.item(item.ref)
            error = nil
        } catch {
            if !Task.isCancelled, detail == nil { self.error = ServerProblem.describe(error, server: client.base) }
        }
        if isRecording, let list = try? await client.recordings(state: "finished") {
            recording = list.first { $0.item == item.ref }
        }
    }

    /// Where and when it was recorded, when retention deletes it, and Delete.
    @ViewBuilder
    private func recordingInfo(_ r: Recording) -> some View {
        let recorded = [r.channelName, r.programmeStart.map { $0.formatted(date: .abbreviated, time: .shortened) }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if !recorded.isEmpty {
            Text("Recorded \(recorded)").font(.brand(.caption)).foregroundStyle(Color.creamMuted)
        }
        if let expires = r.expiresAt {
            Label("Deletes \(expires.formatted(.relative(presentation: .named)))", systemImage: "clock")
                .font(.brand(.caption)).foregroundStyle(Color.creamMuted)
        }
        if r.canDelete == true {
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Delete Recording", systemImage: "trash")
            }
            .buttonStyle(PillButtonStyle(kind: .glass, fill: stretchButtons))
            .frame(maxWidth: stretchButtons ? 420 : nil, alignment: .leading)
            .disabled(deleting)
        }
    }

    private func deleteRecording() {
        guard let r = recording, !deleting else { return }
        deleting = true
        Task {
            do {
                try await client.deleteRecording(r.id)
                NotificationCenter.default.post(name: .reeltineeRecordingsChanged, object: nil)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            deleting = false
        }
    }
}

/// A series: Resume the episode being watched, or play the one up next;
/// the seasons; and each episode with what's been watched of it.
struct SeriesDetailView: View {
    let item: LibraryItem
    let client: ReeltineeClient
    @StateObject private var model: SeriesModel
    @ObservedObject private var player = ItemPlayer.shared

    init(item: LibraryItem, client: ReeltineeClient) {
        self.item = item
        self.client = client
        _model = StateObject(wrappedValue: SeriesModel(ref: item.ref, client: client))
    }

    private var seriesTitle: String { model.detail?.title ?? item.title }

    var body: some View {
        TitlePage(item: item, detail: model.detail, client: client, series: true) {
            playBlock
        } below: {
            episodesSection
        }
        // Play/Pause plays (or resumes) what's up next, as Play does.
        .playPausePlays {
            guard let next = model.upNext, model.detail?.comingLabel == nil else { return }
            play(next.episode, season: next.season?.number, at: next.resumeMs)
        }
        .task { await model.load() }
        // Back from the player: what's watched and what's next have moved.
        .onChange(of: player.finished) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                await model.load()
            }
        }
    }

    private func seasonName(_ s: LibraryItem) -> String {
        s.title.isEmpty ? "Season \(Format.number(s.number) ?? "")" : s.title
    }

    /// "S2 · E1", leaving out what isn't known.
    private func episodeCode(_ next: UpNext) -> String {
        Format.episode(season: next.season?.number, number: next.episode.number, title: nil)
    }

    /// "Play S2 · E1".
    private func playLabel(_ next: UpNext) -> String {
        if next.again { return "Watch again" }
        let code = episodeCode(next)
        return code.isEmpty ? "Play" : "Play \(code)"
    }

    /// "Resume S1 · E4 from 51m".
    private func resumeLabel(_ next: UpNext) -> String {
        let code = episodeCode(next)
        let at = Format.position(ms: next.resumeMs)
        return code.isEmpty ? "Resume from \(at)" : "Resume \(code) from \(at)"
    }

    @ViewBuilder
    private var playBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let next = model.upNext {
                if next.resumeMs > 0 {
                    ResumeBlock(label: resumeLabel(next),
                                atMs: next.resumeMs, totalMs: next.totalMs, caption: next.episode.title,
                                resume: { play(next.episode, season: next.season?.number, at: next.resumeMs) },
                                restart: { play(next.episode, season: next.season?.number, at: 0) })
                } else {
                    Button { play(next.episode, season: next.season?.number, at: 0) } label: {
                        Label(playLabel(next), systemImage: next.again ? "arrow.counterclockwise" : "play.fill")
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary, fill: stretchButtons))
                    .landsFocus()
                    .frame(maxWidth: stretchButtons ? 420 : nil, alignment: .leading)
                    if !next.episode.title.isEmpty, !next.again {
                        Text(next.episode.title)
                            .font(.brand(.caption))
                            .foregroundStyle(Color.creamMuted)
                            .lineLimit(1)
                    }
                }
            } else if model.error != nil && model.detail == nil {
                // Nothing loaded: a way to try again, which also holds focus
                // on Apple TV (else it falls to the tab bar, where Menu leaves).
                Button { Task { await model.retry() } } label: {
                    Label("Try again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PillButtonStyle(kind: .primary, fill: stretchButtons))
                .landsFocus()
                .frame(maxWidth: stretchButtons ? 420 : nil, alignment: .leading)
            } else if !model.upNextReady {
                PlaySkeleton(width: 240)
            }
            if let error = model.error {
                Text(error).font(.brand(.caption)).foregroundStyle(Color.accentText)
            }
        }
    }

    @ViewBuilder
    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Rectangle().fill(Color.cream.opacity(0.08)).frame(height: 1)
                .padding(.horizontal, LibraryMetrics.gutter)
            Text("Episodes")
                .font(LibraryMetrics.shelfTitle)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, LibraryMetrics.gutter)
            if model.seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: seasonSpacing) {
                        ForEach(model.seasons) { s in
                            Button(seasonName(s)) {
                                withAnimation(.easeInOut(duration: 0.2)) { model.select(s) }
                            }
                            .buttonStyle(ChipButtonStyle(on: s.ref == model.season?.ref))
                            .accessibilityAddTraits(s.ref == model.season?.ref ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, LibraryMetrics.gutter)
                    #if os(tvOS)
                    .padding(.vertical, 20)
                    #else
                    .padding(.vertical, 2)
                    #endif
                }
                .scrollClipDisabled()
                #if os(tvOS)
                .focusSection()
                #endif
            }
            if model.loadingEpisodes && model.episodes.isEmpty || (model.detail == nil && model.error == nil) {
                VStack(spacing: 14) {
                    ForEach(0..<4, id: \.self) { _ in skeletonRow }
                }
                .padding(.horizontal, LibraryMetrics.gutter)
            } else if model.episodes.isEmpty {
                Text(model.seasons.isEmpty ? "No episodes available." : "No episodes in this season.")
                    .foregroundStyle(Color.creamMuted)
                    .padding(.horizontal, LibraryMetrics.gutter)
            } else {
                episodeList
                    .padding(.horizontal, LibraryMetrics.gutter - rowInset)
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
    }

    private var seasonSpacing: CGFloat {
        #if os(tvOS)
        return 20
        #else
        return 8
        #endif
    }

    /// Two columns on Apple TV, one on a phone.
    /// Apple TV builds every row up front: a lazy grid has no rows yet when
    /// focus moves down from the buttons, so the press would go nowhere.
    @ViewBuilder
    private var episodeList: some View {
        #if os(tvOS)
        let eps = model.episodes
        VStack(alignment: .leading, spacing: episodeSpacing) {
            ForEach(Array(stride(from: 0, to: eps.count, by: 2)), id: \.self) { i in
                HStack(alignment: .top, spacing: 40) {
                    episodeRow(eps[i])
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if i + 1 < eps.count {
                        episodeRow(eps[i + 1])
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
        #else
        LazyVGrid(columns: episodeColumns, alignment: .leading, spacing: episodeSpacing) {
            ForEach(model.episodes) { ep in
                episodeRow(ep)
            }
        }
        #endif
    }

    private var episodeColumns: [GridItem] {
        #if os(tvOS)
        return [GridItem(.flexible(), spacing: 40, alignment: .top), GridItem(.flexible(), spacing: 40, alignment: .top)]
        #else
        return [GridItem(.flexible(), alignment: .top)]
        #endif
    }

    private var episodeSpacing: CGFloat {
        #if os(tvOS)
        return 24
        #else
        return 6
        #endif
    }

    /// The row's highlight reaches a little past the thumbnail.
    private var rowInset: CGFloat {
        #if os(tvOS)
        return 16
        #else
        return 8
        #endif
    }

    private var skeletonRow: some View {
        HStack(spacing: 14) {
            SkeletonBlock().frame(width: LibraryMetrics.thumb, height: LibraryMetrics.thumb * 9 / 16)
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBlock(corner: 4).frame(width: 160, height: 14)
                SkeletonBlock(corner: 4).frame(width: 80, height: 11)
            }
            Spacer(minLength: 0)
        }
    }

    private func episodeRow(_ ep: LibraryItem) -> some View {
        let state = model.states[ep.ref]
        let fromHome = model.resume?.ref == ep.ref ? model.resume : nil
        let resumeMs: Int64 = state?.played == true ? 0
            : (state?.resumeSeconds).map { $0 * 1000 } ?? fromHome?.positionMs ?? 0
        let totalMs = (state?.runtimeSeconds).map { $0 * 1000 } ?? fromHome?.durationMs
        let upNext = model.upNext?.episode.ref == ep.ref && model.upNext?.again == false
        return Button {
            play(ep, season: model.season?.number, at: resumeMs, detail: state)
        } label: {
            HStack(alignment: .center, spacing: 14) {
                ArtworkImage(path: ep.image ?? state?.image, client: client, maxPixels: 640)
                    .frame(width: LibraryMetrics.thumb, height: LibraryMetrics.thumb * 9 / 16)
                    .overlay(alignment: .bottom) {
                        if resumeMs > 0, let totalMs, totalMs > 0 {
                            WatchedBar(fraction: Double(resumeMs) / Double(totalMs))
                        }
                    }
                    .overlay {
                        Image(systemName: "play.fill")
                            #if os(tvOS)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Color.cream)
                            .frame(width: 56, height: 56)
                            #else
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.cream)
                            .frame(width: 34, height: 34)
                            #endif
                            .glassBackground(in: Circle())
                            .opacity(upNext ? 1 : 0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner - 2, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text((Format.number(ep.number).map { "\($0). " } ?? "") + ep.title)
                        #if os(tvOS)
                        .font(.brand(.headline))
                        #else
                        .font(.brand(.subheadline, .semibold))
                        #endif
                        .foregroundStyle(Color.cream)
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        if state?.played == true {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text("Watched")
                        } else if resumeMs > 0, let totalMs, totalMs > resumeMs {
                            Text("\(Format.runtime((totalMs - resumeMs) / 1000)) left")
                        } else if let rt = state?.runtimeSeconds, rt > 0 {
                            Text(Format.runtime(rt))
                        }
                    }
                    .font(.brand(.caption))
                    .foregroundStyle(Color.creamMuted)
                    if let overview = state?.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.brand(.caption))
                            .foregroundStyle(Color.creamMuted)
                            #if os(tvOS)
                            .lineLimit(2)
                            #else
                            .lineLimit(1)
                            #endif
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(rowInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
    }

    private func play(_ ep: LibraryItem, season: Double?, at ms: Int64, detail: ItemDetail? = nil) {
        player.playEpisode(ep, series: seriesTitle, season: season, at: ms,
                           detail: detail ?? model.states[ep.ref], client: client)
    }
}

extension ItemPlayer {
    /// An episode of `series`, from `ms`: the series page's Play and the
    /// hero's Play/Pause on a series.
    func playEpisode(_ ep: LibraryItem, series: String, season: Double?, at ms: Int64,
                     detail: ItemDetail?, client: ReeltineeClient) {
        play(PlayItem(ref: ep.ref, kind: "episode", title: series,
                      subtitle: Format.episode(season: season, number: ep.number, title: ep.title),
                      startMs: ms,
                      runtimeMs: (detail?.runtimeSeconds).map { $0 * 1000 } ?? ep.durationMs,
                      episodeTitle: ep.title),
             client: client)
    }
}

/// A title's overview. On Apple TV it shows four lines; when there's more,
/// it takes focus and Select opens the whole text.
private struct OverviewText: View {
    let text: String
    let title: String
    #if os(tvOS)
    @State private var full = false
    #endif

    private var body4: some View {
        Text(text)
            .font(.brand(.callout))
            .foregroundStyle(.white.opacity(0.8))
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        #if os(tvOS)
        if text.count > 240 {
            Button { full = true } label: {
                VStack(alignment: .leading, spacing: 6) {
                    body4.lineLimit(4)
                    Text("More").font(.brand(.caption, .bold)).foregroundStyle(Color.accentText)
                }
                .padding(12)
            }
            .buttonStyle(RowButtonStyle(corner: 16))
            .padding(-12)
            .accessibilityLabel(text)
            .sheet(isPresented: $full) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        Text(title).font(.brand(.title2, .bold))
                        Text(text).font(.brand(.body)).lineSpacing(4)
                            .focusable()
                    }
                    .frame(maxWidth: 1200, alignment: .leading)
                    .padding(60)
                }
                .background(Color.ink.ignoresSafeArea())
            }
        } else {
            body4
        }
        #else
        body4
        #endif
    }
}
