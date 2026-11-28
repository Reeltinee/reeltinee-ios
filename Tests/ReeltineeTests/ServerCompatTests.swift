import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

final class ServerCompatTests: XCTestCase {
    private func info(_ version: String, api: String = "1") -> ServerInfo {
        ServerInfo(name: "Reeltinee", version: version, apiVersion: api, signIn: ["pairing"])
    }

    func testReleaseVersionsParse() {
        XCTAssertEqual(ServerCompat.release("v0.25.0"), [0, 25, 0])
        XCTAssertEqual(ServerCompat.release("0.21.0"), [0, 21, 0])
        XCTAssertEqual(ServerCompat.release("v1.2.3-rc.1"), [1, 2, 3])
        XCTAssertEqual(ServerCompat.release("1.2.3+build.7"), [1, 2, 3])
        XCTAssertNil(ServerCompat.release("dev"))
        XCTAssertNil(ServerCompat.release("sha-4a5415d"))
        XCTAssertNil(ServerCompat.release("v1.2"))
        XCTAssertNil(ServerCompat.release("v1..2"))
    }

    func testMinimumIsARelease() {
        XCTAssertNotNil(ServerCompat.release(ServerCompat.minimumVersion))
    }

    func testVerdicts() {
        XCTAssertEqual(ServerCompat.check(info("v" + ServerCompat.minimumVersion)), .supported)
        XCTAssertEqual(ServerCompat.check(info("v0.25.0")), .supported)
        XCTAssertEqual(ServerCompat.check(info("v1.0.0")), .supported)
        XCTAssertEqual(ServerCompat.check(info("v0.20.9")), .tooOld(version: "v0.20.9"))
        XCTAssertEqual(ServerCompat.check(info("v0.9.0")), .tooOld(version: "v0.9.0"), "compared as numbers, not text")
        XCTAssertEqual(ServerCompat.check(info("dev")), .supported, "a build that isn't a release is taken as current")
        XCTAssertEqual(ServerCompat.check(info("v0.25.0", api: "2")), .otherAPI(apiVersion: "2"))
        XCTAssertNil(ServerCompat.message(.supported))
        XCTAssertTrue(ServerCompat.message(.tooOld(version: "v0.20.0"))!.contains(ServerCompat.minimumVersion))
    }

    func testClientAsksWithoutAToken() async throws {
        let (client, _) = StubServer.client(refresh: "R0")
        StubServer.reset { _ in .json(#"{"name":"Reeltinee","version":"v0.20.0","api_version":"1","sign_in":["pairing"]}"#) }
        let verdict = try await client.compatibility()
        XCTAssertEqual(verdict, .tooOld(version: "v0.20.0"))
        XCTAssertEqual(StubServer.requests.map(\.path), ["/api/v1/server"])
        XCTAssertNil(StubServer.requests[0].auth, "no token, no refresh")
    }

    func testA404OrNonJSONIsNotReeltinee() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset { _ in StubServer.Reply(status: 404, body: "not found") }
        let missing = try await client.compatibility()
        XCTAssertEqual(missing, .notReeltinee)
        StubServer.reset { _ in StubServer.Reply(status: 200, body: "<html>sign in to the wifi</html>") }
        let portal = try await client.compatibility()
        XCTAssertEqual(portal, .notReeltinee)
    }

    func testA5xxIsNoAnswer() async {
        let (client, _) = StubServer.client()
        StubServer.reset { _ in .error(502, code: "bad_gateway", message: "down") }
        do {
            _ = try await client.compatibility()
            XCTFail("a 502 says nothing about the version")
        } catch {}
    }
}
