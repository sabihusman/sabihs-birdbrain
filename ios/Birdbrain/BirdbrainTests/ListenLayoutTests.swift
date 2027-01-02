import UIKit
import Foundation
import QuartzCore
import Testing
@testable import Birdbrain

/// The Listen layouts and BirdAmp's pure parts, against the web app's rules and words (`access.ts`
/// `effectiveLayout`, `src/ui/birdamp/library.ts`, `lcd.ts`, `windows.ts`; DECISIONS.md #110, #111, #172).
struct ListenLayoutTests {
    @Test func birdAmpIsForApprovedMembersOnly() {
        #expect(ListenLayout.offered(admin: false) == [.tree, .focus])
        #expect(ListenLayout.offered(admin: true) == [.tree, .focus, .birdamp])
        #expect(ListenLayout.effective(.birdamp, admin: false) == .tree)
        #expect(ListenLayout.effective(.birdamp, admin: true) == .birdamp)
        #expect(ListenLayout.effective(.focus, admin: false) == .focus)
        #expect(ListenLayout.focus.buttonText == "Layout: Focus")
    }

    @Test func theChoiceIsKeptAndTheTreeComesFirst() throws {
        let defaults = try #require(UserDefaults(suiteName: "layout-test-\(UUID())"))
        #expect(AppSettings(defaults: defaults).listenLayout == .tree)
        AppSettings(defaults: defaults).listenLayout = .focus
        #expect(AppSettings(defaults: defaults).listenLayout == .focus)
        AppSettings(defaults: defaults).listenLayout = .birdamp
        #expect(AppSettings(defaults: defaults).listenLayout == .birdamp)
        for off in ["dock", "consolidated"] { // switched off: not a choice here (#223)
            defaults.set(off, forKey: "birdbrain.listen.layout")
            #expect(AppSettings(defaults: defaults).listenLayout == .tree)
        }
    }

