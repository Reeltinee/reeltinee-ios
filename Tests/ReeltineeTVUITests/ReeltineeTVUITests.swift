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
        // One press at a time, each given a moment to land: on a busy simulator
        // with the demo server's Home (App Store run 165),
        // six quick presses ran out before focus reached the tab bar.
        for _ in 0..<10 where !focusedTab.waitForExistence(timeout: 1 * Wait.scale) {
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
        XCTAssertTrue(element(app, "A QR code").exists, "a QR code for a phone's camera")
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 20 * Wait.scale), "signed in, Home shows")
    }

    func testHomeShowsOnNowAndTheLibrary() {
        let app = launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 10 * Wait.scale))
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "On now's channel")
        XCTAssertTrue(element(app, Names.film).waitForExistence(timeout: 10 * Wait.scale), "a library title")
    }

    /// Home opens on Continue Watching's first card, and the title over the
    /// backdrop follows focus along the row: the film to
    /// resume, then right to a channel live now.
    func testHomeBackdropFollowsFocus() {
        let app = launch()
        let title = app.staticTexts["home.featured.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15 * Wait.scale), "the title over the backdrop")
        XCTAssertTrue(waitForLabel(title, Names.film, timeout: 10 * Wait.scale),
                      "it opens on the film to resume, got \(title.label)")
        // The live cards come once the channels have answered.
        XCTAssertTrue(element(app, "\(Names.newsNow), ").waitForExistence(timeout: 15 * Wait.scale),
                      "a live card in Continue Watching")
        snap(app, "tv-home-1-resume")
        remote.press(.right)
        XCTAssertTrue(waitForLabel(title, Names.newsNow, timeout: 10 * Wait.scale),
                      "right: the live card, got \(title.label)")
        snap(app, "tv-home-2-live")
    }

    /// The focused card and its ring stay on screen, clear of the row's
    /// edges, in every shelf of Home and the Library: down through the rows, the first card of each gets focus,
    /// and its frame grown by the ring (12 pt, lifted) is inside the window.
    func testFocusedCardsStayInView() {
        let app = launch()
        let window = app.windows.firstMatch.frame
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(element(app, Names.film).waitForExistence(timeout: 15 * Wait.scale), "Home loaded")
        sleep(2)
        func check(_ place: String) {
            guard focused.exists else { return }
            let f = focused.frame
            // Cards only: chips and tabs are shorter.
            guard f.height > 120 else { return }
            let ring = f.insetBy(dx: -14, dy: -14)
            XCTAssertTrue(window.contains(ring), "\(place): \(focused.label) at \(f) leaves the window \(window)")
        }
        check("home-0")
        snap(app, "tv-shelves-home-0")
        for k in 1...4 {
            remote.press(.down)
            usleep(900_000)
            check("home-\(k)")
            snap(app, "tv-shelves-home-\(k)")
        }
        goToTab(app, "Library")
        XCTAssertTrue(app.buttons["More info"].firstMatch.waitForExistence(timeout: 10 * Wait.scale), "the Library loaded")
        for k in 1...8 {
            remote.press(.down)
            usleep(900_000)
            check("library-\(k)")
            snap(app, "tv-shelves-library-\(k)")
        }
    }

    func testRemoteMovesTheGuideCursor() {
        let app = launch()
        goToTab(app, "Live TV")
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "the guide loaded")
        // Down from the tab bar lands on Guide | Recordings, on Guide; down again into the guide: the cursor is on what's on now.
        remote.press(.down)
        let guideChip = app.buttons.matching(NSPredicate(format: "label == %@ AND hasFocus == true", "Guide")).firstMatch
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(guideChip.waitForExistence(timeout: 5 * Wait.scale),
                      "Down from the tab bar lands on Guide; focus is on \(focused.exists ? focused.label : "nothing")")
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

    /// Play/Pause on the Library's hero plays its title, as its first button
    /// does (Home has no hero). No stream in the
    /// simulator, so the film player says it can't play. Captures the hero.
    func testPlayPauseOnHeroesPlays() {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn"]
        app.launch()
        let refused = element(app, "can't be played on this device")
        let primary = app.buttons.matching(NSPredicate(
            format: "hasFocus == true AND (label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume')")).firstMatch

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
    /// REELTINEE_STORE_SHOTS): the drawn catalog of Shared/StoreFixture.swift,
    /// every title and picture made up. Skipped in the normal test runs.
    func testStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["REELTINEE_STORE_SHOTS"] == "1",
                          "only for scripts/store-screenshots.sh")
        // The demo server's openly licensed titles when the run has its
        // account (DemoServer), else the drawn catalog.
        let demo = DemoServer.configured
        let base = demo ? DemoServer.launchArguments
            : ["-ReeltineeUITest", "-ReeltineeStoreShots", "-ReeltineeUITestSignedIn"]
        let marker = demo ? "Sintel" : "Harbor 4 News"
        let settle: UInt32 = demo ? 6 : 4
        let app = XCUIApplication()
        app.launchArguments = base + ["-theme", "midCenturyModern"]
        app.launch()
        if demo { try signInToDemo(app) }
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15 * Wait.scale), "Home after the first launch")
        _ = element(app, marker).waitForExistence(timeout: 30 * Wait.scale)
        sleep(settle)
        snap(app, "store-01-home")
        // Along the first row, so the hero stays on screen: a press down
        // scrolled it away and left the top half empty.
        remote.press(.right)
        sleep(2)
        snap(app, "store-02-home-focus")
        goToTab(app, "Live TV")
        sleep(settle)
        // Into the guide and down to its last channel. Under the hero there
        // is room for two whole rows, and the grid centers the focused row,
        // so a row in the middle shows half rows above and below it (App
        // Store run 188). On the last row the
        // scroll stops at the bottom, so the shot is the last two channels
        // whole: the demo's 106 and 107, feature films with readable titles,
        // past the shorts (101) and the one-film channel (102).
        // Down from the tabs lands on Guide | Recordings, then on 101; down
        // on the last row does nothing, so a few extra presses are safe.
        for _ in 0..<12 {
            remote.press(.down)
            usleep(600_000)
        }
        sleep(2)
        snap(app, "store-03-guide")
        goToTab(app, "Library")
        sleep(settle)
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
                remote.press(.menu)
                sleep(2)
            }
        }
        // Down to the All movies / All shows tiles, so the scroll brings
        // them whole into the frame: with focus on the tab bar or the hero
        // they sit at the bottom edge, cut through their names (App Store
        // run 220).
        // The first focusable card under the hero and the chips is that
        // row: a card is taller than the hero's buttons and the chips, as in
        // testFocusedCardsStayInView. Its accessibility element isn't
        // reliably a button called "All movies" (App Store run 255).
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        func onTile() -> Bool { focused.exists && focused.frame.height > 120 }
        for _ in 0..<6 where !onTile() {
            remote.press(.down)
            usleep(900_000)
        }
        XCTAssertTrue(onTile(), "a browse tile has focus, not \(focused.label) at \(focused.frame)")
        sleep(2)
        snap(app, "store-04-library")
        app.terminate()
        app.launchArguments = base + ["-theme", "sunsetMatinee"]
        app.launch()
        // Each launch signs in to the demo server again, as the iPhone's store
        // test does: a relaunch here isn't signed in (App Store run 167).
        if demo { try signInToDemo(app) }
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 30 * Wait.scale), "Home after the second launch")
        _ = element(app, marker).waitForExistence(timeout: 30 * Wait.scale)
        sleep(settle)
        snap(app, "store-06-home-sunset")
        app.terminate()
    }

    /// Signed in already, or pairs: reads the code, approves it as the demo
    /// server's screenshots account, waits for Home.
    private func signInToDemo(_ app: XCUIApplication) throws {
        if app.tabBars.buttons["Home"].waitForExistence(timeout: 10 * Wait.scale) { return }
        let code = try XCTUnwrap(DemoServer.pairingCode(in: app, timeout: 30 * Wait.scale), "the pairing code shows")
        try DemoServer.approve(code)
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 60 * Wait.scale), "signed in to the demo server")
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
