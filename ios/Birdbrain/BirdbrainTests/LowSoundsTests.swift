import Foundation
import Testing
@testable import Birdbrain

/// "Sounds below your minimum" on Listen (#202), as the web app's `listen.ts`.
struct LowSoundsTests {
    private func d(_ sci: String, _ c: Float, inRange: Bool = true, bird: Bool = true) -> Detection {
        Detection(species: Species(index: 0, scientific: sci, common: sci, isBird: bird, group: nil), confidence: c, inRange: inRange)
    }

    @Test func countAndRows() {
        let ranked = [d("a", 0.9), d("b", 0.5), d("c", 0.3, inRange: false), d("d", 0.2), d("e", 0.05), d("f", 0.4, bird: false)]
        // The line counts in-range birds from 10% up to the minimum: b and d.
        #expect(LowSounds.count(ranked, threshold: 0.6, includeNonBird: false) == 2)
        #expect(LowSounds.count(ranked, threshold: 0.6, includeNonBird: true) == 3)
        // The rows also list the held-back c, never a shown bird or one under 10%.
        let rows = LowSounds.rows(ranked, threshold: 0.6, includeNonBird: false, shown: ["a"])
        #expect(rows.map(\.id) == ["b", "c", "d"])
        #expect(rows.map(\.subtitle) == ["below your minimum", "not expected here (location filter)", "below your minimum"])
        #expect(LowSounds.rows(ranked, threshold: 0.6, includeNonBird: false, shown: ["b"]).map(\.id) == ["c", "d"])
    }

    @Test func wordsAsTheWebApp() throws {
        #expect(LowSounds.toggle(count: 1, open: false) == "1 more sound below your minimum · show")
        #expect(LowSounds.toggle(count: 3, open: false) == "3 more sounds below your minimum · show")
        #expect(LowSounds.toggle(count: 3, open: true) == "Hide sounds below your minimum")
        let web = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../src/ui/views/listen.ts").standardized, encoding: .utf8)
        for s in ["const LOW_FLOOR = 0.1;", "'below your minimum'", "'not expected here (location filter)'",
                  "'Hide sounds below your minimum'", "more sound${low === 1 ? '' : 's'} below your minimum · show"] {
            #expect(web.contains(s), "\(s)")
        }
    }
}
