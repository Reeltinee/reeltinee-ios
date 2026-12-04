#if os(tvOS)
import AVKit
import AetherEngine
import Combine
import SwiftUI

/// The Apple TV's own player for films and live TV: the
/// tvOS transport bar and info panel, so Reeltinee plays the way every
/// video app on the TV does. Play/pause, scrubbing and skips are AVKit's
/// own, on the engine's AVPlayer. The owner's words: "we need the media
/// player to be familiar and uniform across apps but feel native to the
/// device they're on".
///
/// What AVKit can't know comes in a `NativeTransport`: the menus at the
/// transport bar (Quality, Save data, versions, audio and subtitles), the
/// buttons it offers over the picture (Skip Intro, Next Episode, Jump to
/// Live), and for live TV a Channels tab in the info panel.
///
/// The native player is used only where the AVPlayer's own timeline is the
/// title's: a file the engine plays itself (a direct ticket) and live TV.
/// A server-side session (a conversion, a catch-up program) moves its
/// timeline on the server, and the software route has no AVPlayer at all;
/// those keep the engine's surface with `TVTransportBar`, drawn to match.
struct NativeTransport {
    var title: String
    var subtitle: String?
    var summary: String?
    /// The transport bar's menus, read again as the play changes.
    var menus: () -> [UIMenuElement] = { [] }
    /// The buttons over the picture, read again twice a second.
    var actions: () -> [UIAction] = { [] }
    /// Live TV: the Channels tab's lineup, the channel playing, and what a
    /// pick does.
    var channels: [Channel] = []
    var current: String?
    var tune: (Channel) -> Void = { _ in }
    /// Live TV: channel up and down on remotes that have them.
    var step: ((Int) -> Void)?
    /// The viewer paused (true) or played (false) in AVKit's controls.
    var paused: (Bool) -> Void = { _ in }
    /// Draws above the picture and under the transport bar (subtitles).
    var overlay: AnyView?

    /// Whether the native player can show the engine's session: it needs
    /// the AVPlayer, which the software route doesn't have.
    @MainActor
    static func available(_ engine: AetherEngine) -> Bool {
        engine.videoRoute != .software && engine.currentAVPlayer != nil
    }

    /// Where a viewer's navigation lands: AVKit's 10-second skip forward
    /// becomes 30 seconds; anything else (back, a scrub) stays.
    static func skipTarget(from old: CMTime, to target: CMTime) -> CMTime {
        guard old.isNumeric, target.isNumeric, abs((target - old).seconds - 10) < 0.5 else { return target }
        return old + CMTime(seconds: 30, preferredTimescale: 600)
    }

    /// AVKit's info panel and Now Playing read these.
    static func metadata(title: String, subtitle: String?, summary: String?) -> [AVMetadataItem] {
        func item(_ id: AVMetadataIdentifier, _ value: String?) -> AVMetadataItem? {
            guard let value, !value.isEmpty else { return nil }
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m.copy() as? AVMetadataItem
        }
        return [item(.commonIdentifierTitle, title),
                item(.iTunesMetadataTrackSubTitle, subtitle),
                item(.commonIdentifierDescription, summary)].compactMap { $0 }
    }
}

struct NativePlayer: UIViewControllerRepresentable {
    let engine: AetherEngine
    let transport: NativeTransport

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> ReeltineePlayerViewController {
        let vc = ReeltineePlayerViewController()
        // The engine sets the TV's picture mode before the item loads; AVKit
        // doing it too breaks HDR on tvOS 26.5 (AetherEngine guide, tvOS host setup).
        vc.appliesPreferredDisplayCriteriaAutomatically = false
        vc.showsPlaybackControls = true
        vc.view.backgroundColor = .black
        vc.delegate = context.coordinator
        context.coordinator.attach(vc, engine: engine)
        context.coordinator.update(transport)
        return vc
    }

    func updateUIViewController(_ vc: ReeltineePlayerViewController, context: Context) {
        context.coordinator.update(transport)
    }

