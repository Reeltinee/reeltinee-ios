import AetherEngine
import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// Reeltinee Preferred: the tracks the account's
/// playback languages pick, as the web's lib/tracks.ts does.
final class PlaybackLanguageTests: XCTestCase {
    private func track(_ id: Int, _ language: String?, isDefault: Bool = false, forced: Bool = false) -> TrackInfo {
        TrackInfo(id: id, name: "", codec: "aac", language: language, isDefault: isDefault, isForced: forced)
    }

    func testLanguageCodesOfOneLanguageMatch() {
        XCTAssertTrue(LanguageMatch.same("en", "eng"))
        XCTAssertTrue(LanguageMatch.same("ger", "deu"))
        XCTAssertTrue(LanguageMatch.same("de", "GER"))
        XCTAssertTrue(LanguageMatch.same("fre", "fr-CA"))
        XCTAssertFalse(LanguageMatch.same("en", "fr"))
        XCTAssertFalse(LanguageMatch.same("und", "und"))
        XCTAssertFalse(LanguageMatch.same(nil, "en"))
    }

    func testAudioIsTheAccountsLanguageElseTheDefaultElseTheFirst() {
        let tracks = [track(0, "fre"), track(1, "eng", isDefault: true), track(2, "ger")]
        XCTAssertEqual(PreferredTracks.audio(tracks, LanguagePrefs(audio: "deu")), 2)
        XCTAssertEqual(PreferredTracks.audio(tracks, LanguagePrefs(audio: "spa")), 1)
        XCTAssertEqual(PreferredTracks.audio(tracks, LanguagePrefs()), 1)
        XCTAssertEqual(PreferredTracks.audio([track(4, "fre"), track(5, "ger")], LanguagePrefs()), 4)
        XCTAssertNil(PreferredTracks.audio([], LanguagePrefs(audio: "eng")))
    }

    func testSubtitlesAreOffUnlessTheAccountTurnsThemOn() {
        let tracks = [track(0, "eng", forced: true), track(1, "eng"), track(2, "dut")]
        XCTAssertNil(PreferredTracks.subtitle(tracks, LanguagePrefs(audio: "eng")))
        // On: the full track in their language, over a forced one.
        XCTAssertEqual(PreferredTracks.subtitle(tracks, LanguagePrefs(audio: "eng", subtitlesOn: true)), 1)
        XCTAssertEqual(PreferredTracks.subtitle(tracks, LanguagePrefs(audio: "eng", subtitlesOn: true, subtitle: "nl")), 2)
        // No language set: English.
        XCTAssertEqual(PreferredTracks.subtitle(tracks, LanguagePrefs(subtitlesOn: true)), 1)
        // A forced one when it's all there is in the language.
        XCTAssertEqual(PreferredTracks.subtitle([track(7, "en", forced: true)], LanguagePrefs(subtitlesOn: true)), 7)
        XCTAssertNil(PreferredTracks.subtitle(tracks, LanguagePrefs(subtitlesOn: true, subtitle: "jpn")))
    }

    func testTheEngineIsAskedForTheAccountsLanguages() {
        var options = LoadOptions()
        options.follow(LanguagePrefs(audio: "eng", subtitlesOn: true, subtitle: ""))
        XCTAssertEqual(options.preferredAudioLanguages, ["eng"])
        XCTAssertEqual(options.preferredSubtitleLanguages, ["eng"])
        options.follow(LanguagePrefs(audio: "", subtitlesOn: false, subtitle: "fre"))
        XCTAssertEqual(options.preferredAudioLanguages, [])
        XCTAssertEqual(options.preferredSubtitleLanguages, [])
    }

    func testTheDetailLine() {
        let film = PlayItem(ref: "f", kind: "movie", title: "Tears of Steel", runtimeMs: 734_000,
                            year: 2012, genre: "Science fiction")
        XCTAssertEqual(film.heading, "Tears of Steel")
        XCTAssertEqual(film.detailLine, "2012 · Science fiction · 13m")
        let episode = PlayItem(ref: "e", kind: "episode", title: "Harbor Lights", subtitle: "S1 · E3 · Low Tide",
                               episodeTitle: "Low Tide")
        XCTAssertEqual(episode.heading, "Low Tide")
        XCTAssertEqual(episode.detailLine, "Harbor Lights · S1 · E3 · Low Tide")
    }
}
