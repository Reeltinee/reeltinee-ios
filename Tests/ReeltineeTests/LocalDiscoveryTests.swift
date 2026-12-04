import Network
import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// Finding a server on the local network and signing an Apple TV in from a
/// phone.
final class LocalDiscoveryTests: XCTestCase {
    private let endpoint = NWEndpoint.hostPort(host: "192.0.2.10", port: 49152)

    func testAnAnnouncementNamesTheServerAndWhoAnnouncedIt() throws {
        let phone = try XCTUnwrap(LocalDiscovery.found(name: "Sam\u{2019}s iPhone",
                                                       txt: ["url": "media.example.com/", "kind": "phone", "v": "1"],
                                                       endpoint: endpoint))
        XCTAssertEqual(phone.url, "https://media.example.com", "normalized as a typed address is")
        XCTAssertEqual(phone.host, "media.example.com")
        XCTAssertEqual(phone.kind, .phone)

        let server = try XCTUnwrap(LocalDiscovery.found(name: "Living Room", txt: ["url": "http://reeltinee.local:8080"],
                                                        endpoint: endpoint))
        XCTAssertEqual(server.kind, .server, "no kind: a server announcing itself")
        XCTAssertEqual(server.url, "http://reeltinee.local:8080")
        XCTAssertNotEqual(server.id, phone.id)
    }

    func testAnAnnouncementWithoutAUsableAddressIsLeftOut() {
        XCTAssertNil(LocalDiscovery.found(name: "x", txt: [:], endpoint: endpoint))
        XCTAssertNil(LocalDiscovery.found(name: "x", txt: ["url": "  "], endpoint: endpoint))
        XCTAssertNil(LocalDiscovery.found(name: "x", txt: ["url": "ftp://media.example.com"], endpoint: endpoint))
    }

    func testThePhoneAnnouncesItsServer() {
        XCTAssertEqual(LocalDiscovery.txt(url: "https://media.example.com", kind: .phone),
                       ["url": "https://media.example.com", "kind": "phone", "v": "1"])
    }

    func testMessagesRoundTripAsOneLine() throws {
        let request = LocalDiscovery.PairRequest(code: "ABCD-EFGH", device: "Apple TV")
        let data = try LocalDiscovery.encode(request)
        XCTAssertEqual(data.last, 0x0A, "newline-terminated")
        XCTAssertEqual(data.filter { $0 == 0x0A }.count, 1)
        XCTAssertEqual(LocalDiscovery.decode(LocalDiscovery.PairRequest.self, from: data), request)

        let reply = LocalDiscovery.PairReply(approved: false, message: "Not approved on the iPhone.")
        XCTAssertEqual(LocalDiscovery.decode(LocalDiscovery.PairReply.self, from: try LocalDiscovery.encode(reply)), reply)
    }

    func testOversizedOrGarbledMessagesAreRefused() {
        XCTAssertNil(LocalDiscovery.decode(LocalDiscovery.PairRequest.self, from: Data("not json\n".utf8)))
        let huge = Data(#"{"code":""#.utf8) + Data(repeating: 0x41, count: LocalDiscovery.maximumMessage) + Data(#"","device":"x"}"#.utf8)
        XCTAssertNil(LocalDiscovery.decode(LocalDiscovery.PairRequest.self, from: huge))
    }

    func testApprovingACodeIsASignedInRequest() async throws {
        let (client, _) = StubServer.client(refresh: "R0")
        StubServer.reset(withRefresh { _ in .json(#"{"device_name":"Apple TV"}"#) })
        try await client.pairApprove(code: "ABCD-EFGH")
        let requests = StubServer.requests
        XCTAssertEqual(requests.map(\.path), ["/api/v1/auth/refresh", "/api/v1/auth/pair/approve"])
        XCTAssertEqual(requests[1].json["code"] as? String, "ABCD-EFGH")
        XCTAssertEqual(requests[1].auth, "Bearer A1")
    }

    /// The phone asks the server which TV a code belongs to before asking
    /// the viewer; the TV ends its code on leaving sign-in (owner).
    func testLookupAndCancelSpeakToTheServer() async throws {
        let (client, _) = StubServer.client(refresh: "R0")
        StubServer.reset(withRefresh { _ in .json(#"{"device_name":"Living room","device_kind":"tv"}"#) })
        let device = try await client.pairLookup(code: "ABCD-EFGH")
        XCTAssertEqual(device.deviceName, "Living room")
        await client.pairCancel(secret: "kd_x")
        let requests = StubServer.requests
        XCTAssertEqual(requests.map(\.path), ["/api/v1/auth/refresh", "/api/v1/auth/pair/lookup", "/api/v1/auth/pair/cancel"])
        XCTAssertEqual(requests[2].json["device_secret"] as? String, "kd_x")
        XCTAssertNil(requests[2].auth, "cancel carries no token")
    }

    #if os(iOS)
    /// Anyone on the network can send the phone a code: only the end of the code on the viewer's own TV approves it.
    func testAPairingCodeFromTheNetworkNeedsItsEndTypedFromTheTV() {
        XCTAssertTrue(TVSetupHelper.matches(typed: "efgh", code: "ABCD-EFGH"), "case doesn't matter")
        XCTAssertTrue(TVSetupHelper.matches(typed: "E F G H", code: "ABCD-EFGH"), "spaces don't matter")
        XCTAssertFalse(TVSetupHelper.matches(typed: "WXYZ", code: "ABCD-EFGH"), "another TV's code")
        XCTAssertFalse(TVSetupHelper.matches(typed: "FGH", code: "ABCD-EFGH"), "too short")
        XCTAssertFalse(TVSetupHelper.matches(typed: "", code: "ABCD-EFGH"))
        XCTAssertFalse(TVSetupHelper.matches(typed: "ABCD", code: "ABCD-EFGH"), "the start isn't the end")
    }
    #endif

    func testTheQRCodeDraws() {
        XCTAssertNotNil(QRCode.image("https://media.example.com/pair?code=ABCD-EFGH"))
    }
}