    static func dismantleUIViewController(_ vc: ReeltineePlayerViewController, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        private weak var vc: ReeltineePlayerViewController?
        private var engine: AetherEngine?
        private var transport: NativeTransport?
        private var cancellables: Set<AnyCancellable> = []
        private var statusObservation: NSKeyValueObservation?
        private var timer: Timer?
        private var overlay: UIHostingController<AnyView>?
        private var channelsTab: UIHostingController<ChannelsTab>?
        private var shownActions: [String] = []
        private var shownMenus: [String] = []
        private var shownMetadata: [String?] = []

        func attach(_ vc: ReeltineePlayerViewController, engine: AetherEngine) {
            self.vc = vc
            self.engine = engine
            vc.step = { [weak self] by in self?.transport?.step?(by) }
            engine.$currentAVPlayer
                .receive(on: DispatchQueue.main)
                .sink { [weak self] player in self?.show(player) }
                .store(in: &cancellables)
            // Skip Intro and the like come and go with the position.
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshActions() }
            }
        }

        func detach() {
            timer?.invalidate()
            timer = nil
            statusObservation = nil
            cancellables.removeAll()
            vc?.player = nil
        }

        private func show(_ player: AVPlayer?) {
            guard let vc, vc.player !== player else { return }
            vc.player = player
            // A pause in AVKit's controls goes to the AVPlayer directly; the
            // players hear of it here, so a paused picture isn't a stall.
            // A player being swapped or torn down for a load pauses too:
            // only the player on screen, in a session that is playing or
            // paused, counts.
            statusObservation = player?.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
                let status = p.timeControlStatus
                Task { @MainActor in
                    guard let self, let engine = self.engine, self.vc?.player === p,
                          engine.currentAVPlayer === p else { return }
                    switch (status, engine.state) {
                    case (.paused, .paused), (.paused, .playing): self.transport?.paused(true)
                    case (.playing, _): self.transport?.paused(false)
                    default: break
                    }
                }
            }
        }

        func update(_ transport: NativeTransport) {
            self.transport = transport
            guard let vc else { return }

            let metadata = [transport.title, transport.subtitle, transport.summary]
            if metadata != shownMetadata {
                shownMetadata = metadata
                engine?.setExternalMetadata(NativeTransport.metadata(title: transport.title, subtitle: transport.subtitle,
                                                                     summary: transport.summary))
            }

            // Menus are set again only when what they say changed: setting
            // them closes one the viewer has open.
            let menus = transport.menus()
            let key = menus.map(Self.describe)
            if key != shownMenus {
                shownMenus = key
                vc.transportBarCustomMenuItems = menus
            }

            if let content = transport.overlay {
                if let overlay {
                    overlay.rootView = content
                } else if let host = vc.contentOverlayView {
                    let hosting = UIHostingController(rootView: content)
                    hosting.view.backgroundColor = .clear
                    hosting.view.frame = host.bounds
                    hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                    hosting.view.isUserInteractionEnabled = false
                    host.addSubview(hosting.view)
                    overlay = hosting
                }
            }

            if transport.channels.count > 1 {
                let tab = ChannelsTab(channels: transport.channels, current: transport.current) { [weak self] channel in
                    self?.transport?.tune(channel)
                }
                if let channelsTab {
                    channelsTab.rootView = tab
                } else {
                    let hosting = UIHostingController(rootView: tab)
                    hosting.title = "Channels"
                    hosting.preferredContentSize = CGSize(width: 0, height: 320)
                    hosting.view.backgroundColor = .clear
                    channelsTab = hosting
                    vc.customInfoViewControllers = [hosting]
                }
            } else if channelsTab != nil {
                channelsTab = nil
                vc.customInfoViewControllers = []
            }
            refreshActions()
        }

        private func refreshActions() {
            guard let vc, let transport else { return }
            let actions = transport.actions()
            let titles = actions.map(\.title)
            guard titles != shownActions else { return }
            shownActions = titles
            vc.contextualActions = actions
        }

        /// A click on the right of the remote skips 30 seconds, not AVKit's
        /// 10; back stays 10 (the owner's pick).
        /// A scrub lands where the viewer left it.
        nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
                                              timeToSeekAfterUserNavigatedFrom oldTime: CMTime,
                                              to targetTime: CMTime) -> CMTime {
            NativeTransport.skipTarget(from: oldTime, to: targetTime)
        }

        /// What a menu says, to tell whether it changed.
        private static func describe(_ element: UIMenuElement) -> String {
            if let menu = element as? UIMenu {
                return menu.title + "[" + menu.children.map(describe).joined(separator: ",") + "]"
            }
            if let action = element as? UIAction {
                return action.title + (action.state == .on ? "*" : "") + (action.attributes.contains(.disabled) ? "-" : "")
            }
            return element.description
        }
    }
}

