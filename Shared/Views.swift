import AetherEngine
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
        // screens, so every colour reads it (Theme.swift).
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
                        // The short address to type, and the code on the ticket above.
                        Text("On your phone or computer, open \(pairURL.host() ?? "your server")/pair and enter the code.")
                            .foregroundStyle(Color.creamMuted)
                            .multilineTextAlignment(.center)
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
        .sheet(isPresented: $showServers) { ServerPicker() }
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
            error = "The code expired."
        } catch is CancellationError {
        } catch {
            code = nil
            self.error = error.localizedDescription
        }
    }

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
                        Text("Reeltinee plays from your own Reeltinee server. Enter its address to sign in.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Color.creamMuted)
                            .frame(maxWidth: 560)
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
/// On its own (first run) it's a raised box in the theme's colours, as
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
    @State private var showPlayOn = false
    #endif

    var body: some View {
        #if os(tvOS)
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
            // Live: up and down change channel. Catch-up: left and right skip
            // 10 s, up and down 5 minutes; presses in a row add up.
            switch (direction, player.catchup == nil) {
            case (.up, true): player.step(1)
            case (.down, true): player.step(-1)
            case (.left, false): player.skip(-10)
            case (.right, false): player.skip(10)
            case (.up, false): player.skip(300)
            case (.down, false): player.skip(-300)
            default: break
            }
            chrome = true
            scheduleHide()
        }
        #else
        screen
        #endif
    }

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
            #if os(iOS)
            Captions(engine: player.engine, lifted: chrome)
            CastStatus(playOn: { showPlayOn = true })
            if chrome { controls }
            #else
            Captions(engine: player.engine, lifted: chrome && player.catchup != nil)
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
        .sheet(isPresented: $showPlayOn) { PlayOnSheet() }
        #endif
        .onAppear { scheduleHide() }
        .onChange(of: player.channel?.ref) {
            chrome = true
            scheduleHide()
        }
    }

    /// The program line under the channel: "↺" and the past program, or what's on now.
    private var programmeLine: String? {
        if let p = player.catchup { return "↺ \(p.title)" }
        return player.channel?.now?.title
    }

    /// That program's poster, small beside the channel and program lines;
    /// nothing when the server has no image for it.
    @ViewBuilder
    private func programmePoster(height: CGFloat) -> some View {
        let path = player.catchup != nil ? player.catchup?.image : player.channel?.now?.image
        if let path, let client = player.client {
            ArtworkImage(path: path, client: client, maxPixels: 300)
                .frame(width: height * 2 / 3, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private static func clock(_ seconds: Double) -> String { Format.clock(seconds) }

    /// Where a catch-up program is, redrawn every half second.
    private func timeline() -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = max(player.duration, 1)
            let position = min(player.position, duration)
            HStack(spacing: 12) {
                Text(Self.clock(position)).monospacedDigit()
                #if os(iOS)
                // Every change goes to the player, which waits for the drag to
                // settle; nothing hangs on the slider reporting the drag's end.
                Slider(value: Binding(get: { position }, set: { player.seek(to: $0) }), in: 0...duration,
                       onEditingChanged: { _ in scheduleHide() })
                .tint(Color.reeltineeProgress)
                #else
                ProgressView(value: position, total: duration).tint(Color.reeltineeProgress)
                #endif
                Text("-" + Self.clock(duration - position)).monospacedDigit()
            }
            .font(.brand(.footnote))
        }
    }

    #if os(tvOS)
    /// The channel and what's on, for a few seconds after a change; for
    /// catch-up also where the program is.
    private var banner: some View {
        VStack {
            HStack(spacing: 20) {
                if let number = player.channel?.numberText {
                    Text(number).font(.brand(.title2, .bold)).monospacedDigit()
                }
                programmePoster(height: 96)
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.channel?.title ?? "").font(.brand(.headline))
                    if let line = programmeLine {
                        Text(line).font(.brand(.callout)).opacity(0.8)
                    }
                }
                .lineLimit(1)
                Spacer()
            }
            .padding(28)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            if player.catchup != nil {
                VStack(alignment: .leading, spacing: 10) {
                    timeline()
                    Text("◀ ▶  10 seconds     ▲ ▼  5 minutes     select  sound and captions")
                        .font(.brand(.caption)).opacity(0.85)
                }
                    .padding(28)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
            } else {
                Text(player.lineup.count > 1 ? "▲ ▼  channels     select  sound and captions"
                                              : "select  sound and captions")
                    .font(.brand(.caption)).opacity(0.85)
                    .padding(.horizontal, 28).padding(.vertical, 16)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .padding(60)
        .allowsHitTesting(false)
    }
    #endif

    #if os(iOS)
    /// Apple TV app style: close, title and Play on along the top; channel
    /// down, pause and channel up in the middle (10 s back and ahead for
    /// catch-up); the program's bar, the guide, sound and captions along
    /// the bottom.
    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { player.close() } label: {
                    Image(systemName: "xmark").font(.brand(.title2, .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
                programmePoster(height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text([player.channel?.numberText, player.channel?.title].compactMap { $0 }.joined(separator: "  "))
                        .font(.brand(.headline))
                    if let line = programmeLine {
                        Text(line).font(.brand(.footnote)).opacity(0.8)
                    }
                }
                .lineLimit(1)
                Spacer()
                PictureInPictureButton()
                PlayOnButton { showPlayOn = true }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
            .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
            Spacer()
            transport
            Spacer()
            VStack(spacing: 14) {
                if player.catchup != nil {
                    timeline()
                } else {
                    liveBar()
                }
                HStack(spacing: 28) {
                    Button { player.close() } label: {
                        Label("Guide", systemImage: "list.bullet.rectangle")
                    }
                    Spacer()
                    soundButton
                    captionsButton
                }
                .font(.brand(.title3))
                .labelStyle(.titleAndIcon)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 12)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
        }
        .foregroundStyle(.white)
    }

    /// Channel down, pause, channel up; for catch-up 10 s back and ahead.
    private var transport: some View {
        HStack(spacing: 56) {
            if player.catchup == nil {
                transportButton("backward.end.fill", label: "Channel down") { player.step(-1) }
                    .disabled(player.lineup.count < 2)
            } else {
                transportButton("gobackward.10", label: "Back 10 seconds") { player.skip(-10) }
            }
            Button { player.togglePause(); scheduleHide() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 44))
                    .frame(width: 88, height: 88)
            }
            .accessibilityLabel(player.playing ? "Pause" : "Play")
            // The seek spinner sits where this button does.
            .opacity(player.showsCover || player.seekWaiting ? 0 : 1)
            .disabled(player.seekWaiting)
            if player.catchup == nil {
                transportButton("forward.end.fill", label: "Channel up") { player.step(1) }
                    .disabled(player.lineup.count < 2)
            } else {
                transportButton("goforward.10", label: "Ahead 10 seconds") { player.skip(10) }
            }
        }
    }

    private func transportButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button { action(); scheduleHide() } label: {
            Image(systemName: symbol).font(.system(size: 28)).frame(width: 60, height: 60)
        }
        .accessibilityLabel(label)
    }

    /// LIVE and how far through its program the channel is.
    private func liveBar() -> some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            HStack(spacing: 10) {
                Text("● LIVE").font(.brand(.caption, .bold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.red, in: Capsule())
                if let now = player.channel?.now, now.stop > now.start {
                    Text(now.start, format: .dateTime.hour().minute()).monospacedDigit()
                    ProgressView(value: min(max(context.date.timeIntervalSince(now.start), 0), now.stop.timeIntervalSince(now.start)),
                                 total: now.stop.timeIntervalSince(now.start))
                        .tint(.white)
                    Text(now.stop, format: .dateTime.hour().minute()).monospacedDigit()
                } else {
                    Spacer()
                }
            }
            .font(.brand(.footnote))
        }
    }

    /// Mute; with more than one sound track, a menu that also picks the track.
    @ViewBuilder private var soundButton: some View {
        let icon = player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        if player.engine.audioTracks.count > 1 {
            Menu {
                Button(player.muted ? "Sound on" : "Mute") { player.toggleMute() }
                Section("Sound") {
                    ForEach(player.engine.audioTracks) { track in
                        Button { player.engine.selectAudioTrack(index: track.id) } label: {
                            if track.id == player.engine.activeAudioTrackIndex {
                                Label(Self.trackName(track, audio: true), systemImage: "checkmark")
                            } else {
                                Text(Self.trackName(track, audio: true))
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: icon).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Sound")
        } else {
            Button { player.toggleMute(); scheduleHide() } label: {
                Image(systemName: icon).frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.muted ? "Sound on" : "Mute")
        }
    }

    /// Captions off or one of the stream's caption tracks; dimmed when it has none.
    private var captionsButton: some View {
        Menu {
            Button {
                player.engine.clearSubtitle()
            } label: {
                if player.engine.activeSubtitleTrackIndex == nil {
                    Label("Off", systemImage: "checkmark")
                } else {
                    Text("Off")
                }
            }
            ForEach(player.engine.subtitleTracks) { track in
                Button { player.engine.selectSubtitleTrack(index: track.id) } label: {
                    if track.id == player.engine.activeSubtitleTrackIndex {
                        Label(Self.trackName(track), systemImage: "checkmark")
                    } else {
                        Text(Self.trackName(track))
                    }
                }
            }
        } label: {
            Image(systemName: player.engine.activeSubtitleTrackIndex == nil ? "captions.bubble" : "captions.bubble.fill")
                .frame(width: 44, height: 44)
        }
        .disabled(player.engine.subtitleTracks.isEmpty)
        .opacity(player.engine.subtitleTracks.isEmpty ? 0.4 : 1)
        .accessibilityLabel("Captions")
    }

    private static func trackName(_ track: TrackInfo, audio: Bool = false) -> String {
        TrackName.of(track, audio: audio)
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
