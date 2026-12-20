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
}
