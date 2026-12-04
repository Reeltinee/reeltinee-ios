import AetherEngine
import SwiftUI

/// The film and episode player, with the live player's feel. On iPhone and
/// iPad a tap shows the shared player spec's controls (PhonePlayer.swift): close, Picture in Picture and AirPlay; −10 s, play
/// and pause, +30 s; the detail line, the title and the scrubber; Subtitles
/// and Settings, which open one sheet. On Apple TV a file the engine plays
/// itself gets the TV's own player (NativePlayer.swift):
/// the transport bar with these menus, Skip Intro and Next Episode over the
/// picture. A conversion, whose timeline is the server's, keeps the
/// engine's surface with a bar drawn to match: left skips back 10 s and
/// right ahead 30 s (the owner's pick), up
/// and down 5 minutes (presses in a row add up), play/pause pauses, select
/// opens the settings (or takes Skip Intro), Menu closes.
/// An item with several versions lists them in the same menu, the
/// streamed copies last under "Streamed copies"; while one plays, the
/// title says "Streamed". The same menu sets the quality (Auto or a size
/// the ticket offers) and Save data, low data mode; a
/// ticket asked for in Save data says "Save data" under the title.
struct ItemPlayerView: View {
    @ObservedObject private var player = ItemPlayer.shared
    #if os(tvOS)
    @ObservedObject private var lowData = LowData.shared
    /// The route and the AVPlayer decide between the native player and the surface.
    @ObservedObject private var engine = LivePlayer.shared.engine
    #endif
    @State private var chrome = true
    @State private var hideTask: Task<Void, Never>?
    #if os(tvOS)
    @State private var showTracks = false
    @FocusState private var focused: Bool
    #else
    /// The settings sheet (Audio, Subtitles, Quality, Save data, Play on) or Play on's.
    @State private var sheet: PlayerSheet?
    /// The sheet's audio and subtitle picks for this item.
    @State private var picks = TrackPicks()
    #endif

    var body: some View {
        #if os(tvOS)
        if native {
            nativeScreen
        } else {
            surfaceScreen
        }
        #else
        screen
            .contentShape(Rectangle())
            .onTapGesture { chrome.toggle(); scheduleHide() }
            .statusBarHidden(!chrome)
            // On the screen, not the top bar: the bar hides under an open sheet.
            .sheet(item: $sheet) { which in
                if which == .playOn {
                    PlayOnSheet()
                } else {
                    EnginePlayerSheet(engine: player.engine, picks: $picks,
                                      qualities: player.qualities, pickQuality: { player.pickQuality($0) },
                                      versions: player.versions, pickVersion: { player.pickVersion($0) },
                                      playOn: { sheet = .playOn }, atSubtitles: which == .subtitles)
                }
            }
            .onChange(of: player.item?.ref) { picks = TrackPicks() }
        #endif
    }

    #if os(tvOS)
    /// The Apple TV's own player (NativePlayer.swift) while the engine plays
    /// the file itself; a conversion's timeline is the server's, so it keeps
    /// the surface and the bar drawn to match.
    private var native: Bool {
        player.direct && !player.remote && NativeTransport.available(engine)
    }

    private var nativeScreen: some View {
        ZStack {
            NativePlayer(engine: player.engine, transport: transport)
                .ignoresSafeArea()
            Group {
                status
                noticeView
            }
            .allowsHitTesting(false)
        }
        .background(Color.black.ignoresSafeArea())
        .onExitCommand { player.close() }
    }

    private var transport: NativeTransport {
        NativeTransport(
            title: player.item?.title ?? "",
            subtitle: player.item?.subtitle ?? (player.streamed ? "Streamed" : nil),
            menus: { [player, lowData, engine] in
                var menus: [UIMenuElement] = []
                if let m = NativeMenus.versions(player.versions, pick: { player.pickVersion($0) }) { menus.append(m) }
                menus += NativeMenus.tracks(engine)
                if let m = NativeMenus.quality(player.qualities, pick: { player.pickQuality($0) }) { menus.append(m) }
                menus.append(NativeMenus.saveData(lowData))
                return menus
            },
            actions: { [player] in
                if let segment = player.skippable {
                    return [UIAction(title: segment.skipLabel, image: UIImage(systemName: "forward.end.fill")) { _ in
                        player.skipSegment()
                    }]
                }
                if player.offersNext {
                    return [UIAction(title: "Next Episode", image: UIImage(systemName: "forward.end.alt.fill")) { _ in
                        player.playNext()
                    }]
                }
                return []
            },
            overlay: AnyView(SubtitleOverlay(engine: player.engine))
        )
    }

