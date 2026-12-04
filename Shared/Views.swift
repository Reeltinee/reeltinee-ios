import AetherEngine
import CoreImage.CIFilterBuiltins
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var player = LivePlayer.shared
    @ObservedObject private var gate = LaunchGate.shared
    @ObservedObject private var themes = ThemeStore.shared
    /// The launch intro plays once, when the app starts.
    @State private var intro = !UITestMode.active || UITestMode.intro

    var body: some View {
        Group {
            if let problem = model.unsupported, model.phase != .noServer {
                ServerUnsupportedView(message: problem)
            } else {
                switch model.phase {
                case .noServer: ServerEntryView()
                case .signedOut: PairingView()
                case .signedIn: HomeView()
                }
            }
        }
        // A new theme, or Increase Contrast turned on or off, rebuilds the
        // screens, so every color reads it (Theme.swift).
        .id("\(themes.theme.rawValue)-\(themes.increasedContrast)")
        .font(.ui())
        .foregroundStyle(Color.cream)
        .tint(Color.accentText)
        .background(Color.ink.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { await model.checkServer() }
        #if os(tvOS)
        // Focus stays on the intro (Select or Menu skips it) until it's gone.
        .disabled(intro)
        #endif
        .overlay {
            if intro {
                LaunchIntro(ready: model.phase != .signedIn || gate.homeSettled) { intro = false }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { player.channel != nil },
            set: { if !$0 { player.close() } }
        )) {
            PlayerView()
        }
    }
}

// MARK: - Sign-in

