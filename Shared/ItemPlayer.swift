import AetherEngine
import Combine
import Foundation

/// What the library asked to play: a film or an episode, from `startMs` in.
struct PlayItem: Equatable {
    let ref: String
    let kind: String
    /// The film's or the series' name.
    let title: String
    /// For an episode: "S1 · E3 · Its title".
    var subtitle: String?
    var startMs: Int64 = 0
    /// The length the details gave, for the scrubber until the ticket says.
    var runtimeMs: Int64?
    /// A title's trailer file: Reeltinee keeps no watch state for it.
    var trailer = false
    /// The player's detail line: a film's year and
    /// first genre, an episode's own title (`title` is its series').
    var year: Int?
    var genre: String?
    var episodeTitle: String?

    /// The title over the scrubber: an episode's own title, else the film's or series'.
    var heading: String {
        if kind == "episode", let episodeTitle, !episodeTitle.isEmpty { return episodeTitle }
        return title
    }

    /// The line with it: a film's year, genre and length; an episode's
    /// series, S·E and title.
    var detailLine: String? {
        let parts: [String?]
        switch kind {
        case "episode": parts = [title == heading ? nil : title, subtitle]
        case "trailer": parts = [subtitle]
        default: parts = [year.map(String.init), genre, runtimeMs.flatMap { $0 > 0 ? Format.runtime($0 / 1000) : nil }]
        }
        let line = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }
}

/// Plays one film or episode at a time, on the app's one AetherEngine
/// (LivePlayer's), the way Reeltinee's web player does (web/src/lib/player.ts):
///
/// - POST /playback with the app's device profile. Most files come back as
///   a direct ticket, the file itself: the engine reads it with Range and
///   seeks in it locally. The rest come back as an HLS session (remux or
///   transcode) whose time 0 is `start_offset_ms`; a seek there goes to the
///   server, which says whether the playlist restarted (as LivePlayer's
///   catch-up seek).
/// - Progress every 10 s, playing or paused, keeps the ticket alive and
///   is what Reeltinee resumes from; the ticket is stopped with the position
///   on close, and with the full length when it plays to the end, so it
///   counts as watched.
/// - Retries: a ticket the engine refuses before its first
///   frame is asked for again converted; that, and a fresh ticket after a
///   failed server seek, is counted per item with each play's first: at
///   most 2 of a kind (as it is, converted) and 4 in all within 3 minutes,
///   each after a growing wait (0, 2, 4 s). Past that the play stops with
///   `gaveUp`. A ticket let go of is ended once (`release`). A version the
///   viewer picks, and a fresh ticket after Reeltinee ended one, aren't counted.
/// - Streamed copies: a film or episode may list, after its
///   own versions, copies a streaming source has of it (`streamed`). When
///   the owned copy's play ends in an error (its retries spent, or a
///   failure with no other way out) the player asks for the first of them
///   instead, from where it was (`version`, `version_auto`,
///   `streamed_fallback`), and says so. The streamed copy has its own
///   retries (3 in all, 2 of a kind): a refused one is converted, never
///   swapped for another version, and past that the error shows. A busy
///   server or a play Reeltinee stopped is no reason to fall back, nor is a
///   trailer. A ticket that comes back streamed unasked means the server
///   fell back already. A version the viewer picks ends the fallback.
/// - Preferred streamed copies: with the server's
///   prefer_streamed setting, a ticket may come back `streamed_preferred`:
///   the server chose a streamed copy over converting the owned one. That
///   is no fallback (no notice, its version not named again). When it
///   fails here (refused before a frame, or an error that would end the
///   play) the player asks for the owned copy (`owned`, no version,
///   counted toward the item's retries) and says so; only when that fails
///   too does it fall back on a streamed copy as above, never one that
///   failed here.
/// - Low data mode: a ticket asked for while it is on
///   carries `low_data` and the cap (720p, 4 Mbps), and shows a badge. It
///   is read for each ticket, so a change applies to the next one. When it
///   changed since the last ticket, a version Reeltinee chose was
///   chosen for the other mode: the next ticket names none and the server
///   chooses again. A version the viewer picked, or a streamed copy the
///   play fell back on, stays.
/// - Version IDs are opaque: a streamed copy's ID kept from
///   an earlier ticket may open under a new one, and the ticket's selected
///   version is the ID kept from there on.
/// - Copies' lengths: a ticket asked for at a position carried
///   from an earlier one (a fallback, another version, a retry, a fresh
///   ticket) says that ticket's length (`start_duration_ms`), and plays
///   from the ticket's `start_ms`: the server scales the position when the
///   two copies' lengths differ by more than 1%. A play's first ticket,
///   from watch state, says none.
/// - On iPhone a Cast session takes the item over (Cast.swift): the local
///   ticket ends where it got to, a ticket with Chrome's profile plays on
///   the receiver, and its progress is the receiver's time. Its tickets carry
///   the version and the carried start as the engine's do; low data mode
///   is the phone's own data, so they leave it out.
@MainActor
final class ItemPlayer: ObservableObject {
    static let shared = ItemPlayer()

