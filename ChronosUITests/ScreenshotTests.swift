import XCTest

/// Launches the app on demo data (`-demo`: no server) and captures every main screen. CI uploads the
/// screenshots as an artifact. Also walks the core flows: sign-in form, tabs, an event, a proposal review,
/// quick add, the planner, insights, booking links, sources and settings.
final class ScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func launch(tab: String = "today", signedOut: Bool = false, hebrew: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        if hebrew { app.launchArguments += ["-AppleLanguages", "(he)", "-AppleLocale", "he_IL"] }
        app.launchEnvironment["CHRONOS_TAB"] = tab
        if signedOut { app.launchEnvironment["CHRONOS_SIGNED_OUT"] = "1" }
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
