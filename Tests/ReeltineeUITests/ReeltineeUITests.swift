import XCTest

/// How much longer than on a desk Mac a wait may take: CI runs the
/// simulators at background priority on the CI Mac. A wait
/// that succeeds still returns as soon as its element appears.
private enum Wait {
    static let scale: TimeInterval = 3
}

/// iPhone flows against the app's canned server (Shared/UITestServer.swift):
/// no Reeltinee server, no account, no network.
final class ReeltineeUITests: XCTestCase {
    private enum Names {
        static let pairCode = "KLG-4821"
        static let news = "Reeltinee News"
        static let newsNow = "The Evening Report"
        static let film = "The Long Light"
        static let series = "Harbour Lights"
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(signedIn: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest"] + (signedIn ? ["-ReeltineeUITestSignedIn"] : [])
        app.launch()
        return app
    }

    /// The first element whose label holds `text` (cards and cells put
    /// several texts in one label).
    private func element(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// A tab's button. On iPad (iOS 18) the tab bar floats at the top and
    /// its tabs can show as plain buttons rather than a tab bar's.
    /// On iPad any button with the tab's name, whenever it appears, so a
    /// wait doesn't depend on which kind of bar was there when it began.
    private func tabButton(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return app.tabBars.buttons[name] }
        return app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = tabButton(app, name)
        XCTAssertTrue(button.waitForExistence(timeout: 10 * Wait.scale), "tab \(name)")
        button.tap()
    }

    /// Library opens on a browse page (hero, shelves, genres); its "All
    /// movies" and "All shows" grids list every title as one button.
    private func libraryGrid(_ app: XCUIApplication, _ grid: String) {
        tab(app, "Library")
        let all = app.buttons[grid]
        XCTAssertTrue(all.waitForExistence(timeout: 15 * Wait.scale), grid)
        all.tap()
    }

    /// First run: no built-in server, the viewer types theirs, then pairs.
    func testFirstRunAsksForTheServer() {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestNoServer"]
        app.launch()
        let field = app.textFields["Server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10 * Wait.scale), "asks for the server's address")
        XCTAssertFalse(app.staticTexts[Names.pairCode].exists, "no code before a server")
        field.tap()
        XCTAssertTrue(app.buttons["Continue"].exists)
        // Return submits, as Continue does (the keyboard can cover the button).
        field.typeText("reeltinee.test\n")
        XCTAssertTrue(app.staticTexts[Names.pairCode].waitForExistence(timeout: 10 * Wait.scale), "the pairing code shows")
        XCTAssertTrue(element(app, "reeltinee.test/pair").exists, "where to approve it")
    }

    /// A server older than the app needs: the app says so instead of Home.
    func testTooOldServerSaysSo() {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn", "-ReeltineeUITestOldServer"]
        app.launch()
        XCTAssertTrue(element(app, "This server needs an update").waitForExistence(timeout: 10 * Wait.scale))
        XCTAssertTrue(element(app, "version v0.20.0").exists, "names the server's release")
        XCTAssertTrue(app.buttons["Try Again"].exists)
        XCTAssertTrue(app.buttons["Use Another Server"].exists)
        XCTAssertFalse(tabButton(app, "Home").exists)
    }

    func testPairingCodeSignsIn() {
        let app = launch(signedIn: false)
        XCTAssertTrue(app.staticTexts[Names.pairCode].waitForExistence(timeout: 10 * Wait.scale), "the pairing code shows")
        XCTAssertTrue(element(app, "Approve in Safari").exists)
        XCTAssertTrue(element(app, "reeltinee.test/pair").exists, "where to approve it")
        // The canned server approves on its second poll.
        XCTAssertTrue(tabButton(app, "Home").waitForExistence(timeout: 30 * Wait.scale), "signed in, Home shows")
        XCTAssertFalse(app.staticTexts[Names.pairCode].exists)
    }

    func testHomeShowsOnNowAndTheLibrary() {
        let app = launch()
        XCTAssertTrue(tabButton(app, "Home").waitForExistence(timeout: 10 * Wait.scale))
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "On now's channel")
        XCTAssertTrue(element(app, Names.film).waitForExistence(timeout: 10 * Wait.scale), "a library title")
    }

