import Foundation
import Network

/// Reeltinee on the local network: an Apple TV finds a
/// server without the address typed with the remote.
///
/// Two kinds of device answer to Bonjour's `_reeltinee._tcp`, each with a
/// TXT record whose `url` is the server's address:
/// - a Reeltinee server that announces itself (`kind=server`), where its
///   network lets it;
/// - an iPhone or iPad with Reeltinee open on Settings › Set Up Apple TV
///   (`kind=phone`), which announces the server it's signed in to. The TV
///   then sends that phone its pairing code, and the phone approves it.
enum LocalDiscovery {
    static let serviceType = "_reeltinee._tcp"

    /// What one Bonjour answer says.
    struct Found: Identifiable, Hashable {
        enum Kind: String { case server, phone }

        /// The Bonjour name ("Living Room", "Sam's iPhone").
        let name: String
        /// The server's address, as AppModel.normalize keeps it.
        let url: String
        let kind: Kind
        let endpoint: NWEndpoint

        var id: String { "\(kind.rawValue):\(name)" }
        /// The server's host, as the list shows it.
        var host: String { URL(string: url)?.host() ?? url }
    }

    /// A Bonjour answer as the TV lists it, or nil when its TXT record
    /// names no usable server address.
    static func found(name: String, txt: [String: String], endpoint: NWEndpoint) -> Found? {
        guard let raw = txt["url"], let url = AppModel.normalize(raw) else { return nil }
        let kind = Found.Kind(rawValue: txt["kind"] ?? "") ?? .server
        return Found(name: name, url: url, kind: kind, endpoint: endpoint)
    }

    /// The TXT record a phone or server announces.
    static func txt(url: String, kind: Found.Kind) -> [String: String] {
        ["url": url, "kind": kind.rawValue, "v": "1"]
    }

    /// What the TV sends the phone: its pairing code and its name. One
    /// JSON object, newline-terminated.
    struct PairRequest: Codable, Equatable {
        let code: String
        let device: String
    }

    /// The phone's answer: approved, or why not.
    struct PairReply: Codable, Equatable {
        let approved: Bool
        let message: String?
    }

    /// The largest message either side accepts.
    static let maximumMessage = 4096

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        var data = try JSONEncoder().encode(value)
        data.append(0x0A)
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard data.count <= maximumMessage else { return nil }
        let line = data.split(separator: 0x0A, maxSplits: 1, omittingEmptySubsequences: true).first ?? Data()
        return try? JSONDecoder().decode(type, from: Data(line))
    }
}

/// Lists the Reeltinee servers and phones on the local network while a
/// view shows it.
@MainActor
final class LocalServerBrowser: ObservableObject {
    @Published private(set) var found: [LocalDiscovery.Found] = []
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: LocalDiscovery.serviceType, domain: nil),
                                using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { result -> LocalDiscovery.Found? in
                guard case .service(let name, _, _, _) = result.endpoint,
                      case .bonjour(let record) = result.metadata else { return nil }
                return LocalDiscovery.found(name: name, txt: record.dictionary, endpoint: result.endpoint)
            }
            // Servers first, then phones; each by name.
            let sorted = found.sorted { ($0.kind == .server ? 0 : 1, $0.name) < ($1.kind == .server ? 0 : 1, $1.name) }
            Task { @MainActor in self?.found = sorted }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        found = []
    }
}

/// The TV's side of a phone's help: sends the phone the code on screen and
/// waits for its answer.
enum PhonePairing {
    /// Sends `request` to the phone at `endpoint`. Returns the phone's
    /// answer, or nil if it gave none (gone, or the viewer hasn't answered
    /// within `timeout`).
    static func send(_ request: LocalDiscovery.PairRequest, to endpoint: NWEndpoint,
                     timeout: Duration = .seconds(120)) async -> LocalDiscovery.PairReply? {
        guard let data = try? LocalDiscovery.encode(request) else { return nil }
        let connection = NWConnection(to: endpoint, using: .tcp)
        defer { connection.cancel() }
        return await withTaskGroup(of: LocalDiscovery.PairReply?.self) { group in
            group.addTask {
                await withCheckedContinuation { (done: CheckedContinuation<LocalDiscovery.PairReply?, Never>) in
                    let once = Once(done)
                    connection.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            connection.send(content: data, completion: .contentProcessed { error in
                                if error != nil { once.resume(nil) }
                            })
                            connection.receive(minimumIncompleteLength: 1,
                                               maximumLength: LocalDiscovery.maximumMessage) { data, _, _, _ in
                                once.resume(data.flatMap { LocalDiscovery.decode(LocalDiscovery.PairReply.self, from: $0) })
                            }
                        case .failed, .cancelled:
                            once.resume(nil)
                        default:
                            break
                        }
                    }
                    connection.start(queue: .global(qos: .userInitiated))
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            connection.cancel()
            return first
        }
    }
}

