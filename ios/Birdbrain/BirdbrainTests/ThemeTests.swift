import Foundation
import SwiftUI
import Testing
@testable import Birdbrain

/// The eclipse switch against the web app's own eclipseLook and eclipseEase (eclipse.json, export-ios-fixtures.mts),
/// and the theme rule (#145, #156).
struct ThemeTests {
    private struct Expected: Decodable {
        struct Look: Decodable {
            let p, d, lo, t, tc, rays, occ, ox, oy, mg, gm, gs, veil: Double
            let body, ray: String
        }
        let looks: [Look]
        let ease: [[Double]]
    }

    private func rgb(_ c: [Int]) -> String { "rgb(\(c[0]), \(c[1]), \(c[2]))" }

    @Test func eclipseMatchesTheWebApp() throws {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "eclipse", withExtension: "json"))
        let e = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
        #expect(e.looks.count == 101)
        for w in e.looks {
            let L = EclipseLook(w.p)
            for (ours, web, name) in [(L.d, w.d, "d"), (L.lo, w.lo, "lo"), (L.t, w.t, "t"), (L.tc, w.tc, "tc"), (L.rays, w.rays, "rays"),
                                      (L.occ, w.occ, "occ"), (L.ox, w.ox, "ox"), (L.oy, w.oy, "oy"), (L.mg, w.mg, "mg"), (L.gm, w.gm, "gm"),
                                      (L.gs, w.gs, "gs"), (L.veil, w.veil, "veil")] {
                #expect(abs(ours - web) < 1e-12, "\(name) at p = \(w.p): \(ours) vs \(web)")
            }
            #expect(rgb(L.body) == w.body && rgb(L.ray) == w.ray, "colours at p = \(w.p)")
        }
        for pair in e.ease {
            #expect(abs(EclipseLook.ease(pair[0]) - pair[1]) < 1e-12)
        }
    }

    @Test func totalityIsWhereTheThemeIsSwappedUnseen() {
        #expect(EclipseLook(0.5).veil == 1 && EclipseLook(0).veil == 0 && EclipseLook(1).veil == 0)
    }

    @Test func theStoredChoiceWinsElseThePhone() {
        #expect(ThemeChoice.resolve(stored: "", system: .light) == .light)
        #expect(ThemeChoice.resolve(stored: "", system: .dark) == .dark)
        #expect(ThemeChoice.resolve(stored: "dark", system: .light) == .dark)
        #expect(ThemeChoice.resolve(stored: "light", system: .dark) == .light)
    }

    @MainActor @Test func aTapGlidesAndSwapsAtHalfWay() async throws {
        let eclipse = Eclipse(dark: false)
        var chosen: Bool?
        eclipse.onChoose = { chosen = $0 }
        eclipse.toggle(reduceMotion: false)
        #expect(chosen == true && eclipse.target == 1)
        // Wall-clock checks fail when other tests keep the main thread busy: wait for the glide to start, then check
        // that dark shows from halfway and not before, at every step until it ends.
        var sawBefore = false, sawAfter = false
        for _ in 0..<400 where eclipse.p < 1 {
            try await Task.sleep(for: .milliseconds(10))
            if eclipse.p > 0 && eclipse.p < 1 {
                #expect(eclipse.showsDark == (eclipse.p >= 0.5), "p \(eclipse.p)")
                if eclipse.p < 0.5 { sawBefore = true } else { sawAfter = true }
            }
        }
        #expect(sawBefore && sawAfter) // it glided, not jumped
        #expect(eclipse.p == 1 && eclipse.showsDark)
        eclipse.toggle(reduceMotion: true) // reduced motion: an instant switch
        #expect(eclipse.p == 0 && !eclipse.showsDark)
    }
}
