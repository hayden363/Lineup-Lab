import XCTest

/// Drives the real app and attaches full-resolution screenshots for the App Store listing
/// (run: xcodebuild test ... -only-testing:LineupLabUITests; export with xcresulttool).
final class ScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testSignedOutScreens() {
        let app = XCUIApplication()
        app.launch()
        // the welcome screen (signed out)
        let play = app.buttons["Play today's drive"]
        XCTAssertTrue(play.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Set the lineup that wins."].exists)
        sleep(2)
        shot(app, "01-welcome")
        // the sign-in choices are one tap away
        app.buttons["Sign in or create an account"].tap()
        XCTAssertTrue(app.buttons["Continue with Google"].waitForExistence(timeout: 10))
        shot(app, "01b-sign-in")
        app.buttons["Close"].tap()
        // the Daily Drive, as a guest: a first-time player gets How to play, then "Kick off"
        play.tap()
        let kickoff = app.webViews.buttons.matching(NSPredicate(format: "label ==[c] %@", "kick off")).firstMatch
        if !kickoff.waitForExistence(timeout: 40) {       // a site that doesn't know ?kick=1 yet still shows its own PLAY
            app.webViews.buttons["Play today's drive"].tap()
            XCTAssertTrue(kickoff.waitForExistence(timeout: 30))
        }
        sleep(2)
        shot(app, "02-drive-intro")
        kickoff.tap()
        sleep(14)                                  // the kickoff, the return, the snap count, then the play clock
        shot(app, "03-drive-play")
    }
}
