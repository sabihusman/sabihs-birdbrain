import Foundation
import Testing
@testable import Birdbrain

/// An owl counts when it is heard twice (DECISIONS.md #240).
struct OwlCheckTests {
    private let t = Date(timeIntervalSince1970: 1_767_000_000)
    private func bird(_ common: String, _ confidence: Float = 0.9) -> Detection {
        Detection(species: Species(index: 1, scientific: common, common: common, isBird: true), confidence: confidence, inRange: true)
    }

    @Test func aLoneOwlIsNeverShown() {
        var c = OwlCheck()
        // Sabih's morning: two Great Horned Owls 86 minutes apart and a Long-eared Owl between them.
        for (name, minutes) in [("Great Horned Owl", 0.0), ("Long-eared Owl", 36.6), ("Great Horned Owl", 86.5)] {
            let r = c.check([bird(name, 0.95)], raw: [], at: t + minutes * 60)
            #expect(r.birds.isEmpty && r.earlier.isEmpty)
        }
    }

    @Test func aSecondCallBringsBoth() {
        var c = OwlCheck()
        #expect(c.check([bird("Barred Owl", 0.7)], raw: [1], at: t).birds.isEmpty)
        #expect(c.check([bird("Barred Owl")], raw: [2], at: t + 1.5).birds.isEmpty) // shares half its sound with the first
        let r = c.check([bird("Barred Owl")], raw: [3], at: t + 40)
        #expect(r.birds.count == 1 && r.earlier.count == 1)
        #expect(r.earlier.first?.time == t && r.earlier.first?.raw == [1])
        // Calling on: every match counts, nothing comes twice.
        let next = c.check([bird("Barred Owl")], raw: [], at: t + 300)
        #expect(next.birds.count == 1 && next.earlier.isEmpty)
        // Ten quiet minutes later it starts over; so does a new listen.
        #expect(c.check([bird("Barred Owl")], raw: [], at: t + 1000).birds.isEmpty)
        c.reset()
        #expect(c.check([bird("Barred Owl")], raw: [], at: t + 1010).birds.isEmpty)
    }

    @Test func otherBirdsPassAtOnce() {
        var c = OwlCheck()
        let r = c.check([bird("Northern Cardinal"), bird("Barn Owl"), bird("Helmeted Guineafowl")], raw: [], at: t)
        #expect(r.birds.map(\.species.common) == ["Northern Cardinal", "Helmeted Guineafowl"])
    }
}
