import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// One bird, one name (#193): birds are saved under V3.0's name whichever model heard them, and birds saved earlier
/// under V2.4's names are renamed once.
@MainActor
struct BirdNamesTests {
    private let coopersV24 = Species(index: 5, scientific: "Accipiter cooperii", common: "Cooper's Hawk")
    private let lesserRedpoll = Species(index: 6, scientific: "Acanthis cabaret", common: "Lesser Redpoll")
    private let hoaryRedpoll = Species(index: 7, scientific: "Acanthis hornemanni", common: "Hoary Redpoll")
    private let robin = Species(index: 1, scientific: "Erithacus rubecula", common: "European Robin")
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func tableIsBundled() throws {
        let names = try #require(BirdNames.shared)
        #expect(names.v24ToV3.count == 297)
        #expect(BirdNames.v3(coopersV24).scientific == "Astur cooperii")
        #expect(BirdNames.v3(robin) == robin)
    }

    @Test func savedUnderV3Name() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: coopersV24, confidence: 0.8)], time: t0, position: nil, sessionId: "a", model: "v2.4")
        let d = try store.context.fetch(FetchDescriptor<DetectionRecord>())
        let s = try store.context.fetch(FetchDescriptor<SightingRecord>())
        #expect(d.map(\.scientific) == ["Astur cooperii"])
        #expect(s.map(\.scientific) == ["Astur cooperii"])
        #expect(d.first?.model == "v2.4")
    }

    /// Same scientific name, another English one in V3.0 (#197): saved and renamed under V3.0's.
    @Test func englishNamesFollowV3() throws {
        let redpollV24 = Species(index: 8, scientific: "Acanthis flammea", common: "Common Redpoll")
        #expect(BirdNames.v3(redpollV24).common == "Redpoll")
        #expect(BirdNames.v3(redpollV24).scientific == "Acanthis flammea")
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: redpollV24, confidence: 0.8)], time: t0, position: nil, sessionId: "a", model: "v2.4")
        #expect(try store.context.fetch(FetchDescriptor<SightingRecord>()).map(\.common) == ["Redpoll"])
        let d = DetectionRecord(time: t0 + 600, scientific: "Acanthis flammea", common: "Common Redpoll", confidence: 0.8,
                                position: nil, recordingId: nil, offsetSec: nil, source: "live", sessionId: "b",
                                soundOnly: false, model: "v2.4")
        store.context.insert(d)
        store.context.insert(SightingRecord(from: d))
        try store.context.save()
        #expect(try store.renameToV3() == 2)
        #expect(try store.context.fetch(FetchDescriptor<DetectionRecord>()).allSatisfy { $0.common == "Redpoll" })
        #expect(try store.context.fetch(FetchDescriptor<SightingRecord>()).allSatisfy { $0.common == "Redpoll" })
        #expect(try store.renameToV3() == 0)
    }

    @Test func mergedBirdsAreOneSighting() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: lesserRedpoll, confidence: 0.7)], time: t0, position: nil, sessionId: "a", model: "v2.4")
        try store.saveLive([.init(species: hoaryRedpoll, confidence: 0.9)], time: t0 + 3, position: nil, sessionId: "a", model: "v2.4")
        let s = try store.context.fetch(FetchDescriptor<SightingRecord>())
        #expect(s.count == 1)
        #expect(s.first?.scientific == "Acanthis flammea")
        #expect(s.first?.hits == 2)
    }

    @Test func oldRecordsAreRenamedOnce() throws {
        let store = try SightingStore.inMemory()
        let d = DetectionRecord(time: t0, scientific: "Accipiter cooperii", common: "Cooper's Hawk", confidence: 0.8,
                                position: nil, recordingId: nil, offsetSec: nil, source: "live", sessionId: "a",
                                soundOnly: false, model: "v2.4")
        store.context.insert(d)
        store.context.insert(SightingRecord(from: d))
        store.context.insert(DetectionRecord(time: t0, scientific: "Erithacus rubecula", common: "European Robin", confidence: 0.8,
                                             position: nil, recordingId: nil, offsetSec: nil, source: "live", sessionId: "a",
                                             soundOnly: false, model: "v3.0"))
        try store.context.save()
        #expect(try store.renameToV3() == 2)
        let names = try store.context.fetch(FetchDescriptor<DetectionRecord>()).map(\.scientific).sorted()
        #expect(names == ["Astur cooperii", "Erithacus rubecula"])
        #expect(try store.context.fetch(FetchDescriptor<SightingRecord>()).map(\.scientific) == ["Astur cooperii"])
        #expect(try store.renameToV3() == 0)
    }

    @Test func mergedClipsKeepTheMoreConfident() throws {
        let store = try SightingStore.inMemory()
        func clip(_ species: Species, _ confidence: Double) -> SpeciesClipRecord {
            let c = SpeciesClipRecord(Clips.Candidate(species: robin, confidence: confidence, time: t0, position: nil,
                                                      source: "live", recordingId: nil, windows: [], samples: [0]),
                                      fileName: "\(UUID().uuidString).wav")
            c.scientific = species.scientific // As saved before #193.
            c.common = species.common
            return c
        }
        store.context.insert(clip(lesserRedpoll, 0.7))
        store.context.insert(clip(hoaryRedpoll, 0.9))
        try store.context.save()
        try store.renameToV3()
        let clips = try store.context.fetch(FetchDescriptor<SpeciesClipRecord>())
        #expect(clips.count == 1)
        #expect(clips.first?.scientific == "Acanthis flammea")
        #expect(clips.first?.confidence == 0.9)
    }

    @Test func runsOncePerPhone() throws {
        let defaults = try #require(UserDefaults(suiteName: "BirdNamesTests"))
        defaults.removePersistentDomain(forName: "BirdNamesTests")
        let store = try SightingStore.inMemory()
        store.renameToV3Once(defaults: defaults)
        #expect(defaults.bool(forKey: BirdNames.renamedKey))
    }
}
