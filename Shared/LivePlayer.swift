import AetherEngine
import Combine
import Foundation
import UIKit

/// Plays one Reeltinee channel at a time through the app's one AetherEngine.
///
/// Reeltinee hands out a playback ticket per viewer; with `raw: true` a
/// channel's ticket carries `raw_url`, the source's own stream as 1 s
/// MPEG-TS HLS, which the engine decodes on the device (broadcast MPEG-2
/// included). The ticket stays alive while the app reports progress, and a
/// retune asks Reeltinee for a fresh ticket rather than reloading the old URL.
/// On iPhone a Cast session takes the channel over (Cast.swift) with a
/// ticket of its own in Chrome's profile, the HLS the web casts.
///
/// A live channel recovers by itself when its upstream stalls or reconnects
///: the engine's own `liveSourceReset`, a ticket the
/// server ended, a failed retune, or the picture not moving for
/// `stallSeconds` while it should all ask for a retune, which keeps the
/// channel and follows `RetuneSchedule`. Meanwhile `reconnecting` is set and
/// the player says so instead of holding a frozen frame.
@MainActor
final class LivePlayer: ObservableObject {
    static let shared = LivePlayer()

    let engine: AetherEngine

    @Published private(set) var channel: Channel?
    @Published private(set) var playing = false
    @Published private(set) var showsCover = true
    @Published private(set) var message: String?
    /// The past program playing from the channel's archive; nil when live.
    @Published private(set) var catchup: Programme?
    /// A catch-up seek has gone to the server and the picture isn't there yet.
    @Published private(set) var seekWaiting = false
    /// The sound is off; it stays off across channels until turned back on.
    @Published private(set) var muted = false
    /// Playing on a Cast receiver rather than the engine.
    @Published private(set) var remote = false
    /// The channel stalled or dropped and is being got back.
    @Published private(set) var reconnecting = false

    /// The server the channel plays from, for the overlay's artwork.
    private(set) var client: ReeltineeClient?
    private var ticket: Ticket?
    /// Where in the program a catch-up's next ticket starts, in ms.
    private var resumeMs: Int64 = 0
    /// How far into the program the player's time 0 is, in ms.
    private var offsetMs: Int64 = 0
    private var seekTarget: Double?
    private var seekTask: Task<Void, Never>?
    private var tuneTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    // One retune in flight, planned by `RetuneSchedule`.
    private var retuneInFlight = false
    private var retuneWait: Task<Void, Never>?
    /// A retune that failed while in flight: the next is asked for once it ends.
    private var pendingRetune: String?
    private var schedule = RetuneSchedule()

    // The stall watchdog (`watch()`).
    /// A live picture that hasn't moved for this long, while it should, is retuned.
    static let stallSeconds: TimeInterval = 15
    /// A tune that has its ticket but no picture after this long is retuned.
    static let startSeconds: TimeInterval = 30
    /// The picture not moving for this long shows as reconnecting.
    static let reconnectingAfter: TimeInterval = 2.5
    private var watchTask: Task<Void, Never>?
    /// This channel has shown a picture since the viewer chose it.
    private var hadPicture = false
    /// The viewer paused: a still picture is theirs, not a stall.
    private var viewerPaused = false
    private var lastClock: Double = -1
    private var lastProgressAt = Date()
    /// When the picture began moving without a stall since.
    private var progressingSince: Date?
    private var tuneStartedAt = Date()

    /// The engine plays the ticket's raw ingest, not the server's HLS.
    private var playingRaw = false
    /// Channels leave the raw ingest while AirPlay would get no picture from it.
    private var airPlay = AirPlayLiveStream()

    private init() {
        do {
            engine = try AetherEngine()
        } catch {
            fatalError("AetherEngine init failed: \(error)")
        }
        #if os(tvOS)
        // The app plays no audio of its own; hand the audio session back on stop.
        engine.deactivatesAudioSessionOnStop = true
        #endif

        // Subscribed before the first load: the subject has no replay.
        engine.liveSourceReset
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self, !self.remote else { return }
                self.retune("the engine gave the source up")
            }
            .store(in: &cancellables)

