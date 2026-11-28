#if os(iOS)
import GoogleCast
import SwiftUI

/// What a player hands a Cast receiver, as Reeltinee's web player casts a
/// ticket (web/src/lib/cast.ts): its signed URL made absolute, so the
/// receiver fetches it with no credentials, and a content type from the
/// ticket's method.
struct CastMedia {
    let url: URL
    let contentType: String
    /// An HLS session (fMP4 segments), not a file.
    let hls: Bool
    let live: Bool
    /// Where to start in the receiver's own time, in seconds.
    var startTime: Double
    let title: String
    let subtitle: String?

    init(ticket: Ticket, url: URL, startTime: Double, title: String, subtitle: String?) {
        self.url = url
        hls = ticket.method != "direct"
        contentType = hls ? "application/x-mpegURL" : Self.directType(url)
        live = ticket.live
        self.startTime = live ? 0 : max(startTime, 0)
        self.title = title
        self.subtitle = subtitle
    }

    private static let directTypes = [
        "mp4": "video/mp4", "m4v": "video/mp4", "webm": "video/webm", "mkv": "video/x-matroska",
        "mov": "video/quicktime", "ts": "video/mp2t", "m2ts": "video/mp2t", "m3u8": "application/x-mpegURL",
        "ogg": "video/ogg", "ogv": "video/ogg", "avi": "video/x-msvideo",
    ]

    /// From the URL's extension when it has one; MP4 otherwise (the
    /// server's signed direct URL has none).
    private static func directType(_ url: URL) -> String {
        directTypes[url.pathExtension.lowercased()] ?? "video/mp4"
    }
}

/// A receiver on the Wi-Fi, as discovery lists it, for the Play on sheet.
struct CastDevice: Identifiable {
    let id: String
    let name: String
    let model: String?
    let device: GCKDevice
}

/// A player that can hand its media to a receiver.
@MainActor
protocol CastHost: AnyObject {
    /// A session started: stop the local picture and load the receiver.
    func castBegan()
    /// The session ended: play on here from the receiver's last time.
    func castEnded()
    /// The receiver played the media to its end.
    func castFinished()
}

/// Google Cast through the Default Media Receiver (CC1AD845), as the web
/// does. A session that starts while a player is open takes that player's
/// media; the player keeps its ticket alive and reports progress from the
/// receiver's time (`time`, polled while connected), and goes back to
/// local playback there when the session ends. The receiver's own segment
/// reads also keep the ticket alive while the phone sleeps. Receivers are
/// listed for the Play on sheet (PlayOnSheet.swift), which starts a session
/// on one with `play(on:)`.
@MainActor
final class Cast: NSObject, ObservableObject, GCKSessionManagerListener, GCKDiscoveryManagerListener {
    static let shared = Cast()

    /// The receiver's name while a session is connected.
    @Published private(set) var device: String?
    /// The connected receiver's device ID, for the sheet's checkmark.
    @Published private(set) var deviceID: String?
    /// The receivers discovery has found, in its order.
    @Published private(set) var devices: [CastDevice] = []
    /// The receiver a session is being started on, until it starts or fails.
    @Published private(set) var connecting: String?
    /// The receiver plays (or buffers) what was loaded.
    @Published private(set) var playing = false
    /// Why the receiver isn't playing, when it said.
    @Published private(set) var trouble: String?
    /// The receiver's time in its media, in seconds; the last known one
    /// once the session has ended.
    private(set) var time: Double = 0

    var connected: Bool { device != nil }

    private weak var host: CastHost?
    private var last: CastMedia?
    /// The receiver's media session for what was last loaded, once it plays.
    private var loadedSession: Int?
    private var poll: Task<Void, Never>?
    /// A receiver picked while another was connected: its session starts
    /// once that one has ended (the SDK starts none while one is up).
    private var next: GCKDevice?

    private var sessions: GCKSessionManager { GCKCastContext.sharedInstance().sessionManager }
    private var discovery: GCKDiscoveryManager { GCKCastContext.sharedInstance().discoveryManager }
    private var client: GCKRemoteMediaClient? { sessions.currentCastSession?.remoteMediaClient }

