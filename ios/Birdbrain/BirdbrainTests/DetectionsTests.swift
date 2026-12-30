import Foundation
import Testing
@testable import Birdbrain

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