/// Signs in the way Reeltinee's TV apps do: the device shows a code, and someone
/// signed in to Reeltinee approves it at <server>/pair. On iPhone the link opens
/// in Safari, where the viewer is usually signed in already.
struct PairingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var code: String?
    @State private var error: String?
    @State private var showServers = false
    /// What the iPhone that found the server said of the code.
    @State private var helperNote: String?

    private var deviceKind: String {
        #if os(tvOS)
        "appletv"
        #else
        "iphone"
        #endif
    }

    private var pairURL: URL? {
        guard let code else { return nil }
        var parts = URLComponents(string: model.server)
        parts?.path = "/pair"
        parts?.queryItems = [URLQueryItem(name: "code", value: code)]
        return parts?.url
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Self.spacing) {
                Wordmark()
                    .padding(.bottom, 4)
                if let code {
                    Text("Sign in with this code").font(.brand(.headline))
                    TicketStub(code: code)
                        .frame(maxWidth: Self.ticketWidth)
                    if let pairURL {
                        #if os(tvOS)
                        if let helper = model.pairingHelper {
                            Text(helperNote ?? "Approve on \(helper.name).")
                                .font(.brand(.headline))
                                .multilineTextAlignment(.center)
                        }
                        // A phone's camera opens the server's approval page with the code
                        // filled in; or the short address to type, and the code above.
                        HStack(alignment: .center, spacing: 48) {
                            QRCode(text: pairURL.absoluteString)
                                .frame(width: 260, height: 260)
                                .accessibilityLabel("A QR code that opens \(pairURL.host() ?? "your server")/pair with this code")
                            Text("Scan with your phone\u{2019}s camera, or open \(pairURL.host() ?? "your server")/pair on any signed-in device and enter the code.")
                                .foregroundStyle(Color.creamMuted)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: 520, alignment: .leading)
                        }
                        #else
                        Link(destination: pairURL) {
                            Text("Approve in Safari")
                        }
                        .buttonStyle(PillButtonStyle(fill: true))
                        .frame(maxWidth: Self.ticketWidth)
                        Text("Or open \(pairURL.host() ?? "your server")/pair on any signed-in device and enter the code.")
                            .font(.brand(.footnote))
                            .foregroundStyle(Color.creamMuted)
                            .multilineTextAlignment(.center)
                        #endif
                    }
                } else if error == nil {
                    MarqueeBulbs()
                        .padding(.vertical, 24)
                }
                if let error {
                    Text(error).foregroundStyle(Color.accentText).multilineTextAlignment(.center)
                    Button("Try again") { Task { await pair() } }
                        .buttonStyle(PillButtonStyle())
                }
                Spacer().frame(height: 12)
                Button { showServers = true } label: {
                    Text("Server: \(URL(string: model.server)?.host() ?? model.server)").focusInk()
                        #if os(iOS)
                        // A 44 pt target for a footnote-sized link.
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        #endif
                }
                    .font(.brand(.footnote))
                    #if os(iOS)
                    .foregroundStyle(Color.accentText)
                    #endif
                    .accessibilityHint("Choose another server")
            }
            .padding()
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .task(id: model.server) { await pair() }
        .task(id: code) { await askHelper() }
        .sheet(isPresented: $showServers) { ServerPicker() }
    }

    /// A TV set up from an iPhone sends it the code; the phone approves it
    /// over the server's API, and the poll below signs the TV in.
    private func askHelper() async {
        #if os(tvOS)
        guard let code, let helper = model.pairingHelper, URL(string: model.server)?.host() == helper.host else { return }
        helperNote = nil
        let reply = await PhonePairing.send(LocalDiscovery.PairRequest(code: code, device: deviceName()), to: helper.endpoint)
        guard !Task.isCancelled else { return }
        switch reply {
        case .some(let r) where r.approved:
            helperNote = "Approved on \(helper.name). Signing in\u{2026}"
        case .some(let r):
            helperNote = r.message ?? "Not approved on \(helper.name)."
        case .none:
            helperNote = "\(helper.name) didn\u{2019}t answer. Scan the code or enter it on another device."
        }
        #endif
    }

    #if os(tvOS)
    private static let spacing: CGFloat = 36
    private static let ticketWidth: CGFloat = 820
    #else
    private static let spacing: CGFloat = 22
    private static let ticketWidth: CGFloat = 400
    #endif

    private func pair() async {
        code = nil
        error = nil
        let client = model.client
        do {
            // Approving in Safari on the same phone sends the app to the
            // background: iOS can drop its poll in flight, and the view can
            // start over on return. Keep the code until it expires, and treat
            // a lost connection as a missed poll.
            let pending: PendingPairing
            if let p = PendingPairing.current, p.server == model.server, p.deadline > Date() {
                pending = p
            } else {
                let start = try await client.pairStart(deviceName: deviceName(), deviceKind: deviceKind)
                pending = PendingPairing(server: model.server, start: start,
                                         deadline: Date().addingTimeInterval(TimeInterval(start.expiresIn)))
                PendingPairing.current = pending
            }
            code = pending.start.code
            while Date() < pending.deadline {
                try await Task.sleep(for: .seconds(max(pending.start.interval, 2)))
                do {
                    if try await client.pairPoll(secret: pending.start.deviceSecret) != nil {
                        PendingPairing.current = nil
                        model.signedIn()
                        return
                    }
                } catch let lost as URLError where Self.transient.contains(lost.code) {
                    continue
                }
            }
            PendingPairing.current = nil
            code = nil
            error = Self.expired
        } catch is CancellationError {
            // Leaving the sign-in screen ends the code: it lasts only while
            // it's on screen (owner). On iPhone the
            // trip to Safari keeps it; choosing another server doesn't.
            #if os(tvOS)
            let leaving = true
            #else
            let leaving = PendingPairing.current.map { $0.server != model.server } ?? false
            #endif
            if leaving, let p = PendingPairing.current {
                PendingPairing.current = nil
                Task { await client.pairCancel(secret: p.start.deviceSecret) }
            }
        } catch {
            // A pairing the server refused (unknown, used, expired, or the
            // account can't sign in) is dead: Try again starts a new one
            // rather than polling it until its deadline. Anything else (a
            // busy or failing server) keeps the code, which may be approved.
            if case ClientError.server(let status, _, _) = error, [403, 404, 410].contains(status) {
                PendingPairing.current = nil
            }
            code = nil
            if case ClientError.server(_, "pairing_expired", _) = error {
                self.error = Self.expired
            } else {
                self.error = error.localizedDescription
            }
        }
    }

    /// An expired code says exactly that, and how to get a new one (owner).
    static let expired = "The code expired. Choose Try again for a new code, then enter it on your phone or computer."

    /// Connection errors a trip to Safari and back can cause.
    private static let transient: Set<URLError.Code> = [
        .networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost, .cancelled,
    ]

    private func deviceName() -> String {
        #if os(tvOS)
        "Apple TV"
        #else
        UIDevice.current.name
        #endif
    }
}

