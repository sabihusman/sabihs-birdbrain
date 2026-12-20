import AVFoundation
import Foundation
import Testing
@testable import Birdbrain

/// BirdNET V2.4 on the iPhone against the web app's own scores (scripts/export-ios-model-fixtures.mts):
/// the same sample clip and the same places, through the official TFLite models instead of TF.js.
@Suite(.serialized)
struct BirdNETClassifierTests {
    /// Loaded once: compiling the two models takes a moment.
    static let classifier: BirdNETClassifier? = try? BirdNETClassifier()

    private func sampleWindow() throws -> [Float] {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "birdnet-sample", withExtension: "wav"))
        let file = try AVAudioFile(forReading: url)
        #expect(file.processingFormat.sampleRate == 48_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        return Array(samples.prefix(BirdNETAudio.windowSamples))
    }

    @Test func theModelsAreInTheApp() throws {
        let c = try #require(Self.classifier, "run ios/scripts/fetch-models.sh first")
        #expect(c.species.count == BirdNETClassifier.classCount)
        #expect(c.species[6].scientific == "Acanthis cabaret")
        #expect(c.species[6].common == "Lesser Redpoll")
    }

    @Test func sampleClipMatchesTheWebApp() throws {
        let c = try #require(Self.classifier)
        let window = try sampleWindow()
        #expect(window.count == BirdNETAudio.windowSamples)

        let start = Date()
        let ours = try c.confidences(for: window)
        let seconds = Date().timeIntervalSince(start)
        let web = try Fixture.rows("web-sample-scores").map { Float($0[1])! }
        #expect(ours.count == web.count)

        func top(_ s: [Float], _ n: Int) -> [Int] { Array(s.indices.sorted { s[$0] > s[$1] }.prefix(n)) }
        let diffs = zip(ours, web).map { abs($0 - $1) }
        let worst = diffs.indices.max { diffs[$0] < diffs[$1] }!
        let summary = "top 5 ours \(top(ours, 5).map { "\($0)=\(ours[$0])" }), web \(top(web, 5).map { "\($0)=\(web[$0])" }); "
            + "largest difference \(diffs[worst]) at \(worst); \(String(format: "%.2f", seconds)) s"
        print("BirdNET sample clip: \(summary)")

        // Same three birds in the same order: Lesser, Common and Hoary Redpoll.
        #expect(top(ours, 3) == top(web, 3), "\(summary)")
        // And the same confidences: 0.000002 apart at most when this was written; 0.001 leaves room for
        // rounding on other CPUs while still catching a wrong input scale or a missing sigmoid.
        #expect(diffs[worst] < 0.001, "\(summary)")
    }

    @Test func locationModelMatchesTheWebApp() throws {
        let c = try #require(Self.classifier)
        for row in try Fixture.rows("web-geo-scores") {
            let (lat, lon, week) = (Double(row[0])!, Double(row[1])!, Int(row[2])!)
            let web = row[3].split(separator: ",").map { Float($0)! }
            let ours = try c.locationConfidences(latitude: lat, longitude: lon, week: week)
            #expect(ours.count == web.count)
            let worst = zip(ours, web).map { abs($0 - $1) }.max() ?? 1
            let inRange = { (s: [Float]) in Set(s.indices.filter { s[$0] >= Detections.locationThreshold }) }
            let changed = inRange(ours).symmetricDifference(inRange(web))
            let place = "(\(lat), \(lon), week \(week))"
            print("BirdNET location \(place): ours \(inRange(ours).count) in range, web \(inRange(web).count), "
                + "\(changed.count) differ; largest difference \(worst)")
            // The iPhone runs the official FP16 location model (the only TFLite one), the web app a float32 TF.js
            // export: confidences differ by up to about 0.05 (0.054 seen in Berlin) ...
            #expect(worst < 0.06, "\(place): largest difference \(worst)")
            // ... but the filter keeps the same birds, except ones sitting right on the 0.03 cut-off (0 or 2 seen).
            for i in changed {
                #expect(abs(ours[i] - Detections.locationThreshold) < 0.005 && abs(web[i] - Detections.locationThreshold) < 0.005,
                        "\(place): species \(i) is \(ours[i]) here and \(web[i]) in the web app")
            }
        }
    }
}

struct DetectionsTests {
    private let species = [
        Species(index: 0, scientific: "Turdus merula", common: "Eurasian Blackbird"),
        Species(index: 1, scientific: "Parus major", common: "Great Tit"),
        Species(index: 2, scientific: "Dog", common: "Dog"),
        Species(index: 3, scientific: "Erithacus rubecula", common: "European Robin"),
    ]

    @Test func rankedIsMostConfidentFirstAboveTheFloor() {
        let r = Detections.ranked([0.5, 0.9, 0.7, 0.005], species: species)
        #expect(r.map(\.species.index) == [1, 2, 0])
        #expect(r.allSatisfy { $0.inRange })
    }

    @Test func selectedKeepsBirdsAboveTheThresholdAndInRange() {
        let r = Detections.ranked([0.65, 0.9, 0.95, 0.7], species: species, location: [0.5, 0.01, 0.5, 0.5])
        #expect(Detections.selected(r).map(\.species.index) == [3, 0]) // Great Tit is out of range, Dog is not a bird
        #expect(Detections.selected(r, applyLocation: false).map(\.species.index) == [1, 3, 0])
        #expect(Detections.selected(r, includeNonBird: true).map(\.species.index) == [2, 3, 0])
    }

    @Test func sigmoidIsBirdNETsFlatSigmoid() {
        #expect(BirdNETClassifier.sigmoid(0) == 0.5)
        #expect(abs(BirdNETClassifier.sigmoid(2) - 0.880797) < 1e-6)
        #expect(BirdNETClassifier.sigmoid(100) == BirdNETClassifier.sigmoid(15))
    }
}

/// The web app's low-cut (src/audio/highpass.ts): coefficients and impulse response printed from the TypeScript.
struct LowCutFilterTests {
    @Test func coefficientsMatchTheWebApp() {
        let f = LowCutFilter()
        #expect(abs(f.b0 - 0.9912310686070407) < 1e-15)
        #expect(abs(f.b1 - -1.9824621372140814) < 1e-15)
        #expect(abs(f.b2 - 0.9912310686070407) < 1e-15)
        #expect(abs(f.a1 - -1.9822710495741536) < 1e-15)
        #expect(abs(f.a2 - 0.9826532248540091) < 1e-15)
    }

    @Test func impulseResponseMatchesAcrossChunks() {
        let web: [Float] = [0.9912310838699341, -0.017573487013578415, -0.017640750855207443, -0.017700107768177986,
                            -0.01775166764855385, -0.01779555156826973, -0.017831873148679733, -0.01786074787378311]
        var f = LowCutFilter()
        let out = f.process([1, 0, 0]) + f.process([0, 0, 0, 0, 0]) // split, to check the state carries over
        #expect(out == web)
    }
}
