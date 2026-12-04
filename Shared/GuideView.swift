import SwiftUI

/// Sizes of the guide grid. Apple TV sits at 6 pt a minute, as the web
/// guide's 6 px, which shows about three and a half hours beside the channels.
struct GuideMetrics {
    let rowHeight: CGFloat
    let headerHeight: CGFloat
    let channelWidth: CGFloat
    /// Room left of the channel cards (iPhone; Apple TV has its safe area).
    let inset: CGFloat
    let pointsPerMinute: CGFloat
    let titleSize: CGFloat
    let smallSize: CGFloat
    let gap: CGFloat
    /// The cells' corners.
    let corner: CGFloat
    /// The art in a cell on now.
    let thumb: CGFloat
    /// The narrowest cell on now that shows its art.
    let thumbMinWidth: CGFloat

    #if os(tvOS)
    // Text no smaller than tvOS's caption2 (23 pt), read from across the room.
    static let current = GuideMetrics(rowHeight: 100, headerHeight: 48, channelWidth: 230, inset: 0,
                                      pointsPerMinute: 6, titleSize: 28, smallSize: 23, gap: 12,
                                      corner: 16, thumb: 64, thumbMinWidth: 380)
    #else
    static let current = GuideMetrics(rowHeight: 76, headerHeight: 30, channelWidth: 80, inset: 12,
                                      pointsPerMinute: 3, titleSize: 14, smallSize: 11, gap: 6,
                                      corner: 12, thumb: 46, thumbMinWidth: 150)
    #endif

    /// Whether a program cell this wide shows its title. A narrower one (a
    /// short film at the guide's scale) is left blank: a clipped "Si…" or a
    /// lone "…" read as broken (App Store screenshot review).
    func showsTitle(width: CGFloat) -> Bool { width >= titleSize * 3.5 }

    /// How many lines a cell's title may take: two only when its longest
    /// word fits the cell's text width, so a title never breaks mid-word
    /// ("Camin / andes"); otherwise one line, truncated. The text width is the cell less its padding; a character is
    /// taken as 0.6 of the title size, wide for the brand's sans.
    func titleLines(_ title: String, width: CGFloat, padding: CGFloat) -> Int {
        let longest = title.split(whereSeparator: \.isWhitespace).map(\.count).max() ?? 0
        return CGFloat(longest) * titleSize * 0.6 <= width - 2 * padding ? 2 : 1
    }

    func points(_ t: TimeInterval) -> CGFloat { CGFloat(t / 60) * pointsPerMinute }
    func time(_ points: CGFloat) -> TimeInterval { TimeInterval(points / pointsPerMinute * 60) }
}

// The guide's colors, from the theme (Theme.swift). The page itself is Color.ink.
extension Color {
    /// A channel's card.
    static var guideChannel: Color { .inkRaised }
    /// A program on now.
    static var guideOnNow: Color { .inkHigh }
    /// A program to come (or gone).
    static var guideLater: Color { Color.inkRaised.opacity(0.55) }
    /// The cursor's border, the now line, and how far through a program is.
    static var guideAccent: Color { .accentText }
}

/// Live TV: a hero for the program the cursor is on (what's on now on the
/// first channel, to start), filter chips for the categories, and a
/// cable-style guide, as Reeltinee's web guide. On Apple TV the remote moves a
/// cursor over the channels and programs, and up from the first row onto
/// the chips (select plays what's on, play/pause comes back to now, a long
/// press adds or removes a favorite); on iPhone a tap plays, and a sideways
/// drag moves through time.
struct GuideView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        GuideScreen(client: app.client) { Task { await app.signOut() } }
            .id(ObjectIdentifier(app.client))
    }
}

private struct GuideScreen: View {
    @StateObject private var model: GuideModel
    /// Live TV's Recordings half.
    @StateObject private var recordings: RecordingsModel
    @State private var section: LiveSection = .guide
    @ObservedObject private var player = LivePlayer.shared
    /// The program the record choices are open for.
    @State private var recordChoice: RecordChoice?
    /// What a record or cancel came back with: an error or a warning.
    @State private var recordMessage: String?
    #if os(tvOS)
    @FocusState private var guideFocused: Bool
    @FocusState private var catcherFocused: Bool
    /// Focus came back from the catcher, not from the tab bar.
    @State private var caught = false
    #endif
    @GestureState private var dragOffset: CGFloat = 0
    #if os(iOS)
    /// A phone (compact width) shows Live TV as a now/next list.
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The channel whose day the phone's list opened in the guide grid.
    @State private var dayRef: String?
    #endif
    private let signOut: () -> Void
    private let m = GuideMetrics.current

    init(client: ReeltineeClient, signOut: @escaping () -> Void) {
        self.signOut = signOut
        _model = StateObject(wrappedValue: GuideModel(client: client, onSignedOut: signOut))
        _recordings = StateObject(wrappedValue: RecordingsModel(client: client, onSignedOut: signOut))
    }

