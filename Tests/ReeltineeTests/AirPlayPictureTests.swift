import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// AirPlay played a live channel's sound without its
/// picture. What the players do with AetherEngine 7.68's report.
final class AirPlayPictureTests: XCTestCase {
    func testThePictureFollowingTheSoundNeedsNothing() {
        for canMove in [false, true] {
            for casting in [false, true] {
                for switchable in [false, true] {
                    XCTAssertEqual(AirPlayPicture.decide(staysLocal: false, canMove: canMove, casting: casting,
                                                         switchable: switchable), .fine)
                }
            }
        }
    }

    /// A Cast receiver plays a ticket of its own: the engine's route is not its picture.
    func testCastingIsLeftAlone() {
        XCTAssertEqual(AirPlayPicture.decide(staysLocal: true, canMove: false, casting: true, switchable: true), .fine)
        XCTAssertEqual(AirPlayPicture.decide(staysLocal: true, canMove: true, casting: true, switchable: true), .fine)
    }

    /// Interlaced H.264 (AE#1070): the engine reloads onto the native route itself.
    func testTheEngineMovesWhatItCan() {
        XCTAssertEqual(AirPlayPicture.decide(staysLocal: true, canMove: true, casting: false, switchable: true),
                       .engineMoves)
        XCTAssertEqual(AirPlayPicture.decide(staysLocal: true, canMove: true, casting: false, switchable: false),
                       .engineMoves)
    }

    /// Broadcast MPEG-2 on the raw ingest, or a VP9 file: a stream AVPlayer plays.
    func testTheRestSwitchesStream() {
        XCTAssertEqual(AirPlayPicture.decide(staysLocal: true, canMove: false, casting: false, switchable: true),
                       .switchStream)
    }

    /// On that stream already: no second switch, no loop.
    func testNoSecondSwitch() {
        XCTAssertEqual(AirPlayPicture.decide(staysLocal: true, canMove: false, casting: false, switchable: false),
                       .staysHere)
    }

    func testLiveStartsOnTheRawIngest() {
        let s = AirPlayLiveStream()
        XCTAssertTrue(s.wantsRaw(catchup: false))
        XCTAssertFalse(s.wantsRaw(catchup: true))
    }

    /// After a switch, zaps start on the server's stream while AirPlay holds the sound.
    func testASwitchHoldsWhileAirPlayDoes() {
        var s = AirPlayLiveStream()
        s.switched()
        XCTAssertFalse(s.wantsRaw(catchup: false))
        s.routeChanged(airPlay: true)
        XCTAssertFalse(s.wantsRaw(catchup: false))
        s.routeChanged(airPlay: false)
        XCTAssertTrue(s.wantsRaw(catchup: false))
        XCTAssertFalse(s.wantsRaw(catchup: true))
    }
}