    @Test func playlistRowsReadAsTheWebApps() {
        let t = Date(timeIntervalSince1970: 1_766_000_000)
        let heard = BirdAmp.heardRows([.init(scientific: "Turdus migratorius", common: "American Robin", best: 0.954, windows: 1, lastHeard: t)])
        #expect(heard == [.init(scientific: "Turdus migratorius", common: "American Robin",
                                detail: "best 95% · Heard once · \(BirdAmp.clockShort(t))", right: "95%")])

        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: t)!
        let today = cal.startOfDay(for: now)
        let saved: [BirdAmp.SavedSighting] = [
            .init(scientific: "A a", common: "Alpha", lastTime: today.addingTimeInterval(3600), peakConfidence: 0.7),
            .init(scientific: "A a", common: "Alpha", lastTime: today.addingTimeInterval(7200), peakConfidence: 0.9),
            .init(scientific: "B b", common: "Beta", lastTime: today.addingTimeInterval(-86_400), peakConfidence: 0.8),
        ]
        let all = BirdAmp.sightingRows(saved, now: now)
        #expect(all.map(\.common) == ["Alpha", "Beta"])
        #expect(all[0].detail.hasPrefix("best 90% · Seen twice · "))
        #expect(all[0].right == "90%")
        #expect(BirdAmp.sightingRows(saved, since: today, now: now).map(\.common) == ["Alpha"])

        let near = BirdAmp.nearRows([("Wren", "W w"), ("Blackbird", "B b")], spotted: ["W w"])
        #expect(near.map(\.common) == ["Blackbird", "Wren"])
        #expect(near[1].right == "✓" && near[1].detail == "✓ spotted" && near[0].right.isEmpty)

        #expect(BirdAmp.filter(near, query: " wre ").map(\.common) == ["Wren"])
        #expect(BirdAmp.filter(near, query: "b b").map(\.common) == ["Blackbird"])
    }

    @Test func lcdAndTotalsSayWhatTheWebAppSays() {
        #expect(BirdAmp.lcdClock(47) == "00:47")
        #expect(BirdAmp.lcdClock(725) == "12:05")
        #expect(BirdAmp.lcdClock(3723.9) == "1:02:03")
        #expect(BirdAmp.totalText(.heard, rows: 2, detections: 5) == "2 birds · 5 det")
        #expect(BirdAmp.totalText(.today, rows: 1) == "1 bird today")
        #expect(BirdAmp.totalText(.near, rows: 1) == "1 species")
        #expect(BirdAmp.marquee(common: "Lesser Redpoll", scientific: "Acanthis flammea", best: 0.95)
            == "*** Lesser Redpoll — Acanthis flammea — 95% — Very likely ***")
        // Judged on the percentage shown: 89.6% shows as 90%, so it reads "Very likely".
        #expect(BirdAmp.confidenceWords(0.896) == "Very likely")
        #expect(BirdAmp.confidenceWords(0.7) == "Likely")
        #expect(BirdAmp.confidenceWords(0.69) == "Possible")
        #expect(BirdAmp.emptyText(.heard) == "No birds yet this session. Repeats within 30 s count once.")
    }

    @Test func windowsMoveShadeCloseAndSurviveBadData() throws {
        var w = BirdAmp.Windows.standard
        #expect(w.order == [.player, .confidence, .library])
        w = w.moved(.library, by: -1)
        #expect(w.order == [.player, .library, .confidence])
        #expect(w.moved(.player, by: -1).order == w.order) // already at the top
        w = w.setting(.player, .min).toggled(.confidence)
        #expect(w[.player] == .min && w[.confidence] == .closed && w.hidden == [.confidence])
        #expect(w.toggled(.confidence)[.confidence] == .open)

        let defaults = try #require(UserDefaults(suiteName: "birdamp-test-\(UUID())"))
        w.save(defaults)
        #expect(BirdAmp.Windows.load(defaults) == w)

        #expect(BirdAmp.Windows.parse(Data("not json".utf8)) == .standard)
        let bad = #"{"order":["player","player","library"],"state":{"library":"min","player":"huge"}}"#
        let parsed = BirdAmp.Windows.parse(Data(bad.utf8))
        #expect(parsed.order == BirdAmp.Windows.standard.order)
        #expect(parsed[.library] == .min && parsed[.player] == .open)
    }

    /// ⇅ Flip (#174): the web app's words; the bubble goes when the screen turns and never shows while turned.
    @MainActor @Test func flipWordsAndBubble() {
        #expect(Flip.labels(false) == ("⇅ Flip", "Turn the screen upside down, for pointing the phone at a bird"))
        #expect(Flip.labels(true) == ("⇅ Flipped", "Turn the screen back"))
        #expect(Flip.hintText == "Pointing the bottom at a bird? Tap ⇅ Flip to turn the screen.")
        let flip = Flip()
        flip.showHint()
        #expect(flip.hintShowing)
        flip.toggle()
        #expect(flip.on && !flip.hintShowing)
        flip.showHint()
        #expect(!flip.hintShowing)
        flip.set(false)
        #expect(!flip.on)
    }

    /// While listening an iPhone stays in portrait; otherwise it turns with the phone, and an iPad always does (#215).
    @MainActor @Test func portraitOnlyWhileListening() {
        #expect(PortraitLock.orientations(locked: true, phone: true) == .portrait)
        #expect(PortraitLock.orientations(locked: false, phone: true) == .allButUpsideDown)
        #expect(PortraitLock.orientations(locked: true, phone: false) == .all)
    }

    /// The turn has weight: a spring that overshoots a little (under-damped, not bouncy) and settles in about a second.
    @Test func flipTurnIsAWeightedSpring() {
        #expect(Flip.Motion.dampingRatio > 0.65 && Flip.Motion.dampingRatio < 0.9)
        let settle = CASpringAnimation()
        settle.mass = Flip.Motion.mass; settle.stiffness = Flip.Motion.stiffness; settle.damping = Flip.Motion.damping
        #expect(settle.settlingDuration > 0.7 && settle.settlingDuration < 1.6)
        #expect(Flip.Motion.dip > 0.85 && Flip.Motion.dip < 1)
    }

    /// Ask's sheet holds the picture upright while it is open (iOS cannot turn the sheet or the keyboard).
    @MainActor @Test func aSheetHoldsTheScreenUpright() {
        let flip = Flip()
        flip.set(true)
        #expect(flip.turned)
        flip.holdUpright(true)
        #expect(flip.on && !flip.turned)
        flip.holdUpright(false)
        #expect(flip.turned)
        flip.holdUpright(true)
        flip.set(false) // listening stopped with the sheet open
        flip.holdUpright(false)
        #expect(!flip.on && !flip.turned)
    }

    /// Settings (#177): the web app's defaults and slider steps.
    @Test func settingsDefaultsAndSteps() throws {
        let defaults = try #require(UserDefaults(suiteName: "settings-test-\(UUID())"))
        let s = AppSettings(defaults: defaults)
        #expect(s.threshold == 0.6 && s.overlapSeconds == 1.5)
        #expect(s.lowCut && s.autoSaveClips && !s.includeNonBird)
        s.threshold = 0.99
        s.overlapSeconds = 1.3
        let again = AppSettings(defaults: defaults)
        #expect(again.threshold == 0.95 && again.overlapSeconds == 1.5)
        #expect(AppSettings.clampThreshold(0.01) == 0.05 && AppSettings.clampThreshold(0.62) == 0.6)
    }

    /// The welcome (#176): only a first visit sees it, with the web app's words.
    @Test func welcomeOnlyOnAFirstVisit() {
        #expect(Welcome.shouldShow(done: false, signedIn: false, hasSaved: false))
        #expect(!Welcome.shouldShow(done: true, signedIn: false, hasSaved: false))
        #expect(!Welcome.shouldShow(done: false, signedIn: true, hasSaved: false))
        #expect(!Welcome.shouldShow(done: false, signedIn: false, hasSaved: true)) // used the app before the welcome
        #expect(Welcome.title == "Who’s singing out there?")
        #expect(Welcome.start == "Start identifying" && Welcome.features.count == 3)
        #expect(Welcome.features.allSatisfy { !$0.rest.contains("MB") }) // nothing to download on the iPhone
    }

    @MainActor @Test func pauseKeepsTheSessionClock() throws {
        let model = ListenModel(store: try SightingStore.inMemory())
        #expect(model.elapsed(at: .now) == 0)
        model.pause() // not listening: nothing to pause
        #expect(model.state == .idle)
        #expect(!model.focusIntroDone())
    }
}

extension ServerTests {
/// BirdAmp is the admin's alone (#249): a member is offered the other two.
@MainActor
struct BirdAmpAccessTests {
    @Test(arguments: [("member", false), ("admin", true)])
    func onlyTheAdmin(role: String, allowed: Bool) async throws {
        _ = FakeServer.installed
        #expect(!ListenLayout.birdAmpAccess(Account(loadFromKeychain: false)))
        FakeServer.replies = ["/v1/auth/login": (200, #"{"token":"t","expiresAt":null,"user":{"id":"u","email":"a@b.c","name":"Sam","status":"approved","role":"\#(role)"}}"#)]
        let a = Account(loadFromKeychain: false)
        _ = try await a.signIn(email: "a@b.c", password: "pw-123456")
        #expect(ListenLayout.birdAmpAccess(a) == allowed)
    }
}
}
