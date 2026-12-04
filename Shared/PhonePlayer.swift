import AetherEngine
import SwiftUI

// The iPhone and iPad player's controls, films and live TV alike, to the
// shared player spec (the owner's picks): system-style controls. Close and Picture in Picture top left,
// AirPlay (Play on) top right; back 10 s, play/pause and forward 30 s in
// the middle, with channel down and up beside them for live TV; at the
// bottom the detail line and the title, one scrubber with elapsed and
// remaining time (live: the window the server keeps, the LIVE pill and
// Jump to live), then Subtitles and Settings, which open one sheet:
// Audio, Subtitles, then Quality, Save data and Play on. Audio and
// Subtitles start with Reeltinee Preferred, which follows the account's
// playback languages. No Reeltinee mark over the picture.

// MARK: - Playback languages

/// The account's playback languages (Settings → Playback on the web):
/// GET /me/preferences' `audio_language`, `subtitles` and
/// `subtitle_language`. Reeltinee Preferred picks by them, as the web's
/// lib/tracks.ts does, and a play asks the engine for them up front.
struct LanguagePrefs: Equatable {
    /// ISO 639 code, nil for none (the item's default track).
    var audio: String?
    var subtitlesOn = false
    var subtitle: String?

    init(audio: String? = nil, subtitlesOn: Bool = false, subtitle: String? = nil) {
        self.audio = audio.flatMap { $0.isEmpty ? nil : $0 }
        self.subtitlesOn = subtitlesOn
        self.subtitle = subtitle.flatMap { $0.isEmpty ? nil : $0 }
    }

    init(_ p: Preferences) {
        self.init(audio: p.audioLanguage, subtitlesOn: p.subtitles == "on", subtitle: p.subtitleLanguage)
    }

    /// The subtitles' language when they're on: their own, else the audio's, else English.
    var subtitleLanguage: String? {
        subtitlesOn ? (subtitle ?? audio ?? "eng") : nil
    }

    /// For LoadOptions.preferredAudioLanguages.
    var audioLanguages: [String] { audio.map { [$0] } ?? [] }
    /// For LoadOptions.preferredSubtitleLanguages: none leaves subtitles off.
    var subtitleLanguages: [String] { subtitleLanguage.map { [$0] } ?? [] }
}

/// The signed-in account's playback languages, read when a player opens
/// and kept for the next one.
@MainActor
final class PlaybackLanguages: ObservableObject {
    static let shared = PlaybackLanguages()

    @Published private(set) var prefs = LanguagePrefs()

    func load(_ client: ReeltineeClient) async {
        guard let p = try? await client.preferences() else { return }
        let next = LanguagePrefs(p)
        if next != prefs { prefs = next }
    }
}

extension LoadOptions {
    /// The engine picks its first audio track and subtitles by the account's languages.
    mutating func follow(_ prefs: LanguagePrefs) {
        preferredAudioLanguages = prefs.audioLanguages
        preferredSubtitleLanguages = prefs.subtitleLanguages
    }
}