    /// Once, at launch.
    static func setUp() {
        guard !GCKCastContext.isSharedInstanceInitialized() else { return }
        let options = GCKCastOptions(discoveryCriteria: GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID))
        options.physicalVolumeButtonsWillControlDeviceVolume = true
        options.disableAnalyticsLogging = true
        // Every way a session ends (Stop here, the device dialog, the
        // notification) stops the receiver, not just disconnects from it:
        // a live ticket's segments would otherwise play on.
        options.stopReceiverApplicationWhenEndingSession = true
        GCKCastContext.setSharedInstanceWith(options)
        GCKCastContext.sharedInstance().sessionManager.add(shared)
        GCKCastContext.sharedInstance().discoveryManager.add(shared)
    }

    /// Looks for receivers, from the first time the Play on sheet opens
    /// (which is when iOS asks for the local network): with no
    /// GCKUICastButton, nothing else starts discovery.
    func discover() {
        guard GCKCastContext.isSharedInstanceInitialized() else { return }
        if !discovery.discoveryActive { discovery.startDiscovery() }
        devicesChanged()
    }

    /// Starts a session on `device`; once it starts, the open player plays
    /// there (`began`). A receiver already connected stays; another one's
    /// session ends first.
    func play(on device: GCKDevice) {
        guard device.deviceID != deviceID else { return }
        connecting = device.deviceID
        if connected {
            next = device
            end()
        } else if !sessions.startSession(with: device) {
            connecting = nil
        }
    }

    /// A player starting: it plays on the receiver if a session is connected.
    func claim(_ player: CastHost) -> Bool {
        guard connected else { return false }
        host = player
        return true
    }

    /// A player closing: the receiver stops, as the ticket ends with it.
    func release(_ player: CastHost) {
        guard host === player else { return }
        host = nil
        last = nil
        client?.stop()
    }

    func load(_ media: CastMedia) {
        guard let client else { return }
        last = media
        loadedSession = nil
        trouble = nil
        time = media.startTime
        let metadata = GCKMediaMetadata(metadataType: media.live ? .generic : .movie)
        metadata.setString(media.title, forKey: kGCKMetadataKeyTitle)
        if let subtitle = media.subtitle, !subtitle.isEmpty {
            metadata.setString(subtitle, forKey: kGCKMetadataKeySubtitle)
        }
        let info = GCKMediaInformationBuilder(contentURL: media.url)
        info.streamType = media.live ? .live : .buffered
        info.contentType = media.contentType
        info.metadata = metadata
        if media.hls {
            // Reeltinee's HLS is fMP4; the receiver assumes MPEG-TS unless told.
            info.hlsSegmentFormat = .FMP4
            info.hlsVideoSegmentFormat = .FMP4
        }
        let request = GCKMediaLoadRequestDataBuilder()
        request.mediaInformation = info.build()
        request.autoplay = NSNumber(value: true)
        if !media.live { request.startTime = media.startTime }
        client.loadMedia(with: request.build())
    }

    /// The last media again from `seconds`: an HLS session the server restarted.
    func reload(at seconds: Double) {
        guard var media = last else { return }
        media.startTime = seconds
        load(media)
    }

    func seek(to seconds: Double) {
        let options = GCKMediaSeekOptions()
        options.interval = max(seconds, 0)
        options.resumeState = .unchanged
        time = max(seconds, 0)
        client?.seek(with: options)
    }

    func togglePause() {
        if playing {
            client?.pause()
        } else {
            client?.play()
        }
    }

    /// Stops casting; the player picks up from the receiver's time.
    func end() {
        client?.stop()
        sessions.endSessionAndStopCasting(true)
    }

    // MARK: -

    private func began(_ session: GCKSession) {
        device = session.device.friendlyName.flatMap { $0.isEmpty ? nil : $0 } ?? "Cast device"
        deviceID = session.device.deviceID
        connecting = nil
        next = nil
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        // A resumed session already has its player.
        guard host == nil else { return }
        if ItemPlayer.shared.item != nil {
            host = ItemPlayer.shared
        } else if LivePlayer.shared.channel != nil {
            host = LivePlayer.shared
        }
        host?.castBegan()
    }

    private func ended() {
        poll?.cancel()
        poll = nil
        device = nil
        deviceID = nil
        playing = false
        trouble = nil
        last = nil
        let player = host
        host = nil
        player?.castEnded()
        // Another receiver was picked: the player, back here for a moment,
        // goes there once its session starts.
        if let device = next {
            next = nil
            if !sessions.startSession(with: device) { connecting = nil }
        } else {
            connecting = nil
        }
    }

    private func devicesChanged() {
        devices = (0..<discovery.deviceCount).map { index in
            let device = discovery.device(at: index)
            let name = device.friendlyName.flatMap { $0.isEmpty ? nil : $0 } ?? "Cast device"
            let model = device.modelName.flatMap { $0.isEmpty ? nil : $0 }
            return CastDevice(id: device.deviceID, name: name, model: model, device: device)
        }
    }

    private func refresh() {
        guard let client, let status = client.mediaStatus else {
            if playing { playing = false }
            return
        }
        let state = status.playerState
        let now = state == .playing || state == .buffering
        if playing != now { playing = now }
        switch state {
        case .playing, .paused, .buffering:
            time = client.approximateStreamPosition()
            if last != nil { loadedSession = status.mediaSessionID }
        case .idle where status.idleReason == .finished:
            guard loadedSession != nil, loadedSession == status.mediaSessionID else { return }
            loadedSession = nil
            host?.castFinished()
        case .idle where status.idleReason == .error:
            if last != nil, trouble == nil { trouble = "The Cast device couldn't play this." }
        default:
            break
        }
    }

    // MARK: GCKSessionManagerListener (called on the main thread)

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKSession) {
        MainActor.assumeIsolated { began(session) }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didResumeSession session: GCKSession) {
        MainActor.assumeIsolated { began(session) }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKSession,
                                    withError error: Error?) {
        MainActor.assumeIsolated { ended() }
    }

    nonisolated func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKSession,
                                    withError error: Error) {
        MainActor.assumeIsolated {
            connecting = nil
            next = nil
        }
    }

    // MARK: GCKDiscoveryManagerListener (called on the main thread)

    nonisolated func didUpdateDeviceList() {
        MainActor.assumeIsolated { devicesChanged() }
    }
}

/// "Playing on <device>" over a player while it casts, with Play on…
/// (the sheet, `playOn`) and Stop on TV, which ends the session and stops
/// the receiver (the player plays on here from its time). The player's own
/// controls play, pause and seek the receiver.
struct CastStatus: View {
    @ObservedObject private var cast = Cast.shared
    let playOn: () -> Void

    var body: some View {
        if let device = cast.device {
            VStack(spacing: 10) {
                VStack(spacing: 2) {
                    Text("Playing on")
                        .font(.brand(.caption, .semibold))
                        .textCase(.uppercase)
                        .opacity(0.7)
                    Text(device).font(.brand(.headline)).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 10) {
                    Button("Play on…", action: playOn)
                    Button("Stop on TV") { cast.end() }
                }
                .font(.brand(.subheadline, .semibold))
                .buttonStyle(.bordered)
                .tint(.white)
                if let trouble = cast.trouble {
                    Text(trouble).font(.brand(.footnote)).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
            .foregroundStyle(Color.cream)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 72)
        }
    }
}
#endif
