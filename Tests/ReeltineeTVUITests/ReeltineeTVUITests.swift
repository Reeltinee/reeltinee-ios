import XCTest

/// How much longer than on a desk Mac a wait may take: CI runs the
/// simulators at background priority on the CI Mac. A wait
/// that succeeds still returns as soon as its element appears.
private enum Wait {
    static let scale: TimeInterval = 3
}

/// Apple TV flows with the Siri Remote, against the app's canned server
/// (Shared/UITestServer.swift): no Reeltinee server, no account, no network.
final class ReeltineeTVUITests: XCTestCase {
    private enum Names {
        static let pairCode = "KLG-4821"
        static let news = "Reeltinee News"
        static let newsNow = "The Evening Report"
        static let newsNext = "Late Headlines"
        static let sportsNext = "Highlights"
        static let film = "The Long Light"
    }

    private let tabs = ["Home", "Live TV", "Library", "Settings"]
    private var remote: XCUIRemote { XCUIRemote.shared }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(signedIn: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest"] + (signedIn ? ["-ReeltineeUITestSignedIn"] : [])
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Up to the tab bar, then sideways to `name` (a focused tab is the selected one).
    private func goToTab(_ app: XCUIApplication, _ name: String) {
        let target = app.tabBars.buttons[name]
        XCTAssertTrue(target.waitForExistence(timeout: 15 * Wait.scale), "tab \(name)")
        let focusedTab = app.tabBars.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<6 where !focusedTab.exists {
            remote.press(.up)
        }
        XCTAssertTrue(focusedTab.waitForExistence(timeout: 5 * Wait.scale), "the tab bar has focus")
        for _ in 0..<tabs.count where !target.hasFocus {
            let at = tabs.firstIndex(of: focusedTab.label) ?? 0
            let to = tabs.firstIndex(of: name) ?? 0
            remote.press(to > at ? .right : .left)
        }
        XCTAssertTrue(target.hasFocus, "\(name) is focused")
    }

    private func waitForFocus(_ element: XCUIElement, timeout: TimeInterval = 5 * Wait.scale) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: element)
        return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
    }

    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 10 * Wait.scale) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
    }

    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 5) -> Bool {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
    }

    func testPairingCodeSignsIn() {
        let app = launch(signedIn: false)
        XCTAssertTrue(app.staticTexts[Names.pairCode].waitForExistence(timeout: 10 * Wait.scale), "the pairing code shows")
        XCTAssertTrue(element(app, "reeltinee.test/pair").exists, "where to approve it")
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 20 * Wait.scale), "signed in, Home shows")
    }

    func testHomeShowsOnNowAndTheLibrary() {
        let app = launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 10 * Wait.scale))
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "On now's channel")
        XCTAssertTrue(element(app, Names.film).waitForExistence(timeout: 10 * Wait.scale), "a library title")
    }

    func testRemoteMovesTheGuideCursor() {
        let app = launch()
        goToTab(app, "Live TV")
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "the guide loaded")
        // Down from the tab bar into the guide: the cursor is on what's on now.
        remote.press(.down)
        let hero = app.staticTexts["guide.hero.title"]
        XCTAssertTrue(hero.waitForExistence(timeout: 10 * Wait.scale), "the hero names the program under the cursor")
        XCTAssertTrue(waitForLabel(hero, Names.newsNow), "now on the first channel, got \(hero.label)")
        remote.press(.right)
        XCTAssertTrue(waitForLabel(hero, Names.newsNext), "right: the next program, got \(hero.label)")
        remote.press(.down)
        XCTAssertTrue(waitForLabel(hero, Names.sportsNext), "down keeps the time, got \(hero.label)")
        remote.press(.playPause)
        remote.press(.up)
        XCTAssertTrue(waitForLabel(hero, Names.newsNow), "play/pause comes back to now, got \(hero.label)")
    }

    /// Play/Pause on a hero plays what it features, as its first button
    /// does: on Home the channel on now and, a slide on, the library's
    /// title; on the Library its title. No stream in the simulator, so the
    /// film player says it can't play. Captures each focused hero.
    func testPlayPauseOnHeroesPlays() {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn", "-ReeltineeUITestStillHero"]
        app.launch()
        let refused = element(app, "can't be played on this device")
        let primary = app.buttons.matching(NSPredicate(
            format: "hasFocus == true AND (label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume')")).firstMatch

        // Home's live slide: down from the tab bar lands on Watch live.
        let watch = app.buttons["Watch live"].firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 15 * Wait.scale), "Home's live slide")
        remote.press(.down)
        XCTAssertTrue(waitForFocus(watch), "Watch live has focus")
        snap(app, "tv-hero-1-home-live")
        remote.press(.playPause)
        let live = app.buttons["live.player"]
        XCTAssertTrue(live.waitForExistence(timeout: 10 * Wait.scale), "play/pause watches the channel")
        remote.press(.menu)
        XCTAssertTrue(waitForFocus(watch, timeout: 10 * Wait.scale), "back on Watch live")

        // Right to Guide, right again: the next slide, a library title.
        remote.press(.right)
        sleep(1)
        remote.press(.right)
        XCTAssertTrue(primary.waitForExistence(timeout: 10 * Wait.scale), "the title slide's Play has focus")
        snap(app, "tv-hero-2-home-title")
        remote.press(.playPause)
        XCTAssertTrue(refused.waitForExistence(timeout: 15 * Wait.scale), "play/pause plays the title")
        remote.press(.menu)
        XCTAssertTrue(waitGone(refused), "Menu closes the player")

        // The Library's hero.
        goToTab(app, "Library")
        XCTAssertTrue(app.buttons["More info"].firstMatch.waitForExistence(timeout: 10 * Wait.scale),
                      "the Library hero loaded")
        remote.press(.down)
        XCTAssertTrue(primary.waitForExistence(timeout: 5 * Wait.scale), "the Library hero's Play has focus")
        snap(app, "tv-hero-3-library")
        remote.press(.playPause)
        XCTAssertTrue(refused.waitForExistence(timeout: 15 * Wait.scale), "play/pause plays the Library's title")
        remote.press(.menu)
        XCTAssertTrue(waitGone(refused), "Menu closes the player")
    }

    func testLibraryShowsTheFilm() {
        let app = launch()
        goToTab(app, "Library")
        XCTAssertTrue(element(app, Names.film).waitForExistence(timeout: 15 * Wait.scale))
    }

    func testSettingsShowsTheServer() {
        let app = launch()
        goToTab(app, "Settings")
        XCTAssertTrue(element(app, "reeltinee.test").waitForExistence(timeout: 10 * Wait.scale), "the server's address")
        XCTAssertTrue(element(app, "Change Server").exists)
        XCTAssertTrue(element(app, "reeltinee.test/settings/account").exists, "where to manage the account")
        // Below the theme and the app's own rows: move down to it.
        let signOut = app.buttons["Sign Out"].firstMatch
        for _ in 0..<10 where !(signOut.exists && signOut.hasFocus) {
            remote.press(.down)
        }
        XCTAssertTrue(signOut.exists)
    }

    /// Captures of each screen in both themes, kept in the result bundle for
    /// the pull request (xcresulttool export attachments). Asserts little.
    func testScreenshots() {
        for theme in ["midCenturyModern", "sunsetMatinee"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn", "-theme", theme]
            app.launch()
            XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15 * Wait.scale))
            sleep(3)
            snap(app, "tv-\(theme)-1-home")
            remote.press(.down)
            sleep(1)
            snap(app, "tv-\(theme)-2-home-focus")
            for (i, name) in ["Live TV", "Library", "Settings"].enumerated() {
                goToTab(app, name)
                sleep(3)
                snap(app, "tv-\(theme)-\(i + 3)-\(name)")
            }
            // A title page: down from the tab bar to the Library hero's
            // first button, right to More info, then Select.
            goToTab(app, "Library")
            let moreInfo = app.buttons["More info"].firstMatch
            XCTAssertTrue(moreInfo.waitForExistence(timeout: 10 * Wait.scale), "the Library hero loaded")
            remote.press(.down)
            usleep(500_000)
            remote.press(.right)
            usleep(500_000)
            XCTAssertTrue(moreInfo.exists && moreInfo.hasFocus, "the Library hero's More info has focus")
            remote.press(.select)
            sleep(3)
            snap(app, "tv-\(theme)-5b-title")
            remote.press(.menu)
            sleep(1)
            app.terminate()
            app.launchArguments = ["-ReeltineeUITest", "-theme", theme]
            app.launch()
            _ = app.staticTexts[Names.pairCode].waitForExistence(timeout: 10 * Wait.scale)
            snap(app, "tv-\(theme)-6-pairing")
            app.terminate()
            app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestNoServer", "-theme", theme]
            app.launch()
            sleep(2)
            snap(app, "tv-\(theme)-7-first-run")
            app.terminate()
            app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn", "-ReeltineeUITestIntro", "-theme", theme]
            app.launch()
            for k in 0..<3 {
                snap(app, "tv-\(theme)-8-launch-\(k)")
                usleep(400_000)
            }
            app.terminate()
        }
    }

    /// The App Store screenshots (scripts/store-screenshots.sh, which sets
    /// REELTINEE_STORE_SHOTS): the drawn catalogue of Shared/StoreFixture.swift,
    /// every title and picture made up. Skipped in the normal test runs.
    func testStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["REELTINEE_STORE_SHOTS"] == "1",
                          "only for scripts/store-screenshots.sh")
        let store = ["-ReeltineeUITest", "-ReeltineeStoreShots", "-ReeltineeUITestStillHero"]
        let app = XCUIApplication()
        app.launchArguments = store + ["-ReeltineeUITestSignedIn", "-theme", "midCenturyModern"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15 * Wait.scale))
        _ = element(app, "Harbor 4 News").waitForExistence(timeout: 15 * Wait.scale)
        sleep(4)
        snap(app, "store-01-home")
        remote.press(.down)
        sleep(2)
        snap(app, "store-02-home-focus")
        goToTab(app, "Live TV")
        sleep(4)
        snap(app, "store-03-guide")
        goToTab(app, "Library")
        sleep(4)
        snap(app, "store-04-library")
        let moreInfo = app.buttons["More info"].firstMatch
        if moreInfo.waitForExistence(timeout: 10 * Wait.scale) {
            remote.press(.down)
            usleep(500_000)
            remote.press(.right)
            usleep(500_000)
            if moreInfo.hasFocus {
                remote.press(.select)
                sleep(4)
                snap(app, "store-05-title")
            }
        }
        app.terminate()
        app.launchArguments = store + ["-ReeltineeUITestSignedIn", "-theme", "sunsetMatinee"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15 * Wait.scale))
        _ = element(app, "Harbor 4 News").waitForExistence(timeout: 15 * Wait.scale)
        sleep(4)
        snap(app, "store-06-home-sunset")
        app.terminate()
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