/// ISO 639-1 and 639-2 (B and T) codes of one language compare equal
/// ("en", "eng"; "de", "ger", "deu"); case and a region don't matter.
enum LanguageMatch {
    static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a = canonical(a), let b = canonical(b) else { return false }
        return a == b
    }

    static func canonical(_ code: String?) -> String? {
        guard var c = code?.trimmingCharacters(in: .whitespaces).lowercased(), !c.isEmpty else { return nil }
        if let cut = c.firstIndex(where: { $0 == "-" || $0 == "_" }) { c = String(c[..<cut]) }
        guard !c.isEmpty, c != "und", c != "mul", c != "zxx" else { return nil }
        if c.count == 3 {
            if let two = alpha3[c] { return two }
            if let two = Locale.LanguageCode(c).identifier(.alpha2) { return two }
        }
        return c
    }

    /// The common ones, B and T forms, where Foundation may not resolve the B form.
    private static let alpha3: [String: String] = [
        "eng": "en", "fre": "fr", "fra": "fr", "ger": "de", "deu": "de", "spa": "es", "ita": "it",
        "dut": "nl", "nld": "nl", "por": "pt", "rus": "ru", "jpn": "ja", "kor": "ko", "chi": "zh",
        "zho": "zh", "ara": "ar", "hin": "hi", "swe": "sv", "nor": "no", "nob": "nb", "nno": "nn",
        "dan": "da", "fin": "fi", "pol": "pl", "cze": "cs", "ces": "cs", "slo": "sk", "slk": "sk",
        "gre": "el", "ell": "el", "tur": "tr", "heb": "he", "hun": "hu", "rum": "ro", "ron": "ro",
        "per": "fa", "fas": "fa", "ice": "is", "isl": "is", "wel": "cy", "cym": "cy", "baq": "eu",
        "eus": "eu", "arm": "hy", "hye": "hy", "geo": "ka", "kat": "ka", "mac": "mk", "mkd": "mk",
        "may": "ms", "msa": "ms", "alb": "sq", "sqi": "sq", "bur": "my", "mya": "my", "tib": "bo",
        "bod": "bo", "ukr": "uk", "vie": "vi", "tha": "th", "ind": "id", "cat": "ca", "glg": "gl",
        "hrv": "hr", "srp": "sr", "slv": "sl", "bul": "bg", "est": "et", "lav": "lv", "lit": "lt",
        "fil": "fil", "tgl": "tl", "tam": "ta", "tel": "te", "ben": "bn", "urd": "ur",
    ]
}

/// Reeltinee Preferred's tracks, as the web's lib/tracks.ts picks them.
enum PreferredTracks {
    /// The first audio track in the account's language, else the item's
    /// default, else the first.
    static func audio(_ tracks: [TrackInfo], _ prefs: LanguagePrefs) -> Int? {
        if let lang = prefs.audio, let t = tracks.first(where: { LanguageMatch.same($0.language, lang) }) {
            return t.id
        }
        return (tracks.first(where: \.isDefault) ?? tracks.first)?.id
    }

    /// With subtitles on in the account, the first full (not forced) track
    /// in their language, else a forced one in it; off (nil) otherwise.
    static func subtitle(_ tracks: [TrackInfo], _ prefs: LanguagePrefs) -> Int? {
        guard let lang = prefs.subtitleLanguage else { return nil }
        let inLanguage = tracks.filter { LanguageMatch.same($0.language, lang) }
        return (inLanguage.first(where: { !$0.isForced }) ?? inLanguage.first)?.id
    }
}

#if os(iOS)

// MARK: - The sheet's tracks

/// A track as the sheet lists it.
struct TrackOption: Identifiable, Equatable {
    let id: Int
    let name: String
}

/// What the viewer picked for subtitles: Reeltinee Preferred, Off or a track.
enum SubtitlePick: Equatable {
    case preferred, off, track(Int)
}

/// The engine's tracks for the sheet, with Reeltinee Preferred's picks.
struct PlayerTracks: Equatable {
    var audio: [TrackOption] = []
    var subtitles: [TrackOption] = []
    var activeAudio: Int?
    var activeSubtitle: Int?
    /// Reeltinee Preferred's audio track; nil before the tracks are known.
    var preferredAudio: Int?
    /// Reeltinee Preferred's subtitles; nil is off.
    var preferredSubtitle: Int?

    @MainActor
    init(_ engine: AetherEngine, prefs: LanguagePrefs) {
        audio = engine.audioTracks.map { TrackOption(id: $0.id, name: TrackName.of($0, audio: true)) }
        subtitles = engine.subtitleTracks.map { TrackOption(id: $0.id, name: TrackName.of($0, audio: false)) }
        activeAudio = engine.activeAudioTrackIndex
        activeSubtitle = engine.activeSubtitleTrackIndex
        preferredAudio = PreferredTracks.audio(engine.audioTracks, prefs)
        preferredSubtitle = PreferredTracks.subtitle(engine.subtitleTracks, prefs)
    }

