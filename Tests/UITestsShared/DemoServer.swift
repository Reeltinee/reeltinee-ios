import Foundation
import XCTest

/// The demo server (demo.reeltinee.app), for App Store screenshots of real,
/// openly licensed titles instead of the drawn catalog.
/// scripts/store-screenshots.sh hands the test runner REELTINEE_DEMO_URL,
/// REELTINEE_DEMO_USER and REELTINEE_DEMO_PASSWORD (the app-store workflow's
/// secret); without them the store screenshots use the drawn catalog.
///
/// The app is pointed at the server with `-server <url>` (its "server"
/// default) and pairs as any device does: the test reads the code the app
/// shows, signs in to the server as the screenshots account and approves it.
enum DemoServer {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static var url: URL? {
        guard let s = environment["REELTINEE_DEMO_URL"], !s.isEmpty else { return nil }
        return URL(string: s)
    }

    static var user: String { environment["REELTINEE_DEMO_USER"].flatMap { $0.isEmpty ? nil : $0 } ?? "screenshots" }

    private static var password: String? { environment["REELTINEE_DEMO_PASSWORD"].flatMap { $0.isEmpty ? nil : $0 } }

    /// Whether the store screenshots come from the demo server.
    static var configured: Bool { url != nil && password != nil }

    /// The launch arguments that point the app at the demo server.
    static var launchArguments: [String] { ["-server", url?.absoluteString ?? ""] }

    /// The pairing code the app shows (XXXX-XXXX, the server's alphabet),
    /// nil if none shows within `timeout`.
    static func pairingCode(in app: XCUIApplication, timeout: TimeInterval) -> String? {
        let code = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$"))
            .firstMatch
        return code.waitForExistence(timeout: timeout) ? code.label : nil
    }

    /// Approves `code` as the screenshots account, then signs that sign-in
    /// out again: only the app's own session is left.
    static func approve(_ code: String) throws {
        guard let password else { throw DemoError("REELTINEE_DEMO_PASSWORD is not set") }
        let login = try post("api/v1/auth/login", ["username": user, "password": password,
                                                   "device_name": "App Store screenshots"])
        guard let token = login["access_token"] as? String else { throw DemoError("the sign-in gave no access token") }
        _ = try post("api/v1/auth/pair/approve", ["code": code], token: token)
        if let refresh = login["refresh_token"] as? String {
            _ = try? post("api/v1/auth/logout", ["refresh_token": refresh], token: token)
        }
    }

    struct DemoError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// A JSON POST to the demo server; the reply's JSON object (empty for
    /// no body). The password and tokens never reach a log: errors name
    /// only the path and the status.
    private static func post(_ path: String, _ body: [String: String], token: String? = nil) throws -> [String: Any] {
        guard let base = url else { throw DemoError("REELTINEE_DEMO_URL is not set") }
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let done = DispatchSemaphore(value: 0)
        var result: Result<(Data, HTTPURLResponse), Error> = .failure(DemoError("POST \(path): no answer"))
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                result = .failure(DemoError("POST \(path): \(error.localizedDescription)"))
            } else if let http = response as? HTTPURLResponse {
                result = .success((data ?? Data(), http))
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 40)
        let (data, http) = try result.get()
        guard (200..<300).contains(http.statusCode) else { throw DemoError("POST \(path): HTTP \(http.statusCode)") }
        if data.isEmpty { return [:] }
        return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
