import AVFoundation
import Foundation
import Testing
@testable import Birdbrain

/// The live visuals' maths against the web app's own (viz.json from export-ios-model-fixtures.mts; DECISIONS.md #164).
struct VizTests {
    private struct Expected: Decodable {
        struct Column: Decodable { let offset: Int; let db: [Double] }
        struct RangeStep: Decodable { let input: Double; let top: Double; let index: Int }
        struct GainStep: Decodable { let input: Double; let peak: Double; let gain: Double }
        let maxBin: Int
        let inferno: [Int]
        let columns: [Column]
        let rangeSteps: [RangeStep]
        let gainSteps: [GainStep]
    }

    private func expected() throws -> Expected {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "viz", withExtension: "json"))
        return try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
    }

    @Test func colourMapAndRangeAsTheWebApp() throws {
        let e = try expected()
        #expect(VizMath.maxBin == e.maxBin)
        #expect(VizMath.inferno.map(Int.init) == e.inferno)
        var range = VizMath.AdaptiveDbRange()
        for s in e.rangeSteps {
            #expect(abs(range.update(s.input) - s.top) < 1e-9 && range.index(-50) == s.index, "\(s.input)")
        }
        var follower = VizMath.PeakFollower(release: 0.92)
        for s in e.gainSteps {
            #expect(abs(follower.update(s.input) - s.peak) < 1e-12)
            #expect(VizMath.gain(forPeak: follower.value) == s.gain, "\(s.input)")
        }
    }

    @Test func spectrogramColumnsAsTheWebApp() throws {
        let e = try expected()
        let window = try BirdNETClassifierTests().sampleWindow()
        let spectrum = VizMath.Spectrum()
        for c in e.columns {
            let ours = VizMath.columnDb(mags: spectrum.magnitudes(window[c.offset..<(c.offset + VizMath.fftSize)]), rows: 256)
            let worst = zip(ours, c.db).map { abs(Double($0) - $1) }.max() ?? 99
            #expect(worst < 0.01, "column at \(c.offset): largest difference \(worst) dB")
        }
    }
}