    private var surfaceScreen: some View {
        // A button so select reaches it; it holds the remote's focus, which
        // would otherwise stay with the library behind.
        Button {
            // While a skip or the next episode is offered, select takes it.
            if player.skippable != nil {
                player.skipSegment()
            } else if player.offersNext {
                player.playNext()
            } else {
                showTracks = true
            }
        } label: {
            screen
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onPlayPauseCommand { player.togglePause(); poke() }
        .onExitCommand { player.close() }
        .onMoveCommand { direction in
            switch direction {
            case .left: player.skip(-10)
            case .right: player.skip(30)
            case .up: player.skip(300)
            case .down: player.skip(-300)
            @unknown default: break
            }
            poke()
        }
        .confirmationDialog("Settings", isPresented: $showTracks, titleVisibility: .visible) {
            trackChoices(player.engine, versions: player.versions, pick: { player.pickVersion($0) }, lowData: lowData,
                         qualities: player.qualities, pickQuality: { player.pickQuality($0) })
        }
        .onChange(of: showTracks) { _, open in if !open { focused = true } }
    }
    #endif

    private var screen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AetherPlayerSurface(engine: player.engine)
                .ignoresSafeArea()
            SubtitleOverlay(engine: player.engine)
            if player.seekWaiting && !player.showsCover {
                // The old picture plays on until the server has the new place.
                Color.black.opacity(0.5).ignoresSafeArea()
                ProgressView().tint(.white)
            }
            status
            #if os(iOS)
            CastStatus(playOn: { sheet = .playOn })
            #endif
            if chrome {
                #if os(iOS)
                controls
                #else
                banner
                #endif
            }
            offers
            noticeView
        }
        .onAppear { scheduleHide() }
        .onChange(of: player.item?.ref) { poke() }
        .onChange(of: player.showsCover || player.message != nil) { _, stuck in
            if stuck { poke() }
        }
    }

    /// The cover while the video starts or after it failed, and a message
    /// over the picture.
    @ViewBuilder
    private var status: some View {
        if player.showsCover {
            VStack(spacing: 16) {
                if player.message == nil || player.message == "Up next…" { ProgressView().tint(.white) }
                if let message = player.message {
                    Text(message).foregroundStyle(.white).multilineTextAlignment(.center).padding()
                }
            }
        } else if let message = player.message {
            VStack {
                Spacer()
                Text(message).font(.brand(.footnote)).padding(10)
                    .background(.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(.bottom, 40)
            }
        }
    }

    /// A passing note at the top (a fallback onto another way of playing).
    @ViewBuilder
    private var noticeView: some View {
        if let notice = player.notice {
            VStack {
                Text(notice)
                    #if os(tvOS)
                    .font(.brand(.callout))
                    #else
                    .font(.brand(.footnote))
                    #endif
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(.horizontal)
            #if os(tvOS)
            .padding(.top, 220)
            #else
            .padding(.top, 72)
            #endif
            .allowsHitTesting(false)
        }
    }

    /// Skip Intro (Recap, Preview) and Next Episode, bottom right, with or
    /// without the controls. On Apple TV select takes them.
    private var offers: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let segment = player.skippable
            let next = segment == nil && player.offersNext
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    if let segment {
                        offer(segment.skipLabel, systemImage: "forward.end.fill") { player.skipSegment() }
                    } else if next {
                        offer("Next Episode", systemImage: "forward.end.alt.fill") { player.playNext() }
                    }
                }
            }
            #if os(iOS)
            .padding(.trailing, 20)
            .padding(.bottom, chrome ? 72 : 32)
            #else
            .padding(60)
            .padding(.bottom, chrome ? 150 : 0)
            #endif
        }
    }

    @ViewBuilder
    private func offer(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        #if os(iOS)
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.brand(.headline))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassBackground(in: Capsule())
        }
        .foregroundStyle(.white)
        #else
        // The screen is the focused button and select takes this, as a
        // tvOS player's button over the picture.
        Label(title, systemImage: systemImage)
            .font(.brand(.headline))
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .background(.white, in: Capsule())
            .foregroundStyle(.black)
            .allowsHitTesting(false)
        #endif
    }

    private func poke() {
        chrome = true
        scheduleHide()
    }

    #if os(tvOS)
    /// The tvOS transport bar's look, for a conversion or the software
    /// route, where the native player can't be used.
    private var banner: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            TVTransportBar(title: player.item?.title ?? "",
                           subtitle: player.item?.subtitle,
                           badges: AnyView(badges),
                           position: player.showsCover ? nil : player.position,
                           duration: player.showsCover ? nil : max(player.duration, 1),
                           paused: !player.playing)
        }
    }
    #endif

    #if os(iOS)
    /// The shared player spec's controls (PhonePlayer.swift): close, Picture
    /// in Picture and AirPlay; back 10 s, play/pause, forward 30 s; the
    /// detail line, the title, the scrubber, Subtitles and Settings.
    private var controls: some View {
        PhonePlayerControls(
            title: player.item?.heading ?? "",
            detail: player.item?.detailLine,
            badges: player.streamed || player.lowData ? AnyView(badges) : nil,
            showsPlayback: !player.showsCover,
            subtitlesOn: player.engine.activeSubtitleTrackIndex != nil,
            close: { player.close() },
            playOn: { sheet = .playOn },
            sheet: { sheet = $0; scheduleHide() }
        ) {
            PhoneTransport(playing: player.playing, waiting: player.seekWaiting,
                           back: { player.skip(-10); scheduleHide() },
                           playPause: { player.togglePause(); scheduleHide() },
                           forward: { player.skip(30); scheduleHide() })
        } scrubber: {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                // Every change goes to the player, which waits for the drag
                // to settle before it seeks.
                PhoneScrubber(position: player.position, duration: player.duration,
                              seek: { player.seek(to: $0) }, editing: { _ in scheduleHide() })
            }
        }
    }
    #endif

    /// "Streamed" and "Save data" under the title, for the ticket playing.
    @ViewBuilder
    private var badges: some View {
        if player.streamed || player.lowData {
            HStack(spacing: 6) {
                if player.streamed { StreamedBadge() }
                if player.lowData { LowDataBadge() }
            }
        }
    }

    /// The controls hide after 4 s of playing picture; while the video is
    /// still starting, has failed, is seeking or plays on a Cast device,
    /// they stay.
    private func scheduleHide() {
        hideTask?.cancel()
        guard chrome else { return }
        #if os(iOS)
        // VoiceOver and Switch Control can't reach the tap that brings the
        // controls back, so with either on they stay.
        if UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning { return }
        #endif
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            while !Task.isCancelled, player.showsCover || player.message != nil || player.seeking || player.remote {
                try? await Task.sleep(for: .seconds(1))
            }
            if !Task.isCancelled { chrome = false }
        }
    }
}

