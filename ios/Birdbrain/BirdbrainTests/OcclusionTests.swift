import Foundation
import Testing
@testable import Birdbrain

/// "Why this ID" against the web app's own code (`occlusion.json` from scripts/export-ios-model-fixtures.mts):
/// band edges, grid parts, the rebuilt sound, V3.0's whole Coarse map of the sample clip, the drawing and the words.
@Suite(.serialized)
struct OcclusionTests {
    struct Web: Decodable {
        struct Region: Decodable { let frameLo: Int, frameHi: Int, binLo: Int, binHi: Int }
        struct Edge: Decodable { let t0: Int, f0: Int, t1: Int, f1: Int }
        struct Cell: Decodable { let t: Int, f: Int }
        struct Estimate: Decodable { let passes: Int, perPassMs: Double?, text: String }
        let frames: Int, bins: Int
        let bandEdges: [String: [Double]]
        let timeSteps: Int, freqBands: Int
        let regions: [Region]
        let maskedCell: Cell
        let probe: [Int]
        let masked: [Float], maskedRms: Double, untouched: [Float]
        let target: Int, common: String, baseline: Float
        let map: [Float], shares: [Float], veil: [Float]
        let edges: [Edge]
        let explanation: [String]
        let estimates: [Estimate]
    }

    static func web() throws -> Web {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "occlusion", withExtension: "json"))
        return try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
    }

    @Test func gridAndBandsMatchTheWebApp() throws {
        let web = try Self.web()
        for n in [4, 6, 8] { #expect(Occlusion.bandEdges(n) == web.bandEdges[String(n)]) }
        #expect(Occlusion.Grid.allCases.map(\.passes) == [25, 49, 97])
        #expect(Occlusion.Grid.coarse.timeSteps == web.timeSteps && Occlusion.Grid.coarse.freqBands == web.freqBands)

        let s = Occlusion.Spectrum(try BirdNETClassifierTests().sampleWindow())
        #expect(s.frames == web.frames && s.bins == web.bins)
        let edges = Occlusion.bandEdges(web.freqBands)
        var i = 0
        for t in 0..<web.timeSteps {
            for f in 0..<web.freqBands {
                let r = s.region(t: t, timeSteps: web.timeSteps, f: f, edges: edges), w = web.regions[i]
                #expect(r == .init(frameLo: w.frameLo, frameHi: w.frameHi, binLo: w.binLo, binHi: w.binHi), "part \(t),\(f)")
                i += 1
            }
        }
    }

    @Test func silencingAPartRebuildsTheSameSound() throws {
        let web = try Self.web()
        let window = try BirdNETClassifierTests().sampleWindow()
        let s = Occlusion.Spectrum(window)
        let edges = Occlusion.bandEdges(web.freqBands)
        let masked = s.occluded(s.region(t: web.maskedCell.t, timeSteps: web.timeSteps, f: web.maskedCell.f, edges: edges))
        let untouched = s.occluded(.init(frameLo: 0, frameHi: 0, binLo: 0, binHi: 0))
        for (k, i) in web.probe.enumerated() {
            #expect(abs(masked[i] - web.masked[k]) < 1e-6, "masked sample \(i)")
            #expect(abs(untouched[i] - web.untouched[k]) < 1e-6, "untouched sample \(i)")
        }
        let rms = (masked.reduce(0) { $0 + Double($1) * Double($1) } / Double(masked.count)).squareRoot()
        #expect(abs(rms - web.maskedRms) < 1e-6)
        // Away from the two ends, silencing nothing gives the sound back.
        #expect(zip(untouched[1024..<142_000], window[1024..<142_000]).map { abs($0 - $1) }.max()! < 1e-5)
    }

    @Test func coarseMapOfTheSampleMatchesTheWebApp() throws {
        let c = try #require(BirdNETV3Tests.classifier, "run ios/scripts/fetch-models.sh first")
        let web = try Self.web()
        #expect(c.species[web.target].common == web.common)
        var steps: [Int] = []
        let start = Date()
        let r = try #require(try Occlusion.analyse(try BirdNETClassifierTests().sampleWindow(), grid: .coarse,
                                                   confidence: { try c.confidences(for: $0)[web.target] },
                                                   progress: { done, _ in steps.append(done); return true }))
        print("Why this ID, Coarse on the sample: \(String(format: "%.2f", Date().timeIntervalSince(start))) s, biggest drop \(r.maxDrop)")
        #expect(steps == Array(1...25))
        #expect(abs(r.baseline - web.baseline) < 0.001)
        let t0 = Date()
        let s = Occlusion.Spectrum(try BirdNETClassifierTests().sampleWindow())
        for t in 0..<6 { _ = s.occluded(s.region(t: t, timeSteps: 6, f: 0, edges: Occlusion.bandEdges(4))) }
        print("Why this ID: one rebuilt window \(String(format: "%.0f", Date().timeIntervalSince(t0) / 6 * 1000)) ms")
        let worst = zip(r.map, web.map).map { abs($0 - $1) }.max()!
        #expect(worst < 0.002, "largest difference \(worst)")
        // Same biggest part, same outline.
        #expect(r.map.indices.max { r.map[$0] < r.map[$1] } == web.map.indices.max { web.map[$0] < web.map[$1] })
        let shares = Occlusion.shares(r.map)
        #expect(Occlusion.outlineEdges(shares, timeSteps: 6, freqBands: 4) == Occlusion.outlineEdges(web.shares, timeSteps: 6, freqBands: 4))
    }

    @Test func stoppingEndsTheRun() throws {
        var calls = 0
        let r = Occlusion.analyse([Float](repeating: 0, count: 144_000), grid: .coarse,
                                  confidence: { _ in calls += 1; return 0.5 }, progress: { done, _ in done < 3 })
        #expect(r == nil && calls == 3)
    }

    @Test func drawingAndWordsMatchTheWebApp() throws {
        let web = try Self.web()
        let shares = Occlusion.shares(web.map)
        #expect(zip(shares, web.shares).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(zip(shares.map(Occlusion.veilAlpha), web.veil).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(Occlusion.outlineEdges(web.shares, timeSteps: web.timeSteps, freqBands: web.freqBands)
                == web.edges.map { .init(t0: $0.t0, f0: $0.f0, t1: $0.t1, f1: $0.f1) })
        #expect(Occlusion.shares([-0.1, 0]) == [0, 0])

        let r = Occlusion.Result(grid: .coarse, baseline: web.baseline, map: web.map, edges: Occlusion.bandEdges(4))
        let words = Occlusion.explanation(common: web.common, result: r, offsetSec: 75.5)
        // The web app sends people to Settings › Analysis; on the iPhone the switch is under Detection.
        #expect(words == web.explanation.map { $0.replacingOccurrences(of: "Settings › Analysis", with: "Settings › Detection") })
        for e in web.estimates { #expect(Occlusion.estimate(passes: e.passes, perPassMs: e.perPassMs) == e.text) }
        #expect(Occlusion.planNote(.medium, perPassMs: nil) == "Medium detail, 49 model passes.")
        #expect(Occlusion.planNote(.fine, perPassMs: 200) == "Fine detail, 97 model passes, about 20 s.")
        #expect(Occlusion.Grid.medium.label == "Medium (8×6 grid, 49 passes)")
    }
}
