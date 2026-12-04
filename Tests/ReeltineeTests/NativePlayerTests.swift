#if os(tvOS)
import AVFoundation
import UIKit
import XCTest
@testable import ReeltineeTV

/// The Apple TV's own player: what its info panel and menus say.
@MainActor
final class NativePlayerTests: XCTestCase {
    func testTheInfoPanelGetsTheTitleSubtitleAndSummary() async throws {
        let items = NativeTransport.metadata(title: "Tears of Steel", subtitle: "S1 · E3 · Its title", summary: "")
        XCTAssertEqual(items.count, 2, "an empty summary is left out")
        let title = try await items[0].load(.stringValue)
        XCTAssertEqual(items[0].identifier, .commonIdentifierTitle)
        XCTAssertEqual(title, "Tears of Steel")
        XCTAssertEqual(items[1].identifier, .iTunesMetadataTrackSubTitle)
    }

    func testSkippingAheadGoesThirtySecondsAndBackTen() {
        let at = CMTime(seconds: 100, preferredTimescale: 600)
        func secs(_ t: Double) -> CMTime { CMTime(seconds: t, preferredTimescale: 600) }
        XCTAssertEqual(NativeTransport.skipTarget(from: at, to: secs(110)).seconds, 130, accuracy: 0.01, "AVKit's skip ahead")
        XCTAssertEqual(NativeTransport.skipTarget(from: at, to: secs(90)).seconds, 90, accuracy: 0.01, "back stays 10")
        XCTAssertEqual(NativeTransport.skipTarget(from: at, to: secs(400)).seconds, 400, accuracy: 0.01, "a scrub lands where left")
    }

    func testQualityMarksTheChoiceInForce() throws {
        XCTAssertNil(NativeMenus.quality([], pick: { _ in }), "no sizes offered, no menu")
        let menu = try XCTUnwrap(NativeMenus.quality([Quality(height: 1080, label: "1080p"), Quality(height: 720, label: "720p")],
                                                     pick: { _ in }) as? UIMenu)
        XCTAssertEqual(menu.title, "Quality")
        XCTAssertEqual(menu.children.compactMap { ($0 as? UIAction)?.title }, ["Auto", "1080p", "720p"])
        XCTAssertEqual(menu.children.filter { ($0 as? UIAction)?.state == .on }.count, 1, "one choice is ticked")
    }

    /// Audio and Subtitles start with Reeltinee Preferred on Apple TV too.
    func testTrackMenusStartWithReeltineePreferred() throws {
        let tracks = [(id: 1, name: "English"), (id: 2, name: "French")]
        let audio = NativeMenus.trackMenu(audio: true, tracks: tracks, active: 1, preferred: 1, select: { _ in })
        let a = try XCTUnwrap(audio.children as? [UIAction])
        XCTAssertEqual(a.map(\.title), ["Reeltinee Preferred", "English", "French"])
        XCTAssertEqual(a.map(\.state), [.on, .off, .off], "playing the preferred pick checks Reeltinee Preferred only")
        XCTAssertEqual(a[0].subtitle, "English")

        let byHand = NativeMenus.trackMenu(audio: true, tracks: tracks, active: 2, preferred: 1, select: { _ in })
        XCTAssertEqual(try XCTUnwrap(byHand.children as? [UIAction]).map(\.state), [.off, .off, .on])

        let subs = NativeMenus.trackMenu(audio: false, tracks: tracks, active: nil, preferred: nil, select: { _ in })
        let s = try XCTUnwrap(subs.children as? [UIAction])
        XCTAssertEqual(s.map(\.title), ["Reeltinee Preferred", "Off", "English", "French"])
        XCTAssertEqual(s[0].subtitle, "Off", "an account without subtitles: Reeltinee Preferred is off")
        XCTAssertEqual(s.map(\.state), [.on, .off, .off, .off])
        XCTAssertEqual(subs.title, "Subtitles")
    }

    func testSaveDataListsEverySetting() throws {
        let menu = try XCTUnwrap(NativeMenus.saveData(LowData.shared) as? UIMenu)
        XCTAssertEqual(menu.children.count, LowData.Setting.allCases.count)
        XCTAssertEqual(menu.children.filter { ($0 as? UIAction)?.state == .on }.count, 1)
    }

}
#endif
