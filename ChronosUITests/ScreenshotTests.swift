import XCTest

/// Launches the app with `-demo` (never a real server) and captures every main screen. CI uploads the
/// screenshots as an artifact. Walks the core flows: welcome, sign-in form, tabs, an event, a proposal review,
/// quick add, the planner, insights, booking links, sources and settings; "Use on this iPhone" end to end
/// (create, persist across launches, delete all data); and the App Store set (`appstore-*`, 6.9" simulator).
final class ScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func launch(tab: String = "today", signedOut: Bool = false, hebrew: Bool = false, mode: String = "sample",
                        reset: Bool = false, seed: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        if hebrew { app.launchArguments += ["-AppleLanguages", "(he)", "-AppleLocale", "he_IL"] } else {
            app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        }
        app.launchEnvironment["CHRONOS_TAB"] = tab
        app.launchEnvironment["CHRONOS_MODE"] = mode
        if signedOut { app.launchEnvironment["CHRONOS_SIGNED_OUT"] = "1" }
        if reset { app.launchEnvironment["CHRONOS_RESET"] = "1" }
        if seed { app.launchEnvironment["CHRONOS_SEED_LOCAL"] = "1" }
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func test01_SignIn() {
        let app = launch(signedOut: true)
        XCTAssertTrue(app.buttons["welcome.local"].waitForExistence(timeout: 15), "welcome")
        shot(app, "00-welcome")
        app.buttons["welcome.signin"].tap()
        let user = app.textFields["login.username"]
        XCTAssertTrue(user.waitForExistence(timeout: 15), "sign-in form")
        shot(app, "01-sign-in")
        user.tap(); user.typeText("owner")
        let pass = app.secureTextFields["login.password"]
        pass.tap(); pass.typeText("demo-password")
        app.buttons["login.submit"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "signed in")
        sleep(2)
        shot(app, "02-today-after-sign-in")
    }

    func test02_Tabs() {
        for (i, tab) in ["today", "calendar", "inbox", "plan", "more"].enumerated() {
            let app = launch(tab: tab)
            _ = app.tabBars.firstMatch.waitForExistence(timeout: 15)
            sleep(3)
            shot(app, "1\(i)-\(tab)")
            app.terminate()
        }
    }

    func test03_CalendarModes() {
        let app = launch(tab: "calendar")
        let mode = app.segmentedControls["calendar.mode"]
        guard mode.waitForExistence(timeout: 15) else { return XCTFail("calendar") }
        for (i, b) in mode.buttons.allElementsBoundByIndex.enumerated() {
            b.tap(); sleep(2)
            shot(app, "2\(i)-calendar-mode")
        }
    }

    func test04_EventAndProposal() {
        let app = launch(tab: "today")
        let review = app.staticTexts["Design review"].firstMatch
        if review.waitForExistence(timeout: 15) {
            review.tap(); sleep(2)
            shot(app, "30-event-detail")
            if app.buttons["event.edit"].waitForExistence(timeout: 5) {
                app.buttons["event.edit"].tap(); sleep(2)
                shot(app, "31-event-editor")
            }
        }
        let app2 = launch(tab: "inbox")
        let item = app2.buttons["inbox.item"].firstMatch
        if item.waitForExistence(timeout: 15) {
            item.tap(); sleep(2)
            shot(app2, "32-proposal-review")
        }
    }

    func test05_QuickAdd() {
        let app = launch(tab: "today")
        let add = app.buttons["today.add"]
        guard add.waitForExistence(timeout: 15) else { return XCTFail("add button") }
        add.tap()
        let field = app.textFields["quickadd.text"]
        if field.waitForExistence(timeout: 5) {
            field.typeText("Coffee with Dana tomorrow 10am")
            app.buttons["quickadd.go"].tap()
            _ = app.buttons["quickadd.add"].waitForExistence(timeout: 5)
            sleep(1)
            shot(app, "40-quick-add")
        }
    }

    func test06_MoreScreens() {
        for (i, id) in ["more.insights", "more.booking", "more.sources", "more.settings"].enumerated() {
            let app = launch(tab: "more")
            let b = app.buttons[id].firstMatch
            if b.waitForExistence(timeout: 15) {
                b.tap(); sleep(3)
                shot(app, "5\(i)-\(id)")
            }
            app.terminate()
        }
    }

    func test07_Hebrew() {
        let app = launch(tab: "today", hebrew: true)
        _ = app.tabBars.firstMatch.waitForExistence(timeout: 15)
        sleep(3)
        shot(app, "60-today-hebrew")
        app.terminate()
        let cal = launch(tab: "calendar", hebrew: true)
        _ = cal.tabBars.firstMatch.waitForExistence(timeout: 15)
        sleep(3)
        shot(cal, "61-calendar-hebrew")
    }
}