/// AVKit's player, plus channel up and down on remotes that have them.
final class ReeltineePlayerViewController: AVPlayerViewController {
    var step: ((Int) -> Void)?

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let step, let press = presses.first(where: { $0.type == .pageUp || $0.type == .pageDown }) {
            step(press.type == .pageUp ? 1 : -1)
            return
        }
        super.pressesEnded(presses, with: event)
    }
}

/// The info panel's Channels tab: the lineup in the guide's order; a pick
/// tunes it.
struct ChannelsTab: View {
    let channels: [Channel]
    let current: String?
    let tune: (Channel) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 32) {
                    ForEach(channels) { channel in
                        Button { tune(channel) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    if let number = channel.numberText {
                                        Text(number).font(.brand(.headline, .bold)).monospacedDigit()
                                    }
                                    Text(channel.title).font(.brand(.headline)).lineLimit(1)
                                    if channel.ref == current {
                                        Image(systemName: "play.fill").font(.caption).accessibilityLabel("Playing")
                                    }
                                }
                                Text(channel.now?.title ?? " ").font(.brand(.callout)).opacity(0.75).lineLimit(2)
                            }
                            .frame(width: 360, height: 150, alignment: .topLeading)
                            .padding(20)
                        }
                        .buttonStyle(.card)
                        .id(channel.ref)
                    }
                }
                .padding(.horizontal, 60)
                .padding(.vertical, 30)
            }
            .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
        }
    }
}

/// UIKit menus for the transport bar, from the same choices the iPhone's
/// menu offers (trackChoices).
@MainActor
enum NativeMenus {
    static func quality(_ qualities: [Quality], pick: @escaping (Int) -> Void) -> UIMenuElement? {
        guard !qualities.isEmpty else { return nil }
        let now = qualities.first(where: { $0.height == QualitySetting.height })
        let auto = UIAction(title: "Auto", subtitle: QualitySetting.autoHint, state: now == nil ? .on : .off) { _ in pick(0) }
        let sizes = qualities.map { q in
            UIAction(title: q.label, state: now == q ? .on : .off) { _ in pick(q.height) }
        }
        return UIMenu(title: "Quality", subtitle: now?.label ?? "Auto", image: UIImage(systemName: "slider.horizontal.3"),
                      options: .singleSelection, children: [auto] + sizes)
    }

    static func saveData(_ lowData: LowData) -> UIMenuElement {
        let choices = LowData.Setting.allCases.map { s in
            UIAction(title: lowData.label(for: s), state: lowData.setting == s ? .on : .off) { _ in lowData.setting = s }
        }
        return UIMenu(title: "Save Data", subtitle: lowData.label, image: UIImage(systemName: "leaf"),
                      options: .singleSelection, children: choices)
    }

    static func versions(_ versions: [MediaVersion], pick: @escaping (String) -> Void) -> UIMenuElement? {
        guard !versions.isEmpty else { return nil }
        let owned = versions.filter { $0.streamed != true }.map { v in
            UIAction(title: VersionLines(v.label).video, subtitle: VersionLines(v.label).rest,
                     state: v.selected == true ? .on : .off) { _ in pick(v.id) }
        }
        let streamed = versions.filter { $0.streamed == true }.map { v in
            UIAction(title: v.label, state: v.selected == true ? .on : .off) { _ in pick(v.id) }
        }
        var children: [UIMenuElement] = owned
        if !streamed.isEmpty {
            children.append(UIMenu(title: "Streamed copies", options: .displayInline, children: streamed))
        }
        return UIMenu(title: "Version", image: UIImage(systemName: "square.stack"), children: children)
    }

    /// Audio and subtitles from the engine's tracks, each starting with
    /// Reeltinee Preferred (the account's playback languages, as on iPhone). Audio is offered with more than one track only
    /// (owner). On the remote-bypass route AVKit lists the
    /// stream's own and these would repeat them.
    static func tracks(_ engine: AetherEngine, prefs: LanguagePrefs? = nil) -> [UIMenuElement] {
        guard engine.videoRoute != .remoteBypass else { return [] }
        // Read here, on the main actor: a default argument is evaluated outside it.
        let prefs = prefs ?? PlaybackLanguages.shared.prefs
        var menus: [UIMenuElement] = []
        if engine.audioTracks.count > 1 {
            menus.append(trackMenu(
                audio: true, tracks: engine.audioTracks.map { (id: $0.id, name: TrackName.of($0, audio: true)) },
                active: engine.activeAudioTrackIndex, preferred: PreferredTracks.audio(engine.audioTracks, prefs),
                select: { id in if let id { engine.selectAudioTrack(index: id) } }))
        }
        if !engine.subtitleTracks.isEmpty {
            menus.append(trackMenu(
                audio: false, tracks: engine.subtitleTracks.map { (id: $0.id, name: TrackName.of($0, audio: false)) },
                active: engine.activeSubtitleTrackIndex, preferred: PreferredTracks.subtitle(engine.subtitleTracks, prefs),
                select: { id in if let id { engine.selectSubtitleTrack(index: id) } else { engine.clearSubtitle() } }))
        }
        return menus
    }

