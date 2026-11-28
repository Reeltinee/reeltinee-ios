import Foundation

/// GET /api/v1/server: what a client needs before signing in. Answered
/// without a token.
struct ServerInfo: Decodable, Equatable {
    let name: String
    /// "v0.25.0" for a release; "sha-<commit>" or "dev" for other builds.
    let version: String
    let apiVersion: String
    let signIn: [String]?
}

/// The app's side of the server contract (the server repository's
/// server/docs/client-api.md): the API version it speaks, and the oldest server
/// release that has everything it calls.
enum ServerCompat {
    static let apiVersion = "1"
    /// Raise this when the app starts calling an endpoint or field a
    /// release before it lacks, and add the row to the contract's table.
    static let minimumVersion = "0.21.0"

    enum Verdict: Equatable {
        case supported
        case tooOld(version: String)
        case otherAPI(apiVersion: String)
        /// The address answered, but not as a Reeltinee server does.
        case notReeltinee
    }

    static func check(_ info: ServerInfo) -> Verdict {
        guard info.apiVersion == apiVersion else { return .otherAPI(apiVersion: info.apiVersion) }
        // A build that isn't a release (dev, a branch image) is taken as current.
        guard let have = release(info.version), let need = release(minimumVersion) else { return .supported }
        return have.lexicographicallyPrecedes(need) ? .tooOld(version: info.version) : .supported
    }

    /// "v0.25.0" or "0.25.0" (a "-rc.1" or "+meta" suffix ignored) as
    /// [0, 25, 0]; nil for a version that isn't a release.
    static func release(_ version: String) -> [Int]? {
        var s = Substring(version.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("v") { s = s.dropFirst() }
        let core = s.split(maxSplits: 1, whereSeparator: { $0 == "-" || $0 == "+" }).first ?? ""
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }
    }

    /// What the viewer is told, or nil when the server will do.
    static func message(_ verdict: Verdict) -> String? {
        switch verdict {
        case .supported:
            nil
        case .tooOld(let version):
            "This server runs version \(version). The app needs version \(minimumVersion) or newer: ask whoever runs the server to update it."
        case .otherAPI(let api):
            "This server speaks version \(api) of the server API, and this app speaks version \(apiVersion). Update the app, or ask whoever runs the server."
        case .notReeltinee:
            "That address didn't answer like a Reeltinee server. Check the address, or ask whoever runs the server to update it to version \(minimumVersion) or newer."
        }
    }
}