/// Under the title while a streamed copy plays, not the library's file.
private struct StreamedBadge: View {
    var body: some View {
        Text("Streamed")
            #if os(tvOS)
            .font(.brand(.caption, .semibold))
            #else
            .font(.brand(.caption2, .semibold))
            #endif
            .textCase(.uppercase)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.cyan.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(Color(red: 0.73, green: 0.9, blue: 1))
            .accessibilityLabel("Streamed copy, not your library's file")
    }
}

/// Under the title while the ticket playing was asked for in low data mode.
private struct LowDataBadge: View {
    var body: some View {
        Text("Save data")
            #if os(tvOS)
            .font(.brand(.caption, .semibold))
            #else
            .font(.brand(.caption2, .semibold))
            #endif
            .textCase(.uppercase)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(Color(red: 1, green: 0.87, blue: 0.6))
            .accessibilityLabel("Save data: up to 720p and about 4 Mbps")
    }
}

#if os(tvOS)
/// The player's whole screen as a button: no highlight, no lift (the
/// live player's too).
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
#endif

// MARK: - Tracks

/// A track's menu label. The language leads ("English"); the track's own
/// title follows only when it says something about the track, such as
/// "SDH" or "Commentary". Titles are often a release group's or uploader's
/// tag ("Jatt"), which means nothing to a viewer, so the rest are dropped.
enum TrackName {
    private static let telling = ["sdh", "cc", "hoh", "hearing", "caption", "commentary", "director",
                                  "descriptive", "description", "signs", "songs", "forced", "full",
                                  "dub", "dubbed", "original", "lyrics", "karaoke", "simplified", "traditional",
                                  "brazil", "latin", "european", "canad", "castilian"]