extension ScreenshotTests {
    /// "Use on this iPhone": no account; add an event with quick add; it survives a relaunch; delete all data
    /// returns to the welcome screen with an empty calendar.
    func test08_LocalMode() {
        let app = launch(signedOut: true, mode: "local", reset: true)
        let local = app.buttons["welcome.local"]
        XCTAssertTrue(local.waitForExistence(timeout: 15), "welcome")
        local.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "in the app without an account")
        XCTAssertFalse(app.tabBars.buttons["Inbox"].exists, "server-only tabs are hidden on this iPhone")
        XCTAssertFalse(app.tabBars.buttons["Plan"].exists)

        app.buttons["today.add"].tap()
        let field = app.textFields["quickadd.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Dentist tomorrow 10:00")
        app.buttons["quickadd.go"].tap()
        XCTAssertTrue(app.buttons["quickadd.add"].waitForExistence(timeout: 5), "parsed on the device")
        app.buttons["quickadd.add"].tap()
        XCTAssertTrue(app.staticTexts["Dentist"].firstMatch.waitForExistence(timeout: 5), "event shows on Today")
        shot(app, "70-local-today")
        app.terminate()

        let again = launch(tab: "more", mode: "local")
        XCTAssertTrue(again.tabBars.firstMatch.waitForExistence(timeout: 15))
        again.tabBars.buttons["Today"].tap()
        XCTAssertTrue(again.staticTexts["Dentist"].firstMatch.waitForExistence(timeout: 5), "kept across launches")
        again.tabBars.buttons["More"].tap()
        let erase = again.buttons["more.erase"]
        XCTAssertTrue(erase.waitForExistence(timeout: 5))
        shot(again, "71-local-more")
        erase.tap()
        let confirm = again.buttons["Delete all data"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(again.buttons["welcome.local"].waitForExistence(timeout: 5), "back to welcome")
        again.buttons["welcome.local"].tap()
        XCTAssertTrue(again.tabBars.firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(again.staticTexts["Dentist"].exists, "data was deleted")
    }

    /// The App Store set: run on the 6.9" simulator (iPhone Pro Max) in CI. Local calendar filled with a sample week.
    func test09_AppStoreScreenshots() {
        let today = launch(mode: "local", reset: true, seed: true)
        _ = today.tabBars.firstMatch.waitForExistence(timeout: 15)
        sleep(3)
        shot(today, "appstore-01-today")
        today.terminate()

        let cal = launch(tab: "calendar", mode: "local", seed: true)
        let mode = cal.segmentedControls["calendar.mode"]
        if mode.waitForExistence(timeout: 15) {
            let buttons = mode.buttons.allElementsBoundByIndex
            if buttons.count > 1 { buttons[1].tap(); sleep(2); shot(cal, "appstore-02-week") }
            if buttons.count > 2 { buttons[2].tap(); sleep(2); shot(cal, "appstore-03-month") }
        }
        cal.terminate()

        let qa = launch(mode: "local", seed: true)
        if qa.buttons["today.add"].waitForExistence(timeout: 15) {
            qa.buttons["today.add"].tap()
            let field = qa.textFields["quickadd.text"]
            if field.waitForExistence(timeout: 5) {
                field.typeText("Yoga every Sunday 8am for 45 min")
                qa.buttons["quickadd.go"].tap()
                _ = qa.buttons["quickadd.add"].waitForExistence(timeout: 5)
                sleep(1)
                shot(qa, "appstore-04-quick-add")
            }
        }
        qa.terminate()

        let detail = launch(mode: "local", seed: true)
        let dentist = detail.staticTexts["Design review"].firstMatch
        if dentist.waitForExistence(timeout: 15) { dentist.tap(); sleep(2); shot(detail, "appstore-05-event") }
        detail.terminate()

        let he = launch(hebrew: true, mode: "local", seed: true)
        _ = he.tabBars.firstMatch.waitForExistence(timeout: 15)
        sleep(3)
        shot(he, "appstore-06-today-hebrew")
        he.terminate()

        let inbox = launch(tab: "inbox", mode: "sample")
        let item = inbox.buttons["inbox.item"].firstMatch
        if item.waitForExistence(timeout: 15) { item.tap(); sleep(2); shot(inbox, "appstore-07-sample-proposal") }
        inbox.terminate()

        let welcome = launch(signedOut: true)
        if welcome.buttons["welcome.local"].waitForExistence(timeout: 15) { sleep(1); shot(welcome, "appstore-08-welcome") }
    }
}
