import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

final class ReeltineeClientTests: XCTestCase {
    // MARK: Pairing and tokens

    func testApprovedPairingKeepsTheTokensAndSignsRequests() async throws {
        let (client, tokens) = StubServer.client(refresh: nil)
        StubServer.reset { seen in
            switch seen.path {
            case "/api/v1/auth/pair/poll":
                return .json(#"{"status":"approved","access_token":"A0","refresh_token":"R0","expires_in":900,"user":{"id":"u1","username":"viewer","display_name":""}}"#)
            default:
                return .json(#"{"enabled":true,"can_record":true}"#)
            }
        }
        let me = try await client.pairPoll(secret: "s3cret")
        XCTAssertEqual(me?.username, "viewer")
        XCTAssertEqual(me?.shownName, "viewer", "an empty display name falls back to the username")
        XCTAssertEqual(tokens.read(), "R0")
        XCTAssertTrue(client.hasRefreshToken)

        let dvr = try await client.dvr()
        XCTAssertEqual(dvr.canRecord, true)
        let requests = StubServer.requests
        XCTAssertEqual(requests.map(\.path), ["/api/v1/auth/pair/poll", "/api/v1/dvr"])
        XCTAssertEqual(requests[0].json["device_secret"] as? String, "s3cret")
        XCTAssertNil(requests[0].auth, "pairing goes without a token")
        XCTAssertEqual(requests[1].auth, "Bearer A0", "no refresh while the access token is fresh")
    }

    func testPendingPairingKeepsNothing() async throws {
        let (client, tokens) = StubServer.client(refresh: nil)
        StubServer.reset { _ in .json(#"{"status":"pending","interval":5}"#) }
        let me = try await client.pairPoll(secret: "s")
        XCTAssertNil(me)
        XCTAssertNil(tokens.read())
        XCTAssertFalse(client.hasRefreshToken)
    }

    func testFirstRequestRefreshesAndKeepsTheRotatedToken() async throws {
        let (client, tokens) = StubServer.client(refresh: "R0")
        StubServer.reset(withRefresh { _ in .json(#"{"favorites_first":false}"#) })
        let prefs = try await client.preferences()
        XCTAssertEqual(prefs.favoritesFirst, false)
        let requests = StubServer.requests
        XCTAssertEqual(requests.map(\.path), ["/api/v1/auth/refresh", "/api/v1/me/preferences"])
        XCTAssertEqual(requests[0].json["refresh_token"] as? String, "R0")
        XCTAssertNil(requests[0].auth)
        XCTAssertEqual(requests[1].auth, "Bearer A1")
        XCTAssertEqual(tokens.read(), "R1", "refresh tokens rotate on use")
    }

    func testConcurrentRequestsShareOneRefresh() async throws {
        let (client, _) = StubServer.client(refresh: "R0")
        StubServer.reset(withRefresh { _ in .json(#"{"categories":[]}"#) })
        async let a = client.channelCategories()
        async let b = client.channelCategories()
        async let c = client.channelCategories()
        _ = try await (a, b, c)
        let refreshes = StubServer.requests.filter { $0.path == "/api/v1/auth/refresh" }
        XCTAssertEqual(refreshes.count, 1, "a rotated refresh token reused past the grace ends the session")
    }

    func testA401RefreshesOnceAndRetries() async throws {
        let (client, _) = StubServer.client(refresh: "R0")
        var dvrCalls = 0
        var refreshes = 0
        StubServer.reset { seen in
            switch seen.path {
            case "/api/v1/auth/refresh":
                // The second refresh hands out A2.
                refreshes += 1
                return .json(refreshes == 1 ? refreshed : #"{"access_token":"A2","refresh_token":"R2","expires_in":900}"#)
            default:
                dvrCalls += 1
                return dvrCalls == 1 ? .error(401, code: "unauthorized", message: "token revoked")
                                     : .json(#"{"enabled":true}"#)
            }
        }
        let dvr = try await client.dvr()
        XCTAssertEqual(dvr.enabled, true)
        let paths = StubServer.requests.map(\.path)
        XCTAssertEqual(paths, ["/api/v1/auth/refresh", "/api/v1/dvr", "/api/v1/auth/refresh", "/api/v1/dvr"])
        XCTAssertEqual(StubServer.requests.last?.auth, "Bearer A2")
    }

    func testARefusedRefreshSignsOutAndForgetsTheToken() async {
        let (client, tokens) = StubServer.client(refresh: "R0")
        StubServer.reset { _ in .error(401, code: "invalid_token", message: "expired") }
        do {
            _ = try await client.dvr()
            XCTFail("expected signedOut")
        } catch ClientError.signedOut {
        } catch {
            XCTFail("expected signedOut, got \(error)")
        }
        XCTAssertNil(tokens.read())
        XCTAssertFalse(client.hasRefreshToken)
    }

    func testNoRefreshTokenIsSignedOut() async {
        let (client, _) = StubServer.client(refresh: nil)
        StubServer.reset { _ in .json("{}") }
        do {
            _ = try await client.dvr()
            XCTFail("expected signedOut")
        } catch ClientError.signedOut {
            XCTAssertTrue(StubServer.requests.isEmpty, "nothing leaves without a token")
        } catch {
            XCTFail("expected signedOut, got \(error)")
        }
    }

    func testSignOutLogsOutAndForgetsEvenWhenLogoutFails() async {
        let (client, tokens) = StubServer.client(refresh: "R0")
        StubServer.reset { _ in .error(500, code: "boom", message: "down") }
        await client.signOut()
        XCTAssertEqual(StubServer.requests.map(\.path), ["/api/v1/auth/logout"])
        XCTAssertEqual(StubServer.requests.first?.json["refresh_token"] as? String, "R0")
        XCTAssertNil(tokens.read())
    }

    // MARK: Errors

    func testBusyCarriesRetryAfter() async {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in StubServer.Reply(status: 429, body: "{}", headers: ["Retry-After": "7"]) })
        await assertThrows(try await client.play("ch-1")) { error in
            guard case ClientError.busy(let wait) = error else { return XCTFail("got \(error)") }
            XCTAssertEqual(wait, 7)
        }
        StubServer.reset(withRefresh { _ in StubServer.Reply(status: 429) })
        await assertThrows(try await client.play("ch-1")) { error in
            guard case ClientError.busy(let wait) = error else { return XCTFail("got \(error)") }
            XCTAssertEqual(wait, 5, "no Retry-After: 5 s")
        }
    }

    func testServerErrorsCarryTheirCodeAndMessage() async {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .error(415, code: "unplayable", message: "No stream") })
        await assertThrows(try await client.playItem("m-1", startMs: 0)) { error in
            guard case ClientError.server(let status, let code, let message) = error else { return XCTFail("got \(error)") }
            XCTAssertEqual(status, 415)
            XCTAssertEqual(code, "unplayable")
            XCTAssertEqual(message, "No stream")
            XCTAssertEqual(error.localizedDescription, "No stream")
        }
        StubServer.reset(withRefresh { _ in StubServer.Reply(status: 502, body: "<html>bad gateway</html>") })
        await assertThrows(try await client.item("m-1")) { error in
            guard case ClientError.server(let status, let code, _) = error else { return XCTFail("got \(error)") }
            XCTAssertEqual(status, 502)
            XCTAssertEqual(code, "http")
        }
    }

    func testAnswerTheAppCantReadIsBadResponse() async {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"items":"not a list"}"#) })
        await assertThrows(try await client.titles(.movie, sort: "added", cursor: nil)) { error in
            guard case ClientError.badResponse = error else { return XCTFail("got \(error)") }
        }
    }

    func testEmptyAnswersSucceed() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in StubServer.Reply(status: 204, body: "") })
        try await client.setFavorite("ch-1", true)
        try await client.setPlayed("m-1", false)
        let methods = StubServer.requests.dropFirst().map { "\($0.method) \($0.path)" }
        XCTAssertEqual(methods, ["PUT /api/v1/items/ch-1/favorite", "DELETE /api/v1/items/m-1/played"])
    }

    // MARK: Requests

    func testGuideAsksForTheWindowAndEscapesCategoryAndCursor() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in
            .json(#"{"from":"2026-11-24T18:00:00Z","to":"2026-11-25T01:00:00Z","channels":[],"next":"","incomplete":true}"#)
        })
        let from = utc("2026-11-24T18:00:00Z")
        let page = try await client.guide(from: from, to: from + 7 * 3600, category: "src:News & Weather",
                                          cursor: "a+b/c=")
        XCTAssertEqual(page.incomplete, true)
        let seen = try XCTUnwrap(StubServer.requests.last)
        XCTAssertEqual(seen.path, "/api/v1/guide")
        XCTAssertEqual(seen.query("from"), "2026-11-24T18:00:00Z")
        XCTAssertEqual(seen.query("to"), "2026-11-25T01:00:00Z")
        XCTAssertEqual(seen.query("category"), "src:News & Weather")
        XCTAssertEqual(seen.query("cursor"), "a+b/c=")
        XCTAssertEqual(seen.query("limit"), "100")
        XCTAssertTrue(seen.url.absoluteString.contains("cursor=a%2Bb%2Fc%3D"), seen.url.absoluteString)

        _ = try await client.guide(from: from, to: from + 3600, category: "", cursor: nil)
        let bare = try XCTUnwrap(StubServer.requests.last)
        XCTAssertNil(bare.query("category"), "All Channels sends no category")
        XCTAssertNil(bare.query("cursor"))
    }

    func testQueryEscapesEverythingButUnreservedCharacters() {
        XCTAssertEqual(ReeltineeClient.query("Amélie & Co/1+2=3?"), "Am%C3%A9lie%20%26%20Co%2F1%2B2%3D3%3F")
        XCTAssertEqual(ReeltineeClient.query("a-b_c.d~e"), "a-b_c.d~e")
    }

    func testRefsAreOnePathSegment() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"ref":"x","kind":"movie","title":"X"}"#) })
        _ = try await client.item("jellyfin:abc/def ghi")
        XCTAssertTrue(try XCTUnwrap(StubServer.requests.last).url.absoluteString
            .hasSuffix("/api/v1/items/jellyfin%3Aabc%2Fdef%20ghi"))
    }

