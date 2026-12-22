import Foundation
import Testing
@testable import Birdbrain

/// BirdNET+ V3.0 on the iPhone against the web app's own V3Runner (scripts/export-ios-model-fixtures.mts): the same
/// sample clip and places, through Microsoft's native ONNX Runtime instead of ONNX Runtime Web.
@Suite(.serialized)
struct BirdNETV3Tests {
    /// Its own instance: a classifier is used from one thread at a time.
    static let classifier: BirdNETV3Classifier? = try? BirdNETV3Classifier()

    private func sampleWindow() throws -> [Float] { try BirdNETClassifierTests().sampleWindow() }

    @Test func theModelIsInTheApp() throws {
        let c = try #require(Self.classifier, "run ios/scripts/fetch-models.sh first")
        #expect(c.species.count == BirdNETV3Classifier.classCount)
        #expect(c.species.filter(\.isBird).count == 9_788)
        #expect(c.species.first { $0.scientific == "Acanthis flammea" }?.common == "Redpoll")
    }

    @Test func resamplingMatchesTheWebApp() throws {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "web-v3-resampled", withExtension: "f32"))
        let data = try Data(contentsOf: url)
        let web = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let ours = Resample32k.resample(try sampleWindow())
        #expect(ours.count == 96_000 && web.count == 96_000)
        let worst = zip(ours, web).map { abs($0 - $1) }.max() ?? 1
        let same = zip(ours, web).filter { $0 == $1 }.count
        print("V3.0 resampling: \(same) of \(web.count) samples identical, largest difference \(worst)")
        #expect(worst < 1e-6, "largest difference \(worst)")
    }

    @Test func sampleClipMatchesTheWebApp() throws {
        let c = try #require(Self.classifier)
        let window = try sampleWindow()
        let start = Date()
        let ours = try c.confidences(for: window)
        let seconds = Date().timeIntervalSince(start)
        let web = try Fixture.rows("web-v3-sample-scores").map { Float($0[1])! }
        #expect(ours.count == web.count)

        func top(_ s: [Float], _ n: Int) -> [Int] { Array(s.indices.sorted { s[$0] > s[$1] }.prefix(n)) }
        let diffs = zip(ours, web).map { abs($0 - $1) }
        let worst = diffs.indices.max { diffs[$0] < diffs[$1] }!
        let name = { (i: Int) in c.species[i].common }
        let summary = "top 3 ours \(top(ours, 3).map { "\(name($0))=\(ours[$0])" }), web \(top(web, 3).map { "\(name($0))=\(web[$0])" }); "
            + "largest difference \(diffs[worst]) at \(name(worst)); \(String(format: "%.2f", seconds)) s"
        print("V3.0 sample clip: \(summary)")
        #expect(top(ours, 3) == top(web, 3), "\(summary)")
        // 0.000008 apart at most when this was written (native ONNX Runtime against ONNX Runtime Web).
        #expect(diffs[worst] < 0.001, "\(summary)")
    }

    @Test func locationModelMatchesTheWebApp() throws {
        let c = try #require(Self.classifier)
        for row in try Fixture.rows("web-v3-geo-scores") {
            let (lat, lon, week) = (Double(row[0])!, Double(row[1])!, Int(row[2])!)
            let web = row[3].split(separator: ",").map { Float($0)! }
            let ours = try c.locationConfidences(latitude: lat, longitude: lon, week: week)
            #expect(ours.count == web.count)
            let worst = zip(ours, web).map { abs($0 - $1) }.max() ?? 1
            let inRange = { (s: [Float]) in Set(s.indices.filter { s[$0] >= Detections.locationThreshold }) }
            let changed = inRange(ours).symmetricDifference(inRange(web))
            print("V3.0 location (\(lat), \(lon), week \(week)): ours \(inRange(ours).count) in range, web \(inRange(web).count), "
                + "\(changed.count) differ; largest difference \(worst)")
            // Same model file on both sides: the web fixture keeps 6 significant digits.
            #expect(worst < 0.001, "largest difference \(worst)")
            #expect(changed.isEmpty)
        }
    }

    @Test func soundsAreNeverHeldBackAndUnknownSpeciesAreNotExpected() {
        let geo: [Float] = [0.5, 0.01]
        let order = BirdNETV3Classifier.geoToAudioOrder(geo, geoIndex: [1, -1, -1, 0], soundClass: [false, true, false, false])
        #expect(order == [0.01, 1, 0, 0.5])
    }
}
