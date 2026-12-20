import Foundation
import Testing
@testable import Birdbrain

/// The web app's colours (src/species/colors.ts), exported by scripts/export-ios-fixtures.mts.
struct SpeciesColorTests {
    @Test func everyNameMatchesTheWebApp() throws {
        let rows = try Fixture.rows("species-colors")
        #expect(rows.count > 12_000) // V2.4's and V3.0's lists together

        var mismatches: [String] = []
        for row in rows {
            let name = String(row[0])
            let color = SpeciesColor(scientificName: name)
            let hash = SpeciesColor.hash(name)
            let expected = (UInt32(row[1])!, Double(row[2])!, Int(row[3])!, Int(row[4])!, Int(row[5])!)
            if hash != expected.0 || color.hue != expected.1
                || color.red != expected.2 || color.green != expected.3 || color.blue != expected.4 {
                mismatches.append("\(name): web \(row[1...].joined(separator: " ")), "
                    + "swift \(hash) \(color.hue) \(color.red) \(color.green) \(color.blue)")
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) of \(rows.count) differ, first: \(mismatches.prefix(5))")
    }

    @Test func knownExamples() {
        // Redpoll, the bird in the web app's sample clip.
        let redpoll = SpeciesColor(scientificName: "Acanthis flammea")
        #expect(SpeciesColor.hash("Acanthis flammea") == 3_304_936_771)
        #expect((redpoll.red, redpoll.green, redpoll.blue) == (164, 113, 210))
        #expect(SpeciesColor.hash("") == 0x811c_9dc5)
    }

    @Test func greyStaysNeutral() {
        let (r, g, b) = SpeciesColor.oklchToRGB(lightness: 0.5, chroma: 0, hueDegrees: 0)
        #expect(abs(r - g) <= 1 && abs(g - b) <= 1)
    }
}
