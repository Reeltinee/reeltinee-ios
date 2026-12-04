import Foundation

/// The guide grid's arithmetic, as Reeltinee's web guide does it
/// (web/src/lib/guide.ts): the data window, blocks, and where the cursor
/// goes up and down.
enum GuideTime {
    static let halfHour: TimeInterval = 30 * 60
    /// Programs come 7 hours at a time, as the server's default window.
    static let window: TimeInterval = 7 * 3600
    /// The server serves windows within 7 days of now.
    static let reach: TimeInterval = 7 * 24 * 3600

    static func floorHalfHour(_ t: Date) -> Date {
        Date(timeIntervalSince1970: (t.timeIntervalSince1970 / halfHour).rounded(.down) * halfHour)
    }

    /// The data window that starts half an hour before `t`'s half hour,
    /// clamped to what the server serves.
    static func window(at t: Date, now: Date) -> DateInterval {
        let lo = floorHalfHour(now - reach) + halfHour
        let hi = floorHalfHour(now + reach - window) - halfHour
        let from = min(max(floorHalfHour(t) - halfHour, lo), hi)
        return DateInterval(start: from, duration: window)
    }

    /// The block to move to going up or down from time t: the one that
    /// covers t, else the nearest.
    static func blockAt(_ blocks: [GuideBlock], _ t: Date) -> Int {
        var best = 0
        var dist = TimeInterval.infinity
        for (i, b) in blocks.enumerated() {
            let d = t < b.start ? b.start.timeIntervalSince(t) : t >= b.stop ? t.timeIntervalSince(b.stop) + 1 : 0
            if d < dist {
                dist = d
                best = i
            }
        }
        return best
    }
}

/// A program's place in a row: clipped to the window, and cut where a
/// guide's programs overlap so blocks never cover each other.
struct GuideBlock: Identifiable {
    let programme: Programme
    let start: Date
    let stop: Date
    let index: Int

    var id: Int { index }

    func airing(at now: Date) -> Bool { programme.start <= now && now < programme.stop }
}

extension GuideRow {
    func blocks(in window: DateInterval) -> [GuideBlock] {
        var out: [GuideBlock] = []
        var edge = window.start
        for p in programmes where p.stop > p.start {
            let a = max(p.start, window.start, edge)
            let b = min(p.stop, window.end)
            guard b > a else { continue }
            edge = b
            out.append(GuideBlock(programme: p, start: a, stop: b, index: out.count))
        }
        return out
    }

    func airing(at now: Date) -> Programme? {
        programmes.first { $0.start <= now && now < $0.stop }
    }

    /// What's on now and the program after it, as the web's phone list
    /// has them (nowNextOf): with nothing on, the next to start.
    func nowNext(at now: Date) -> (now: Programme?, next: Programme?) {
        if let on = airing(at: now) {
            return (on, programmes.first { $0.start >= on.stop })
        }
        return (nil, programmes.first { $0.start > now })
    }

    /// When this row's now or next changes: what's on ends, or the next starts.
    func boundary(after now: Date) -> Date? {
        let (on, next) = nowNext(at: now)
        return on?.stop ?? next?.start
    }
}

/// The Live TV guide's state: the channels of one category in pages, the
/// programs of a 7-hour window, the part of it on screen, and (for the
/// Apple TV remote) a cursor on a channel or a program.
@MainActor
final class GuideModel: ObservableObject {
    struct Cursor: Equatable {
        /// The focused row's channel; nil for the first row.
        var ref: String?
        /// On the programs, else on the channel itself.
        var inGrid = true
        var block = 0
        /// The time up and down keep, as the web guide does.
        var anchor: Date
    }

    /// The filter chips over the grid, or the grid itself.
    enum Area { case chips, grid }
    enum Move { case up, down, left, right }

    let client: ReeltineeClient
    private let onSignedOut: () -> Void

    @Published private(set) var rows: [GuideRow] = []
    @Published private(set) var categories: [Category] = []
    @Published private(set) var category = ""
    @Published private(set) var window: DateInterval
    /// The left edge of what's on screen; `span` long.
    @Published private(set) var viewStart: Date
    @Published private(set) var now = Date()
    @Published private(set) var favorites: Set<String> = []
    /// The DVR as it concerns the user; nil on servers without one.
    @Published private(set) var dvr: DVRInfo?
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    /// While true the view starts at the current half hour and slides with the clock.
    @Published private(set) var following = true
    @Published var cursor: Cursor
    @Published var area: Area = .grid {
        didSet {
            // Into the chips at the one chosen, not where the row was left.
            if area == .chips, oldValue == .grid {
                chipIndex = chipIndex(of: category)
            }
        }
    }
    @Published var chipIndex = 0

