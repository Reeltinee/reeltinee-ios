import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

// SwiftUI's DeveloperToolsSupport has a LibraryItem too.
#if os(tvOS)
private typealias Item = ReeltineeTV.LibraryItem
#else
private typealias Item = Reeltinee.LibraryItem
#endif

/// Search's wait for slow sources.
@MainActor
final class SearchRetryTests: XCTestCase {
    private func item(_ ref: String) -> Item {
        try! ReeltineeClient.decoder.decode(Item.self, from: Data(
            #"{"ref":"\#(ref)","kind":"movie","title":"\#(ref)"}"#.utf8))
    }

    private func refs(_ items: [Item]) -> [String] { items.map(\.ref) }

    func testIncompleteDecodesAndDefaultsToComplete() throws {
        let late = try ReeltineeClient.decoder.decode(ItemPage.self, from: Data(#"{"items":[],"incomplete":true}"#.utf8))
        XCTAssertEqual(late.incomplete, true)
        let page = try ReeltineeClient.decoder.decode(ItemPage.self, from: Data(#"{"items":[]}"#.utf8))
        XCTAssertNil(page.incomplete)
    }

    func testMergeKeepsWhatsShownAndAddsTheNewAfter() {
        let merged = SearchRetry.merge([item("a"), item("b")], [item("c"), item("a"), item("d")])
        XCTAssertEqual(refs(merged), ["a", "b", "c", "d"])
        XCTAssertEqual(refs(SearchRetry.merge([item("a")], [])), ["a"], "a later answer missing one keeps it")
    }

    /// Runs a search against canned answers; what `update` saw, and the waits.
    private func run(_ answers: [Result<SearchResult, Error>]) async throws
        -> (updates: [([String], Bool)], sleeps: Int, fetches: Int) {
        var queue = answers
        var updates: [([String], Bool)] = []
        var sleeps = 0
        var fetches = 0
        try await SearchRetry.run(fetch: {
            fetches += 1
            return try queue.removeFirst().get()
        }, sleep: { d in
            XCTAssertEqual(d, SearchRetry.delay)
            sleeps += 1
        }, update: { items, still in
            updates.append((refs(items), still))
        })
        return (updates, sleeps, fetches)
    }

    func testACompleteAnswerAsksOnce() async throws {
        let r = try await run([.success(SearchResult(items: [item("a")]))])
        XCTAssertEqual(r.fetches, 1)
        XCTAssertEqual(r.sleeps, 0)
        XCTAssertEqual(r.updates.map(\.1), [false])
    }

    func testAsksAgainUntilComplete() async throws {
        let r = try await run([
            .success(SearchResult(items: [item("a")], incomplete: true)),
            .success(SearchResult(items: [item("a")], incomplete: true)),
            .success(SearchResult(items: [item("b"), item("a")])),
        ])
        XCTAssertEqual(r.fetches, 3)
        XCTAssertEqual(r.sleeps, 2)
        XCTAssertEqual(r.updates.map(\.0), [["a"], ["a"], ["a", "b"]], "the late result goes after")
        XCTAssertEqual(r.updates.map(\.1), [true, true, false], "the hint goes with the complete answer")
    }

    func testStopsAfterTheThirdRetry() async throws {
        let late = Result<SearchResult, Error>.success(SearchResult(items: [], incomplete: true))
        let r = try await run([late, late, late, late, late])
        XCTAssertEqual(r.fetches, 1 + SearchRetry.retries)
        XCTAssertEqual(r.updates.map(\.1), [true, true, true, false], "the hint goes after the last retry")
    }

    func testAFailedRetryKeepsTheResults() async throws {
        let r = try await run([
            .success(SearchResult(items: [item("a")], incomplete: true)),
            .failure(URLError(.timedOut)),
            .success(SearchResult(items: [item("a"), item("c")])),
        ])
        XCTAssertEqual(r.updates.map(\.0), [["a"], ["a"], ["a", "c"]])
        XCTAssertEqual(r.updates.map(\.1), [true, true, false])
    }

    func testTheFirstAnswersErrorIsThrown() async {
        do {
            _ = try await run([.failure(URLError(.notConnectedToInternet))])
            XCTFail("expected the error")
        } catch {}
    }
}