    init(audio: [TrackOption], subtitles: [TrackOption], activeAudio: Int?, activeSubtitle: Int?,
         preferredAudio: Int?, preferredSubtitle: Int?) {
        self.audio = audio
        self.subtitles = subtitles
        self.activeAudio = activeAudio
        self.activeSubtitle = activeSubtitle
        self.preferredAudio = preferredAudio
        self.preferredSubtitle = preferredSubtitle
    }

    func name(audio id: Int?) -> String? { audio.first { $0.id == id }?.name }
    func name(subtitle id: Int?) -> String? { subtitles.first { $0.id == id }?.name }
}

/// The viewer's picks in the sheet for what's playing: nil audio and
/// `.preferred` subtitles follow Reeltinee Preferred. A new film, episode
/// or channel starts on Reeltinee Preferred again.
struct TrackPicks: Equatable {
    var audio: Int?
    var subtitle: SubtitlePick = .preferred

    /// Sets the engine's audio track to this pick.
    @MainActor
    func applyAudio(to engine: AetherEngine, prefs: LanguagePrefs) {
        if let id = audio ?? PreferredTracks.audio(engine.audioTracks, prefs), id != engine.activeAudioTrackIndex {
            engine.selectAudioTrack(index: id)
        }
    }

    /// Sets the engine's subtitles to this pick.
    @MainActor
    func applySubtitle(to engine: AetherEngine, prefs: LanguagePrefs) {
        let id: Int?
        switch subtitle {
        case .preferred: id = PreferredTracks.subtitle(engine.subtitleTracks, prefs)
        case .off: id = nil
        case .track(let t): id = t
        }
        guard id != engine.activeSubtitleTrackIndex else { return }
        if let id {
            engine.selectSubtitleTrack(index: id)
        } else {
            engine.clearSubtitle()
        }
    }
}

/// The player's one sheet, or Play on's.
enum PlayerSheet: String, Identifiable {
    /// Audio, Subtitles, Quality, Save data, Play on; `subtitles` opens it at Subtitles.
    case settings, subtitles, playOn
    var id: String { rawValue }
}

// MARK: - Controls

/// One of the top row's round buttons.
private struct PlayerCircle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(width: 40, height: 40)
            .background(Color(white: 0.32).opacity(0.55), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}

extension View {
    fileprivate func playerCircle() -> some View { modifier(PlayerCircle()) }
}