/// Resumes a continuation once, from whichever callback comes first.
private final class Once<T>: @unchecked Sendable {
    private var continuation: CheckedContinuation<T, Never>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }

    func resume(_ value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

#if os(iOS)
/// The phone's side (Settings › Set Up Apple TV): announces the server this
/// phone is signed in to, takes an Apple TV's pairing code, and approves it
/// once the viewer says yes.
@MainActor
final class TVSetupHelper: ObservableObject {
    /// A TV waiting for the viewer's yes or no. `device` is the name the
    /// server has for the code, not what came over the network.
    struct Waiting: Identifiable {
        let id = UUID()
        let request: LocalDiscovery.PairRequest
        let device: String
        fileprivate let connection: NWConnection
    }

    /// How many of the code's last characters the viewer types from the TV.
    nonisolated static let confirmLength = 4

    /// Whether what the viewer typed is the end of the code, as the TV shows
    /// it. Anyone on the network can send this phone a code; only the code on the viewer's own TV gets approved.
    nonisolated static func matches(typed: String, code: String) -> Bool {
        let clean = { (s: String) in String(s.uppercased().filter { $0.isLetter || $0.isNumber }) }
        let t = clean(typed), c = clean(code)
        return t.count == confirmLength && c.count >= confirmLength && c.hasSuffix(t)
    }

    enum State: Equatable {
        case starting
        case announcing
        case approved(String)
        case failed(String)
    }

    @Published private(set) var state: State = .starting
    @Published var waiting: Waiting?

    private var listener: NWListener?
    private let client: ReeltineeClient
    private let server: String
    private let name: String

    init(client: ReeltineeClient, server: String, name: String) {
        self.client = client
        self.server = server
        self.name = name
    }

    func start() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: .tcp)
            listener.service = NWListener.Service(name: name, type: LocalDiscovery.serviceType, domain: nil,
                                                  txtRecord: NWTXTRecord(LocalDiscovery.txt(url: server, kind: .phone)))
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready: self?.state = .announcing
                    case .failed: self?.state = .failed("This iPhone couldn't announce itself on your network. Check Local Network access in Settings › Privacy.")
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            state = .failed("This iPhone couldn't announce itself on your network.")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        if let waiting { reply(waiting.connection, approved: false, message: "Canceled on the iPhone.") }
        waiting = nil
    }

    private func accept(_ connection: NWConnection) {
        // One TV at a time; a second one is turned away until this is answered.
        guard waiting == nil else {
            connection.start(queue: .main)
            reply(connection, approved: false, message: "The iPhone is busy with another Apple TV.")
            return
        }
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: LocalDiscovery.maximumMessage) { [weak self] data, _, _, _ in
            Task { @MainActor in
                guard let self else { return }
                guard let data, let request = LocalDiscovery.decode(LocalDiscovery.PairRequest.self, from: data),
                      !request.code.isEmpty else {
                    connection.cancel()
                    return
                }
                // Asked of the server first: a code no TV is waiting with
                // (or one that expired) is turned away without asking.
                do {
                    let device = try await self.client.pairLookup(code: request.code)
                    guard self.waiting == nil else {
                        self.reply(connection, approved: false, message: "The iPhone is busy with another Apple TV.")
                        return
                    }
                    self.waiting = Waiting(request: request, device: device.deviceName.isEmpty ? "Apple TV" : device.deviceName,
                                           connection: connection)
                } catch {
                    self.reply(connection, approved: false, message: error.localizedDescription)
                }
            }
        }
    }

    /// The viewer's answer about the waiting TV, with the code's end as
    /// they read it on the TV.
    func answer(approve: Bool, typed: String = "") {
        guard let waiting else { return }
        self.waiting = nil
        guard approve else {
            reply(waiting.connection, approved: false, message: "Not approved on the iPhone.")
            return
        }
        guard Self.matches(typed: typed, code: waiting.request.code) else {
            state = .failed("That isn\u{2019}t the end of the code on this Apple TV, so it wasn\u{2019}t signed in. Choose \u{201C}From \(name)\u{201D} on the TV to try again.")
            reply(waiting.connection, approved: false, message: "The code didn\u{2019}t match on the iPhone.")
            return
        }
        Task {
            do {
                try await client.pairApprove(code: waiting.request.code)
                state = .approved(waiting.device)
                reply(waiting.connection, approved: true, message: nil)
            } catch {
                state = .failed(error.localizedDescription)
                reply(waiting.connection, approved: false, message: error.localizedDescription)
            }
        }
    }

    private func reply(_ connection: NWConnection, approved: Bool, message: String?) {
        guard let data = try? LocalDiscovery.encode(LocalDiscovery.PairReply(approved: approved, message: message)) else {
            connection.cancel()
            return
        }
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
