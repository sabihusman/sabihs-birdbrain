import Foundation
import Testing
@testable import Birdbrain

/// The conditions indicator against the web app's own output (`conditions.json` from scripts/export-ios-fixtures.mts;
/// src/audio/conditions.ts, #26, #185).
struct ConditionsTests {
    struct Web: Decodable {
        struct A: Decodable { let rmsDb: Double, lowFreqRatio: Double, label: String, title: String, advice: String }
        let measured: [String: A]
        let verdicts: [A]
        let meter: [String]
    }

    static func web() throws -> Web {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "conditions", withExtension: "json"))
        return try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
    }

    /// The sample clip's first second, as the web app's fixture made it: as recorded, with a 60 Hz rumble, 40 dB quieter.
    static func blocks() throws -> [String: [Float]] {
        let clip = Array(try BirdNETClassifierTests().sampleWindow().prefix(48_000))
        let windy = clip.enumerated().map { i, v in Float(Double(v) + 0.5 * sin(2 * Double.pi * 60 * Double(i) / 48_000)) }
        return ["clip": clip, "windy": windy, "quiet": clip.map { $0 * 0.01 }]
    }

    @Test func measurementsAndVerdictsMatchTheWebApp() throws {
        let web = try Self.web()
        for (name, block) in try Self.blocks() {
            let w = try #require(web.measured[name])
            let m = Conditions.measure(block)
            #expect(abs(m.rmsDb - w.rmsDb) < 1e-3, "\(name) level \(m.rmsDb) vs \(w.rmsDb)")
            #expect(abs(m.lowFreqRatio - w.lowFreqRatio) < 1e-4, "\(name) low share \(m.lowFreqRatio) vs \(w.lowFreqRatio)")
            let a = Conditions.assess(rmsDb: m.rmsDb, lowFreqRatio: m.lowFreqRatio)
            #expect(a.label.rawValue == w.label && a.title == w.title && a.advice == w.advice, "\(name)")
        }
        for w in web.verdicts {
            let a = Conditions.assess(rmsDb: w.rmsDb, lowFreqRatio: w.lowFreqRatio)
            #expect(a.label.rawValue == w.label && a.title == w.title && a.advice == w.advice, "\(w.rmsDb), \(w.lowFreqRatio)")
        }
    }

    @Test func theMeterGivesOneVerdictPerSecond() throws {
        let b = try Self.blocks()
        let all = b["clip"]! + b["windy"]! + b["quiet"]!
        var meter = Conditions.Meter()
        var seen: [String] = []
        var i = 0, n = 1000
        while i < all.count {
            seen += meter.push(Array(all[i..<min(all.count, i + n)])).map(\.label.rawValue)
            i += n
            n = n == 1000 ? 4096 : 1000
        }
        #expect(seen == (try Self.web()).meter)
        #expect(meter.current?.label == .tooQuiet)
        meter.reset()
        #expect(meter.current == nil)
        #expect(meter.push([Float](repeating: 0.1, count: 47_999)).isEmpty) // Not a full second yet.
    }
}
