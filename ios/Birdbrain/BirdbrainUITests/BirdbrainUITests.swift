import Foundation
import Testing
import XCTest
import XCUIAutomation

/// Screenshots of the main screens in both themes (DECISIONS.md #156), to compare with the web app's
/// docs/screenshots. Run with TEST_RUNNER_SCREENSHOT_DIR=/some/folder to also get the PNG files.
@MainActor
struct BirdbrainUITests {
    private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    /// Listen at larger text sizes (the header must keep the status word whole; #162).
    @Test(arguments: ["UICTContentSizeCategoryXL", "UICTContentSizeCategoryAccessibilityM"])
    func listenAtLargeText(size: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-birdbrain.theme", "dark", "-UIPreferredContentSizeCategoryName", size]
        app.launch()
        #expect(app.staticTexts["Ready"].firstMatch.waitForExistence(timeout: 10))
        shoot("listen-\(size)")
        app.terminate()
    }

    @Test(arguments: ["light", "dark"])
    func mainScreens(theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-birdbrain.theme", theme]
        app.launch()
        #expect(app.staticTexts["Sabih’s Birdbrain"].waitForExistence(timeout: 10))
        #expect(app.buttons["Start listening"].exists)
        shoot("listen-\(theme)")
        for tab in ["Recordings", "Sightings", "Map", "Settings"] {
            app.tabBars.buttons[tab].tap()
            shoot("\(tab.lowercased())-\(theme)")
        }
        // Settings is open: the way in to an account.
        app.buttons["Sign in or create an account"].firstMatch.tap()
        #expect(app.buttons["Forgot your password?"].waitForExistence(timeout: 5))
        shoot("signin-\(theme)")
        app.buttons["Close"].tap()
        app.tabBars.buttons["Listen"].tap()
        // Half-way through the eclipse: the veil and the corona.
        app.buttons["Dark mode"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.85)
        shoot("eclipse-\(theme)")
        app.terminate()
    }

    /// "3 birds not usual here · Show" opens its list, with a tall photo further down the page (#241).
    @Test func showOpensTheBirdsNotUsualHere() {
        let app = XCUIApplication()
        app.launchArguments = ["-birdbrain.debugHeld", "YES", "-birdbrain.listen.layout", "tree"]
        app.launch()
        defer { app.terminate() }
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'not usual here'")).firstMatch
        #expect(row.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 5) // the photo arrives
        app.swipeUp(velocity: .slow)
        Thread.sleep(forTimeInterval: 1)
        // Clear of the Start bar, or the tap would land there.
        guard row.frame.maxY < app.buttons["Start listening"].frame.minY - 20 else { Issue.record("the page did not scroll"); return }
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        #expect(app.staticTexts["These matched the sound, but they are not expected here this week."].waitForExistence(timeout: 3))
    }

    /// Tipping the phone over to point its bottom at a bird passes it through sideways: while listening the screen
    /// must stay in portrait, with and without ⇅ Flip, and turn freely again after Stop (#215).
    @Test func staysInPortraitWhileListening() {
        let phone = XCUIDevice.shared
        phone.orientation = .portrait
        defer { phone.orientation = .portrait }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../public/samples/birdnet-sample.wav").standardized.path
        let app = XCUIApplication()
        app.launchArguments = ["-birdbrain.fakeMic", sample, "-birdbrain.welcome.v1", "YES", "-birdbrain.listen.layout", "focus"]
        app.launch()
        let window = app.windows.firstMatch
        func isPortrait(_ want: Bool, after turn: UIDeviceOrientation) -> Bool {
            phone.orientation = turn
            Thread.sleep(forTimeInterval: 1.5)
            return (window.frame.height > window.frame.width) == want
        }
        #expect(app.buttons["Start listening"].firstMatch.waitForExistence(timeout: 10))

        // Not listening: the app turns with the phone. Start while it is sideways brings it back upright.
        #expect(isPortrait(false, after: .landscapeLeft))
        // Through the widget's link, not a tap: XCTest works out wrong positions for touches while the phone is sideways.
        app.open(URL(string: "birdbrain://listen")!)
        let flip = app.buttons["Turn the screen upside down, for pointing the phone at a bird"].firstMatch
        #expect(flip.waitForExistence(timeout: 30))
        #expect(isPortrait(true, after: .landscapeLeft))
        #expect(isPortrait(true, after: .portrait))

        // Tipped over, one way and the other, flipped and not.
        for flipped in [false, true] {
            if flipped { flip.tap() }
            for side in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
                #expect(isPortrait(true, after: side), "flipped \(flipped)")
                #expect(isPortrait(true, after: .portraitUpsideDown), "flipped \(flipped)")
            }
            shoot("listening-tipped-\(flipped ? "flipped" : "upright")")
        }

        // Stopped: free to turn again.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Stop'")).firstMatch.tap()
        #expect(isPortrait(true, after: .portrait))
        #expect(isPortrait(false, after: .landscapeRight))
        app.terminate()
    }
}