    var engine: AetherEngine { LivePlayer.shared.engine }

    @Published private(set) var item: PlayItem?
    @Published private(set) var playing = false
    @Published private(set) var showsCover = true
    @Published private(set) var message: String?
    /// An HLS seek has gone to the server and the picture isn't there yet.
    @Published private(set) var seekWaiting = false
    /// Counts the plays that ended, so the library reads progress again.
    @Published private(set) var finished = 0
    /// Playing on a Cast receiver rather than the engine.
    @Published private(set) var remote = false
    /// A passing note over the picture (a fallback onto another way of
    /// playing), for 8 seconds.
    @Published private(set) var notice: String?
    /// The ticket playing was asked for in low data mode.
    var lowData: Bool { ticket != nil && ticketLowData }

    private var client: ReeltineeClient?
    @Published private var ticket: Ticket?
    /// How far into the item the player's time 0 is, in ms.
    private var offsetMs: Int64 = 0
    private var seekTarget: Double?
    private var seekTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    /// Fresh tickets after Reeltinee ended one, per play.
    private var restarts = 0
    private var noticeTask: Task<Void, Never>?
    /// Where the last ticket was opened, in item ms: where the play is
    /// until it shows a frame.
    private var lastMs: Int64 = 0
    /// The play's first ticket has been counted toward the item's retries.
    private var asked = false
    /// Ask for the item converted (the engine refused it as it is).
    private var convert = false
    /// The version to name: only one the viewer picked, or the streamed
    /// copy the play fell back on; otherwise the server chooses.
    private var version: String?
    private var versionPicked = false
    /// The streamed copies the last ticket that listed any listed.
    private var streamedVersions: [MediaVersion] = []
    /// The play is on a streamed copy it fell back on: its tickets count
    /// toward `RetryLedger.streamed`, and the request says `streamed_fallback`.
    private var onStreamed = false
    /// The ticket is a streamed copy the server preferred to converting
    /// the owned one: a failure asks for the owned copy.
    private var preferred = false
    /// A preferred streamed copy failed here: the tickets ask for the
    /// owned copy (`owned`).
    private var owned = false
    /// Streamed copies that failed here: never fallen back on.
    private var failedStreamed: Set<String> = []
    /// The ticket was asked for in low data mode.
    private var ticketLowData = false
    /// Low data mode as the play's last ticket was asked for; nil before
    /// its first.
    private var askedLowData: Bool?
    /// The last ticket's length (duration_ms): the copy a position carried
    /// to the next ticket is measured in. 0 before the play's first.
    private var carriedFromMs: Int64 = 0

    /// The tickets asked for each item at a play's start or after a
    /// failure (a streamed copy's apart, under `streamedKey`), for the
    /// app's life.
    private var ledger = RetryLedger()

    private static let streamedKey = "\u{0}streamed"

    static let gaveUp = "This video couldn't be played on this device, even converted. We've stopped trying for now; close the player and try again later, or try another device."
    static let convertFallback = "This device couldn't play the video as it is, so it's being converted."
    static let streamedFallback = "Your copy couldn't be played here, so a streamed copy is playing instead."
    static let ownedFallback = "The streamed copy couldn't be played here, so your own copy is playing instead."
    static let airPlayConvert = "AirPlay can't show this video as it is, so it's being converted for the TV."
    static let airPlayStaysHere = "AirPlay plays this video's sound; its picture stays on this device."

    private init() {
        engine.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self, self.item != nil, !self.remote else { return }
                switch state {
                case .playing: self.playing = true
                case .ended:
                    self.playing = false
                    self.ended()
                case .error(let text):
                    self.playing = false
                    self.engineFailed("This video stopped playing. \(text)", ticket: self.ticket?.id)
                default: self.playing = false
                }
            }
            .store(in: &cancellables)