/// The code on screen, kept while the app is away in Safari.
private struct PendingPairing {
    @MainActor static var current: PendingPairing?

    let server: String
    let start: PairStart
    let deadline: Date
}

/// First run: the app has no built-in server, so the viewer types the
/// address of their own Reeltinee server, then signs in there with a code.
struct ServerEntryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var address = ""
    @State private var problem: String?
    @State private var checking = false
    /// Reeltinee servers, and iPhones on Set Up Apple TV, on this network: chosen with a click, no typing. Apple TV only.
    @StateObject private var nearby = LocalServerBrowser()

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    DriveInScenery()
                        .frame(height: min(max(geo.size.height * 0.42, 220), 520))
                        .overlay(alignment: .topTrailing) {
                            Sparkles(size: 40).padding(.top, 24).padding(.trailing, 32)
                        }
                    VStack(spacing: 20) {
                        Wordmark(height: Self.wordmark)
                        Text("Every day\u{2019}s a matinee.")
                            .eyebrowStyle()
                        if !nearby.found.isEmpty {
                            Text("On your network")
                                .eyebrowStyle()
                            ForEach(nearby.found) { found in
                                Button { choose(found) } label: {
                                    VStack(spacing: 4) {
                                        Text(found.kind == .phone ? "From \(found.name)" : found.name)
                                        Text(found.host)
                                            .font(.brand(.footnote))
                                            .foregroundStyle(Color.creamMuted)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(PillButtonStyle(fill: true))
                                .frame(maxWidth: 560)
                                .disabled(checking)
                            }
                            Text("Or enter your server\u{2019}s address.")
                                .multilineTextAlignment(.center)
                                .foregroundStyle(Color.creamMuted)
                                .frame(maxWidth: 560)
                        } else {
                            Text("Reeltinee plays from your own Reeltinee server. Enter its address to sign in.")
                                .multilineTextAlignment(.center)
                                .foregroundStyle(Color.creamMuted)
                                .frame(maxWidth: 560)
                            #if os(tvOS)
                            Text("Or open Reeltinee on your iPhone, go to Settings \u{203A} Set Up Apple TV, and it shows up here.")
                                .font(.brand(.footnote))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(Color.creamMuted)
                                .frame(maxWidth: 560)
                            #endif
                        }
                        ServerAddressField(address: $address)
                            .frame(maxWidth: 560)
                            .onSubmit(connect)
                        if let problem {
                            Text(problem)
                                .font(.brand(.footnote))
                                .foregroundStyle(Color.accentText)
                                .multilineTextAlignment(.center)
                        }
                        Button(checking ? "Checking…" : "Continue", action: connect)
                            .buttonStyle(PillButtonStyle(fill: true))
                            .frame(maxWidth: 560)
                            .disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 28)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)
        }
        #if os(tvOS)
        // Only the TV looks: on a phone the browser would ask for Local
        // Network access on the very first screen, for a list it rarely needs.
        .onAppear { nearby.start() }
        .onDisappear { nearby.stop() }
        #endif
    }

    private func choose(_ found: LocalDiscovery.Found) {
        checking = true
        Task {
            model.pairingHelper = found.kind == .phone ? found : nil
            problem = ServerChoiceText.problem(await model.setServer(found.url),
                                               notAnAddress: "\(found.name) announced an address Reeltinee can\u{2019}t use.")
            if problem != nil { model.pairingHelper = nil }
            checking = false
        }
    }

    #if os(tvOS)
    private static let wordmark: CGFloat = 96
    #else
    private static let wordmark: CGFloat = 64
    #endif

    private func connect() {
        checking = true
        Task {
            problem = ServerChoiceText.problem(await model.setServer(address),
                                               notAnAddress: "That isn't a web address. Try one like reeltinee.example.com.")
            checking = false
        }
    }
}

enum ServerChoiceText {
    /// The line shown under the address after a choice, or nil once chosen.
    static func problem(_ choice: AppModel.Choice, notAnAddress: String) -> String? {
        switch choice {
        case .chosen: nil
        case .notAnAddress: notAnAddress
        case .refused(let message): message
        }
    }
}