    /// One track menu: Reeltinee Preferred (checked while what plays is its
    /// pick, its pick as the subtitle), then subtitles' Off, then each track
    /// (checked when picked by hand). select(nil) turns subtitles off.
    static func trackMenu(audio: Bool, tracks: [(id: Int, name: String)], active: Int?, preferred: Int?,
                          select: @escaping (Int?) -> Void) -> UIMenu {
        let pickName = tracks.first { $0.id == preferred }?.name ?? (audio ? nil : "Off")
        var children: [UIMenuElement] = [
            UIAction(title: "Reeltinee Preferred", subtitle: pickName, state: active == preferred ? .on : .off) { _ in select(preferred) },
        ]
        if !audio {
            children.append(UIAction(title: "Off", state: active == nil && preferred != nil ? .on : .off) { _ in select(nil) })
        }
        children += tracks.map { t in
            UIAction(title: t.name, state: t.id == active && active != preferred ? .on : .off) { _ in select(t.id) }
        }
        return UIMenu(title: audio ? "Audio" : "Subtitles", image: UIImage(systemName: audio ? "speaker.wave.2" : "captions.bubble"),
                      options: .singleSelection, children: children)
    }

    /// Jump to Live, while the picture is more than 10 seconds behind the
    /// live edge of what the AVPlayer can seek.
    static func jumpToLive(_ engine: AetherEngine) -> UIAction? {
        guard let player = engine.currentAVPlayer, let item = player.currentItem,
              let range = item.seekableTimeRanges.last?.timeRangeValue, range.duration.seconds > 0 else { return nil }
        let edge = range.end
        guard edge.seconds - item.currentTime().seconds > 10 else { return nil }
        return UIAction(title: "Jump to Live", image: UIImage(systemName: "forward.end.fill")) { _ in
            player.seek(to: edge, toleranceBefore: .zero, toleranceAfter: .positiveInfinity) { _ in player.play() }
        }
    }
}

/// The transport bar where the native player can't be used (a session on
/// the server's timeline, or the software route), drawn as the tvOS one is:
/// the title over a thin track, elapsed and remaining under it, at the
/// bottom over a dark fade. No hints: the remote does what it does in
/// every tvOS player.
struct TVTransportBar: View {
    let title: String
    var subtitle: String?
    var badges: AnyView?
    /// Live TV: "LIVE" in place of the remaining time.
    var live = false
    /// Seconds in and the length; nil hides the track (a channel without a
    /// program to measure).
    var position: Double?
    var duration: Double?
    var paused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.brand(.callout)).opacity(0.75)
                }
                Text(title).font(.brand(.title3, .semibold))
                if let badges { badges }
            }
            .lineLimit(1)
            if let duration, duration > 0 {
                let at = min(max(position ?? 0, 0), duration)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.3))
                        Capsule().fill(.white).frame(width: geo.size.width * at / duration)
                    }
                }
                .frame(height: 10)
                .accessibilityElement()
                .accessibilityLabel("\(Format.clock(at)) of \(Format.clock(duration))")
                HStack {
                    Image(systemName: paused ? "pause.fill" : "play.fill").font(.caption)
                    Text(Format.clock(at))
                    Spacer()
                    if live { LiveBadge() } else { Text("-" + Format.clock(duration - at)) }
                }
                .font(.brand(.callout)).monospacedDigit().opacity(0.85)
            } else if live {
                HStack {
                    Image(systemName: paused ? "pause.fill" : "play.fill").font(.caption)
                    Spacer()
                    LiveBadge()
                }
                .font(.brand(.callout))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 90)
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(LinearGradient(colors: [.clear, .clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea())
        .allowsHitTesting(false)
    }
}

/// "LIVE", as the tvOS transport bar marks a live stream.
struct LiveBadge: View {
    var body: some View {
        Text("LIVE")
            .font(.brand(.caption, .bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("Live")
    }
}
#endif
