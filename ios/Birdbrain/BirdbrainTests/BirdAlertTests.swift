import Foundation
import Testing
@testable import Birdbrain

/// The web app's NewBirdTracker (src/app/bird-alert.ts, tests/bird-alert.test.ts) and the alert settings (#153).
struct BirdAlertTests {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func onceWhileSingingAgainAfterTheGap() {
        var tracker = NewBirdTracker()
        #expect(tracker.check(["robin"], at: t) == ["robin"])
        #expect(tracker.check(["robin"], at: t + 1.5).isEmpty)
        #expect(tracker.check(["robin"], at: t + 30).isEmpty) // still within 30 s of the last time heard
        #expect(tracker.check(["robin"], at: t + 60.5) == ["robin"]) // 30.5 s without it
    }

    @Test func severalBirdsInOneWindow() {
        var tracker = NewBirdTracker()
        #expect(tracker.check(["robin", "wren", "robin"], at: t) == ["robin", "wren"])
        #expect(tracker.check(["wren", "tit"], at: t + 1.5) == ["tit"])
    }

    @Test func aNewSessionStartsOver() {
        var tracker = NewBirdTracker()
        _ = tracker.check(["robin"], at: t)
        tracker.reset()
        #expect(tracker.check(["robin"], at: t + 1) == ["robin"])
    }

    @Test func settingsDefaultOnAndAreRemembered() throws {
        let defaults = try #require(UserDefaults(suiteName: "BirdAlertTests"))
        defaults.removePersistentDomain(forName: "BirdAlertTests")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.vibrateOnBird && settings.soundOnBird)
        settings.vibrateOnBird = false
        settings.soundOnBird = false
        let again = AppSettings(defaults: defaults)
        #expect(!again.vibrateOnBird && !again.soundOnBird)
        defaults.removePersistentDomain(forName: "BirdAlertTests")
    }

    @Test func theChimeIsShortAndQuiet() {
        let samples = BirdAlerter.chimeSamples()
        #expect(abs(Double(samples.count) / 44_100 - 0.18) < 0.001)
        #expect((samples.map(abs).max() ?? 1) <= 0.25)
        #expect(abs(samples.first ?? 1) < 0.001 && abs(samples.last ?? 1) < 0.02) // soft edges, no click
    }
}