    func testLivePlayAsksForTheRawIngest() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"id":"t1","method":"hls","url":"/p/t1.m3u8","live":true,"raw_url":"/raw/t1"}"#) })
        let ticket = try await client.play("ch-1")
        XCTAssertEqual(ticket.rawUrl, "/raw/t1")
        let body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["item"] as? String, "ch-1")
        XCTAssertEqual(body["profile"] as? String, "safari")
        XCTAssertEqual(body["raw"] as? Bool, true)
        XCTAssertNil(body["start_ms"])
        XCTAssertNil(body["catchup"])
    }

    /// For AirPlay, the channel's own HLS without the raw ingest.
    func testLivePlayWithoutTheRawIngest() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"id":"t1","method":"hls","url":"/p/t1.m3u8","live":true}"#) })
        let ticket = try await client.play("ch-1", raw: false)
        XCTAssertNil(ticket.rawUrl)
        let body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["item"] as? String, "ch-1")
        XCTAssertEqual(body["profile"] as? String, "safari")
        XCTAssertEqual(body["raw"] as? Bool, false)
        XCTAssertNil(body["catchup"])
    }

    func testCatchupPlayNamesTheProgramme() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"id":"t1","method":"hls","url":"/p/t1.m3u8","live":false,"start_offset_ms":1500}"#) })
        let p = Programme(start: utc("2026-11-24T18:00:00Z"), stop: utc("2026-11-24T19:00:00Z"), title: "News", subtitle: nil)
        let ticket = try await client.play("ch-1", catchup: p, startMs: 60_000)
        XCTAssertEqual(ticket.startOffsetMs, 1500)
        let body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["raw"] as? Bool, false)
        XCTAssertEqual(body["start_ms"] as? Int, 60_000)
        let catchup = try XCTUnwrap(body["catchup"] as? [String: Any])
        XCTAssertEqual(catchup["start"] as? String, "2026-11-24T18:00:00Z")
        XCTAssertEqual(catchup["stop"] as? String, "2026-11-24T19:00:00Z")
    }

    func testItemPlayRequest() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"id":"t1","method":"direct","url":"/f/t1","live":false}"#) })

        // A play's first ticket: no length, no version, nothing left set.
        _ = try await client.playItem("m-1", startMs: -40, startDurationMs: 5_000_000)
        var body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["start_ms"] as? Int, 0, "a negative start is the start")
        XCTAssertNil(body["start_duration_ms"], "no length goes with a start at 0")
        for key in ["version", "version_auto", "streamed_fallback", "convert", "low_data", "max_height", "owned", "trailer"] {
            XCTAssertNil(body[key], key)
        }
        let profile = try XCTUnwrap(body["profile"] as? [String: Any])
        XCTAssertEqual(profile["name"] as? String, "reeltinee-ios (aether)")
        XCTAssertNil(profile["max_height"])

        // A fallback onto a streamed copy, converted, in low data mode.
        _ = try await client.playItem("m-1", startMs: 90_000, startDurationMs: 5_000_000, version: "v2",
                                      versionAuto: true, streamedFallback: true, convert: true, lowData: true)
        body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["start_ms"] as? Int, 90_000)
        XCTAssertEqual(body["start_duration_ms"] as? Int, 5_000_000)
        XCTAssertEqual(body["version"] as? String, "v2")
        XCTAssertEqual(body["version_auto"] as? Bool, true)
        XCTAssertEqual(body["streamed_fallback"] as? Bool, true)
        XCTAssertEqual(body["convert"] as? Bool, true)
        XCTAssertEqual(body["low_data"] as? Bool, true)
        XCTAssertEqual(body["max_height"] as? Int, 720)
        let capped = try XCTUnwrap(body["profile"] as? [String: Any])
        XCTAssertEqual(capped["max_height"] as? Int, 720)
        XCTAssertEqual(capped["max_bitrate"] as? Int, 4_000_000)

        // versionAuto and streamedFallback mean nothing without a version.
        _ = try await client.playItem("m-1", startMs: 0, versionAuto: true, streamedFallback: true, owned: true)
        body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertNil(body["version_auto"])
        XCTAssertNil(body["streamed_fallback"])
        XCTAssertEqual(body["owned"] as? Bool, true)

        // A Quality pick asks for that height; Save data holds it to its cap.
        _ = try await client.playItem("m-1", startMs: 0, maxHeight: 480)
        body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["max_height"] as? Int, 480)
        _ = try await client.playItem("m-1", startMs: 0, lowData: true, maxHeight: 1080)
        body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["max_height"] as? Int, 720)
    }

    func testTicketQualities() throws {
        let t = try ReeltineeClient.decoder.decode(Ticket.self, from: Data(
            #"{"id":"t1","method":"hls","url":"/p","live":false,"qualities":[{"height":720,"label":"720p"},{"height":480,"label":"480p"}]}"#.utf8))
        XCTAssertEqual(t.qualities?.map(\.height), [720, 480])
        let old = try ReeltineeClient.decoder.decode(Ticket.self, from: Data(#"{"id":"t1","method":"hls","url":"/p","live":false}"#.utf8))
        XCTAssertNil(old.qualities, "an older server sends none")
    }

    func testLiveTicketCarriesItsWindow() throws {
        let live = try ReeltineeClient.decoder.decode(Ticket.self, from: Data(
            #"{"id":"t1","method":"hls","url":"/p","live":true,"live_window_seconds":1800}"#.utf8))
        XCTAssertEqual(live.liveWindowSeconds, 1800)
        // Passthrough, catch-up, films and older servers leave it out.
        let none = try ReeltineeClient.decoder.decode(Ticket.self, from: Data(
            #"{"id":"t2","method":"hls","url":"/p","live":true}"#.utf8))
        XCTAssertNil(none.liveWindowSeconds)
    }

    func testCastTicketIsChromesAndNeverLowData() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"id":"t1","method":"hls","url":"/p/t1.m3u8","live":false}"#) })
        _ = try await client.castTicket("m-1", startMs: 1000, startDurationMs: 2000, version: "v1", versionAuto: true)
        let body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["profile"] as? String, "chrome")
        XCTAssertEqual(body["raw"] as? Bool, false)
        XCTAssertEqual(body["start_duration_ms"] as? Int, 2000)
        XCTAssertEqual(body["version_auto"] as? Bool, true)
        XCTAssertNil(body["low_data"])
        XCTAssertNil(body["max_height"])
    }

    func testStopSendsWhereItGotTo() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in StubServer.Reply(status: 204, body: "") })
        await client.stop("t1", positionMs: -1)
        let seen = try XCTUnwrap(StubServer.requests.last)
        XCTAssertEqual("\(seen.method) \(seen.path)", "DELETE /api/v1/playback/t1")
        XCTAssertEqual(seen.json["position_ms"] as? Int, 0)
    }

    // Review: a ticket id from the server is one path segment.
    func testTicketIdsAreOnePathSegment() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in StubServer.Reply(status: 204, body: "") })
        await client.stop("../admin/users")
        XCTAssertTrue(try XCTUnwrap(StubServer.requests.last).url.absoluteString
            .hasSuffix("/api/v1/playback/..%2Fadmin%2Fusers"))
        for (id, segment) in [(".", "%2E"), ("..", "%2E%2E")] {
            await client.stop(id)
            XCTAssertTrue(try XCTUnwrap(StubServer.requests.last).url.absoluteString
                .hasSuffix("/api/v1/playback/" + segment), id)
        }
    }

    // Review: a server's path never opens a local file.
    func testServerPathsAreWebURLsOnly() async {
        let (client, _) = StubServer.client()
        let base = await client.url("/")
        for path in ["file:///etc/passwd", "data:text/plain,hi", "javascript:alert(1)"] {
            let url = await client.url(path)
            XCTAssertEqual(url.scheme, base.scheme, path)
            XCTAssertEqual(url.host, base.host, path)
        }
        let image = await client.url("https://images.example.org/p.jpg")
        XCTAssertEqual(image.absoluteString, "https://images.example.org/p.jpg", "another web host is still allowed")
    }

    func testRecordNamesTheChannelAndStart() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in
            .json(#"{"recording":{"id":"r1","state":"scheduled"},"warnings":[{"code":"overlap","message":"Two at once"}]}"#)
        })
        let p = Programme(start: utc("2026-11-24T20:00:00-06:00"), stop: utc("2026-11-24T21:00:00-06:00"),
                          title: "Late Show", subtitle: nil)
        let result = try await client.record(channel: "ch-1", programme: p, series: "new")
        XCTAssertEqual(result.warnings?.first?.message, "Two at once")
        let body = try XCTUnwrap(StubServer.requests.last).json
        XCTAssertEqual(body["channel"] as? String, "ch-1")
        XCTAssertEqual(body["start"] as? String, "2026-11-25T02:00:00Z")
        XCTAssertEqual(body["series"] as? String, "new")
    }

    func testSearchAndSimilarLeaveOutChannels() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in
            .json(#"{"items":[{"ref":"c","kind":"channel","title":"C"},{"ref":"m","kind":"movie","title":"M"},{"ref":"s","kind":"series","title":"S"},{"ref":"e","kind":"episode","title":"E"}]}"#)
        })
        let found = try await client.search("x y")
        XCTAssertEqual(found.items.map(\.ref), ["m", "s"])
        XCTAssertFalse(found.incomplete, "absent is complete")
        XCTAssertEqual(StubServer.requests.last?.query("q"), "x y")
        XCTAssertEqual(StubServer.requests.last?.query("kinds"), "movie,series")
        let similar = try await client.similar("m")
        XCTAssertEqual(similar.map(\.ref), ["m", "s"])
    }

    func testTitlesQuery() async throws {
        let (client, _) = StubServer.client()
        StubServer.reset(withRefresh { _ in .json(#"{"items":[],"next":"n2"}"#) })
        let page = try await client.titles(TitleQuery(kind: .series, sort: "rating", genre: "Sci-Fi & Fantasy",
                                                      decade: 0, unwatched: true), cursor: "n1")
        XCTAssertEqual(page.next, "n2")
        let seen = try XCTUnwrap(StubServer.requests.last)
        XCTAssertEqual(seen.path, "/api/v1/series")
        XCTAssertEqual(seen.query("sort"), "rating")
        XCTAssertEqual(seen.query("genre"), "Sci-Fi & Fantasy")
        XCTAssertEqual(seen.query("decade"), "0", "decade 0 is Older, and is sent")
        XCTAssertEqual(seen.query("unwatched"), "true")
        XCTAssertEqual(seen.query("cursor"), "n1")
    }

    // MARK: Dates

    func testDatesAsGoWritesThem() {
        let base = utc("2026-11-24T18:00:00Z")
        XCTAssertEqual(ReeltineeClient.parseDate("2026-11-24T18:00:00Z"), base)
        XCTAssertEqual(ReeltineeClient.parseDate("2026-11-24T18:00:00.250Z"), base + 0.25)
        XCTAssertEqual(ReeltineeClient.parseDate("2026-11-24T12:00:00-06:00"), base, "a guide source's own offset")
        XCTAssertEqual(ReeltineeClient.parseDate("2026-11-24T23:30:00+05:30"), base)
        XCTAssertEqual(ReeltineeClient.parseDate("2026-11-24T12:00:00.5-06:00"), base + 0.5)
        XCTAssertNil(ReeltineeClient.parseDate("24/11/2026 18:00"))
        XCTAssertNil(ReeltineeClient.parseDate(""))
    }

    func testGuideWithOffsetsDecodes() throws {
        let json = #"""
        {"from":"2026-11-24T12:00:00-06:00","to":"2026-11-24T19:00:00-06:00","channels":[
          {"channel":{"ref":"ch-1","kind":"channel","title":"News","number":4.1},
           "programmes":[{"start":"2026-11-24T12:00:00-06:00","stop":"2026-11-24T13:00:00.000-06:00","title":"Noon","catchup":true,
                          "recording":{"id":"r1","state":"completed"}}],
           "recordable":true}]}
        """#
        let page = try ReeltineeClient.decoder.decode(GuidePage.self, from: Data(json.utf8))
        XCTAssertEqual(page.from, utc("2026-11-24T18:00:00Z"))
        let row = try XCTUnwrap(page.channels.first)
        XCTAssertEqual(row.channel.numberText, "4.1")
        XCTAssertEqual(row.recordable, true)
        XCTAssertEqual(row.programmes.first?.stop, utc("2026-11-24T19:00:00Z"))
        XCTAssertEqual(row.programmes.first?.recording?.label, "Recorded")
        XCTAssertNil(page.next)
    }
}

/// Runs `body`, which must throw, and hands its error to `check`.
func assertThrows<T>(_ body: @autoclosure () async throws -> T, file: StaticString = #filePath, line: UInt = #line,
                     _ check: (Error) -> Void) async {
    do {
        _ = try await body()
        XCTFail("expected an error", file: file, line: line)
    } catch {
        check(error)
    }
}