    static func of(_ t: TrackInfo, audio: Bool) -> String {
        let title = t.name.trimmingCharacters(in: .whitespaces)
        var language: String?
        if let code = t.language?.trimmingCharacters(in: .whitespaces), !code.isEmpty, code.lowercased() != "und" {
            language = Locale.current.localizedString(forLanguageCode: code) ?? code
        }
        var name: String
        if let language {
            name = language
            // By word: short terms whole ("cc" isn't in "Accurate", "full" isn't
            // "FullHD"), longer ones as a prefix ("Captions", "Canadian").
            let words = title.lowercased().split(whereSeparator: { !$0.isLetter })
            if title.lowercased() != language.lowercased(),
               words.contains(where: { w in telling.contains(where: { $0.count <= 4 ? w == $0 : w.hasPrefix($0) }) }) {
                name += " · \(title)"
            }
        } else {
            name = title.isEmpty ? "Track \(t.id)" : title
        }
        if audio {
            let layout: String? = t.isAtmos ? "Atmos" : t.channels == 6 ? "5.1" : t.channels == 8 ? "7.1" : t.channels == 2 ? "Stereo" : nil
            if let layout, !name.contains(layout) { name += " · \(layout)" }
        }
        if t.isForced, !name.lowercased().contains("forced") { name += " (forced)" }
        return name
    }
}

/// The version, audio and subtitle choices and low data mode, as
/// buttons: the iPhone's menu and the Apple TV's dialog both list these.
/// Versions (only when the item has a choice) come first, the owned ones,
/// then the streamed copies under "Streamed copies" with the server's
/// label ("Streamed · …"). On iPhone low data mode follows the owned
/// versions, so it shows without a scroll; in the Apple TV's dialog it
/// comes last. The dialog's rows are one short line: an owned version
/// shows its video there ("Video: 2160p HEVC HDR10") and the rest of its
/// label (audio, bitrate) on a row of its own under it.
@MainActor @ViewBuilder
func trackChoices(_ engine: AetherEngine, versions: [MediaVersion] = [],
                          pick: @escaping (String) -> Void = { _ in },
                          lowData: LowData? = nil,
                          qualities: [Quality] = [],
                          pickQuality: @escaping (Int) -> Void = { _ in },
                          changed: @escaping () -> Void = {}) -> some View {
    let owned = versions.filter { $0.streamed != true }
    let streamed = versions.filter { $0.streamed == true }
    ForEach(owned) { v in
        #if os(tvOS)
        Button {
            pick(v.id)
            changed()
        } label: {
            trackChoice("Video: " + VersionLines(v.label).video, on: v.selected == true)
        }
        if let rest = VersionLines(v.label).rest {
            // Says what the version above carries; it can't be chosen.
            Button(rest) {}.disabled(true)
        }
        #else
        Button {
            pick(v.id)
            changed()
        } label: {
            trackChoice("Video: " + v.label, on: v.selected == true)
        }
        #endif
    }
    #if os(iOS)
    if !qualities.isEmpty {
        qualityChoices(qualities, pick: pickQuality, changed: changed)
    }
    if let lowData {
        lowDataChoices(lowData, changed: changed)
    }
    #endif
    if !streamed.isEmpty {
        #if os(iOS)
        Section("Streamed copies") {
            versionChoices(streamed, pick: pick, changed: changed)
        }
        #else
        // The dialog shows no section titles: a row that can't be chosen.
        Button("Streamed copies") {}.disabled(true)
        versionChoices(streamed, pick: pick, changed: changed)
        #endif
    }
    if engine.audioTracks.count > 1 {
        ForEach(engine.audioTracks) { t in
            Button {
                engine.selectAudioTrack(index: t.id)
                changed()
            } label: {
                trackChoice("Audio: " + TrackName.of(t, audio: true), on: t.id == engine.activeAudioTrackIndex)
            }
        }
    }
    if !engine.subtitleTracks.isEmpty {
        Button {
            engine.clearSubtitle()
            changed()
        } label: {
            trackChoice("Subtitles: Off", on: engine.activeSubtitleTrackIndex == nil)
        }
        ForEach(engine.subtitleTracks) { t in
            Button {
                engine.selectSubtitleTrack(index: t.id)
                changed()
            } label: {
                trackChoice("Subtitles: " + TrackName.of(t, audio: false), on: t.id == engine.activeSubtitleTrackIndex)
            }
        }
    }
    if engine.audioTracks.count <= 1 && engine.subtitleTracks.isEmpty && versions.isEmpty && qualities.isEmpty {
        Button("This video has one audio track and no subtitles") {}
    }
    #if os(tvOS)
    if !qualities.isEmpty {
        qualityChoices(qualities, pick: pickQuality, changed: changed)
    }
    if let lowData {
        lowDataChoices(lowData, changed: changed)
    }
    #endif
}