        engine.$hasFirstFrameReadyForDisplay
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ready in
                guard let self, ready, self.item != nil, !self.remote else { return }
                self.showsCover = false
                self.message = nil
            }
            .store(in: &cancellables)

        #if os(iOS)
        Cast.shared.$playing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                guard let self, self.remote else { return }
                self.playing = on
            }
            .store(in: &cancellables)

        // AirPlay: LivePlayer tells the engine the
        // receiver shows video; this follows what the engine reports.
        engine.$airPlayPictureStaysLocal
            .receive(on: DispatchQueue.main)
            .sink { [weak self] local in self?.airPlayPictureChanged(local) }
            .store(in: &cancellables)
        #endif
    }

    #if os(iOS)
    /// The engine says whether an AirPlay receiver gets the picture. A file
    /// on the software path (VP9, AV1 without a hardware decoder, MPEG-2,
    /// VC-1) draws it on this screen only, so the play asks for the item
    /// converted, from where it is: the server's H.264, which AVPlayer hands
    /// the receiver. It stays converted until the next item.
    private func airPlayPictureChanged(_ staysLocal: Bool) {
        guard item != nil, let ticket else { return }
        switch AirPlayPicture.decide(staysLocal: staysLocal, canMove: engine.airPlayPictureCanMoveToReceiver,
                                     casting: remote, switchable: !convert && !ticket.live) {
        case .switchStream:
            convert = true
            notify(Self.airPlayConvert)
            start(at: here)
        case .staysHere:
            notify(Self.airPlayStaysHere)
        case .fine, .engineMoves:
            break
        }
    }
    #endif

    func play(_ item: PlayItem, client: ReeltineeClient) {
        // One engine: a channel playing gives way.
        if LivePlayer.shared.channel != nil { LivePlayer.shared.close() }
        release()
        self.client = client
        self.item = item
        // Reeltinee Preferred's languages, for the engine's first pick.
        Task { await PlaybackLanguages.shared.load(client) }
        offsetMs = 0
        restarts = 0
        lastMs = item.startMs
        asked = false
        convert = false
        version = nil
        versionPicked = false
        streamedVersions = []
        onStreamed = false
        preferred = false
        owned = false
        failedStreamed = []
        askedLowData = nil
        carriedFromMs = 0
        clearNotice()
        #if os(iOS)
        remote = Cast.shared.claim(self)
        #endif
        start(at: item.startMs)
    }

    /// Whether the ticket plays the file itself (seeks stay on the device).
    var direct: Bool { ticket?.method == "direct" }

    /// The ticket plays a streamed copy, not the owned file.
    var streamed: Bool { ticket?.streamed == true }

    /// The item's versions, for the menu, when it has a choice: the owned
    /// ones first, then the streamed copies.
    var versions: [MediaVersion] {
        guard let all = ticket?.versions, all.count > 1, ticket?.live != true else { return [] }
        return all.filter { $0.streamed != true } + all.filter { $0.streamed == true }
    }

    /// The sizes the ticket offers besides Auto; none on a channel.
    var qualities: [Quality] {
        guard let ticket, !ticket.live else { return [] }
        return ticket.qualities ?? []
    }

    /// Plays at another quality (0 for Auto) from where the play is, kept
    /// for this device. A version Reeltinee chose for the old size is chosen
    /// again, as when low data mode changes.
    func pickQuality(_ height: Int) {
        guard height != QualitySetting.height else { return }
        QualitySetting.height = height
        guard let ticket, !ticket.live else { return }
        lowDataChanged()
        clearNotice()
        start(at: here)
    }

    /// Plays another version from where the play is, unless it is the one
    /// playing. The viewer's pick ends a fallback onto a streamed copy, or
    /// onto the owned one.
    func pickVersion(_ id: String) {
        convert = false
        versionPicked = true
        onStreamed = false
        preferred = false
        owned = false
        version = id
        guard let ticket, !ticket.live else { return }
        if ticket.versions?.first(where: { $0.selected == true })?.id == id { return }
        clearNotice()
        start(at: here)
    }

    /// Seconds into the item; while a seek settles, where it goes.
    var position: Double {
        seekTarget ?? Double(offsetMs) / 1000 + clock
    }

    /// The player's time: the engine's, or the receiver's while casting.
    private var clock: Double {
        #if os(iOS)
        if remote { return Cast.shared.time }
        #endif
        return engine.currentTime
    }

    /// A seek is settling or on its way to the server.
    var seeking: Bool { seekTarget != nil }

    /// The item's length in seconds.
    var duration: Double {
        if let ms = ticket?.durationMs, ms > 0 { return Double(ms) / 1000 }
        if direct, engine.duration > 0 { return engine.duration }
        if let ms = item?.runtimeMs, ms > 0 { return Double(ms) / 1000 }
        return Double(offsetMs) / 1000 + engine.duration
    }

    func togglePause() {
        #if os(iOS)
        if remote { return Cast.shared.togglePause() }
        #endif
        playing ? engine.pause() : engine.play()
    }

    func skip(_ seconds: Double) {
        seek(to: position + seconds)
    }

    /// The intro, recap or preview playing now, up to a second before its
    /// end: what the skip button offers (the web's `skippable`).
    var skippable: Segment? {
        guard let ticket, !ticket.live, !seeking else { return nil }
        let ms = Format.ms(position)
        return ticket.segments?.first { $0.type != "credits" && ms >= $0.startMs && ms < $0.endMs - 1000 }
    }

    func skipSegment() {
        guard let segment = skippable else { return }
        seek(to: Double(segment.endMs) / 1000)
    }

    /// An episode in its credits (a credits segment in the second half),
    /// or else in its last 30 seconds: offer the next one (the web's
    /// `upNextAt`).
    var offersNext: Bool {
        guard let item, item.kind == "episode", let ticket, !ticket.live, !showsCover else { return false }
        let dur = Format.ms(duration)
        let at: Int64?
        if let credits = ticket.segments?.first(where: { $0.type == "credits" && (dur <= 0 || $0.startMs >= dur / 2) }) {
            at = credits.startMs
        } else {
            at = dur > 60_000 ? dur - 30_000 : nil
        }
        guard let at else { return false }
        return Format.ms(position) >= at
    }

    /// Next episode now: this one counts as watched, as when it ends.
    func playNext() {
        guard offersNext else { return }
        engine.pause()
        ended()
    }

    /// Presses in quick succession add up. A direct ticket seeks in the
    /// file; an HLS session asks the server, which moves it and says where
    /// the player's time 0 now is, restarting the playlist when the target
    /// is past what has been written or before its start.
    func seek(to seconds: Double) {
        guard let ticket, let client else { return }
        let target = min(max(seconds, 0), max(duration - 1, 0))
        seekTarget = target
        seekTask?.cancel()
        if ticket.method == "direct" {
            seekTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self else { return }
                await self.seekPlayer(to: target)
                if !Task.isCancelled { self.seekTarget = nil }
            }
            return
        }
        seekTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            self.seekWaiting = true
            defer { if !Task.isCancelled { self.seekWaiting = false } }
            do {
                let res = try await client.seek(ticket.id, positionMs: Format.ms(target))
                guard !Task.isCancelled, self.ticket?.id == ticket.id else { return }
                self.offsetMs = res.offsetMs
                let local = max(target - Double(res.offsetMs) / 1000, 0)
                if res.restarted {
                    try await self.reload(client.url(ticket.url), at: local)
                } else {
                    await self.seekPlayer(to: local)
                }
            } catch is CancellationError {
                return
            } catch {
                // The server may have moved the session before the answer
                // was lost: a fresh ticket from the target.
                guard !Task.isCancelled, self.ticket?.id == ticket.id else { return }
                self.seekTarget = nil
                self.start(at: Format.ms(target), retry: true)
                return
            }
            if !Task.isCancelled { self.seekTarget = nil }
        }
    }

    /// Seeks the engine, or the receiver while casting.
    private func seekPlayer(to local: Double) async {
        #if os(iOS)
        if remote { return Cast.shared.seek(to: local) }
        #endif
        await engine.seek(to: local)
    }

    /// Loads a restarted HLS session again at `local`, here or on the receiver.
    private func reload(_ url: URL, at local: Double) async throws {
        #if os(iOS)
        if remote { return Cast.shared.reload(at: local) }
        #endif
        engine.stop()
        try await engine.load(url: url, startPosition: local > 0.5 ? local : nil, options: loadOptions)
    }

    /// The engine picks its first audio and subtitles by the account's
    /// playback languages (Reeltinee Preferred; Apple TV
    /// too).
    private var loadOptions: LoadOptions {
        var options = LoadOptions()
        options.follow(PlaybackLanguages.shared.prefs)
        return options
    }

    func close() {
        let at = Format.ms(position)
        seekTask?.cancel()
        startTask?.cancel()
        progressTask?.cancel()
        seekTarget = nil
        seekWaiting = false
        #if os(iOS)
        PictureInPicture.shared.stop()
        Cast.shared.release(self)
        #endif
        remote = false
        engine.stop()
        release(at: at)
        item = nil
        message = nil
        clearNotice()
        showsCover = true
        playing = false
        finished += 1
    }

    // MARK: -

    /// A new ticket from `ms`. `retry`: asked for because one failed, so
    /// it counts toward the item's retries.
    private func start(at ms: Int64, retry: Bool = false) {
        let at = Format.ms(position)
        startTask?.cancel()
        progressTask?.cancel()
        seekTask?.cancel()
        seekTarget = nil
        seekWaiting = false
        // Stop reading before Reeltinee ends the old ticket.
        if ticket != nil { engine.stop() }
        release(at: at)
        showsCover = true
        message = nil
        guard let item, let client else { return }
        startTask = Task { [weak self] in
            await self?.open(item, at: ms, client: client, retry: retry)
        }
    }

    private func open(_ item: PlayItem, at ms: Int64, client: ReeltineeClient, retry: Bool) async {
        let path: RetryLedger.Path = convert ? .convert : .asIs
        if retry || !asked {
            let key = item.ref + (onStreamed ? Self.streamedKey : "")
            if retry {
                let plan = ledger.plan(key, path: path, limits: onStreamed ? RetryLedger.streamed : RetryLedger.owned,
                                       now: Date())
                guard plan.ok else {
                    giveUp(at: ms)
                    return
                }
                if plan.wait > 0 {
                    try? await Task.sleep(for: .seconds(plan.wait))
                    if Task.isCancelled { return }
                }
            }
            asked = true
            ledger.record(key, path: path, at: Date())
        }
        // Read for each ticket: a change of network or setting applies here.
        // Low data is the phone's own data: a receiver's ticket leaves it out.
        let lowData = !remote && LowData.shared.on
        if let last = askedLowData, last != lowData { lowDataChanged() }
        // Only a version the viewer picked, or the streamed copy the play
        // fell back on, is named.
        let fallback = onStreamed && !versionPicked
        // A position carried from an earlier ticket is in that copy's time:
        // its length goes with it, for the server to scale.
        let fromMs: Int64? = carriedFromMs > 0 && ms > 0 ? carriedFromMs : nil
        var ticket: Ticket?
        for _ in 0..<8 {
            do {
                if remote {
                    ticket = try await client.castTicket(item.ref, startMs: ms, startDurationMs: fromMs,
                                                         trailer: item.trailer, version: version,
                                                         versionAuto: !versionPicked, streamedFallback: fallback,
                                                         owned: owned)
                } else {
                    ticket = try await client.playItem(item.ref, startMs: ms, startDurationMs: fromMs,
                                                       trailer: item.trailer, version: version,
                                                       versionAuto: !versionPicked, streamedFallback: fallback,
                                                       convert: convert, lowData: lowData, owned: owned,
                                                       maxHeight: QualitySetting.height)
                }
                break
            } catch ClientError.busy(let wait) {
                message = ClientError.busy(retryAfter: wait).errorDescription
                try? await Task.sleep(for: .seconds(min(max(wait, 1), 30)))
                if Task.isCancelled { return }
            } catch {
                if Task.isCancelled { return }
                fail(Self.startError(error), at: ms, fallback: !Self.busy(error))
                return
            }
        }
        guard let ticket else {
            if !Task.isCancelled { message = "The server stayed busy. Try again in a minute." }
            return
        }
        // Where this copy starts: the server's start_ms (ms, or that scaled
        // to its length), or ms from an older server.
        let at = ticket.live ? ms : (ticket.startMs ?? ms)
        guard !Task.isCancelled, self.item == item else {
            // Closed while the ticket was being opened: end it at once.
            await client.stop(ticket.id, positionMs: at)
            return
        }
        if !ticket.live { carriedFromMs = ticket.durationMs ?? 0 }
        askedLowData = lowData
        lastMs = at
        let streamed = ticket.versions?.filter { $0.streamed == true } ?? []
        if !streamed.isEmpty { streamedVersions = streamed }
        // The server chose a streamed copy over converting the owned one: no
        // fallback, and its version isn't named again.
        preferred = ticket.streamedPreferred == true && ticket.streamed == true && !versionPicked && !onStreamed
        if ticket.streamed == true, !versionPicked, !onStreamed, !preferred {
            // The server fell back on a streamed copy: the owned one failed
            // there. Its tickets from here on name that copy.
            onStreamed = true
            version = ticket.versions?.first(where: { $0.selected == true && $0.streamed == true })?.id
            notify(Self.streamedFallback)
        }
        // A version kept from an earlier ticket opened under another ID:
        // the selected one is the ID from here on (IDs are opaque). On a
        // fallback, only a streamed copy takes the place of the one named.
        if let named = version, let selected = ticket.versions?.first(where: { $0.selected == true }),
           selected.id != named, !onStreamed || selected.streamed == true {
            version = selected.id
        }
        ticketLowData = lowData
        self.ticket = ticket
        offsetMs = ticket.startOffsetMs ?? 0
        startProgress(ticket.id, client: client)

        let url = await client.url(ticket.url)
        let local = max(Double(at - offsetMs) / 1000, 0)
        #if os(iOS)
        if remote {
            Cast.shared.load(CastMedia(ticket: ticket, url: url, startTime: local,
                                       title: item.title, subtitle: item.subtitle))
            showsCover = false
            message = nil
            return
        }
        #endif
        do {
            try await engine.load(url: url, startPosition: local > 0.5 ? local : nil, options: loadOptions)
        } catch is CancellationError {
            return // a newer start or a close replaced this load
        } catch {
            if !Task.isCancelled { engineFailed("This video didn't start. \(error.localizedDescription)", ticket: ticket.id) }
        }
    }

    private static func startError(_ error: Error) -> String {
        if let e = error as? ClientError, case .server(let status, let code, _) = e,
           status == 415 || code == "unplayable" {
            return "This video can't be played on this device."
        }
        return error.localizedDescription
    }

    /// The server is busy with other plays (its conversion limit): no
    /// reason to fall back on a streamed copy.
    private static func busy(_ error: Error) -> Bool {
        guard let e = error as? ClientError else { return false }
        switch e {
        case .busy: return true
        case .server(let status, let code, _): return status == 503 || code == "busy"
        default: return false
        }
    }

    /// Where the play is, in item ms: until the ticket shows a frame,
    /// where it was opened.
    private var here: Int64 { showsCover ? lastMs : Format.ms(position) }

    /// The engine failed on ticket `id`. A streamed copy the server
    /// preferred gives way to the owned copy. Before its first frame it is
    /// a refusal: the same again converted, unless it was converted
    /// already. Otherwise the play stops with the error, or falls back.
    private func engineFailed(_ text: String, ticket id: String?) {
        guard let ticket, ticket.id == id else { return }
        if fallBackOnOwned(at: here) { return }
        if showsCover, !convert, !ticket.live {
            convert = true
            notify(Self.convertFallback)
            start(at: here, retry: true)
            return
        }
        fail(text)
    }

    /// Low data mode changed since the last ticket: a version Reeltinee chose
    /// (not the viewer's pick, nor a streamed copy the play fell back on)
    /// was chosen for the other mode, so the next ticket names none and
    /// the server chooses again. The audio and subtitle are
    /// the engine's, chosen on the device, so nothing of theirs is named.
    private func lowDataChanged() {
        guard !versionPicked, !onStreamed else { return }
        version = nil
        // A streamed copy the server preferred is chosen again, or not.
        preferred = false
    }

    /// The item's retries are spent: the play stops, saying so, unless a
    /// streamed copy can play instead.
    private func giveUp(at ms: Int64) {
        if fallBackOnStreamed(at: ms) { return }
        message = Self.gaveUp
    }

    /// The play stops with an error, its ticket ended, unless (fallback) a
    /// streamed copy can play instead.
    private func fail(_ text: String, at ms: Int64? = nil, fallback: Bool = true) {
        let at = ms ?? here
        if fallback, fallBackOnStreamed(at: at) { return }
        progressTask?.cancel()
        if ticket != nil { engine.stop() }
        release(at: at)
        lastMs = at
        showsCover = true
        message = text
    }

    /// Plays the first streamed copy the last ticket listed instead of the
    /// owned copy, from `ms`, with its own retries; never one that failed
    /// here. False when there is none, the play is on one already, or it's
    /// a trailer or live.
    private func fallBackOnStreamed(at ms: Int64) -> Bool {
        guard let item, !item.trailer, !onStreamed, ticket?.live != true, ticket?.streamed != true,
              let copy = streamedVersions.first(where: { !failedStreamed.contains($0.id) }) else { return false }
        // A streamed copy the viewer picked failed: the error, not another.
        if versionPicked, let version, streamedVersions.contains(where: { $0.id == version }) { return false }
        onStreamed = true
        preferred = false
        owned = false
        convert = false
        version = copy.id
        versionPicked = false
        notify(Self.streamedFallback)
        start(at: ms, retry: true)
        return true
    }

    /// A streamed copy the server preferred failed here: asks for the owned
    /// copy instead (`owned`, no version) from `ms`, counted toward the
    /// item's retries. False when the ticket isn't a preferred copy.
    private func fallBackOnOwned(at ms: Int64) -> Bool {
        guard preferred, let ticket, ticket.streamed == true, !ticket.live else { return false }
        if let id = ticket.versions?.first(where: { $0.selected == true })?.id { failedStreamed.insert(id) }
        preferred = false
        owned = true
        convert = false
        version = nil
        notify(Self.ownedFallback)
        start(at: ms, retry: true)
        return true
    }

    private func notify(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private func clearNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        notice = nil
    }

    /// Every 10 s, as the web player does. A ticket Reeltinee has ended (it
    /// lets a long-paused session go) gets a fresh one from where it was.
    private func startProgress(_ id: String, client: ReeltineeClient) {
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { return }
                let ms = Format.ms(self.position)
                do {
                    try await client.progress(id, positionMs: ms, paused: !self.playing)
                } catch ClientError.server(let status, _, _) where status == 404 || status == 410 {
                    guard !Task.isCancelled, self.ticket?.id == id else { return }
                    self.ticketEnded()
                    return
                } catch {}
            }
        }
    }

    private func ticketEnded() {
        let at = Format.ms(position)
        ticket = nil
        guard restarts < 3 else {
            message = "The server ended this video. Close it and play it again."
            return
        }
        restarts += 1
        start(at: at)
    }

    /// Played to the end: the ticket ends at the full length, so Reeltinee marks
    /// it watched, and an episode goes on to the next one.
    private func ended() {
        guard let item, let client, let ticket else { return }
        let end = Format.ms(duration)
        self.ticket = nil
        progressTask?.cancel()
        Task { await client.stop(ticket.id, positionMs: end) }
        guard item.kind == "episode" else {
            close()
            return
        }
        showsCover = true
        message = "Up next…"
        Task { [weak self] in
            let next = try? await client.nextEpisode(item.ref)
            guard let self, self.item == item else { return }
            guard let episode = next?.item else {
                self.close()
                return
            }
            self.play(PlayItem(ref: episode.ref, kind: "episode", title: item.title,
                               subtitle: Format.episode(season: next?.season, number: episode.number, title: episode.title)),
                      client: client)
        }
    }

    /// Ends the ticket where it got to (nil: where the player is).
    private func release(at ms: Int64? = nil) {
        guard let ticket, let client else { return }
        let at = ms ?? Format.ms(position)
        self.ticket = nil
        Task { await client.stop(ticket.id, positionMs: at) }
    }
}

#if os(iOS)
extension ItemPlayer: CastHost {
    func castBegan() {
        guard item != nil, !remote else { return }
        // The local ticket ends where it got to; the receiver's starts there.
        let at = here
        seekTask?.cancel()
        seekTarget = nil
        PictureInPicture.shared.stop()
        if ticket != nil { engine.stop() }
        release(at: at)
        remote = true
        start(at: at)
    }

    func castEnded() {
        guard remote else { return }
        // The receiver's last time, before the clock goes back to the engine.
        let at = here
        seekTask?.cancel()
        seekTarget = nil
        release(at: at)
        remote = false
        playing = false
        guard item != nil else { return }
        start(at: at)
    }

    func castFinished() {
        guard remote else { return }
        ended()
    }
}
#endif
