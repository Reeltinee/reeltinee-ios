import Foundation

/// Which Reeltinee server the app talks to, and whether it's signed in there.
/// The app has no built-in server: on first run the viewer types their own.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        /// First run: no server chosen yet.
        case noServer
        case signedOut
        case signedIn
    }

    /// "" until a server is chosen.
    @Published private(set) var server: String
    /// Before a server is chosen, a client of nowhere that no view uses.
    @Published private(set) var client: ReeltineeClient
    @Published private(set) var phase: Phase
    /// Set when the chosen server answered that it's too old (or speaks
    /// another API version) for this app: the app shows why instead of
    /// screens that would fail one by one.
    @Published private(set) var unsupported: String?
    /// The iPhone the server was found on (Set Up Apple TV): the pairing screen sends it the code to approve.
    var pairingHelper: LocalDiscovery.Found?

    /// What came of choosing a server.
    enum Choice: Equatable {
        case chosen
        case notAnAddress
        /// The server can't be used: the message says why.
        case refused(String)
    }

    init() {
        #if DEBUG
        if UITestMode.active && UITestMode.noServer {
            server = ""
            client = UITestMode.client()
            phase = .noServer
            return
        }
        if UITestMode.active {
            let c = UITestMode.client()
            server = UITestMode.server
            client = c
            phase = c.hasRefreshToken ? .signedIn : .signedOut
            return
        }
        #endif
        if let stored = UserDefaults.standard.string(forKey: "server"), let url = URL(string: stored) {
            let c = ReeltineeClient(base: url)
            server = stored
            client = c
            phase = c.hasRefreshToken ? .signedIn : .signedOut
        } else {
            // A sign-in left by an older build, which had a built-in server,
            // can't be told which server it's for: it's forgotten, never sent
            // to the server typed next.
            TokenStore.keychain.write(nil)
            server = ""
            client = ReeltineeClient(base: URL(string: "https://invalid.invalid")!, tokens: .memory())
            phase = .noServer
        }
    }

    /// A typed address as the app uses it: https:// added when it has no
    /// scheme, no trailing slash; nil when it isn't a web address.
    nonisolated static func normalize(_ value: String) -> String? {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.scheme == "https" || url.scheme == "http",
              let host = url.host(), !host.isEmpty else { return nil }
        return s
    }

    /// Switching servers signs out of the old one. The new server is asked
    /// for its version first, and isn't chosen if the app can't use it.
    func setServer(_ value: String) async -> Choice {
        guard let normalized = Self.normalize(value), let url = URL(string: normalized) else { return .notAnAddress }
        guard normalized != server else { return .chosen }
        let candidate = Self.client(url)
        do {
            if let message = ServerCompat.message(try await candidate.compatibility()) { return .refused(message) }
        } catch {
            return .refused("Couldn't reach \(normalized). Check the address and your connection, then try again.")
        }
        if phase != .noServer { await client.signOut() }
        server = normalized
        UserDefaults.standard.set(normalized, forKey: "server")
        client = candidate
        unsupported = nil
        phase = .signedOut
        return .chosen
    }

    /// Asks the chosen server whether the app can use it (at launch, and
    /// from "Try again"). Being offline is no answer: nothing changes then.
    func checkServer() async {
        guard phase != .noServer else { return }
        let asked = server
        guard let verdict = try? await client.compatibility(), asked == server else { return }
        unsupported = ServerCompat.message(verdict)
    }

    private static func client(_ url: URL) -> ReeltineeClient {
        #if DEBUG
        // The UI tests' canned server, signed out.
        if UITestMode.active { return UITestMode.client(signedIn: false) }
        #endif
        return ReeltineeClient(base: url)
    }

    func signedIn() {
        phase = .signedIn
    }

    func signOut() async {
        await client.signOut()
        phase = .signedOut
    }
}