    /// How much time the screen shows, set by the view from its width.
    var span: TimeInterval = 3 * 3600

    private var loaded: [GuideRow] = []
    private var next: String?
    private var hidden: Set<String> = []
    private var favoritesFirst = true
    private var loadTask: Task<Void, Never>?
    private var pageTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var retries = 0
    private var started = false

    init(client: ReeltineeClient, onSignedOut: @escaping () -> Void) {
        self.client = client
        self.onSignedOut = onSignedOut
        let now = Date()
        window = GuideTime.window(at: now, now: now)
        viewStart = GuideTime.floorHalfHour(now)
        cursor = Cursor(anchor: now)
    }

    /// A category's own name; one that another category already has (two
    /// of the server's channel lists both with "News") gets a number, "News
    /// 2", in the server's order. The list's own name never shows.
    func label(_ c: Category) -> String { Self.label(c, in: categories) }

    nonisolated static func label(_ c: Category, in all: [Category]) -> String {
        let same = all.filter { $0.name == c.name }
        guard same.count > 1, let i = same.firstIndex(where: { $0.id == c.id }), i > 0 else { return c.name }
        return "\(c.name) \(i + 1)"
    }

    /// The category id of the starred channels: a filter of All Channels
    /// kept on the device, as the server has no such category.
    static let favoritesCategory = "reeltinee:favorites"

    var showingFavorites: Bool { category == Self.favoritesCategory }

    var categoryName: String {
        if showingFavorites { return "Favorites" }
        return categories.first { $0.id == category }.map(label) ?? "All Channels"
    }

    /// All, Favorites and the categories.
    var chipCount: Int { categories.count + 2 }

    /// Where a category sits among the chips.
    func chipIndex(of id: String) -> Int {
        if id == Self.favoritesCategory { return 1 }
        return categories.firstIndex { $0.id == id }.map { $0 + 2 } ?? 0
    }

    var cursorRow: Int {
        cursor.ref.flatMap { ref in rows.firstIndex { $0.id == ref } } ?? 0
    }

    func blocks(_ row: Int) -> [GuideBlock] {
        rows.indices.contains(row) ? rows[row].blocks(in: window) : []
    }

    /// The channels in the guide's order, each with what's on now, for the
    /// player's channel up and down.
    func lineup() -> [Channel] {
        rows.map { $0.channel.airing($0.airing(at: now)) }
    }

    // MARK: Loading