        engine.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self, !self.remote else { return }
                switch state {
                case .playing: self.playing = true
                case .error(let text):
                    self.playing = false
                    // A live channel that played tries again; anything else says why it stopped.
                    if self.catchup == nil, self.hadPicture, self.channel != nil {
                        self.retune("the engine failed: \(text)")
                    } else {
                        self.message = "This channel stopped playing. \(text)"
                    }
                default: self.playing = false
                }
            }
            .store(in: &cancellables)

        // Lift the cover on the first frame, not on .playing (an intent on the native path).
        engine.$hasFirstFrameReadyForDisplay
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ready in
                if ready, let self, !self.remote {
                    self.showsCover = false
                    self.message = nil
                    self.hadPicture = true
                    self.lastProgressAt = Date()
                }
            }
            .store(in: &cancellables)

        // Back from the background the picture has been still for as long as
        // the app was away: the engine gets its own chance to catch up first.
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.lastProgressAt = Date()
                self?.progressingSince = nil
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

        // AirPlay. The picker offers video devices first
        // (PlayOnSheet's AVRoutePickerView), and iOS can't tell an Apple TV
        // from a HomePod, so a wireless AirPlay route counts as a receiver
        // that shows video: interlaced H.264 then takes the route that hands
        // it the picture (AE#1070). On a HomePod that costs only this
        // screen's deinterlacing. The engine reads it at each load and on
        // every route change.
        engine.setAirPlayReceiverShowsVideo(true)
        engine.$airPlayPictureStaysLocal
            .receive(on: DispatchQueue.main)
            .sink { [weak self] local in self?.airPlayPictureChanged(local) }
            .store(in: &cancellables)
        AirPlayRoute.shared.$name
            .receive(on: DispatchQueue.main)
            .sink { [weak self] name in self?.airPlay.routeChanged(airPlay: name != nil) }
            .store(in: &cancellables)
        #endif
    }

    #if os(iOS)
    /// The engine says whether an AirPlay receiver gets this channel's
    /// picture. The raw ingest on the software path (broadcast MPEG-2) draws
    /// it on this screen only, so the channel asks again for the server's
    /// HLS, which AVPlayer hands the receiver; channels after it start there
    /// while AirPlay holds the sound.
    private func airPlayPictureChanged(_ staysLocal: Bool) {
        guard channel != nil, ticket != nil else { return }
        switch AirPlayPicture.decide(staysLocal: staysLocal, canMove: engine.airPlayPictureCanMoveToReceiver,
                                     casting: remote, switchable: playingRaw) {
        case .switchStream:
            airPlay.switched()
            start()
        case .fine, .engineMoves, .staysHere:
            break
        }
    }
    #endif

    /// The guide's channels in its order, for channel up and down.
    private(set) var lineup: [Channel] = []

    func play(_ channel: Channel, client: ReeltineeClient, lineup: [Channel]? = nil, catchup: Programme? = nil) {
        self.client = client
        self.channel = channel
        self.catchup = catchup
        // Reeltinee Preferred's languages, for the engine's first pick.
        Task { await PlaybackLanguages.shared.load(client) }
        // Home's hero and its On now row go by the channels played lately.
        RecentChannels.remember(channel.ref, server: client.serverKey)
        resumeMs = 0
        if let lineup { self.lineup = lineup }
        resetRecovery()
        #if os(iOS)
        remote = Cast.shared.claim(self)
        #endif
        start()
    }

    /// The channel `by` steps along the lineup, wrapping round.
    func step(_ by: Int) {
        guard let channel, let client, lineup.count > 1,
              let i = lineup.firstIndex(where: { $0.ref == channel.ref }) else { return }
        play(lineup[((i + by) % lineup.count + lineup.count) % lineup.count], client: client)
    }

    // MARK: Catch-up

    /// Seconds into the catch-up program; while a seek settles, where it goes.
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

    /// A catch-up seek is settling or on its way to the server.
    var seeking: Bool { seekTarget != nil }

    /// The catch-up program's length in seconds.
    var duration: Double {
        if let ms = ticket?.durationMs, ms > 0 { return Double(ms) / 1000 }
        return engine.duration
    }

    /// Seeks as Reeltinee's web player does: presses in quick succession add up,
    /// then the server moves the session (POST /seek) and says where the
    /// player's time 0 now is, restarting the playlist when the target is
    /// past what has been written or before its start.
    func seek(to seconds: Double) {
        guard catchup != nil, let ticket, let client else { return }
        let target = min(max(seconds, 0), max(duration - 1, 0))
        seekTarget = target
        seekTask?.cancel()
        seekTask = Task { [weak self] in
            // Long enough for a remote's presses in a row to add up.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            self.seekWaiting = true
            defer { if !Task.isCancelled { self.seekWaiting = false } }
            do {
                let res = try await client.seek(ticket.id, positionMs: Format.ms(target))
                guard !Task.isCancelled, self.ticket?.id == ticket.id else { return }
                self.offsetMs = res.offsetMs
                let local = max(target - Double(res.offsetMs) / 1000, 0)
                let url = await client.url(ticket.url)
                #if os(iOS)
                if self.remote {
                    if res.restarted {
                        Cast.shared.reload(at: local)
                    } else {
                        Cast.shared.seek(to: local)
                    }
                    self.seekTarget = nil
                    return
                }
                #endif
                if res.restarted {
                    self.engine.stop()
                    try await self.engine.load(url: url, startPosition: local > 0.5 ? local : nil, options: LoadOptions())
                } else {
                    await self.engine.seek(to: local)
                }
                try await self.settle(at: local, url: url)
            } catch ClientError.server(let status, _, _) where status == 404 || status == 410 {
                guard !Task.isCancelled else { return }
                self.resumeMs = Format.ms(target)
                self.ticketEnded(ticket.id)
            } catch {
                // The server may have moved the session before the answer was
                // lost, so the playlist and offset can't be trusted: a fresh
                // ticket from the target.
                guard !Task.isCancelled, self.ticket?.id == ticket.id else { return }
                self.resumeMs = Format.ms(target)
                self.seekTarget = nil
                self.start()
                return
            }
            if !Task.isCancelled { self.seekTarget = nil }
        }
    }

    /// Makes sure the engine is at `local`: a seek past the end of the
    /// playlist written so far can come back to where it was (seen on Apple
    /// TV), so wait for the playlist to reach it and seek again, and as a
    /// last resort reload the playlist there.
    private func settle(at local: Double, url: URL) async throws {
        func near() -> Bool { abs(engine.currentTime - local) < 4 }
        try await Task.sleep(for: .seconds(1.5))
        if near() { return }
        for _ in 0..<15 where engine.duration < local + 2 {
            try await Task.sleep(for: .seconds(1))
        }
        await engine.seek(to: local)
        try await Task.sleep(for: .seconds(1.5))
        if near() { return }
        engine.stop()
        try await engine.load(url: url, startPosition: local > 0.5 ? local : nil, options: LoadOptions())
    }

    func skip(_ seconds: Double) {
        seek(to: position + seconds)
    }

    #if os(iOS)
    // MARK: Live window

    /// How far back live TV can be paused and scrubbed when the ticket
    /// doesn't say (`live_window_seconds`, from REELTINEE_LIVE_WINDOW; absent
    /// for passthrough and from older servers): the server's default, 3
    /// minutes. The engine keeps that much of what it has played, and the
    /// scrubber covers what it holds.
    static let liveWindowSeconds: Double = 180

    /// The live window and where the picture is in it; nil for catch-up,
    /// on a Cast device, or before the engine holds any of it.
    var liveWindow: LiveWindowState? {
        guard catchup == nil, !remote, !showsCover, engine.isLive,
              let range = engine.seekableLiveRange else { return nil }
        let end = max(range.upperBound, engine.liveEdgeTime)
        guard end - range.lowerBound >= 1 else { return nil }
        let at = min(max(end - engine.behindLiveSeconds, range.lowerBound), end)
        return LiveWindowState(start: range.lowerBound, end: end, at: at, atEdge: engine.isAtLiveEdge)
    }

    private var liveSeekTask: Task<Void, Never>?

    /// Moves the picture to `seconds` in the live window; a drag's changes
    /// settle before the engine seeks.
    func seekLive(to seconds: Double) {
        guard let w = liveWindow else { return }
        let target = min(max(seconds, w.start), w.end)
        liveSeekTask?.cancel()
        liveSeekTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.lastProgressAt = Date()
            await self.engine.seek(to: target)
        }
    }

    /// Back 10 s or forward 30 s in the live window.
    func skipLive(_ seconds: Double) {
        guard let w = liveWindow else { return }
        seekLive(to: w.at + seconds)
    }

    /// Back to the live edge.
    func jumpToLive() {
        liveSeekTask?.cancel()
        lastProgressAt = Date()
        Task { await engine.seekToLiveEdge() }
    }
    #endif

    func togglePause() {
        #if os(iOS)
        if remote { return Cast.shared.togglePause() }
        #endif
        if playing {
            viewerPaused = true
            engine.pause()
        } else {
            viewerPaused = false
            lastProgressAt = Date()
            engine.play()
        }
    }

    /// The viewer paused or played in the Apple TV's own controls, which
    /// act on the AVPlayer directly: a paused picture is theirs, not a stall.
    func noteViewerPause(_ paused: Bool) {
        guard channel != nil else { return }
        viewerPaused = paused
        if !paused { lastProgressAt = Date() }
    }

    func toggleMute() {
        muted.toggle()
        // The engine remembers the volume across loads.
        engine.volume = muted ? 0 : 1
    }

    func close() {
        seekTask?.cancel()
        seekTarget = nil
        seekWaiting = false
        tuneTask?.cancel()
        progressTask?.cancel()
        resetRecovery()
        watchTask?.cancel()
        watchTask = nil
        #if os(iOS)
        PictureInPicture.shared.stop()
        Cast.shared.release(self)
        #endif
        remote = false
        engine.stop()
        release()
        channel = nil
        message = nil
        showsCover = true
    }

    // MARK: -

    private func start() {
        tuneTask?.cancel()
        progressTask?.cancel()
        // Stop reading before Reeltinee revokes the old ticket, or the old stream
        // fails loudly while the next one starts.
        if ticket != nil { engine.stop() }
        seekTask?.cancel()
        seekTarget = nil
        seekWaiting = false
        release()
        playingRaw = false
        showsCover = true
        message = nil
        lastClock = -1
        lastProgressAt = Date()
        progressingSince = nil
        tuneStartedAt = Date()
        guard let channel, let client else { return }
        tuneTask = Task { [weak self] in
            await self?.tune(channel, client: client)
        }
        if watchTask == nil {
            watchTask = Task { [weak self] in await self?.watch() }
        }
    }

    private func tune(_ channel: Channel, client: ReeltineeClient) async {
        // Reeltinee starts one unprobed channel per viewer at a time; a 429 says
        // when to ask again.
        var ticket: Ticket?
        for _ in 0..<12 {
            do {
                ticket = try await remote ? client.castTicket(channel.ref, catchup: catchup, startMs: resumeMs)
                                          : client.play(channel.ref, catchup: catchup, startMs: resumeMs,
                                                        raw: airPlay.wantsRaw(catchup: catchup != nil))
                break
            } catch ClientError.busy(let wait) {
                message = ClientError.busy(retryAfter: wait).errorDescription
                try? await Task.sleep(for: .seconds(min(max(wait, 1), 30)))
                if Task.isCancelled { return }
            } catch {
                if Task.isCancelled { return }
                // Getting a channel back that played: the server may be
                // waiting on the same stalled upstream. Try again later.
                if recovering { return retuneLater("the server didn't answer: \(error.localizedDescription)") }
                message = error.localizedDescription
                return
            }
        }
        guard let ticket, !Task.isCancelled else {
            if let ticket {
                // A newer tune or a close replaced this one while the ticket
                // was being opened: end it now rather than leave the server's
                // session running until it times out. In
                // its own task, as this one's requests are canceled.
                let id = ticket.id
                Task { await client.stop(id) }
            }
            if !Task.isCancelled {
                if recovering { return retuneLater("the server stayed busy") }
                message = "The server stayed busy. Try again in a minute."
            }
            return
        }
        self.ticket = ticket
        offsetMs = ticket.startOffsetMs ?? 0
        startProgress(ticket.id, client: client)

        #if os(iOS)
        if remote {
            let url = await client.url(ticket.url)
            Cast.shared.load(CastMedia(ticket: ticket, url: url, startTime: Double(resumeMs - offsetMs) / 1000,
                                       title: catchup?.title ?? channel.title,
                                       subtitle: catchup == nil ? channel.now?.title : channel.title))
            showsCover = false
            message = nil
            return
        }
        #endif
        let raw = airPlay.wantsRaw(catchup: catchup != nil) ? ticket.rawUrl : nil
        playingRaw = raw != nil
        let url = await client.url(raw ?? ticket.url)
        do {
            if catchup != nil {
                try await engine.load(url: url, options: LoadOptions())
                return
            }
            // The default (loopback) path: a live remote playlist is rerouted
            // to the engine's own ingest, which decodes what AVPlayer can't.
            var options = LoadOptions(isLive: true, liveJoinProfile: .fastZap)
            #if os(iOS)
            // The window the server keeps, to pause and scrub back in.
            options.dvrWindowSeconds = ticket.liveWindowSeconds.flatMap { $0 > 0 ? $0 : nil } ?? Self.liveWindowSeconds
            #endif
            // The account's playback languages (Apple TV too).
            options.follow(PlaybackLanguages.shared.prefs)
            try await engine.load(url: url, options: options)
        } catch is CancellationError {
            return // a newer tune or a close replaced this load
        } catch {
            if recovering { return retuneLater("the channel didn't load: \(error.localizedDescription)") }
            message = "\(catchup == nil ? "This channel" : "This program") didn't start. \(error.localizedDescription)"
        }
    }

    /// Getting back a live channel that played, rather than starting one.
    private var recovering: Bool { catchup == nil && hadPicture && !remote }

    /// A retune that failed asks for the next one once this one's task has ended.
    private func retuneLater(_ reason: String) {
        if retuneInFlight {
            pendingRetune = reason
        } else {
            retune(reason)
        }
    }

    /// Reeltinee ends a ticket after 90 s without word from the player. The
    /// reports run off the main actor so a stalled player (an audio device
    /// that won't start) still keeps the ticket; a ticket Reeltinee has ended
    /// (404) gets a fresh one.
    private func startProgress(_ id: String, client: ReeltineeClient) {
        let started = Date()
        progressTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { return }
                // Live: time since the start. Catch-up: where in the program,
                // read on the main actor (Reeltinee writes no watch state for it).
                let live = Int64(Date().timeIntervalSince(started) * 1000)
                let (ms, paused) = await self?.report(live: live) ?? (live, false)
                do {
                    try await client.progress(id, positionMs: ms, paused: paused)
                } catch ClientError.server(let status, _, _) where status == 404 || status == 410 {
                    await self?.ticketEnded(id)
                    return
                } catch {}
            }
        }
    }

    private func report(live: Int64) -> (Int64, Bool) {
        guard catchup != nil else { return (live, false) }
        return (Format.ms(position), !playing)
    }

    private func ticketEnded(_ id: String) {
        guard ticket?.id == id else { return }
        if catchup != nil, seekTarget == nil { resumeMs = Format.ms(position) }
        seekTarget = nil
        ticket = nil
        retune("the server ended the ticket")
    }

    private func release() {
        guard let ticket, let client else { return }
        self.ticket = nil
        Task { await client.stop(ticket.id) }
    }

    /// Asks for the channel again, keeping it, when `RetuneSchedule` allows:
    /// one retune waiting or in flight at a time.
    private func retune(_ reason: String) {
        guard channel != nil, !remote, retuneWait == nil, !retuneInFlight else { return }
        switch schedule.plan(now: Date(), hadPicture: hadPicture) {
        case .giveUp:
            reconnecting = false
            tuneTask?.cancel()
            progressTask?.cancel()
            engine.stop()
            release()
            showsCover = true
            message = hadPicture
                ? "\(channel?.title ?? "This channel") isn't coming back right now. Choose it again to try once more."
                : "The channel keeps dropping. Try it again in a moment."
        case .after(let wait):
            if hadPicture { reconnecting = true }
            retuneWait = Task { [weak self] in
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard let self, !Task.isCancelled else { return }
                self.retuneWait = nil
                self.retuneNow()
            }
        }
    }

    private func retuneNow() {
        guard channel != nil, !remote else { return }
        retuneInFlight = true
        schedule.record(at: Date())
        start()
        let task = tuneTask
        Task { [weak self] in
            await task?.value
            guard let self else { return }
            self.retuneInFlight = false
            if let reason = self.pendingRetune {
                self.pendingRetune = nil
                self.retune(reason)
            }
        }
    }

    /// A new channel, a close or a Cast hand-over: no trouble carried over.
    private func resetRecovery() {
        retuneWait?.cancel()
        retuneWait = nil
        pendingRetune = nil
        schedule = RetuneSchedule()
        hadPicture = false
        viewerPaused = false
        reconnecting = false
    }

    /// The stall watchdog, twice a second while a channel is open: a live
    /// picture that should be moving and isn't shows as reconnecting after
    /// `reconnectingAfter` and is retuned after `stallSeconds`, which backs up
    /// the engine's own recovery (it asks after about 12 s of a starved
    /// source); a tune with its ticket but no picture is retuned after
    /// `startSeconds`. Playing for `RetuneSchedule.healthyAfter` is a recovery.
    private func watch() async {
        while !Task.isCancelled, channel != nil {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            tick(now: Date())
        }
        watchTask = nil
    }

    private func tick(now: Date) {
        guard channel != nil, !remote, catchup == nil else {
            reconnecting = false
            return
        }
        let clock = engine.currentTime
        if lastClock >= 0, clock > lastClock + 0.1 {
            lastProgressAt = now
            if progressingSince == nil { progressingSince = now }
        }
        lastClock = clock
        let busy = retuneWait != nil || retuneInFlight
        if showsCover {
            // Starting: the cover says so. A ticket with no picture for long is stuck.
            if !busy, ticket != nil, message == nil, now.timeIntervalSince(tuneStartedAt) >= Self.startSeconds {
                retune("no picture \(Int(Self.startSeconds))s after the ticket")
            }
            return
        }
        let still = now.timeIntervalSince(lastProgressAt)
        // The engine's own word that it is waiting, beside the clock: a clock
        // that lags on a picture that plays must not retune a good channel.
        let waiting = engine.playbackPhase != .playing
        if viewerPaused || still < Self.reconnectingAfter || (!waiting && still < Self.stallSeconds) {
            if !busy { reconnecting = false }
            if let since = progressingSince, now.timeIntervalSince(since) >= RetuneSchedule.healthyAfter,
               schedule != RetuneSchedule() {
                schedule.recovered()
            }
            return
        }
        progressingSince = nil
        reconnecting = true
        if !busy, still >= (waiting ? Self.stallSeconds : 2 * Self.stallSeconds) {
            retune("the picture stood still for \(Int(still))s")
        }
    }
}

#if os(iOS)
extension LivePlayer: CastHost {
    func castBegan() {
        guard channel != nil, !remote else { return }
        // A catch-up goes on where it got to; live is live either way.
        if catchup != nil { resumeMs = Format.ms(position) }
        PictureInPicture.shared.stop()
        // start() stops the engine and ends the local ticket.
        remote = true
        start()
    }

    func castEnded() {
        guard remote else { return }
        if catchup != nil { resumeMs = Format.ms(position) }
        remote = false
        playing = false
        guard channel != nil else { return }
        resetRecovery()
        start()
    }

    /// A catch-up program ran out on the receiver; it stays there, ended.
    func castFinished() {}
}
#endif
