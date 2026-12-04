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
        static let sports = "Northside Sports"
        static let film = "The Long Light"
        static let series = "Harbor Lights"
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

    /// Settings, from the account button in the header every tab shares
    /// (no Settings tab on iPhone or iPad).
    private func openSettings(_ app: XCUIApplication) {
        let account = app.buttons.matching(identifier: "Settings")
        XCTAssertTrue(account.firstMatch.waitForExistence(timeout: 10 * Wait.scale), "the account button")
        onScreen(app, account).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10 * Wait.scale), "Settings opened")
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
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "a live card's channel")
        XCTAssertTrue(element(app, Names.film).waitForExistence(timeout: 10 * Wait.scale), "a library title")
    }

    /// Home's rows in the owner's order (2026-12-01), titled
    /// in American English, and no "Because you watched". Keeps
    /// screenshots. Start a series' line is HomeRowsTests'.
    func testHomeRowsInTheOwnersOrder() {
        let app = launch()
        let titles = ["Continue Watching", "Unfinished series", "Your channels", "Favorites",
                      "Top rated you haven't seen", "New films", "New episodes"]
        let headers = titles.map { app.staticTexts.matching(NSPredicate(format: "label == %@", $0)).firstMatch }
        XCTAssertTrue(headers[0].waitForExistence(timeout: 15 * Wait.scale), "Home loaded")
        // Your channels comes once a channel has answered.
        XCTAssertTrue(headers[2].waitForExistence(timeout: 15 * Wait.scale), "Your channels is filled")
        snap(app, "ios-home-4899-top")
        var last = -CGFloat.infinity
        for (title, header) in zip(titles, headers) {
            XCTAssertTrue(header.waitForExistence(timeout: 5 * Wait.scale), "\(title) shows")
            XCTAssertGreaterThan(header.frame.minY, last, "\(title) is below the row before it")
            last = header.frame.minY
        }
        XCTAssertFalse(element(app, "Because you watched").exists)
        XCTAssertFalse(element(app, "Favourite").exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", "Recently added")).firstMatch.exists)
        app.swipeUp()
        sleep(1)
        snap(app, "ios-home-4899-rows")
    }

    /// A live card in Continue Watching names what's on, and has the
    /// Guide's long-press menu: Record, the favorite, and the Guide.
    func testOnNowCardMenu() {
        let app = launch()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(Names.newsNow), ")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15 * Wait.scale), "a live card, named by what's on")
        for _ in 0..<3 where !card.isHittable { app.swipeUp() }
        card.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 5 * Wait.scale), "Record what's on")
        XCTAssertTrue(app.buttons["Remove from Favorites"].exists, "a favorite channel")
        XCTAssertTrue(app.buttons["Open Guide"].exists)
    }

    /// At the largest accessibility text size the header keeps its 44 pt
    /// search and account targets, and Home starts with what you were
    /// watching (no hero).
    /// Keeps screenshots for the pull request.
    func testHomeAtLargestText() {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestSignedIn",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["Search"].firstMatch.waitForExistence(timeout: 15 * Wait.scale), "the search button")
        for name in ["Search", "Settings"] {
            let button = onScreen(app, app.buttons.matching(identifier: name))
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, "\(name): a 44 pt target: \(button.frame)")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(name): a 44 pt target: \(button.frame)")
        }
        XCTAssertTrue(element(app, "Continue Watching").waitForExistence(timeout: 15 * Wait.scale),
                      "Home starts with Continue Watching")
        XCTAssertFalse(element(app, "Pick up").exists, "never called Pick up")
        XCTAssertFalse(app.buttons["Watch live"].exists, "no live hero")
        snap(app, "ios-home-accessibility-xxxl")
        app.swipeUp()
        sleep(1)
        snap(app, "ios-home-accessibility-xxxl-rows")
        // The Library hero's Resume and More info, stacked when they don't fit side by side.
        tab(app, "Library")
        sleep(3)
        snap(app, "ios-library-accessibility-xxxl")
    }

    /// Live TV's Recordings: a segment beside the guide.
    func testLiveTVRecordingsSegment() {
        let app = launch()
        tab(app, "Live TV")
        let segment = app.buttons["Recordings"].firstMatch
        XCTAssertTrue(segment.waitForExistence(timeout: 15 * Wait.scale), "Guide | Recordings")
        segment.tap()
        XCTAssertTrue(element(app, "No recordings yet").waitForExistence(timeout: 15 * Wait.scale),
                      "the canned server has none")
        app.buttons["Guide"].firstMatch.tap()
        XCTAssertTrue(element(app, Names.news).waitForExistence(timeout: 15 * Wait.scale), "back on the guide")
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

    // MARK: Live TV on a phone

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// A channel's row in the phone's now/next list.
    private func channelRow(_ app: XCUIApplication, _ channel: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "channel-row", channel)).firstMatch
    }

    /// On iPhone Live TV is one row a channel: its number and name, what's
    /// on with when it ends, and what's next; the chips and Guide |
    /// Recordings stay, and there's no hero. iPad keeps the grid.
    func testLiveTVOnAPhoneIsANowNextList() {
        let app = launch()
        tab(app, "Live TV")
        guard isPhone else {
            XCTAssertTrue(element(app, Names.newsNow).waitForExistence(timeout: 15 * Wait.scale), "the grid")
            XCTAssertFalse(control(app, "phone-list").exists, "iPad keeps the grid")
            return
        }
        let news = channelRow(app, "4 \(Names.news)")
        XCTAssertTrue(news.waitForExistence(timeout: 15 * Wait.scale), "the news channel's row")
        XCTAssertTrue(news.label.contains(Names.newsNow), "what's on: \(news.label)")
        XCTAssertTrue(news.label.contains("ends "), "when it ends: \(news.label)")
        XCTAssertTrue(news.label.contains("Next "), "what's next: \(news.label)")
        XCTAssertTrue(news.label.contains("Late Headlines"), "the next program: \(news.label)")
        let sports = channelRow(app, Names.sports)
        XCTAssertTrue(sports.exists, "a row a channel")
        XCTAssertLessThan(news.frame.minY, sports.frame.minY, "in the guide's order")
        XCTAssertTrue(app.buttons["All"].exists, "the chips")
        XCTAssertTrue(app.buttons["Favorites"].exists)
        XCTAssertTrue(app.buttons["Recordings"].firstMatch.exists, "Guide | Recordings stays")
        XCTAssertFalse(app.buttons["Watch live"].exists, "no hero")
        snap(app, "ios-live-now-next")
    }

    /// The chevron, or a long press on the row, opens the channel's day in
    /// the guide grid; Channels comes back to the list.
    func testLiveTVRowOpensTheChannelsDay() throws {
        try XCTSkipUnless(isPhone, "the list is the phone's")
        let app = launch()
        tab(app, "Live TV")
        let chevron = app.buttons["4 \(Names.news): today's guide"]
        XCTAssertTrue(chevron.waitForExistence(timeout: 15 * Wait.scale), "the row's chevron")
        chevron.tap()
        let back = control(app, "day-back")
        XCTAssertTrue(back.waitForExistence(timeout: 10 * Wait.scale), "the day guide")
        XCTAssertTrue(element(app, "Late Headlines").waitForExistence(timeout: 10 * Wait.scale), "the channel's programs")
        XCTAssertFalse(channelRow(app, Names.news).exists, "the list gave way to the grid")
        back.tap()
        let row = channelRow(app, Names.sports)
        XCTAssertTrue(row.waitForExistence(timeout: 10 * Wait.scale), "back on the list")
        row.press(forDuration: 1.0)
        XCTAssertTrue(control(app, "day-back").waitForExistence(timeout: 10 * Wait.scale), "a long press opens the day too")
        XCTAssertTrue(element(app, "Highlights").waitForExistence(timeout: 10 * Wait.scale), "that channel's programs")
        XCTAssertFalse(app.buttons["Close"].exists, "a long press doesn't play")
    }

    /// Favorites by touch: a leading swipe on a row stars or unstars the
    /// channel, and the day grid's channel card keeps its long-press menu.
    func testLiveTVRowFavoriteByTouch() throws {
        try XCTSkipUnless(isPhone, "the list is the phone's")
        let app = launch()
        tab(app, "Live TV")
        let news = channelRow(app, Names.news)
        XCTAssertTrue(news.waitForExistence(timeout: 15 * Wait.scale))
        news.swipeRight()
        XCTAssertTrue(app.buttons["Unfavorite"].waitForExistence(timeout: 5 * Wait.scale),
                      "a favorite channel's swipe unstars it")
        // Swiped back closed, not taken.
        news.swipeLeft()
        let sports = channelRow(app, Names.sports)
        sports.swipeRight()
        XCTAssertTrue(app.buttons["Favorite"].waitForExistence(timeout: 5 * Wait.scale),
                      "another channel's swipe stars it")
        sports.swipeLeft()
        // The day grid's channel card: the long-press menu with the favorite.
        let chevron = app.buttons["4 \(Names.news): today's guide"]
        XCTAssertTrue(chevron.waitForExistence(timeout: 5 * Wait.scale))
        chevron.tap()
        XCTAssertTrue(control(app, "day-back").waitForExistence(timeout: 10 * Wait.scale), "the day guide")
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "4, \(Names.news)")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10 * Wait.scale), "the channel's card in the grid")
        card.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Remove from Favorites"].waitForExistence(timeout: 5 * Wait.scale),
                      "the grid's long-press menu has the favorite")
    }

    /// A tap on a row watches the channel live.
    func testLiveTVRowWatchesLive() throws {
        try XCTSkipUnless(isPhone, "the list is the phone's")
        let app = launch()
        tab(app, "Live TV")
        let row = channelRow(app, Names.news)
        XCTAssertTrue(row.waitForExistence(timeout: 15 * Wait.scale))
        row.tap()
        // No stream in the simulator: the player opens and says so.
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15 * Wait.scale), "the player")
        close.tap()
        XCTAssertTrue(channelRow(app, Names.news).waitForExistence(timeout: 10 * Wait.scale), "back on the list")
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

    /// A source late to answer: what came shows with
    /// "Still searching…" under it, never "No results"; the late results
    /// join on a later answer and the hint goes.
    func testSearchWaitsForASlowSource() {
        let app = launch()
        let search = app.buttons["Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15 * Wait.scale), "the search button")
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10 * Wait.scale), "the search field")
        field.tap()
        field.typeText("slow")
        XCTAssertTrue(app.buttons[Names.film].waitForExistence(timeout: 15 * Wait.scale), "the first answer's result")
        let hint = app.descendants(matching: .any).matching(identifier: "search.stillSearching").firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 5 * Wait.scale), "Still searching… under the results")
        XCTAssertFalse(element(app, "No results").exists, "no No results while it asks again")
        XCTAssertTrue(app.buttons[Names.series].waitForExistence(timeout: 20 * Wait.scale), "the late source's result")
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: hint)
        wait(for: [gone], timeout: 10 * Wait.scale)
        XCTAssertTrue(app.buttons[Names.film].exists, "the first result stays")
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
        openSettings(app)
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

    // MARK: The player

    /// The player's controls with canned values (PhonePlayerControls'
    /// harness): the simulator gets no stream for the real players.
    private func launchPlayer(_ variant: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ReeltineeUITest", "-ReeltineeUITestPlayer", variant]
        app.launch()
        return app
    }

    private func control(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// The element's frame, once it shows.
    private func frame(_ app: XCUIApplication, _ id: String) -> CGRect {
        let e = control(app, id)
        XCTAssertTrue(e.waitForExistence(timeout: 10 * Wait.scale), id)
        return e.frame
    }

    /// The shared spec's order, films and live: close then AirPlay along
    /// the top; back 10, play/pause, forward 30 in the middle (live: channel
    /// down and up either side); then the detail line, the title, the
    /// scrubber, and Subtitles before Settings.
    func testPlayerControlsInSpecOrder() {
        for variant in ["film", "live"] {
            let app = launchPlayer(variant)
            let close = frame(app, "player.close")
            let airplay = frame(app, "player.airplay")
            let back = frame(app, "player.back10")
            let play = frame(app, "player.playPause")
            let forward = frame(app, "player.forward30")
            let detail = frame(app, "player.detail")
            let title = frame(app, "player.title")
            let scrubber = frame(app, "player.scrubber")
            let subtitles = frame(app, "player.subtitles")
            let settings = frame(app, "player.settings")
            XCTAssertLessThan(close.midX, airplay.midX, "\(variant): close left of AirPlay")
            XCTAssertEqual(close.midY, airplay.midY, accuracy: 4, "\(variant): one top row")
            XCTAssertLessThan(close.maxY, play.minY, "\(variant): the top row over the transport")
            XCTAssertLessThan(back.midX, play.midX, "\(variant): back 10 left of play")
            XCTAssertLessThan(play.midX, forward.midX, "\(variant): forward 30 right of play")
            XCTAssertEqual(back.midY, forward.midY, accuracy: 4, "\(variant): one transport row")
            XCTAssertLessThan(play.maxY, detail.minY, "\(variant): the transport over the detail line")
            XCTAssertLessThan(detail.midY, title.midY, "\(variant): the detail line over the title")
            XCTAssertLessThan(title.midY, scrubber.midY, "\(variant): the title over the scrubber")
            XCTAssertLessThan(scrubber.midY, subtitles.midY, "\(variant): the scrubber over the menus")
            XCTAssertLessThan(subtitles.midX, settings.midX, "\(variant): Subtitles, then Settings")
            if variant == "live" {
                let down = frame(app, "player.channelDown")
                let up = frame(app, "player.channelUp")
                XCTAssertLessThan(down.midX, back.midX, "channel down beside the transport")
                XCTAssertLessThan(forward.midX, up.midX, "channel up beside the transport")
                XCTAssertEqual(down.midY, play.midY, accuracy: 4)
                XCTAssertTrue(control(app, "player.livePill").exists, "the LIVE pill")
                XCTAssertTrue(element(app, "next Weather Tonight").exists, "the live line names what's next")
            } else {
                XCTAssertFalse(control(app, "player.channelDown").exists, "a film has no channel buttons")
                XCTAssertFalse(control(app, "player.livePill").exists)
                XCTAssertTrue(element(app, "2012 · Science fiction · 12m").exists, "the film's year, genre and length")
            }
            app.terminate()
        }
    }

    /// Live at the edge: a coral LIVE pill and no Jump to live. Behind:
    /// the pill turns gray with how far behind, and Jump to live shows.
    func testLiveJumpToLiveWhenBehind() {
        let atEdge = launchPlayer("live")
        let pill = control(atEdge, "player.livePill")
        XCTAssertTrue(pill.waitForExistence(timeout: 10 * Wait.scale))
        XCTAssertEqual(pill.label, "Live")
        XCTAssertFalse(control(atEdge, "player.jumpToLive").exists, "no Jump to live at the edge")
        atEdge.terminate()

        let behind = launchPlayer("behind")
        let jump = control(behind, "player.jumpToLive")
        XCTAssertTrue(jump.waitForExistence(timeout: 10 * Wait.scale), "Jump to live when behind")
        XCTAssertEqual(control(behind, "player.livePill").label, "Behind live")
        XCTAssertTrue(element(behind, "−0:42").exists, "how far behind")
        let subtitles = frame(behind, "player.subtitles")
        XCTAssertLessThan(jump.frame.midX, subtitles.midX, "Jump to live on the left of the menus' row")
        behind.terminate()
    }

    /// Settings opens one sheet: Audio and Subtitles each start with
    /// Reeltinee Preferred, then Quality, Save data and Play on.
    func testPlayerSheetListsReeltineePreferredFirst() {
        let app = launchPlayer("film")
        control(app, "player.settings").tap()
        let bar = app.navigationBars["Audio & Subtitles"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10 * Wait.scale), "the sheet")
        // The harness opens the sheet at full height, so both lists show.
        let audioPreferred = frame(app, "sheet.audio.preferred")
        XCTAssertTrue(control(app, "sheet.audio.preferred").label.hasPrefix("Reeltinee Preferred"))
        XCTAssertLessThan(audioPreferred.minY, frame(app, "sheet.audio.1").minY, "Preferred before the audio tracks")
        let subtitlesPreferred = frame(app, "sheet.subtitles.preferred")
        XCTAssertTrue(control(app, "sheet.subtitles.preferred").label.hasPrefix("Reeltinee Preferred"))
        XCTAssertLessThan(frame(app, "sheet.audio.3").minY, subtitlesPreferred.minY, "Audio, then Subtitles")
        XCTAssertLessThan(subtitlesPreferred.minY, frame(app, "sheet.subtitles.off").minY, "Preferred, then Off")
        XCTAssertLessThan(frame(app, "sheet.subtitles.off").minY, frame(app, "sheet.subtitles.4").minY)
        XCTAssertTrue(control(app, "sheet.audio.preferred").isSelected, "Reeltinee Preferred is the pick to start")
        let playOn = control(app, "sheet.playOn")
        for _ in 0..<4 where !(playOn.exists && playOn.isHittable) {
            app.swipeUp()
        }
        let quality = frame(app, "sheet.quality")
        let saveData = frame(app, "sheet.saveData")
        XCTAssertLessThan(quality.minY, saveData.minY, "Quality, then Save data")
        XCTAssertLessThan(saveData.minY, frame(app, "sheet.playOn").minY, "Save data, then Play on")
        app.terminate()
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
            for (i, name) in ["Live TV", "Library"].enumerated() {
                tab(app, name)
                sleep(3)
                snap(app, "\(device)-\(theme)-\(i + 2)-\(name)")
            }
            openSettings(app)
            sleep(2)
            snap(app, "\(device)-\(theme)-4-Settings")
            app.swipeUp()
            sleep(1)
            snap(app, "\(device)-\(theme)-5-settings-lower")
            app.buttons["Done"].firstMatch.tap()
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
    /// REELTINEE_STORE_SHOTS): the drawn catalog of Shared/StoreFixture.swift,
    /// every title and picture made up. Skipped in the normal test runs.
    func testStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["REELTINEE_STORE_SHOTS"] == "1",
                          "only for scripts/store-screenshots.sh")
        let store = ["-ReeltineeUITest", "-ReeltineeStoreShots"]
        if DemoServer.configured {
            try demoStoreScreenshots()
            // The address screen is the same either way: the drawn one below.
            let app = XCUIApplication()
            app.launchArguments = store + ["-ReeltineeUITestNoServer", "-theme", "midCenturyModern"]
            app.launch()
            fillExampleServer(app)
            snap(app, "store-06-your-server")
            app.terminate()
            return
        }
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
        fillExampleServer(app)
        snap(app, "store-06-your-server")
        app.terminate()
    }

    /// "Bring your own server", shown with an example address filled in and
    /// Continue ready, not an empty sign-in form (App Store screenshot
    /// review).
    private func fillExampleServer(_ app: XCUIApplication) {
        let field = app.textFields["Server address"]
        if field.waitForExistence(timeout: 10 * Wait.scale) {
            field.tap()
            field.typeText("reeltinee.example.com")
            // The keyboard off the screenshot: the return key would submit.
            if app.keyboards.buttons["Hide keyboard"].exists { app.keyboards.buttons["Hide keyboard"].tap() }
            else { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() }
        }
        sleep(2)
    }

    /// The App Store set from the demo server's openly licensed titles
    /// (DemoServer): Home, the guide, Library, a title
    /// page, Home in Sunset Matinee; then the app signs out again.
    private func demoStoreScreenshots() throws {
        let app = XCUIApplication()
        for (theme, shots) in [("midCenturyModern", true), ("sunsetMatinee", false)] {
            app.launchArguments = DemoServer.launchArguments + ["-theme", theme]
            app.launch()
            try signInToDemo(app)
            // The screenshots account's Continue watching holds Sintel.
            _ = element(app, "Sintel").waitForExistence(timeout: 30 * Wait.scale)
            sleep(6)
            guard shots else {
                snap(app, "store-05-home-sunset")
                break
            }
            snap(app, "store-01-home")
            tab(app, "Live TV")
            _ = element(app, "Matinee Shorts").waitForExistence(timeout: 30 * Wait.scale)
            sleep(6)
            snap(app, "store-02-guide")
            tab(app, "Library")
            sleep(6)
            snap(app, "store-03-library")
            let info = onScreen(app, app.buttons.matching(identifier: "More info"))
            if info.waitForExistence(timeout: 10 * Wait.scale) {
                info.tap()
                sleep(6)
                snap(app, "store-04-title")
            }
            app.terminate()
        }
        // Leave no session behind on the demo server.
        openSettings(app)
        let signOut = app.buttons["Sign Out"].firstMatch
        for _ in 0..<6 where !(signOut.exists && signOut.isHittable) {
            app.swipeUp()
        }
        signOut.tap()
        let confirm = app.sheets.buttons["Sign Out"]
        if confirm.waitForExistence(timeout: 5 * Wait.scale) {
            confirm.tap()
        }
        _ = DemoServer.pairingCode(in: app, timeout: 15 * Wait.scale)
        app.terminate()
    }

    /// Signed in already, or pairs: reads the code, approves it as the
    /// screenshots account, waits for Home.
    private func signInToDemo(_ app: XCUIApplication) throws {
        if tabButton(app, "Home").waitForExistence(timeout: 10 * Wait.scale) { return }
        let code = try XCTUnwrap(DemoServer.pairingCode(in: app, timeout: 30 * Wait.scale), "the pairing code shows")
        try DemoServer.approve(code)
        XCTAssertTrue(tabButton(app, "Home").waitForExistence(timeout: 60 * Wait.scale), "signed in to the demo server")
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