    /// On now's card names what's on, and has the Guide's long-press
    /// menu: Record, the favorite, and the Guide.
    func testOnNowCardMenu() {
        let app = launch()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(Names.newsNow), ")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15 * Wait.scale), "On now's card, named by what's on")
        for _ in 0..<3 where !card.isHittable { app.swipeUp() }
        card.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 5 * Wait.scale), "Record what's on")
        XCTAssertTrue(app.buttons["Remove from Favorites"].exists, "a favorite channel")
        XCTAssertTrue(app.buttons["Open Guide"].exists)
    }

    /// At the largest accessibility text size the hero grows to fit its
    /// text, which stays clear of the search button.
    /// Keeps a screenshot for the pull request.
    func testHomeAtLargestText() {
        let app = XCUIApplication()
        // The carousel holds the live slide, which leads, for the checks.
        app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn", "-ReeltineeUITestStillHero",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["Search"].firstMatch.waitForExistence(timeout: 15 * Wait.scale), "the search button")
        let search = onScreen(app, app.buttons.matching(identifier: "Search"))
        XCTAssertGreaterThanOrEqual(search.frame.width, 44, "a 44 pt target: \(search.frame)")
        XCTAssertGreaterThanOrEqual(search.frame.height, 44, "a 44 pt target: \(search.frame)")
        // The live slide leads: what's on the news channel, as the hero's title.
        XCTAssertTrue(app.staticTexts[Names.newsNow].firstMatch.waitForExistence(timeout: 15 * Wait.scale),
                      "the hero's title")
        // The carousel's pages can each be in the tree: the one on screen.
        let title = onScreen(app, app.staticTexts.matching(identifier: Names.newsNow))
        // The screenshot first, so a failure below still leaves it.
        snap(app, "ios-home-accessibility-xxxl")
        XCTAssertGreaterThanOrEqual(title.frame.minY, search.frame.maxY,
                                    "the title is below the search button: title \(title.frame), search \(search.frame)")
        let watch = onScreen(app, app.buttons.matching(identifier: "Watch live"))
        XCTAssertTrue(watch.exists, "Watch live")
        XCTAssertGreaterThan(watch.frame.minY, title.frame.maxY,
                             "the buttons under the title: watch \(watch.frame), title \(title.frame)")
        app.swipeUp()
        sleep(1)
        snap(app, "ios-home-accessibility-xxxl-rows")
        // The Library hero's Resume and More info, stacked when they don't fit side by side.
        tab(app, "Library")
        sleep(3)
        snap(app, "ios-library-accessibility-xxxl")
    }

    func testLiveTVGuideShowsChannelsAndWhatsOn() {
        let app = launch()
        tab(app, "Live TV")
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "the first channel")
        XCTAssertTrue(element(app, Names.newsNow).waitForExistence(timeout: 10 * Wait.scale), "what's on it now")
        XCTAssertTrue(element(app, "Northside Sports").exists)
        // The News chip leaves only the news channel.
        let chip = app.buttons.matching(NSPredicate(format: "label == %@", "News")).firstMatch
        if chip.waitForExistence(timeout: 5 * Wait.scale) {
            chip.tap()
            let sports = element(app, "Northside Sports")
            let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: sports)
            wait(for: [gone], timeout: 10)
            XCTAssertTrue(element(app, Names.news).exists)
        }
    }

    func testLibraryTitlePageAndPlayRefused() {
        let app = launch()
        libraryGrid(app, "All movies")
        let film = app.buttons[Names.film]
        XCTAssertTrue(film.waitForExistence(timeout: 15 * Wait.scale), "the film is in the library")
        film.tap()
        XCTAssertTrue(element(app, "IMDb 7.8").waitForExistence(timeout: 10 * Wait.scale), "its ratings as text")
        XCTAssertTrue(element(app, "A lighthouse keeper").exists, "its overview")
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Play")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5 * Wait.scale))
        play.tap()
        // No stream in the simulator: the server's 415 is the player's message.
        XCTAssertTrue(element(app, "can't be played on this device").waitForExistence(timeout: 15 * Wait.scale))
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5 * Wait.scale))
        close.tap()
        XCTAssertTrue(element(app, "IMDb 7.8").waitForExistence(timeout: 10 * Wait.scale), "back on the title page")
    }

    func testSeriesShowsItsEpisodes() {
        let app = launch()
        libraryGrid(app, "All shows")
        let show = app.buttons[Names.series]
        XCTAssertTrue(show.waitForExistence(timeout: 15 * Wait.scale))
        show.tap()
        XCTAssertTrue(element(app, "Pilot").waitForExistence(timeout: 10 * Wait.scale), "season 1's episode")
    }

    func testSettingsSignOut() {
        let app = launch()
        tab(app, "Settings")
        XCTAssertTrue(element(app, "reeltinee.test").waitForExistence(timeout: 10 * Wait.scale), "the server's address")
        XCTAssertTrue(app.buttons["Change Server…"].exists)
        XCTAssertTrue(element(app, "Manage Your Account").exists, "the server's account page")
        // Below the theme and app icon choices: scroll down to it.
        let signOut = app.buttons["Sign Out"].firstMatch
        for _ in 0..<4 where !(signOut.exists && signOut.isHittable) {
            app.swipeUp()
        }
        signOut.tap()
        // The confirmation is a sheet with its own Sign Out.
        let confirm = app.sheets.buttons["Sign Out"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5 * Wait.scale), "asked to confirm")
        confirm.tap()
        XCTAssertTrue(app.staticTexts[Names.pairCode].waitForExistence(timeout: 10 * Wait.scale), "signed out: a new code")
    }

    /// Captures of each screen in both themes, kept in the result bundle for
    /// the pull request (xcresulttool export attachments). Asserts little.
    func testScreenshots() {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "ios"
        for theme in ["midCenturyModern", "sunsetMatinee"] {
            let app = XCUIApplication()
            app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn", "-theme", theme]
            app.launch()
            XCTAssertTrue(tabButton(app, "Home").waitForExistence(timeout: 15 * Wait.scale))
            sleep(3)
            snap(app, "\(device)-\(theme)-1-home")
            for (i, name) in ["Live TV", "Library", "Settings"].enumerated() {
                tab(app, name)
                sleep(3)
                snap(app, "\(device)-\(theme)-\(i + 2)-\(name)")
            }
            app.swipeUp()
            sleep(1)
            snap(app, "\(device)-\(theme)-5-settings-lower")
            // A title page, through the Library hero's More info.
            tab(app, "Library")
            let info = onScreen(app, app.buttons.matching(identifier: "More info"))
            if info.waitForExistence(timeout: 10 * Wait.scale) {
                info.tap()
                sleep(3)
                snap(app, "\(device)-\(theme)-9-title")
            }
            app.terminate()
            app.launchArguments = ["-ReeltineeUITest", "-theme", theme]
            app.launch()
            _ = app.staticTexts[Names.pairCode].waitForExistence(timeout: 10 * Wait.scale)
            snap(app, "\(device)-\(theme)-6-pairing")
            app.terminate()
            app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestNoServer", "-theme", theme]
            app.launch()
            sleep(2)
            snap(app, "\(device)-\(theme)-7-first-run")
            app.terminate()
            app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn", "-ReeltineeUITestIntro", "-theme", theme]
            app.launch()
            for k in 0..<3 {
                snap(app, "\(device)-\(theme)-8-launch-\(k)")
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
        XCTAssertTrue(tabButton(app, "Home").waitForExistence(timeout: 15 * Wait.scale))
        _ = element(app, "Harbor 4 News").waitForExistence(timeout: 15 * Wait.scale)
        sleep(4)
        snap(app, "store-01-home")
        tab(app, "Live TV")
        sleep(4)
        snap(app, "store-02-guide")
        tab(app, "Library")
        sleep(4)
        snap(app, "store-03-library")
        let info = onScreen(app, app.buttons.matching(identifier: "More info"))
        if info.waitForExistence(timeout: 10 * Wait.scale) {
            info.tap()
            sleep(4)
            snap(app, "store-04-title")
        }
        app.terminate()
        app.launchArguments = store + ["-ReeltineeUITestSignedIn", "-theme", "sunsetMatinee"]
        app.launch()
        XCTAssertTrue(tabButton(app, "Home").waitForExistence(timeout: 15 * Wait.scale))
        _ = element(app, "Harbor 4 News").waitForExistence(timeout: 15 * Wait.scale)
        sleep(4)
        snap(app, "store-05-home-sunset")
        app.terminate()
        // Honest about what it needs: your own server.
        app.launchArguments = store + ["-ReeltineeUITestNoServer", "-theme", "midCenturyModern"]
        app.launch()
        _ = app.textFields["Server address"].waitForExistence(timeout: 10 * Wait.scale)
        sleep(2)
        snap(app, "store-06-your-server")
        app.terminate()
    }

    /// Of the query's matches, the topmost one on screen (its middle inside
    /// the window); the first match when none is.
    private func onScreen(_ app: XCUIApplication, _ query: XCUIElementQuery) -> XCUIElement {
        let window = app.windows.firstMatch.frame
        let shown = query.allElementsBoundByIndex.filter { e in
            let f = e.frame
            return !f.isEmpty && window.contains(CGPoint(x: f.midX, y: f.midY))
        }
        return shown.min { $0.frame.minY < $1.frame.minY } ?? query.firstMatch
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