/// The controls over the picture, in the spec's order, for films and
/// live TV: the caller gives the transport and the scrubber.
struct PhonePlayerControls<Transport: View, Scrubber: View>: View {
    let title: String
    var detail: String?
    var badges: AnyView?
    /// Hidden while the video starts or after it failed (the cover's spinner or message is there).
    var showsPlayback = true
    var subtitlesOn = false
    var close: () -> Void
    var playOn: () -> Void
    var sheet: (PlayerSheet) -> Void
    /// Jump to live, when the picture is behind the live edge.
    var jumpToLive: (() -> Void)?
    @ViewBuilder var transport: Transport
    @ViewBuilder var scrubber: Scrubber

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).playerCircle()
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("player.close")
                PictureInPictureButton(round: true)
                    .accessibilityIdentifier("player.pip")
                Spacer()
                PlayOnButton(round: true, action: playOn)
                    .accessibilityIdentifier("player.airplay")
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 32)
            .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
            Spacer()
            transport
                .opacity(showsPlayback ? 1 : 0)
                .disabled(!showsPlayback)
            Spacer()
            VStack(alignment: .leading, spacing: 0) {
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.brand(.footnote))
                        .opacity(0.8)
                        .accessibilityIdentifier("player.detail")
                }
                Text(title)
                    .font(.brand(.title3, .semibold))
                    .accessibilityIdentifier("player.title")
                if let badges { badges.padding(.top, 4) }
                if showsPlayback {
                    scrubber.padding(.top, 10)
                }
                HStack(spacing: 8) {
                    if let jumpToLive {
                        Button(action: jumpToLive) {
                            Text("Jump to live")
                                .font(.brand(.subheadline, .bold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(.white.opacity(0.2), in: Capsule())
                        }
                        .accessibilityIdentifier("player.jumpToLive")
                    }
                    Spacer()
                    Button { sheet(.subtitles) } label: {
                        Image(systemName: subtitlesOn ? "captions.bubble.fill" : "captions.bubble")
                            .font(.system(size: 20)).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Subtitles")
                    .accessibilityIdentifier("player.subtitles")
                    Button { sheet(.settings) } label: {
                        Image(systemName: "gearshape").font(.system(size: 20)).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier("player.settings")
                }
                .padding(.top, 8)
            }
            .lineLimit(1)
            .padding(.horizontal, 20)
            .padding(.top, 32)
            .padding(.bottom, 4)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
        }
        .foregroundStyle(.white)
    }
}

/// Back 10 s, play/pause and forward 30 s; live adds channel down and up
/// either side.
struct PhoneTransport: View {
    var playing: Bool
    /// The seek spinner sits where play/pause does.
    var waiting = false
    var canSkip = true
    var back: () -> Void
    var playPause: () -> Void
    var forward: () -> Void
    /// Live: channel down and up; nil without a lineup to step along.
    var channelDown: (() -> Void)?
    var channelUp: (() -> Void)?
    var live = false