    func start() async {
        guard !started else { return }
        started = true
        async let p = try? client.preferences()
        async let c = try? client.channelCategories()
        async let f = try? client.favoriteRefs()
        async let d = try? client.dvr()
        let (prefs, cats, favs, dvrInfo) = await (p, c, f, d)
        dvr = dvrInfo
        favoritesFirst = prefs?.favoritesFirst ?? true
        hidden = Set(prefs?.hiddenChannels ?? [])
        favorites = favs ?? []
        let list = cats ?? []
        categories = list.sorted { label($0).localizedStandardCompare(label($1)) == .orderedAscending }
        if let saved = prefs?.guideCategory, categories.contains(where: { $0.id == saved }) {
            category = saved
            chipIndex = chipIndex(of: saved)
        }
        reload()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.tick()
            }
        }
    }

    func selectCategory(_ id: String) {
        category = id
        loaded = []
        rows = []
        next = nil
        cursor = Cursor(anchor: max(now, viewStart))
        reload()
    }

    /// Loads the window afresh, as many channels as were shown.
    func reload() {
        // Favorites reads every page of All Channels and keeps the starred ones.
        let all = showingFavorites
        let want = all ? Int.max : max(loaded.count, 1)
        let window = self.window
        let category = all ? "" : self.category
        pageTask?.cancel()
        pageTask = nil
        loadTask?.cancel()
        loading = true
        loadTask = Task { [weak self] in
            guard let self else { return }
            var got: [GuideRow] = []
            var cursor: String?
            var incomplete = false
            do {
                repeat {
                    let page = try await self.client.guide(from: window.start, to: window.end,
                                                           category: category, cursor: cursor)
                    got += page.channels
                    cursor = page.next.flatMap { $0.isEmpty ? nil : $0 }
                    incomplete = incomplete || page.incomplete == true
                } while cursor != nil && got.count < want
            } catch {
                guard !Task.isCancelled else { return }
                self.failed(error)
                return
            }
            guard !Task.isCancelled else { return }
            self.loaded = got
            self.next = cursor
            self.error = nil
            self.loading = false
            self.arrange()
            // A source's guide still loading: ask again shortly, a few times.
            if incomplete, self.retries < 3 {
                self.retries += 1
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { self.reload() }
            } else if !incomplete {
                self.retries = 0
            }
        }
    }

    /// The next page of channels, as the list nears its end.
    func loadMore() {
        guard let next, pageTask == nil, !loading, !showingFavorites else { return }
        let window = self.window
        let category = self.category
        pageTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.pageTask = nil } }
            do {
                let page = try await self.client.guide(from: window.start, to: window.end,
                                                       category: category, cursor: next)
                guard !Task.isCancelled else { return }
                self.loaded += page.channels
                self.next = page.next.flatMap { $0.isEmpty ? nil : $0 }
                self.arrange()
            } catch {
                guard !Task.isCancelled else { return }
                if Self.isSignedOut(error) { self.onSignedOut() }
            }
        }
    }

    private func failed(_ error: Error) {
        loading = false
        if Self.isSignedOut(error) {
            onSignedOut()
        } else {
            self.error = ServerProblem.describe(error, server: client.base)
        }
    }

    private static func isSignedOut(_ error: Error) -> Bool {
        if let e = error as? ClientError, case .signedOut = e { return true }
        return false
    }

    /// Hidden channels left out; favorites first when the user wants them
    /// so, each group in the guide's own order.
    private func arrange() {
        let shown = hidden.isEmpty ? loaded : loaded.filter { !hidden.contains($0.id) }
        if showingFavorites {
            rows = shown.filter { favorites.contains($0.id) }
        } else if favoritesFirst, shown.contains(where: { favorites.contains($0.id) }) {
            rows = shown.filter { favorites.contains($0.id) } + shown.filter { !favorites.contains($0.id) }
        } else {
            rows = shown
        }
        if cursor.ref.map({ ref in !rows.contains { $0.id == ref } }) ?? false {
            cursor.ref = nil
        }
        let b = blocks(cursorRow)
        cursor.block = b.isEmpty ? 0 : GuideTime.blockAt(b, cursor.anchor)
    }

    func toggleFavorite(_ ref: String) async {
        let on = !favorites.contains(ref)
        do {
            try await client.setFavorite(ref, on)
            if on { favorites.insert(ref) } else { favorites.remove(ref) }
            arrange()
        } catch {
            if Self.isSignedOut(error) { onSignedOut() }
        }
    }

    // MARK: Recording

    /// The user may record from the guide at all.
    var canRecord: Bool { dvr?.canRecord == true }

    /// A program that may be recorded: the channel records, and it hasn't ended.
    func mayRecord(_ row: GuideRow, _ p: Programme) -> Bool {
        canRecord && row.recordable == true && p.stop > now
    }

    /// Something to offer for the program: Record, or its recording.
    func offersRecording(_ row: GuideRow, _ p: Programme) -> Bool {
        mayRecord(row, p) || p.recording != nil
    }

    /// Records the program, or with `series` ("all" or "new") every airing
    /// of it on the channel, then loads the guide again for its marks.
    /// Returns what to tell the user: the server's error, or its overlap
    /// warnings; nil when there's nothing to say.
    func record(_ row: GuideRow, _ p: Programme, series: String? = nil) async -> String? {
        do {
            let result = try await client.record(channel: row.channel.ref, programme: p, series: series)
            reload()
            let warnings = (result.warnings ?? []).map(\.message).filter { !$0.isEmpty }
            return warnings.isEmpty ? nil : warnings.joined(separator: "\n")
        } catch {
            return recordFailed(error)
        }
    }

    /// Cancels, stops or deletes a recording.
    func deleteRecording(_ id: String) async -> String? {
        do {
            try await client.deleteRecording(id)
            reload()
            NotificationCenter.default.post(name: .reeltineeRecordingsChanged, object: nil)
            return nil
        } catch {
            return recordFailed(error)
        }
    }

    /// Removes a series rule and its upcoming airings.
    func deleteSeries(_ id: String) async -> String? {
        do {
            try await client.deleteSeries(id)
            reload()
            return nil
        } catch {
            return recordFailed(error)
        }
    }

    private func recordFailed(_ error: Error) -> String? {
        if Self.isSignedOut(error) {
            onSignedOut()
            return nil
        }
        return error.localizedDescription
    }

    // MARK: Time

    /// The clock now, rather than at the next 30 s tick: the phone list
    /// calls it at a program's end.
    func tickNow() { tick() }

    private func tick() {
        now = Date()
        if following {
            let start = GuideTime.floorHalfHour(now)
            if start != viewStart { setView(start) }
        }
    }

    /// Back to now: the current half hour at the left, the cursor on what's airing.
    func goNow() {
        now = Date()
        following = true
        cursor.anchor = now
        setView(GuideTime.floorHalfHour(now))
        let b = blocks(cursorRow)
        if !b.isEmpty { cursor.block = GuideTime.blockAt(b, now) }
    }

    /// Where the view may start: within what the server serves.
    func clampView(_ t: Date) -> Date {
        let lo = GuideTime.window(at: .distantPast, now: now).start
        let hi = GuideTime.window(at: .distantFuture, now: now).end - span
        return min(max(t, lo), hi)
    }

    func moveView(to t: Date) {
        following = false
        setView(t)
    }

    /// VoiceOver's Earlier and Later (it can't drag the grid sideways): the
    /// view moves a screenful, in whole half hours, at least one. False at
    /// the end of what the server serves, where it can't move.
    @discardableResult
    func stepView(later: Bool) -> Bool {
        let step = max((span / GuideTime.halfHour).rounded(.down), 1) * GuideTime.halfHour
        let from = viewStart
        moveView(to: GuideTime.floorHalfHour(from) + (later ? step : -step))
        return viewStart != from
    }

    /// Moves the view, and the data window with it when the view leaves it.
    private func setView(_ t: Date) {
        let v = clampView(t)
        viewStart = v
        if v < window.start || v + span > window.end {
            window = GuideTime.window(at: v, now: now)
            reload()
        }
    }

    /// Scrolls just enough that a block the cursor moved to shows.
    private func reveal(_ b: GuideBlock) {
        let margin: TimeInterval = 15 * 60
        if b.start >= viewStart + span - margin {
            moveView(to: GuideTime.floorHalfHour(b.start) - GuideTime.halfHour)
        } else if b.stop <= viewStart + margin {
            moveView(to: GuideTime.floorHalfHour(b.start))
        }
        cursor.anchor = max(b.start, viewStart)
    }

    // MARK: Remote

    func move(_ m: Move) {
        if area == .chips {
            switch m {
            case .left: chipIndex = max(chipIndex - 1, 0)
            case .right: chipIndex = min(chipIndex + 1, chipCount - 1)
            // Back down to the cursor as it was left.
            case .down: if !rows.isEmpty { area = .grid }
            case .up: break
            }
            return
        }
        guard !rows.isEmpty else {
            if m == .up || m == .left { area = .chips }
            return
        }
        let row = cursorRow
        switch m {
        case .up, .down:
            let to = row + (m == .up ? -1 : 1)
            guard rows.indices.contains(to) else {
                // Up off the first row: the chips, the cursor kept for coming back down.
                if m == .up { area = .chips }
                return
            }
            cursor.ref = rows[to].id
            let b = blocks(to)
            cursor.block = b.isEmpty ? 0 : GuideTime.blockAt(b, cursor.anchor)
            if to >= rows.count - 15 { loadMore() }
        case .left:
            guard cursor.inGrid else {
                area = .chips
                return
            }
            let b = blocks(row)
            if b.indices.contains(cursor.block - 1) {
                cursor.block -= 1
                reveal(b[cursor.block])
            } else if let first = b.first, first.programme.start < now,
                      clampView(window.start - span) < window.start {
                // The first program in the window is in the past: there may be
                // more before it (catch-up), so the window before. Rows run out
                // of programs where the source's guide does, and left then
                // reaches the channel.
                cursor.anchor = min(first.start, window.start) - 1
                moveView(to: window.start - span)
            } else {
                cursor.inGrid = false
            }
        case .right:
            let b = blocks(row)
            if !cursor.inGrid {
                cursor.inGrid = true
                cursor.block = b.firstIndex { $0.stop > viewStart } ?? 0
                if b.indices.contains(cursor.block) { cursor.anchor = max(b[cursor.block].start, viewStart) }
            } else if b.indices.contains(cursor.block + 1) {
                cursor.block += 1
                reveal(b[cursor.block])
            } else if clampView(window.end) > viewStart {
                // Off the window's right edge: the window after it.
                cursor.anchor = window.end
                moveView(to: window.end - GuideTime.halfHour)
            }
        }
    }
}