/// The chosen server is too old for this app (or speaks another API
/// version): says so, with a retry for once it's updated and a way to
/// choose another server.
struct ServerUnsupportedView: View {
    @EnvironmentObject private var model: AppModel
    let message: String
    @State private var showServers = false
    @State private var checking = false

    var body: some View {
        VStack(spacing: 24) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.creamMuted)
                    .accessibilityHidden(true)
                Sparkles(size: 22).offset(x: 34, y: -18)
            }
            Text("This server needs an update").font(.brand(.title2, .bold))
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.creamMuted)
                .frame(maxWidth: 560)
                .accessibilityIdentifier("server-unsupported")
            Button(checking ? "Checking…" : "Try Again") {
                checking = true
                Task {
                    await model.checkServer()
                    checking = false
                }
            }
            .buttonStyle(PillButtonStyle())
            .disabled(checking)
            Button { showServers = true } label: { Text("Use Another Server").focusInk() }
        }
        .padding()
        .sheet(isPresented: $showServers) { ServerPicker() }
    }
}

/// A server address: a web address keyboard, no capitals or corrections.
/// On its own (first run) it's a raised box in the theme's colors, as
/// tall as the Continue button under it; in a Form row it's plain.
struct ServerAddressField: View {
    @Binding var address: String
    var boxed = true

    var body: some View {
        TextField("Server address", text: $address,
                  prompt: Text(verbatim: "reeltinee.example.com").foregroundStyle(Color.creamMuted))
            .textContentType(.URL)
            .autocorrectionDisabled()
            #if os(iOS)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            .modifier(AddressBox(on: boxed))
            #endif
            .accessibilityLabel("Server address")
    }
}

#if os(iOS)
private struct AddressBox: ViewModifier {
    let on: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if on {
            content
                .font(.brand(.body))
                .foregroundStyle(Color.cream)
                .tint(Color.cream)
                .focused($focused)
                .padding(.horizontal, 16)
                .frame(minHeight: LibraryMetrics.buttonHeight)
                .background(Color.inkRaised,
                            in: RoundedRectangle(cornerRadius: LibraryMetrics.buttonCorner, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: LibraryMetrics.buttonCorner, style: .continuous)
                        .strokeBorder(focused ? Color.cream.opacity(0.85) : Color.cream.opacity(0.25),
                                      lineWidth: focused ? 1.5 : 1)
                }
        } else {
            content
        }
    }
}
#endif

/// Settings and the sign-in screen: change to another server.
struct ServerPicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var custom = ""
    @State private var problem: String?
    @State private var checking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ServerAddressField(address: $custom, boxed: false)
                    Button {
                        checking = true
                        Task {
                            let choice = await model.setServer(custom)
                            checking = false
                            if choice == .chosen { dismiss() } else {
                                problem = ServerChoiceText.problem(choice, notAnAddress: "That isn't a web address.")
                            }
                        }
                    } label: {
                        Text(checking ? "Checking…" : "Use this server").focusInk()
                    }
                    .disabled(checking)
                } header: {
                    Text("Server address")
                } footer: {
                    Text(problem ?? "Changing servers signs you out of this one.")
                }
            }
            .navigationTitle("Server")
        }
        .onAppear { custom = model.server }
    }
}

/// Apple TV: a row's label dark on the white focus highlight. In a sheet
/// (ServerPicker) tvOS leaves it white there, so the focused row reads blank.
private struct FocusInk: ViewModifier {
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        #if os(tvOS)
        content.foregroundStyle(focused ? Color.ink : Color.cream)
        #else
        content
        #endif
    }
}

extension View {
    fileprivate func focusInk() -> some View { modifier(FocusInk()) }
}

// MARK: - Channel logos

/// Channel logos need the bearer token, so they don't go through AsyncImage.
struct ChannelImage: View {
    let path: String?
    let client: ReeltineeClient
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                // Many station logos are white on transparent: give them a dark plate.
                Image(uiImage: image).resizable().scaledToFit().padding(4)
            } else {
                Color.clear
            }
        }
        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 6))
        .task(id: path) {
            guard let path, image == nil,
                  let data = try? await client.imageData(path) else { return }
            image = UIImage(data: data)
        }
    }
}

// MARK: - Player