    var body: some View {
        HStack(spacing: 0) {
            if live {
                small("chevron.down", "Channel down", id: "player.channelDown", action: channelDown)
                Spacer(minLength: 4)
            }
            small("gobackward.10", "Back 10 seconds", id: "player.back10", action: canSkip ? back : nil)
            Spacer(minLength: 4)
            Button(action: playPause) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 46))
                    .frame(width: 84, height: 84)
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            .accessibilityIdentifier("player.playPause")
            .opacity(waiting ? 0 : 1)
            .disabled(waiting)
            Spacer(minLength: 4)
            small("goforward.30", "Forward 30 seconds", id: "player.forward30", action: canSkip ? forward : nil)
            if live {
                Spacer(minLength: 4)
                small("chevron.up", "Channel up", id: "player.channelUp", action: channelUp)
            }
        }
        .frame(maxWidth: live ? 400 : 300)
        .padding(.horizontal, 24)
    }

    private func small(_ symbol: String, _ label: String, id: String, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Image(systemName: symbol).font(.system(size: 30)).frame(width: 56, height: 56)
        }
        .disabled(action == nil)
        .opacity(action == nil ? 0.4 : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// A film's, an episode's or a catch-up program's scrubber: elapsed under
/// the left end, the time left under the right.
struct PhoneScrubber: View {
    let position: Double
    let duration: Double
    var seek: (Double) -> Void
    var editing: (Bool) -> Void = { _ in }

    var body: some View {
        let length = max(duration, 1)
        let at = min(max(position, 0), length)
        VStack(spacing: 2) {
            Slider(value: Binding(get: { at }, set: { seek($0) }), in: 0...length, onEditingChanged: editing)
                .tint(.white)
                .accessibilityLabel("Position")
                .accessibilityValue("\(Format.clock(at)) of \(Format.clock(length))")
                .accessibilityIdentifier("player.scrubber")
            HStack {
                Text(Format.clock(at))
                Spacer()
                Text("−" + Format.clock(length - at))
            }
            .font(.brand(.caption))
            .monospacedDigit()
            .opacity(0.8)
        }
    }
}

/// The live window the server keeps, on the session's timeline: from its
/// oldest second to the live edge, and where the picture is in it.
struct LiveWindowState: Equatable {
    let start: Double
    let end: Double
    let at: Double
    /// The engine says the picture is at the live edge.
    var atEdge: Bool

    var behind: Double { max(0, end - at) }
}

/// LIVE: coral at the live edge, gray when behind.
struct LivePill: View {
    var behind: Bool

    var body: some View {
        Text("● LIVE")
            .font(.brand(.caption2, .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(behind ? Color.white : Color.liveText)
            .background(behind ? Color.white.opacity(0.18) : Color.reeltineeLive,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityLabel(behind ? "Behind live" : "Live")
            .accessibilityIdentifier("player.livePill")
    }
}

/// Live TV's scrubber over the window the server keeps
/// (REELTINEE_LIVE_WINDOW, 3 minutes by default): the slot's start time
/// under the left end; under the right how far behind ("−0:42") and the
/// LIVE pill. Without a window to move in (still starting, on a Cast
/// device) the bar is full and can't be moved.
struct PhoneLiveScrubber: View {
    let window: LiveWindowState?
    /// The program's start, under the left end.
    var slotStart: Date?
    var seek: (Double) -> Void
    var editing: (Bool) -> Void = { _ in }

    var body: some View {
        let behind = window.map { !$0.atEdge } ?? false
        VStack(spacing: 2) {
            if let w = window {
                Slider(value: Binding(get: { min(max(w.at, w.start), w.end) }, set: { seek($0) }),
                       in: w.start...max(w.end, w.start + 1), onEditingChanged: editing)
                    .tint(.white)
                    .accessibilityLabel("Live window")
                    .accessibilityValue(behind ? "\(Format.clock(w.behind)) behind live" : "Live")
                    .accessibilityIdentifier("player.scrubber")
            } else {
                Slider(value: .constant(1), in: 0...1)
                    .tint(.white)
                    .disabled(true)
                    .accessibilityLabel("Live")
                    .accessibilityIdentifier("player.scrubber")
            }
            HStack(spacing: 6) {
                if let slotStart {
                    Text(slotStart, format: .dateTime.hour().minute())
                }
                Spacer()
                if behind, let w = window {
                    Text("−" + Format.clock(w.behind))
                }
                LivePill(behind: behind)
            }
            .font(.brand(.caption))
            .monospacedDigit()
            .opacity(0.9)
        }
    }
}

// MARK: - The sheet

/// Audio, Subtitles, then Quality, Save data and Play on, in one sheet.
/// Audio and Subtitles start with Reeltinee Preferred. An item with
/// several versions lists them last.
struct PlayerSettingsSheet: View {
    let tracks: PlayerTracks
    let picks: TrackPicks
    var pickAudio: (Int?) -> Void
    var pickSubtitle: (SubtitlePick) -> Void
    var qualities: [Quality] = []
    var pickQuality: (Int) -> Void = { _ in }
    var versions: [MediaVersion] = []
    var pickVersion: (String) -> Void = { _ in }
    /// Live TV: the sound off, kept across channels.
    var muted: Binding<Bool>?
    var playOn: () -> Void
    /// Opened from the Subtitles button: scrolled to Subtitles.
    var atSubtitles = false
    /// Opens at full height (the UI tests' harness, so every row shows).
    var startsLarge = false
    @State private var detent = PresentationDetent.medium

    @ObservedObject private var lowData = LowData.shared
    @ObservedObject private var cast = Cast.shared
    @ObservedObject private var airPlay = AirPlayRoute.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                List {
                    Section {
                        row("Reeltinee Preferred",
                            detail: tracks.name(audio: tracks.preferredAudio) ?? "Your language in Settings → Playback",
                            on: picks.audio == nil, id: "sheet.audio.preferred") { pickAudio(nil) }
                        ForEach(tracks.audio) { t in
                            row(t.name, on: picks.audio == t.id, id: "sheet.audio.\(t.id)") { pickAudio(t.id) }
                        }
                        if let muted {
                            Toggle("Mute", isOn: muted)
                                .accessibilityIdentifier("sheet.mute")
                        }
                    } header: {
                        Text("Audio")
                    }
                    Section {
                        row("Reeltinee Preferred",
                            detail: tracks.name(subtitle: tracks.preferredSubtitle) ?? "Off",
                            on: picks.subtitle == .preferred, id: "sheet.subtitles.preferred") { pickSubtitle(.preferred) }
                            .id("subtitles")
                        row("Off", on: picks.subtitle == .off, id: "sheet.subtitles.off") { pickSubtitle(.off) }
                        ForEach(tracks.subtitles) { t in
                            row(t.name, on: picks.subtitle == .track(t.id), id: "sheet.subtitles.\(t.id)") {
                                pickSubtitle(.track(t.id))
                            }
                        }
                    } header: {
                        Text("Subtitles")
                    }
                    Section {
                        if !qualities.isEmpty {
                            NavigationLink {
                                QualityList(qualities: qualities, pick: pickQuality)
                            } label: {
                                LabeledContent("Quality", value: currentQuality?.label ?? "Auto")
                            }
                            .accessibilityIdentifier("sheet.quality")
                        }
                        NavigationLink {
                            SaveDataList()
                        } label: {
                            LabeledContent("Save data", value: lowData.label)
                        }
                        .accessibilityIdentifier("sheet.saveData")
                        Button(action: playOn) {
                            LabeledContent("Play on", value: playingOn)
                        }
                        .tint(.primary)
                        .accessibilityIdentifier("sheet.playOn")
                    }
                    if versions.count > 1 {
                        Section {
                            ForEach(versions) { v in
                                row(v.label, on: v.selected == true, id: "sheet.version.\(v.id)") { pickVersion(v.id) }
                            }
                        } header: {
                            Text("Version")
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .onAppear {
                    if atSubtitles { scroll.scrollTo("subtitles", anchor: .top) }
                }
            }
            .navigationTitle("Audio & Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear { if startsLarge { detent = .large } }
    }

    private var currentQuality: Quality? {
        qualities.first { $0.height == QualitySetting.height }
    }

    private var playingOn: String {
        if let device = cast.device { return device }
        if let name = airPlay.name { return name }
        return UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone"
    }

    private func row(_ title: String, detail: String? = nil, on: Bool, id: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let detail {
                        Text(detail).font(.brand(.footnote)).foregroundStyle(Color.creamMuted)
                    }
                }
                Spacer()
                if on {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// Quality: Auto, then the sizes the ticket offers, each converted on the
/// server. A pick plays from where the play is, and is kept for this device.
private struct QualityList: View {
    let qualities: [Quality]
    let pick: (Int) -> Void
    @State private var height = QualitySetting.height

    var body: some View {
        let now = qualities.first { $0.height == height }
        List {
            Section {
                choice("Auto", on: now == nil) { choose(0) }
            } footer: {
                Text(QualitySetting.autoHint)
            }
            Section("Converted on the server") {
                ForEach(qualities) { q in
                    choice(q.label, on: now == q) { choose(q.height) }
                }
            }
        }
        .navigationTitle("Quality")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ h: Int) {
        pick(h)
        height = QualitySetting.height
    }
}

/// Save data: Off, Auto or On, for the next video.
private struct SaveDataList: View {
    @ObservedObject private var lowData = LowData.shared

    var body: some View {
        List {
            Section {
                ForEach(LowData.Setting.allCases) { s in
                    choice(lowData.label(for: s), on: lowData.setting == s) { lowData.setting = s }
                }
            } footer: {
                Text("Applies to the next video: up to 720p and about 4 Mbps while on.")
            }
        }
        .navigationTitle("Save data")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func choice(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            if on { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
        }
        .contentShape(Rectangle())
    }
    .tint(.primary)
    .accessibilityAddTraits(on ? .isSelected : [])
}

/// The sheet over the engine's tracks, redrawn as they change; a pick
/// sets the engine's tracks.
struct EnginePlayerSheet: View {
    @ObservedObject var engine: AetherEngine
    @Binding var picks: TrackPicks
    var qualities: [Quality] = []
    var pickQuality: (Int) -> Void = { _ in }
    var versions: [MediaVersion] = []
    var pickVersion: (String) -> Void = { _ in }
    var muted: Binding<Bool>?
    var playOn: () -> Void
    var atSubtitles = false
    @ObservedObject private var languages = PlaybackLanguages.shared

    var body: some View {
        PlayerSettingsSheet(
            tracks: PlayerTracks(engine, prefs: languages.prefs), picks: picks,
            pickAudio: { id in
                picks.audio = id
                picks.applyAudio(to: engine, prefs: languages.prefs)
            },
            pickSubtitle: { pick in
                picks.subtitle = pick
                picks.applySubtitle(to: engine, prefs: languages.prefs)
            },
            qualities: qualities, pickQuality: pickQuality,
            versions: versions, pickVersion: pickVersion,
            muted: muted, playOn: playOn, atSubtitles: atSubtitles)
    }
}

// MARK: - UI test harness

#if DEBUG
/// The controls and the sheet with canned values, for the UI tests
/// (`-ReeltineeUITestPlayer film|live|behind`): the simulator gets no
/// stream, so the real players never get past their cover there.
struct PlayerControlsPreview: View {
    let variant: String
    @State private var sheet: PlayerSheet?
    @State private var picks = TrackPicks()

    static var variant: String? {
        let args = ProcessInfo.processInfo.arguments
        guard UITestMode.active, let i = args.firstIndex(of: "-ReeltineeUITestPlayer"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    private var live: Bool { variant != "film" }

    private var tracks: PlayerTracks {
        PlayerTracks(audio: [TrackOption(id: 1, name: "English · 5.1"), TrackOption(id: 2, name: "English · Stereo"),
                             TrackOption(id: 3, name: "English · Commentary · Stereo")],
                     subtitles: [TrackOption(id: 4, name: "English"), TrackOption(id: 5, name: "English · SDH"),
                                 TrackOption(id: 6, name: "Dutch")],
                     activeAudio: 1, activeSubtitle: nil, preferredAudio: 1, preferredSubtitle: nil)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhonePlayerControls(
                title: live ? "The Evening Report" : "Tears of Steel",
                detail: live ? "1 Reeltinee News · 7:00 – 8:00 PM · next Weather Tonight" : "2012 · Science fiction · 12m",
                close: {}, playOn: {}, sheet: { sheet = $0 },
                jumpToLive: variant == "behind" ? {} : nil
            ) {
                PhoneTransport(playing: true, back: {}, playPause: {}, forward: {},
                               channelDown: {}, channelUp: {}, live: live)
            } scrubber: {
                if live {
                    PhoneLiveScrubber(window: LiveWindowState(start: 0, end: 180, at: variant == "behind" ? 138 : 178,
                                                              atEdge: variant != "behind"),
                                      slotStart: Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: Date()),
                                      seek: { _ in })
                } else {
                    PhoneScrubber(position: 302, duration: 720, seek: { _ in })
                }
            }
        }
        .sheet(item: $sheet) { which in
            PlayerSettingsSheet(tracks: tracks, picks: picks,
                                pickAudio: { picks.audio = $0 }, pickSubtitle: { picks.subtitle = $0 },
                                qualities: live ? [] : [Quality(height: 1080, label: "1080p"), Quality(height: 720, label: "720p")],
                                playOn: {}, atSubtitles: which == .subtitles, startsLarge: true)
        }
    }
}
#endif

#endif