/// A version's label in two parts for the Apple TV's dialog: the video
/// ("2160p HEVC HDR10") and the rest ("TrueHD 7.1 · 31 Mbps"), split at
/// the label's first " · "; no rest when it has one part.
struct VersionLines {
    let video: String
    let rest: String?

    init(_ label: String) {
        if let cut = label.range(of: " · ") {
            video = String(label[..<cut.lowerBound])
            let after = String(label[cut.upperBound...])
            rest = after.isEmpty ? nil : after
        } else {
            video = label
            rest = nil
        }
    }
}

/// The Quality row: on iPhone a submenu, "Quality: Auto", with Auto (what it
/// does under it) and the sizes the ticket offers, each converted on the
/// server; in the Apple TV's dialog a button for each. A pick plays from
/// where the play is, and is kept for this device (QualitySetting).
@MainActor @ViewBuilder
private func qualityChoices(_ qualities: [Quality], pick: @escaping (Int) -> Void,
                            changed: @escaping () -> Void) -> some View {
    // A size the ticket doesn't offer (the source is no taller) is Auto here.
    let now = qualities.first(where: { $0.height == QualitySetting.height })
    #if os(iOS)
    Menu {
        Section(QualitySetting.autoHint) {
            Button {
                pick(0)
                changed()
            } label: {
                trackChoice("Auto", on: now == nil)
            }
        }
        Section("Converted on the server") {
            ForEach(qualities) { q in
                Button {
                    pick(q.height)
                    changed()
                } label: {
                    trackChoice(q.label, on: now == q)
                }
            }
        }
    } label: {
        Text("Quality: " + (now?.label ?? "Auto"))
    }
    #else
    Button {
        pick(0)
        changed()
    } label: {
        trackChoice("Quality: Auto", on: now == nil)
    }
    ForEach(qualities) { q in
        Button {
            pick(q.height)
            changed()
        } label: {
            trackChoice("Quality: " + q.label, on: now == q)
        }
    }
    #endif
}

/// Save data's row (low data mode): on iPhone a submenu, "Save data: Auto (on)"; in
/// the Apple TV's dialog, which has no submenus, a button for each
/// setting. A change applies to the next ticket.
@MainActor @ViewBuilder
private func lowDataChoices(_ lowData: LowData, changed: @escaping () -> Void) -> some View {
    #if os(iOS)
    Menu {
        Section("For the next video") {
            ForEach(LowData.Setting.allCases) { s in
                Button {
                    lowData.setting = s
                    changed()
                } label: {
                    trackChoice(lowData.label(for: s), on: lowData.setting == s)
                }
            }
        }
    } label: {
        Text("Save data: " + lowData.label)
    }
    #else
    ForEach(LowData.Setting.allCases) { s in
        Button {
            lowData.setting = s
            changed()
        } label: {
            trackChoice("Save data: " + lowData.label(for: s), on: lowData.setting == s)
        }
    }
    #endif
}

@MainActor @ViewBuilder
private func versionChoices(_ versions: [MediaVersion], pick: @escaping (String) -> Void,
                            changed: @escaping () -> Void) -> some View {
    ForEach(versions) { v in
        Button {
            pick(v.id)
            changed()
        } label: {
            trackChoice(v.label, on: v.selected == true)
        }
    }
}

@ViewBuilder
private func trackChoice(_ text: String, on: Bool) -> some View {
    if on {
        Label(text, systemImage: "checkmark")
    } else {
        Text(text)
    }
}

// MARK: - Subtitles

/// The engine hands subtitles to the host as cues on the source's clock;
/// this draws the text ones that are due along the bottom.
private struct SubtitleOverlay: View {
    @ObservedObject var engine: AetherEngine

    var body: some View {
        if engine.activeSubtitleTrackIndex != nil, !engine.subtitleCues.isEmpty {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let t = engine.sourceTime
                let lines = engine.subtitleCues
                    .filter { $0.startTime <= t && t < $0.endTime }
                    .compactMap(Self.text)
                VStack {
                    Spacer()
                    if !lines.isEmpty {
                        Text(lines.joined(separator: "\n"))
                            #if os(tvOS)
                            .font(.system(size: 44, weight: .semibold))
                            #else
                            .font(.system(size: 20, weight: .semibold))
                            #endif
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .shadow(color: .black, radius: 3)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                            .padding(.bottom, 48)
                            .padding(.horizontal, 24)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private static func text(_ cue: SubtitleCue) -> String? {
        switch cue.body {
        case .text(let s): s
        case .richText(let runs): runs.map(\.text).joined()
        case .image: nil
        }
    }
}