    private var isTV: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    var body: some View {
        GeometryReader { geo in
            let wide = isTV || geo.size.width >= 700
            let short = !isTV && geo.size.height < 500
            let gridWidth = max(geo.size.width - m.channelWidth, 120)
            // A moderate hero, so enough rows stay in view under it.
            let heroHeight = isTV ? geo.size.height * 0.37
                : short ? 96 : min(max(geo.size.height * 0.36, 230), 320)
            sections(wide: wide, short: short, gridWidth: gridWidth, heroHeight: heroHeight)
                .onChange(of: gridWidth, initial: true) { _, width in
                    model.span = m.time(width)
                }
                .confirmationDialog(recordChoice?.programme.title ?? "Record",
                                    isPresented: Binding(get: { recordChoice != nil },
                                                         set: { if !$0 { recordChoice = nil } }),
                                    titleVisibility: .visible, presenting: recordChoice) { c in
                    recordActions(c)
                } message: { c in
                    Text(recordSummary(c))
                }
                .alert("Recording", isPresented: Binding(get: { recordMessage != nil },
                                                        set: { if !$0 { recordMessage = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(recordMessage ?? "")
                }
        }
        .preferredColorScheme(.dark)
        .task { await model.start() }
    }

    /// The header every tab shares, Guide | Recordings, then the one chosen.
    @ViewBuilder
    private func sections(wide: Bool, short: Bool, gridWidth: CGFloat, heroHeight: CGFloat) -> some View {
        #if os(tvOS)
        VStack(alignment: .leading, spacing: 0) {
            RootHeader()
            // Down from the tab bar always lands here, on the picker's
            // chosen half; Down again goes into the guide.
            LiveSectionPicker(section: $section)
                .focusSection()
            if section == .guide {
                content(wide: wide, short: short, gridWidth: gridWidth, heroHeight: heroHeight)
            } else {
                NavigationStack {
                    RecordingsPage(model: recordings)
                        .navigationDestination(for: LibraryRoute.self) { route in
                            libraryDestination(route, client: model.client)
                        }
                }
            }
        }
        .background(Color.ink)
        #else
        content(wide: wide, short: short, gridWidth: gridWidth, heroHeight: heroHeight)
        #endif
    }

    @ViewBuilder
    private func content(wide: Bool, short: Bool, gridWidth: CGFloat, heroHeight: CGFloat) -> some View {
        #if os(tvOS)
        Button { select() } label: {
            layout(wide: wide, short: short, gridWidth: gridWidth, heroHeight: heroHeight)
        }
        .buttonStyle(GuideButtonStyle())
        .focusEffectDisabled()
        .focused($guideFocused)
        // VoiceOver hears where the cursor is, not every cell on screen.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenCursor)
        .accessibilityHint(spokenHint)
        .onChange(of: spokenCursor) { _, spoken in
            if guideFocused && UIAccessibility.isVoiceOverRunning {
                AccessibilityNotification.Announcement(spoken).post()
            }
        }
        // Back from the tab bar, the remote returns to the program it left.
        .onChange(of: guideFocused) { _, focused in
            guard focused else { return }
            if caught { caught = false; return }
            if model.area == .chips, !model.rows.isEmpty { model.area = .grid }
        }
        // Out of focus while the player covers it, so the remote reaches the player.
        .disabled(player.channel != nil)
        .onMoveCommand { direction in
            switch direction {
            case .up: model.move(.up)
            case .down: model.move(.down)
            case .left: model.move(.left)
            case .right: model.move(.right)
            @unknown default: break
            }
        }
        .onPlayPauseCommand { model.goNow() }
        .onExitCommand(perform: exitAction)
        .contextMenu { favoriteMenu }
        // Up in the guide: the remote's move goes to the cursor, and the focus
        // engine would also take focus to Guide | Recordings above. A strip
        // just above the guide takes that focus and hands it back, until the
        // cursor is on the chips, where up goes on to the picker. Only while
        // the guide has focus: coming down from the tab bar, the strip would
        // otherwise catch the move meant for the picker.
        .overlay(alignment: .top) {
            Color.clear
                .frame(height: 1)
                .focusable(model.area == .grid && guideFocused)
                .focused($catcherFocused)
                .offset(y: -2)
                .onChange(of: catcherFocused) { _, focused in
                    guard focused else { return }
                    caught = true
                    guideFocused = true
                }
        }
        #else
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                RootHeader()
                HStack(spacing: 12) {
                    Text("Live TV")
                        .font(LibraryMetrics.shelfTitle)
                        .foregroundStyle(Color.cream)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    LiveSectionPicker(section: $section)
                    if section == .guide {
                        Button { model.reload() } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(width: LibraryMetrics.minTarget, height: LibraryMetrics.minTarget)
                        }
                        .accessibilityLabel("Reload Guide")
                    }
                }
                .padding(.horizontal, LibraryMetrics.gutter)
                .padding(.vertical, 6)
                if section == .guide {
                    if sizeClass == .compact {
                        phoneGuide(gridWidth: gridWidth)
                    } else {
                        layout(wide: wide, short: short, gridWidth: gridWidth, heroHeight: heroHeight)
                    }
                } else {
                    RecordingsPage(model: recordings)
                }
            }
            .background(Color.ink)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LibraryRoute.self) { route in
                libraryDestination(route, client: model.client)
            }
        }
        #endif
    }

    #if os(tvOS)
    /// The cursor for VoiceOver: the chip, or the channel and program.
    private var spokenCursor: String {
        if model.area == .chips {
            let all = entries
            guard all.indices.contains(model.chipIndex) else { return "Guide" }
            let state = chipState(all[model.chipIndex])
            return state.chosen ? "\(state.name), selected" : state.name
        }
        let sel = selection
        guard let row = sel.row else { return model.error ?? "Guide" }
        var parts = [[row.channel.numberText, row.channel.title].compactMap { $0 }.joined(separator: " ")]
        if model.favorites.contains(row.id) { parts.append("favorite") }
        if let p = sel.programme {
            parts.append(p.title)
            parts.append(timeRange(p))
            if p.start <= model.now && model.now < p.stop { parts.append("live, " + timeLeft(p)) }
            if let rec = p.recording { parts.append(rec.label) }
        } else if model.cursor.inGrid {
            parts.append("No program info")
        }
        return parts.joined(separator: ", ")
    }

    private var spokenHint: String {
        if model.area == .chips { return "Select to filter the guide." }
        let sel = selection
        var hint = watchTitle(sel.programme).map { "Select to \($0.lowercased())." } ?? ""
        hint += " Press and hold for favorites"
        if let row = sel.row, recordable(row, sel.programme) != nil { hint += " and recording" }
        return hint + ". Play/Pause goes back to now."
    }

    /// Menu goes from the grid to the chips, and from there leaves as usual.
    private var exitAction: (() -> Void)? {
        guard model.area == .grid else { return nil }
        let model = self.model
        return { model.area = .chips }
    }
    #endif

    private func layout(wide: Bool, short: Bool, gridWidth: CGFloat, heroHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            hero(wide: wide, short: short, height: heroHeight)
            chips
            grid(width: gridWidth)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.ink)
    }

    #if os(iOS)
    // MARK: Phone list

    /// Live TV on a phone, as the web's phone list: the
    /// chips over one row a channel with what's on now and next; or, opened
    /// from a row, that channel's day in the guide grid, with no hero.
    @ViewBuilder
    private func phoneGuide(gridWidth: CGFloat) -> some View {
        if let ref = dayRef {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Button { dayRef = nil } label: {
                        Label("Channels", systemImage: "chevron.left")
                            .frame(minHeight: LibraryMetrics.minTarget)
                    }
                    .accessibilityIdentifier("day-back")
                    Spacer()
                    Text(dayTitle(ref))
                        .font(.brand(.subheadline, .semibold))
                        .foregroundStyle(Color.creamMuted)
                        .lineLimit(1)
                }
                .padding(.horizontal, LibraryMetrics.gutter)
                grid(width: gridWidth, scrollTo: ref)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.ink)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                chips
                phoneList
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.ink)
        }
    }

    private var phoneList: some View {
        // A List for the rows' swipe actions: a leading swipe stars or
        // unstars the channel, beside the tap (watch) and long press (its day).
        List {
            ForEach(Array(model.rows.enumerated()), id: \.element.id) { i, r in
                let favorite = model.favorites.contains(r.id)
                PhoneChannelRow(row: r, now: model.now, favorite: favorite,
                                client: model.client,
                                onPlay: { play(r) },
                                onDay: { openDay(r) },
                                onFavorite: { Task { await model.toggleFavorite(r.id) } })
                    .id(r.id)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.ink)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            Task { await model.toggleFavorite(r.id) }
                        } label: {
                            Label(favorite ? "Unfavorite" : "Favorite", systemImage: favorite ? "star.slash" : "star")
                        }
                        .tint(Color.highlight)
                    }
                    .onAppear { if i >= model.rows.count - 15 { model.loadMore() } }
            }
            if model.loading && !model.rows.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding()
                    .listRowBackground(Color.ink)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.ink)
        .accessibilityIdentifier("phone-list")
        .overlay { emptyState }
        // The rows change at the programs' own ends, not at the next 30 s tick.
        .task(id: phoneBoundary) {
            guard let boundary = phoneBoundary else { return }
            let wait = boundary.timeIntervalSinceNow + 0.25
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if !Task.isCancelled { model.tickNow() }
        }
    }

    /// The next program boundary among the rows: a program ends or the next starts.
    private var phoneBoundary: Date? {
        let now = model.now
        return model.rows.compactMap { $0.boundary(after: now) }.filter { $0 > now }.min()
    }

    /// The channel's day in the grid: the view at now, the cursor on what's on.
    private func openDay(_ r: GuideRow) {
        model.goNow()
        let blocks = r.blocks(in: model.window)
        model.cursor = GuideModel.Cursor(ref: r.id, inGrid: !blocks.isEmpty,
                                         block: blocks.isEmpty ? 0 : GuideTime.blockAt(blocks, model.now),
                                         anchor: model.now)
        dayRef = r.id
    }

    private func dayTitle(_ ref: String) -> String {
        guard let r = model.rows.first(where: { $0.id == ref }) else { return "Today's guide" }
        let name = [r.channel.numberText, r.channel.title].compactMap { $0 }.joined(separator: " ")
        return "\(name): today"
    }
    #endif

    // MARK: Hero

    /// What the cursor is on: its row, and the program, or what's on the
    /// channel now when the cursor is on the channel itself. To start, the
    /// cursor is on what's on now on the first channel.
    private var selection: (row: GuideRow?, programme: Programme?) {
        let row = model.rows.indices.contains(model.cursorRow) ? model.rows[model.cursorRow] : nil
        let blocks = model.blocks(model.cursorRow)
        // A block off screen is behind a "No program info" cell: nothing to describe.
        let onScreen = DateInterval(start: model.viewStart, duration: model.span)
        let block = model.cursor.inGrid && blocks.indices.contains(model.cursor.block)
            && blocks[model.cursor.block].stop > onScreen.start && blocks[model.cursor.block].start < onScreen.end
            ? blocks[model.cursor.block] : nil
        let programme = block?.programme ?? (model.cursor.inGrid ? nil : row?.airing(at: model.now))
        return (row, programme)
    }

    /// The selected program large over its art, with Watch live and Record.
    /// A fixed height, so a long description never moves the grid.
    private func hero(wide: Bool, short: Bool, height: CGFloat) -> some View {
        let sel = selection
        return heroInfo(sel.row, sel.programme, wide: wide, short: short)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .frame(height: height)
            .clipped()
            // The backdrop runs to the screen's edges, past the safe area
            // the hero's text keeps to.
            .background {
                heroBackdrop(sel.row, sel.programme, wide: wide)
                    .clipped()
                    .ignoresSafeArea(edges: .horizontal)
            }
    }

    /// The program's wide art; a poster blurred, and itself on the right when
    /// there's room; without art the channel's logo on its tint. It fades
    /// into the page at the bottom.
    private func heroBackdrop(_ row: GuideRow?, _ programme: Programme?, wide: Bool) -> some View {
        ZStack {
            Color.ink
            if let row {
                LinearGradient(colors: [Color.tint(for: row.channel.title), Color.ink],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
            GeometryReader { geo in
                // The backdrop ignores the safe area, so it reads no insets
                // here; the poster or logo keeps to tvOS's 80pt side margin.
                let edge: CGFloat = isTV ? 80 : 24
                if let art = programme?.backdrop {
                    ArtworkImage(path: art, client: model.client, maxPixels: isTV ? 1920 : 1000, placeholder: .clear)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if let poster = programme?.image {
                    ArtworkImage(path: poster, client: model.client, maxPixels: 600, placeholder: .clear)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: wide ? 40 : 0)
                        .opacity(wide ? 0.6 : 1)
                    if wide {
                        let h = geo.size.height * 0.8
                        ArtworkImage(path: poster, client: model.client, maxPixels: 600)
                            .frame(width: h * 2 / 3, height: h)
                            .clipShape(RoundedRectangle(cornerRadius: LibraryMetrics.corner, style: .continuous))
                            .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
                            .position(x: geo.size.width - edge - h / 3, y: geo.size.height / 2)
                    }
                } else if let row {
                    let w = geo.size.width * (wide ? 0.22 : 0.3)
                    let h = geo.size.height * (wide ? 0.4 : 0.28)
                    LogoImage(path: row.channel.image, client: model.client)
                        .frame(width: w, height: h)
                        .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
                        .position(x: geo.size.width - edge - w / 2, y: geo.size.height * (wide ? 0.42 : 0.24))
                }
            }
            LinearGradient(stops: [
                .init(color: Color.ink.opacity(0.1), location: 0.2),
                .init(color: Color.ink, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            if wide {
                // Dark behind the text on the left.
                LinearGradient(stops: [
                    .init(color: Color.ink.opacity(0.85), location: 0),
                    .init(color: Color.ink.opacity(0.3), location: 0.5),
                    .init(color: Color.ink.opacity(0), location: 0.75),
                ], startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func heroInfo(_ row: GuideRow?, _ programme: Programme?, wide: Bool, short: Bool) -> some View {
        VStack(alignment: .leading, spacing: isTV ? 10 : 6) {
            if let row {
                let airing = programme.map { $0.start <= model.now && model.now < $0.stop } ?? false
                HStack(spacing: isTV ? 12 : 8) {
                    if airing {
                        Text("LIVE")
                            .font(.display(size: isTV ? 24 : 13, .bold, relativeTo: .caption))
                            .tracking(isTV ? 2.4 : 1.3)
                            .foregroundStyle(Color.liveText)
                            .padding(.horizontal, isTV ? 10 : 7)
                            .padding(.vertical, isTV ? 4 : 3)
                            .background(Color.reeltineeLive,
                                        in: RoundedRectangle(cornerRadius: isTV ? 8 : 6, style: .continuous))
                    } else if let programme, programme.replayable(at: model.now) {
                        Text("↺ Plays from the start").foregroundStyle(Color.guideAccent)
                    }
                    if let rec = programme?.recording {
                        Text("● \(rec.label)").foregroundStyle(Color.red)
                    }
                    Text(heroLine(row, programme, airing: airing))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .font(isTV ? .brand(.callout) : .brand(.footnote))
                .foregroundStyle(Color.cream.opacity(0.75))
                if short {
                    HStack(spacing: 12) {
                        heroTitle(row, programme)
                        Spacer(minLength: 0)
                        heroButtons(row, programme)
                    }
                } else {
                    heroTitle(row, programme)
                    if let summary = heroSummary(programme) {
                        Text(summary)
                            .font(isTV ? .brand(.callout) : .brand(.footnote))
                            .lineLimit(2)
                            .foregroundStyle(Color.cream.opacity(0.75))
                    }
                    heroButtons(row, programme)
                        .padding(.top, isTV ? 8 : 4)
                }
            } else if let error = model.error {
                Text(error).font(.brand(.headline))
            } else {
                Text(model.categoryName).font(isTV ? .brand(.title2, .semibold) : .brand(.headline))
            }
        }
        .frame(maxWidth: isTV ? 1100 : wide ? 620 : .infinity, alignment: .leading)
        .padding(.horizontal, isTV ? 0 : 20)
        .padding(.bottom, isTV ? 16 : short ? 8 : 14)
    }

    private func heroTitle(_ row: GuideRow, _ programme: Programme?) -> some View {
        Text(programme?.title ?? (model.cursor.inGrid ? "No program info" : row.channel.title))
            .accessibilityIdentifier("guide.hero.title")
            .font(.display(size: isTV ? 54 : 31, .bold, relativeTo: .title))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(Color.cream)
            .accessibilityAddTraits(.isHeader)
    }

    /// "Number · channel · 7:00 PM – 9:00 PM · 1 h 8 min left".
    private func heroLine(_ row: GuideRow, _ programme: Programme?, airing: Bool) -> String {
        var parts: [String] = []
        if let number = row.channel.numberText { parts.append(number) }
        parts.append(row.channel.title)
        if let programme {
            parts.append(timeRange(programme))
            if airing { parts.append(timeLeft(programme)) }
        }
        return parts.joined(separator: " · ")
    }

    /// The subtitle, then the description.
    private func heroSummary(_ programme: Programme?) -> String? {
        let parts = [programme?.subtitle, programme?.description].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func timeLeft(_ p: Programme) -> String {
        let minutes = max(Int((p.stop.timeIntervalSince(model.now) / 60).rounded(.up)), 1)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min left" : "\(minutes) min left"
    }

    /// What Watch says, when select (or the button) plays something: the
    /// channel live, or a past program from its start.
    private func watchTitle(_ p: Programme?) -> String? {
        guard let p else { return model.cursor.inGrid ? nil : "Watch live" }
        if p.start <= model.now && model.now < p.stop { return "Watch live" }
        if p.replayable(at: model.now) { return "Play from start" }
        return nil
    }

    /// The program, when it has record choices to offer.
    private func recordable(_ row: GuideRow, _ p: Programme?) -> Programme? {
        guard let p, model.offersRecording(row, p) else { return nil }
        return p
    }

    private func heroButtons(_ row: GuideRow, _ programme: Programme?) -> some View {
        let watch = watchTitle(programme)
        let record = recordable(row, programme)
        return HStack(spacing: isTV ? 16 : 10) {
            #if os(tvOS)
            // The guide is one focusable view: these show what select and a
            // long press do, rather than taking focus themselves.
            if let watch {
                heroPill(watch, systemImage: "play.fill", primary: true)
            }
            if let p = record {
                heroPill(p.recording == nil ? "Record" : "Recording", systemImage: "record.circle", primary: false)
                if p.recording == nil {
                    Text(recordHint(p))
                        .font(.brand(.caption))
                        .foregroundStyle(Color.cream.opacity(0.8))
                        .lineLimit(1)
                }
            }
            #else
            if let watch {
                Button { watchNow(row, programme) } label: {
                    Label(watch, systemImage: "play.fill")
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
            }
            if let p = record {
                Button { openRecord(row, p) } label: {
                    Label(p.recording == nil ? "Record" : "Recording…", systemImage: "record.circle")
                }
                .buttonStyle(PillButtonStyle(kind: .glass))
            }
            #endif
        }
    }

    #if os(tvOS)
    /// A hero button's look, PillButtonStyle's at rest, without focus of its own.
    private func heroPill(_ title: String, systemImage: String, primary: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .font(LibraryMetrics.buttonFont)
            .lineLimit(1)
            .padding(.horizontal, LibraryMetrics.buttonPad)
            .frame(minHeight: LibraryMetrics.buttonHeight)
            // The primary one as a focused button is (the guide has focus).
            .foregroundStyle(primary ? Color.actionText : Color.cream)
            .background(primary ? Color.action : Color.cream.opacity(0.18),
                        in: RoundedRectangle(cornerRadius: LibraryMetrics.buttonCorner, style: .continuous))
    }
    #endif

    /// Watch live: the channel, or a past program in the archive from its start.
    private func watchNow(_ r: GuideRow, _ p: Programme?) {
        if let p, p.replayable(at: model.now) {
            play(r, catchup: p)
        } else {
            play(r)
        }
    }

    private func timeRange(_ p: Programme) -> String {
        let start = Calendar.current.isDateInToday(p.start)
            ? p.start.formatted(date: .omitted, time: .shortened)
            : p.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        return "\(start) – \(p.stop.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: Chips

    private enum ChipEntry: Hashable {
        case all
        case favorites
        case category(Category)
    }

    /// All, Favorites and the categories. Sign Out is in Settings on Apple
    /// TV (and the menu on iPhone), not among the filters.
    private var entries: [ChipEntry] {
        [.all, .favorites] + model.categories.map { .category($0) }
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: isTV ? 16 : 8) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { i, entry in
                        chip(i, entry).id(i)
                    }
                }
                .padding(.horizontal, isTV ? 0 : 20)
                .padding(.top, isTV ? 12 : 4)
                .padding(.bottom, isTV ? 16 : 10)
            }
            #if os(tvOS)
            // The focused chip grows past the row's edges.
            .scrollClipDisabled()
            .onChange(of: model.chipIndex) { _, i in
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(i, anchor: .center) }
            }
            .onChange(of: model.area) { _, area in
                if area == .chips { proxy.scrollTo(model.chipIndex, anchor: .center) }
            }
            #endif
        }
    }

    private func chipState(_ entry: ChipEntry) -> (name: String, chosen: Bool) {
        switch entry {
        case .all: ("All", model.category.isEmpty)
        case .favorites: ("Favorites", model.showingFavorites)
        case .category(let c): (model.label(c), model.category == c.id)
        }
    }

    private func chip(_ i: Int, _ entry: ChipEntry) -> some View {
        let state = chipState(entry)
        #if os(tvOS)
        // Drawn as the remote's cursor has it, as ChipButtonStyle draws focus.
        let focused = model.area == .chips && model.chipIndex == i
        return Text(state.name)
            .font(.brand(.callout, .semibold))
            .lineLimit(1)
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .foregroundStyle(state.chosen || focused ? Color.ink
                             : Color.cream.opacity(0.92))
            .background(focused ? Color.cream : state.chosen ? Color.cream.opacity(0.94) : Color.cream.opacity(0.11),
                        in: Capsule())
            .overlay {
                if focused {
                    Capsule().strokeBorder(Color.guideAccent, lineWidth: 4)
                }
            }
            .scaleEffect(focused ? 1.1 : 1)
            .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 12, y: 6)
            .animation(.easeOut(duration: 0.16), value: focused)
        #else
        return Button(state.name) { activate(entry) }
            .buttonStyle(ChipButtonStyle(on: state.chosen))
        #endif
    }

    private func activate(_ entry: ChipEntry) {
        switch entry {
        case .all: model.selectCategory("")
        case .favorites:
            model.selectCategory(GuideModel.favoritesCategory)
            // None starred: nothing in the grid to move to, so stay on the chips.
            if model.favorites.isEmpty { return }
        case .category(let c): model.selectCategory(c.id)
        }
        model.area = .grid
    }

    // MARK: Grid

    private var shownStart: Date {
        model.clampView(model.viewStart - m.time(dragOffset))
    }

    /// `scrollTo`: the row to show at the top as it opens (the phone's day guide).
    private func grid(width: CGFloat, scrollTo: String? = nil) -> some View {
        let start = shownStart
        let view = DateInterval(start: start, duration: m.time(width))
        let row = model.cursorRow
        return VStack(alignment: .leading, spacing: 0) {
            timeHeader(view, width: width)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.rows.enumerated()), id: \.element.id) { i, r in
                            GuideRowView(
                                row: r,
                                blocks: r.blocks(in: model.window),
                                view: view,
                                now: model.now,
                                favorite: model.favorites.contains(r.id),
                                channelFocused: isTV && model.area == .grid && i == row && !model.cursor.inGrid,
                                focusedBlock: model.cursor.inGrid && i == row ? model.cursor.block : nil,
                                showFocus: !isTV || model.area == .grid,
                                metrics: m,
                                width: width,
                                onChannel: { play(r) },
                                onBlock: { b in tap(r, b) },
                                onFavorite: { Task { await model.toggleFavorite(r.id) } },
                                offersRecording: { p in model.offersRecording(r, p) },
                                onRecord: { b in
                                    model.cursor = GuideModel.Cursor(ref: r.id, inGrid: true, block: b.index,
                                                                     anchor: max(b.start, model.viewStart))
                                    openRecord(r, b.programme)
                                },
                                timeActions: timeActions
                            )
                            .id(r.id)
                            .onAppear { if i >= model.rows.count - 15 { model.loadMore() } }
                        }
                    }
                }
                .clipped()
                #if os(tvOS)
                .onChange(of: model.cursor.ref) { _, ref in
                    guard let ref else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(ref, anchor: .center) }
                }
                #else
                .onAppear {
                    if let scrollTo { proxy.scrollTo(scrollTo, anchor: .top) }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16)
                        .updating($dragOffset) { value, state, _ in
                            if abs(value.translation.width) > abs(value.translation.height) {
                                state = value.translation.width
                            }
                        }
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            model.moveView(to: model.viewStart - m.time(value.translation.width))
                        }
                )
                #endif
            }
            .overlay { emptyState }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.rows.isEmpty {
            if let error = model.error {
                VStack(spacing: 16) {
                    Text(error).multilineTextAlignment(.center)
                    #if os(iOS)
                    Button("Try Again") { model.reload() }
                    #else
                    Text("Press select to try again.").foregroundStyle(.secondary)
                    #endif
                }
                .padding()
            } else if model.loading {
                ProgressView()
            } else if model.showingFavorites {
                #if os(tvOS)
                Text("No favorites yet. Press and hold select on a channel to add it.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                #else
                Text("No favorites yet. Touch and hold a channel to add it.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                #endif
            } else {
                Text("No channels here.").foregroundStyle(.secondary)
            }
        }
    }

    /// The half-hour marks over the grid, the day in the corner, the now
    /// line's dot, and on iPhone a Now button while the view has moved away
    /// from now.
    private func timeHeader(_ view: DateInterval, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Group {
                #if os(iOS)
                if !model.following {
                    Button { model.goNow() } label: {
                        Text("Now")
                            .font(.brand(.caption, .bold))
                            .foregroundStyle(Color.actionText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Color.action, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(dayLabel(view.start))
                }
                #else
                Text(model.following ? dayLabel(view.start) : "\(dayLabel(view.start))  ▶︎❚❚ Now")
                #endif
            }
            .font(.ui(size: m.smallSize, .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, m.inset)
            .frame(width: m.channelWidth, alignment: .leading)
            ZStack(alignment: .leading) {
                ForEach(marks(view), id: \.self) { t in
                    Text(t.formatted(date: .omitted, time: .shortened))
                        .font(.ui(size: m.smallSize, .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: m.points(t.timeIntervalSince(view.start)) + 4)
                }
            }
            .frame(width: width, height: m.headerHeight, alignment: .leading)
            // The top of the now line that crosses the grid.
            .overlay(alignment: .bottomLeading) {
                if view.contains(model.now) {
                    let dot: CGFloat = isTV ? 14 : 10
                    Circle()
                        .fill(Color.guideAccent)
                        .frame(width: dot, height: dot)
                        .offset(x: m.points(model.now.timeIntervalSince(view.start)) - dot / 2)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
        }
        .frame(height: m.headerHeight)
    }

    private func marks(_ view: DateInterval) -> [Date] {
        var t = GuideTime.floorHalfHour(view.start)
        if t < view.start { t += GuideTime.halfHour }
        var out: [Date] = []
        while t < view.end {
            out.append(t)
            t += GuideTime.halfHour
        }
        return out
    }

    private func dayLabel(_ t: Date) -> String {
        Calendar.current.isDateInToday(t) ? "Today" : t.formatted(.dateTime.weekday(.abbreviated).month().day())
    }

    // MARK: Actions

    /// VoiceOver can't drag the grid sideways, so every cell offers Earlier
    /// and Later (a screenful, in half hours) and, away from now, Now. Each
    /// says where the guide went.
    private var timeActions: GuideTimeActions {
        #if os(iOS)
        GuideTimeActions(
            earlier: { stepTime(later: false) },
            later: { stepTime(later: true) },
            now: model.following ? nil : {
                model.goNow()
                announceView()
            })
        #else
        GuideTimeActions()
        #endif
    }

    #if os(iOS)
    private func stepTime(later: Bool) {
        if model.stepView(later: later) {
            announceView()
        } else {
            announce(later ? "End of the guide" : "Start of the guide")
        }
    }

    /// "Guide, Today, 9:00 PM to 12:00 AM."
    private func announceView() {
        let start = model.viewStart
        let times = "\(start.formatted(date: .omitted, time: .shortened)) to "
            + (start + model.span).formatted(date: .omitted, time: .shortened)
        announce("Guide, \(dayLabel(start)), \(times)")
    }

    /// Queued behind what VoiceOver says first: the cell it moves to.
    private func announce(_ text: String) {
        let spoken = NSAttributedString(string: text, attributes: [.accessibilitySpeechQueueAnnouncement: true])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            UIAccessibility.post(notification: .announcement, argument: spoken)
        }
    }
    #endif

    /// Apple TV's select: a chip, the channel, a program on now or a past one to replay.
    private func select() {
        if model.area == .chips {
            let all = entries
            if all.indices.contains(model.chipIndex) { activate(all[model.chipIndex]) }
            return
        }
        guard model.rows.indices.contains(model.cursorRow) else {
            model.reload()
            return
        }
        let r = model.rows[model.cursorRow]
        let blocks = r.blocks(in: model.window)
        if !model.cursor.inGrid || blocks.isEmpty {
            play(r)
        } else if blocks.indices.contains(model.cursor.block) {
            choose(r, blocks[model.cursor.block])
        }
    }

    /// A tap on a program: the cursor goes there, and it plays if it can.
    private func tap(_ r: GuideRow, _ b: GuideBlock) {
        model.cursor = GuideModel.Cursor(ref: r.id, inGrid: true, block: b.index, anchor: max(b.start, model.viewStart))
        choose(r, b)
    }

    /// A program on now plays the channel; a past one in the archive plays
    /// from its start; one to come (or a recorded one) opens the record choices.
    private func choose(_ r: GuideRow, _ b: GuideBlock) {
        if b.airing(at: model.now) {
            play(r)
        } else if b.programme.replayable(at: model.now) {
            play(r, catchup: b.programme)
        } else if model.offersRecording(r, b.programme) {
            openRecord(r, b.programme)
        }
    }

    // MARK: Recording

    /// How to reach Record from here, under a program that may be recorded.
    private func recordHint(_ p: Programme) -> String {
        let airing = p.start <= model.now
        #if os(tvOS)
        return airing ? "Hold select to record" : "Select to record"
        #else
        return airing ? "Touch and hold to record" : "Tap to record"
        #endif
    }

    /// Opens the record choices for a program. A program already recorded
    /// first fetches its recording and series rule, for whether the user
    /// may cancel them.
    private func openRecord(_ r: GuideRow, _ p: Programme) {
        let client = model.client
        Task {
            var choice = RecordChoice(row: r, programme: p)
            if let id = p.recording?.id {
                choice.recording = try? await client.recording(id)
            }
            if let sid = p.recording?.series ?? choice.recording?.series, !sid.isEmpty {
                choice.series = (try? await client.recordingSeries())?.first { $0.id == sid }
            }
            recordChoice = choice
        }
    }

    private func recordSummary(_ c: RecordChoice) -> String {
        var parts = [timeRange(c.programme), c.row.channel.title]
        if let rec = c.programme.recording {
            parts.append(rec.label)
        }
        if let s = c.series {
            parts.append(s.newOnly == true ? "Series: new episodes" : "Series: every episode")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func recordActions(_ c: RecordChoice) -> some View {
        let p = c.programme
        if p.start <= model.now && model.now < p.stop {
            Button("Watch Now") { play(c.row) }
        }
        if model.mayRecord(c.row, p) && p.recording == nil {
            Button("Record") { runRecord { await model.record(c.row, p) } }
            if model.dvr?.series == true {
                Button("Record Series") { runRecord { await model.record(c.row, p, series: "all") } }
                Button("Record New Episodes") { runRecord { await model.record(c.row, p, series: "new") } }
            }
        }
        if let rec = c.recording, rec.canDelete == true {
            Button(deleteLabel(rec.state), role: .destructive) {
                runRecord { await model.deleteRecording(rec.id) }
            }
        }
        if let s = c.series, s.canDelete == true {
            Button("Cancel Series", role: .destructive) {
                runRecord { await model.deleteSeries(s.id) }
            }
        }
        Button("Close", role: .cancel) {}
    }

    private func deleteLabel(_ state: String?) -> String {
        switch state ?? "" {
        case "scheduled": "Cancel Recording"
        case "recording": "Stop and Delete Recording"
        default: "Delete Recording"
        }
    }

    private func runRecord(_ action: @escaping () async -> String?) {
        Task {
            if let message = await action() { recordMessage = message }
        }
    }

    private func play(_ r: GuideRow, catchup: Programme? = nil) {
        LivePlayer.shared.play(r.channel.airing(r.airing(at: model.now)), client: model.client,
                               lineup: model.lineup(), catchup: catchup)
    }

    @ViewBuilder
    private var favoriteMenu: some View {
        if model.area == .grid, model.rows.indices.contains(model.cursorRow) {
            let r = model.rows[model.cursorRow]
            let on = model.favorites.contains(r.id)
            if let p = cursorProgramme, model.offersRecording(r, p) {
                Button(p.recording == nil ? "Record…" : "Recording…", systemImage: "record.circle") {
                    openRecord(r, p)
                }
            }
            Button(on ? "Remove from Favorites" : "Add to Favorites", systemImage: on ? "star.slash" : "star") {
                Task { await model.toggleFavorite(r.id) }
            }
        }
    }

    /// The program under the cursor, when it's on one.
    private var cursorProgramme: Programme? {
        guard model.cursor.inGrid else { return nil }
        let blocks = model.blocks(model.cursorRow)
        return blocks.indices.contains(model.cursor.block) ? blocks[model.cursor.block].programme : nil
    }
}

/// One channel's row: the channel's card, then its programs across the view
/// as rounded cells, what's on now lighter, with the now line through them.
private struct GuideRowView: View {
    let row: GuideRow
    let blocks: [GuideBlock]
    let view: DateInterval
    let now: Date
    let favorite: Bool
    let channelFocused: Bool
    let focusedBlock: Int?
    let showFocus: Bool
    let metrics: GuideMetrics
    let width: CGFloat
    let onChannel: () -> Void
    let onBlock: (GuideBlock) -> Void
    let onFavorite: () -> Void
    /// Whether a program has record choices to offer.
    let offersRecording: (Programme) -> Bool
    let onRecord: (GuideBlock) -> Void
    var timeActions = GuideTimeActions()

    @EnvironmentObject private var app: AppModel
    #if os(iOS)
    /// A program cell a time action came from leaves the screen with the
    /// view, so VoiceOver goes to the row's channel and reads on from there.
    @AccessibilityFocusState private var channelSpoken: Bool
    #endif

    private var isTV: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: metrics.corner, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 0) {
            channel
            programs
        }
        .frame(height: metrics.rowHeight)
    }

    /// The channel's card: its logo (its name without one) and number.
    private var channel: some View {
        let label = Group {
            if isTV {
                HStack(spacing: 12) {
                    Text(row.channel.numberText ?? "")
                        .font(.ui(size: metrics.smallSize, .semibold))
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                    logo
                        .frame(width: 96, height: 52)
                    Spacer(minLength: 0)
                    if favorite { Text("★").foregroundStyle(channelFocused ? Color.ink : Color.highlight) }
                }
            } else {
                VStack(spacing: 3) {
                    logo
                        .frame(width: 50, height: 30)
                    HStack(spacing: 3) {
                        Text(row.channel.numberText ?? row.channel.title)
                            .monospacedDigit()
                            .lineLimit(1)
                        if favorite { Text("★").foregroundStyle(Color.highlight) }
                    }
                    .font(.ui(size: metrics.smallSize, .medium))
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        return label
            .foregroundStyle(channelFocused ? Color.ink : Color.cream)
            .padding(.horizontal, isTV ? 10 : 4)
            .frame(width: metrics.channelWidth - metrics.inset - metrics.gap, height: metrics.rowHeight - metrics.gap)
            .background(shape.fill(channelFocused ? Color.cream : Color.guideChannel))
            .overlay {
                if channelFocused {
                    shape.strokeBorder(Color.guideAccent, lineWidth: 4)
                }
            }
            .padding(.leading, metrics.inset)
            .frame(width: metrics.channelWidth, alignment: .leading)
            .contentShape(Rectangle())
            #if os(iOS)
            .onTapGesture(perform: onChannel)
            // VoiceOver: a button that says the channel, not "4 black star".
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([row.channel.numberText, row.channel.title, favorite ? "Favorite" : nil]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Watches live")
            .accessibilityFocused($channelSpoken)
            .guideTimeActions(timeActions)
            .contextMenu {
                Button(favorite ? "Remove from Favorites" : "Add to Favorites",
                       systemImage: favorite ? "star.slash" : "star", action: onFavorite)
            }
            #endif
    }

    @ViewBuilder
    private var logo: some View {
        if row.channel.image != nil {
            ChannelImage(path: row.channel.image, client: app.client)
        } else {
            Text(row.channel.title)
                .font(.ui(size: metrics.smallSize, .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
        }
    }

    /// Stretches of the view of 10 minutes or more with no program, labeled
    /// so a sparse guide doesn't look like empty space.
    private var gaps: [DateInterval] {
        var out: [DateInterval] = []
        var edge = view.start
        for b in blocks where b.stop > view.start && b.start < view.end {
            if b.start.timeIntervalSince(edge) >= 600 { out.append(DateInterval(start: edge, end: b.start)) }
            edge = max(edge, b.stop)
        }
        if view.end.timeIntervalSince(edge) >= 600 { out.append(DateInterval(start: edge, end: view.end)) }
        return out
    }

    private var programs: some View {
        ZStack(alignment: .topLeading) {
            ForEach(gaps, id: \.start) { gap in
                cell(title: "No program info", showsText: true, width: 1000, detail: nil, art: nil, airing: false, past: false, watched: 0,
                     replay: false, recording: nil,
                     focused: showFocus && focusedBlock != nil && gap.duration >= view.duration,
                     clipped: false)
                    .frame(width: max(metrics.points(gap.duration) - metrics.gap, 2),
                           height: metrics.rowHeight - metrics.gap)
                    .offset(x: metrics.points(gap.start.timeIntervalSince(view.start)))
            }
            ForEach(blocks) { b in
                let a = max(b.start, view.start)
                let z = min(b.stop, view.end)
                if z > a {
                    let airing = b.airing(at: now)
                    let cellWidth = max(metrics.points(z.timeIntervalSince(a)) - metrics.gap, 2)
                    cell(title: b.programme.title,
                         showsText: metrics.showsTitle(width: cellWidth),
                         width: cellWidth,
                         detail: detail(b.programme),
                         art: thumbnail(b.programme, airing: airing, width: cellWidth),
                         airing: airing,
                         past: b.programme.stop <= now,
                         watched: airing ? min(metrics.points(now.timeIntervalSince(a)), cellWidth) : 0,
                         replay: b.programme.replayable(at: now),
                         recording: b.programme.recording,
                         focused: showFocus && focusedBlock == b.index,
                         clipped: b.programme.start < view.start)
                        .frame(width: cellWidth, height: metrics.rowHeight - metrics.gap)
                        #if os(iOS)
                        .contentShape(Rectangle())
                        .onTapGesture { onBlock(b) }
                        // VoiceOver: a button that says the program, its times and
                        // state, without reading out the ‹ and ↺ marks.
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(spoken(b, airing: airing))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint(airing ? "Watches live"
                                           : b.programme.replayable(at: now) ? "Plays from the start"
                                           : offersRecording(b.programme) ? "Record options" : "")
                        .guideTimeActions(timeActions.then { channelSpoken = true })
                        .contextMenu {
                            if offersRecording(b.programme) {
                                Button(b.programme.recording == nil ? "Record…" : "Recording…",
                                       systemImage: "record.circle") { onRecord(b) }
                            }
                        }
                        #endif
                        .offset(x: metrics.points(a.timeIntervalSince(view.start)))
                }
            }
            if view.contains(now) {
                Rectangle()
                    .fill(Color.guideAccent)
                    .frame(width: 2, height: metrics.rowHeight)
                    .offset(x: metrics.points(now.timeIntervalSince(view.start)) - 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: metrics.rowHeight, alignment: .topLeading)
        .clipped()
    }

    /// Under a cell's title: on Apple TV its start, on iPhone its subtitle.
    private func detail(_ p: Programme) -> String? {
        isTV ? p.start.formatted(date: .omitted, time: .shortened) : p.subtitle
    }

    /// The art in a cell: only on now, and only with room for it.
    private func thumbnail(_ p: Programme, airing: Bool, width: CGFloat) -> String? {
        guard airing, width >= metrics.thumbMinWidth else { return nil }
        return p.image ?? p.backdrop
    }

    /// A program's cell: on now a lighter navy, filled faintly in the accent
    /// up to now, with its art when wide enough; to come (or gone) darker,
    /// with a hairline border. The cursor's cell has the accent border; on
    /// Apple TV it also turns white, to read from across the room.
    #if os(iOS)
    /// A program cell, as VoiceOver says it.
    private func spoken(_ b: GuideBlock, airing: Bool) -> String {
        let times = "\(b.programme.start.formatted(date: .omitted, time: .shortened)) to "
            + b.programme.stop.formatted(date: .omitted, time: .shortened)
        let parts: [String?] = [b.programme.title,
         airing ? "On now" : nil,
         times,
         detail(b.programme),
         b.programme.replayable(at: now) ? "Catch-up" : nil,
         b.programme.recording?.label]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
    #endif

    private func cell(title: String, showsText: Bool, width: CGFloat, detail: String?, art: String?, airing: Bool, past: Bool, watched: CGFloat,
                      replay: Bool, recording: ProgrammeRecording?, focused: Bool, clipped: Bool) -> some View {
        let tvFocused = focused && isTV
        return HStack(spacing: isTV ? 12 : 8) {
            if let art {
                ArtworkImage(path: art, client: app.client, maxPixels: isTV ? 240 : 140)
                    .frame(width: metrics.thumb, height: metrics.thumb)
                    .clipShape(RoundedRectangle(cornerRadius: isTV ? 10 : 7, style: .continuous))
                    .accessibilityHidden(true)
            }
            if showsText {
            VStack(alignment: .leading, spacing: 2) {
                Text((clipped ? "‹ " : "") + (replay ? "↺ " : "") + title)
                    .font(.ui(size: metrics.titleSize, airing ? .bold : .semibold))
                    .lineLimit(isTV || detail?.isEmpty == false ? 1
                               : metrics.titleLines((clipped ? "‹ " : "") + (replay ? "↺ " : "") + title,
                                                    width: width, padding: 10))
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.ui(size: metrics.smallSize))
                        .monospacedDigit()
                        .lineLimit(1)
                        .opacity(isTV ? 0.82 : 0.7)
                }
            }
            }
        }
        .foregroundStyle(tvFocused ? Color.ink : Color.cream)
        .opacity(past && !tvFocused ? (isTV ? 0.78 : 0.7) : 1)
        .padding(.horizontal, isTV ? 14 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(alignment: .leading) {
            ZStack(alignment: .leading) {
                shape.fill(tvFocused ? Color.cream : airing ? Color.guideOnNow : Color.guideLater)
                if watched > 0 && !tvFocused {
                    Rectangle()
                        .fill(Color.guideAccent.opacity(0.12))
                        .frame(width: watched)
                }
            }
            .clipShape(shape)
        }
        .overlay {
            if focused {
                shape.strokeBorder(Color.guideAccent, lineWidth: isTV ? 4 : 2)
            } else if !airing {
                shape.strokeBorder(Color.cream.opacity(0.06), lineWidth: 1)
            }
        }
        .clipShape(shape)
        // Recorded or to be: a red dot; a ring for an airing a series rule will record.
        .overlay(alignment: .topTrailing) {
            if let recording {
                Group {
                    if recording.state == "series" {
                        Circle().strokeBorder(Color.red, lineWidth: isTV ? 3 : 1.5)
                    } else {
                        Circle().fill(Color.red)
                    }
                }
                .frame(width: isTV ? 14 : 7, height: isTV ? 14 : 7)
                .padding(isTV ? 8 : 4)
                .accessibilityLabel(recording.label)
            }
        }
    }
}

/// A program the record choices are open for, with its recording and
/// series rule when it has them (fetched for can_delete).
private struct RecordChoice {
    let row: GuideRow
    let programme: Programme
    var recording: Recording?
    var series: RecordingSeries?
}

#if os(tvOS)
/// The guide is one focusable view that draws its own cursor, so the
/// button around it shows nothing of its own.
private struct GuideButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
#endif

/// The guide's time moves, as VoiceOver actions on its cells (iPhone and
/// iPad; Apple TV moves with the remote).
struct GuideTimeActions {
    var earlier: (() -> Void)?
    var later: (() -> Void)?
    /// Nil while the view follows the clock.
    var now: (() -> Void)?

    /// The same moves, each followed by `after`.
    func then(_ after: @escaping () -> Void) -> GuideTimeActions {
        func chain(_ f: (() -> Void)?) -> (() -> Void)? { f.map { f in { f(); after() } } }
        return GuideTimeActions(earlier: chain(earlier), later: chain(later), now: chain(now))
    }
}

private extension View {
    @ViewBuilder
    func guideTimeActions(_ a: GuideTimeActions) -> some View {
        if let earlier = a.earlier, let later = a.later {
            self
                .accessibilityAction(named: "Later", later)
                .accessibilityAction(named: "Earlier", earlier)
                .accessibilityActions {
                    if let now = a.now { Button("Now", action: now) }
                }
        } else {
            self
        }
    }
}