struct PlayerView: View {
    @ObservedObject private var player = LivePlayer.shared
    /// For the sound and caption menus, which list the engine's tracks.
    @ObservedObject private var engine = LivePlayer.shared.engine
    @State private var chrome = true
    @State private var hideTask: Task<Void, Never>?
    #if os(tvOS)
    @FocusState private var focused: Bool
    /// Select's sound and captions dialog.
    @State private var showTracks = false
    #else
    /// The settings sheet (Audio, Subtitles, Save data, Play on) or Play on's.
    @State private var sheet: PlayerSheet?
    /// The sheet's audio and subtitle picks for this channel.
    @State private var picks = TrackPicks()
    /// What's on and next, for the detail line.
    @State private var nowNext: NowNext?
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
        #endif
    }

    #if os(tvOS)
    /// Live TV on the Apple TV's own player (NativePlayer.swift). A catch-up program's timeline is the server's, and the
    /// software route has no AVPlayer: those keep the surface.
    private var native: Bool {
        player.catchup == nil && !player.remote && NativeTransport.available(engine)
    }

    private var nativeScreen: some View {
        ZStack {
            NativePlayer(engine: player.engine, transport: transport)
                .ignoresSafeArea()
            status.allowsHitTesting(false)
        }
        .background(Color.black.ignoresSafeArea())
        .accessibilityIdentifier("live.player")
        .onExitCommand { player.close() }
    }

    private var transport: NativeTransport {
        let channel = player.channel
        let name = [channel?.numberText, channel?.title].compactMap { $0 }.joined(separator: "  ")
        return NativeTransport(
            title: channel?.now?.title ?? channel?.title ?? "",
            subtitle: channel?.now == nil ? nil : name,
            summary: channel?.now?.description,
            menus: { [engine] in NativeMenus.tracks(engine) },
            actions: { [engine] in NativeMenus.jumpToLive(engine).map { [$0] } ?? [] },
            channels: player.lineup,
            current: channel?.ref,
            tune: { [player] in
                guard let client = player.client else { return }
                player.play($0, client: client)
            },
            step: { [player] in player.step($0) },
            paused: { [player] in player.noteViewerPause($0) },
            overlay: AnyView(Captions(engine: player.engine, lifted: false))
        )
    }

    private var surfaceScreen: some View {
        // A button so select reaches it (sound and captions, as the film
        // player's settings); it holds the remote's focus, which would
        // otherwise stay with the guide behind.
        Button {
            showTracks = true
        } label: {
            screen
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .accessibilityIdentifier("live.player")
        .focused($focused)
        .onAppear { focused = true }
        .confirmationDialog("Sound and Captions", isPresented: $showTracks, titleVisibility: .visible) {
            trackChoices(player.engine)
        }
        .onChange(of: showTracks) { _, open in if !open { focused = true } }
        .onPlayPauseCommand { player.togglePause(); chrome = true; scheduleHide() }
        .onExitCommand { player.close() }
        .onMoveCommand { direction in
            // Live: up and down change channel. Catch-up: left skips back 10 s,
            // right ahead 30 s, up and down 5 minutes; presses in a row add up.
            switch (direction, player.catchup == nil) {
            case (.up, true): player.step(1)
            case (.down, true): player.step(-1)
            case (.left, false): player.skip(-10)
            case (.right, false): player.skip(30)
            case (.up, false): player.skip(300)
            case (.down, false): player.skip(-300)
            default: break
            }
            chrome = true
            scheduleHide()
        }
    }
    #endif

    private var screen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AetherPlayerSurface(engine: player.engine)
                .ignoresSafeArea()
            if player.seekWaiting && !player.showsCover {
                // The old picture plays on until the server has the new place.
                Color.black.opacity(0.5).ignoresSafeArea()
                ProgressView().tint(.white)
            }
            status
            #if os(iOS)
            Captions(engine: player.engine, lifted: chrome)
            CastStatus(playOn: { sheet = .playOn })
            if chrome { controls }
            #else
            Captions(engine: player.engine, lifted: chrome)
            if chrome { banner }
            #endif
        }
        // Word that the channel dropped, for VoiceOver users who can't see the pill.
        .onChange(of: player.reconnecting) { _, now in
            if now && UIAccessibility.isVoiceOverRunning {
                AccessibilityNotification.Announcement("Reconnecting to \(player.channel?.title ?? "the channel")").post()
            }
        }
        #if os(iOS)
        .contentShape(Rectangle())
        .onTapGesture { chrome.toggle(); scheduleHide() }
        // A swipe up or down changes channel along the guide, as channel up and down.
        .gesture(DragGesture(minimumDistance: 40).onEnded { value in
            guard player.catchup == nil,
                  abs(value.translation.height) > abs(value.translation.width) * 1.5 else { return }
            player.step(value.translation.height < 0 ? 1 : -1)
        })
        .onChange(of: player.showsCover || player.message != nil) { _, stuck in
            if stuck { chrome = true; scheduleHide() }
        }
        .statusBarHidden(!chrome)
        // On the player, not the top bar: the bar hides under an open sheet.
        .sheet(item: $sheet) { which in
            if which == .playOn {
                PlayOnSheet()
            } else {
                EnginePlayerSheet(engine: player.engine, picks: $picks,
                                  muted: Binding(get: { player.muted }, set: { if $0 != player.muted { player.toggleMute() } }),
                                  playOn: { sheet = .playOn }, atSubtitles: which == .subtitles)
            }
        }
        .task(id: player.channel?.ref) { await followNowNext() }
        .onChange(of: player.channel?.ref) { picks = TrackPicks() }
        #endif
        .onAppear { scheduleHide() }
        .onChange(of: player.channel?.ref) {
            chrome = true
            scheduleHide()
        }
    }

    /// The cover while the channel starts, word that it is reconnecting,
    /// and a message over the picture.
    @ViewBuilder
    private var status: some View {
        if player.showsCover {
            VStack(spacing: 16) {
                if player.message == nil { ProgressView().tint(.white) }
                if let message = player.message {
                    Text(message).foregroundStyle(.white).multilineTextAlignment(.center).padding()
                } else if player.reconnecting {
                    Text("Reconnecting to \(player.channel?.title ?? "the channel")…")
                        .font(.brand(.footnote)).foregroundStyle(.white.opacity(0.8))
                }
            }
        } else if player.reconnecting {
            // The last picture stays, dimmed, with word that the channel is coming back.
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Reconnecting…").font(.brand(.footnote))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.black.opacity(0.6), in: Capsule())
                .foregroundStyle(.white)
                #if os(tvOS)
                // Top right, clear of the channel banner on the left.
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 60)
                .padding(.horizontal, 60)
                #else
                .padding(.top, 40)
                #endif
                Spacer()
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Reconnecting to the channel")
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

    #if os(tvOS)
    /// The tvOS transport bar's look where the native player can't be used
    /// (a catch-up program, the software route): the program over the
    /// channel, and where the program is. No hints.
    private var banner: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let channel = player.channel
            let name = [channel?.numberText, channel?.title].compactMap { $0 }.joined(separator: "  ")
            if let catchup = player.catchup {
                TVTransportBar(title: catchup.title, subtitle: name,
                               position: player.showsCover ? nil : player.position,
                               duration: player.showsCover ? nil : max(player.duration, 1),
                               paused: !player.playing)
            } else if let now = channel?.now {
                TVTransportBar(title: now.title, subtitle: name, live: true,
                               position: context.date.timeIntervalSince(now.start),
                               duration: now.stop.timeIntervalSince(now.start),
                               paused: !player.playing)
            } else {
                TVTransportBar(title: channel?.title ?? "", live: true, paused: !player.playing)
            }
        }
    }
    #endif

    #if os(iOS)
    /// The shared player spec's controls (PhonePlayer.swift): close, Picture in Picture and AirPlay; channel down, back
    /// 10 s, play/pause, forward 30 s and channel up; the channel's line,
    /// the program, the live window's scrubber with the LIVE pill (or a
    /// catch-up program's), Jump to live when behind, Subtitles and Settings.
    private var controls: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let window = player.liveWindow
            let behind = window.map { !$0.atEdge } ?? false
            PhonePlayerControls(
                title: heading,
                detail: detailLine,
                showsPlayback: !player.showsCover,
                subtitlesOn: player.engine.activeSubtitleTrackIndex != nil,
                close: { player.close() },
                playOn: { sheet = .playOn },
                sheet: { sheet = $0; scheduleHide() },
                jumpToLive: behind ? { player.jumpToLive(); scheduleHide() } : nil
            ) {
                if player.catchup != nil {
                    PhoneTransport(playing: player.playing, waiting: player.seekWaiting,
                                   back: { player.skip(-10); scheduleHide() },
                                   playPause: { player.togglePause(); scheduleHide() },
                                   forward: { player.skip(30); scheduleHide() })
                } else {
                    let step = player.lineup.count > 1
                    PhoneTransport(playing: player.playing, canSkip: window != nil,
                                   back: { player.skipLive(-10); scheduleHide() },
                                   playPause: { player.togglePause(); scheduleHide() },
                                   forward: { player.skipLive(30); scheduleHide() },
                                   channelDown: step ? { player.step(-1) } : nil,
                                   channelUp: step ? { player.step(1) } : nil,
                                   live: true)
                }
            } scrubber: {
                if player.catchup != nil {
                    // Every change goes to the player, which waits for the
                    // drag to settle; nothing hangs on the slider reporting the drag's end.
                    PhoneScrubber(position: player.position, duration: player.duration,
                                  seek: { player.seek(to: $0) }, editing: { _ in scheduleHide() })
                } else {
                    PhoneLiveScrubber(window: window, slotStart: now?.start,
                                      seek: { player.seekLive(to: $0) }, editing: { _ in scheduleHide() })
                }
            }
        }
    }

    /// What's on now: the server's latest word, else the guide's.
    private var now: Programme? {
        if let n = nowNext, n.channel.ref == player.channel?.ref, let p = n.now, p.stop > Date() { return p }
        return player.channel?.now
    }

    /// The program, else the channel.
    private var heading: String {
        player.catchup?.title ?? now?.title ?? player.channel?.title ?? ""
    }

    /// "11 News · 7:00 – 8:00 PM · next The Late Show"; a catch-up program
    /// has its channel and its own slot.
    private var detailLine: String? {
        let channel = [player.channel?.numberText, player.channel?.title].compactMap { $0 }.joined(separator: " ")
        let line: [String?]
        if let p = player.catchup {
            line = [channel, Self.slot(p)]
        } else {
            let next = nowNext?.channel.ref == player.channel?.ref ? nowNext?.next : nil
            line = [channel, now.map(Self.slot), next.map { "next " + $0.title }]
        }
        let text = line.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    private static func slot(_ p: Programme) -> String {
        p.start.formatted(date: .omitted, time: .shortened) + " – " + p.stop.formatted(date: .omitted, time: .shortened)
    }

    /// Asks the server what's on and next, again as each program ends.
    private func followNowNext() async {
        nowNext = nil
        guard let ref = player.channel?.ref, let client = player.client else { return }
        while !Task.isCancelled {
            if let n = try? await client.nowNext(ref) { nowNext = n }
            let ends = nowNext?.now?.stop.timeIntervalSinceNow ?? 300
            try? await Task.sleep(for: .seconds(min(max(ends + 2, 30), 900)))
        }
    }
    #endif

    /// The controls hide after 4 s of playing picture; while the channel is
    /// still starting, has failed or plays on a Cast device, they stay.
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

/// The selected caption track's text over the picture: the engine decodes
/// the cues and the app draws them (image cues, such as DVB, aren't drawn).
private struct Captions: View {
    @ObservedObject var engine: AetherEngine
    /// Above the controls while they show.
    var lifted: Bool

    var body: some View {
        if engine.isSubtitleActive {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let now = engine.sourceTime
                let lines = engine.subtitleCues
                    .filter { $0.startTime <= now && now < $0.endTime }
                    .compactMap(\.text)
                VStack {
                    Spacer()
                    if !lines.isEmpty {
                        Text(lines.joined(separator: "\n"))
                            #if os(tvOS)
                            .font(.ui(size: 44, .medium))
                            #else
                            .font(.brand(.body, .medium))
                            #endif
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                            .padding(.horizontal, 24)
                    }
                }
                #if os(tvOS)
                .padding(.bottom, lifted ? 200 : 60)
                #else
                .padding(.bottom, lifted ? 150 : 40)
                #endif
                .allowsHitTesting(false)
            }
        }
    }
}

/// A QR code of `text`, dark on light with its quiet zone, drawn sharp at
/// any size (CoreImage, on iOS and tvOS).
struct QRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(14)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
