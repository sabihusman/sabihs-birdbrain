import Foundation
import Testing
@testable import Birdbrain

/// The night page (DECISIONS.md #219): what a night is, how long it was listened to, its story and its reel.
struct NightTests {
    private static let chicago: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }()
    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Self.chicago.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    private let lat = 41.67, lon = -93.70
    private func night(_ month: Int, _ day: Int) -> Night { Night(eveningOf: at(month, day, 12), latitude: lat, longitude: lon, calendar: Self.chicago) }
    private func off(_ a: Date, _ b: Date) -> Double { abs(a.timeIntervalSince(b)) / 60 }

    @Test func sunriseAndSunset() throws {
        // Des Moines: about 7:41 and 16:53 at the end of December, 5:42 and 20:51 at midsummer (an hour of summer time).
        let winter = try #require(SunTimes.riseAndSet(on: at(12, 29, 3), latitude: lat, longitude: lon, calendar: Self.chicago))
        #expect(off(winter.rise, at(12, 29, 7, 41)) < 4 && off(winter.set, at(12, 29, 16, 53)) < 4)
        let summer = try #require(SunTimes.riseAndSet(on: at(6, 21, 23), latitude: lat, longitude: lon, calendar: Self.chicago))
        #expect(off(summer.rise, at(6, 21, 5, 42)) < 4 && off(summer.set, at(6, 21, 20, 51)) < 4)
        // Tromsø: no sunset in June, no sunrise in December.
        #expect(SunTimes.riseAndSet(on: at(6, 21, 12), latitude: 69.6, longitude: 18.9, calendar: Self.chicago) == nil)
        #expect(SunTimes.riseAndSet(on: at(12, 21, 12), latitude: 69.6, longitude: 18.9, calendar: Self.chicago) == nil)
    }

    @Test func aNightRunsFromSunsetToAnHourAfterSunrise() throws {
        let n = night(12, 28)
        #expect(off(n.start, at(12, 28, 16, 52)) < 4 && off(n.end, at(12, 29, 8, 41)) < 4)
        #expect(Night.containing(at(12, 28, 23), latitude: lat, longitude: lon, calendar: Self.chicago) == n)
        #expect(Night.containing(at(12, 29, 3), latitude: lat, longitude: lon, calendar: Self.chicago) == n)
        #expect(Night.containing(at(12, 29, 12), latitude: lat, longitude: lon, calendar: Self.chicago) == nil)
        #expect(Night.coming(at(12, 28, 13), latitude: lat, longitude: lon, calendar: Self.chicago) == n)
        let unplaced = Night(eveningOf: at(12, 28, 12), latitude: nil, longitude: nil, calendar: Self.chicago)
        #expect(unplaced.start == at(12, 28, 20) && unplaced.end == at(12, 29, 7) && unplaced.sunrise == nil)
    }

    private func span(_ a: Date, _ b: Date, night: Bool = true, stopped: Bool = true, session: String = "s") -> ListenLog.Span {
        .init(start: a, end: b, session: session, night: night, stopped: stopped, latitude: 41.7, longitude: -93.7)
    }

    @Test func whichNightsCount() {
        let spans = [span(at(12, 20, 14), at(12, 20, 15), night: false),              // by day
                     span(at(12, 21, 20), at(12, 21, 20, 30), night: false),           // half an hour, not on purpose
                     span(at(12, 22, 20), at(12, 22, 20, 10)),                         // ten minutes on purpose
                     span(at(12, 25, 22), at(12, 26, 2)), span(at(12, 26, 2, 30), at(12, 26, 6))]
        let nights = ListenedNight.all(spans, calendar: Self.chicago)
        #expect(nights.count == 2)
        #expect(nights[0].spans.count == 2 && nights[0].seconds == 7.5 * 3600)
        #expect(nights[1].seconds == 600)
        // A listen left on for two days is two nights, without the day between.
        let long = ListenedNight.all([span(at(12, 10, 12), at(12, 12, 12))], calendar: Self.chicago)
        #expect(long.count == 2 && long.allSatisfy { $0.seconds < 16.5 * 3600 })
    }

    @Test func theLogKeepsStretchesAndGaps() throws {
        let url = URL.temporaryDirectory.appending(path: "log-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = ListenLog(url: url), t = at(12, 28, 22)
        func hear(_ from: TimeInterval, _ to: TimeInterval, _ session: String = "a", battery: Double? = nil) {
            for s in stride(from: from, to: to, by: 1.5) {
                log.heard(from: t + s, to: t + s + 3, session: session, night: true, latitude: 41.6731, longitude: -93.7012, battery: battery, charging: false)
            }
        }
        hear(0, 600, battery: 0.9)
        hear(1200, 1800, battery: 0.8) // ten minutes without sound between
        log.stopped(session: "a", at: t + 1803)
        #expect(log.spans.count == 2 && !log.spans[0].stopped && log.spans[1].stopped)
        #expect(abs(log.spans[0].end.timeIntervalSince(t) - 600) < 31 && log.spans[1].start == t + 1200 && log.spans[1].end == t + 1803)
        #expect(log.spans[0].latitude == 41.7 && log.spans[0].longitude == -93.7) // never the exact place
        #expect(ListenLog(url: url).spans == log.spans)
        hear(1810, 1900, "b")
        #expect(log.spans.count == 3)
        log.deleteAll()
        #expect(log.spans.isEmpty && ListenLog(url: url).spans.isEmpty)
    }

    @Test func timesAreRightAfterAnInterruption() {
        let t = at(12, 28, 22)
        var clock = StreamClock(start: t)
        #expect(clock.began(end: 3, seconds: 3, now: t + 3.2) == t)
        #expect(clock.began(end: 4.5, seconds: 3, now: t + 6) == t + 1.5) // a busy phone is not a gap
        // A ten-minute call: the sound carries on at 6 s, the clock at 606 s.
        #expect(abs(clock.began(end: 6, seconds: 3, now: t + 606.1).timeIntervalSince(t) - 603.1) < 0.01)
        #expect(abs(clock.began(end: 7.5, seconds: 3, now: t + 607.6).timeIntervalSince(t) - 604.6) < 0.01)
    }

    @Test func clipsThroughTheNight() {
        let t = at(12, 28, 22)
        #expect(!NightClips.extra(last: nil, now: t, saved: 0)) // the first clip is the everyday rule's
        #expect(!NightClips.extra(last: t, now: t + 29 * 60, saved: 3) && NightClips.extra(last: t, now: t + 30 * 60, saved: 3))
        #expect(!NightClips.extra(last: t, now: t + 3600, saved: NightClips.limit))
    }

    private func call(_ name: String, _ from: Date, _ to: Date? = nil, hits: Int = 3, _ confidence: Double = 0.9) -> NightStory.Call {
        .init(scientific: name, common: name, first: from, last: to ?? from, hits: hits, confidence: confidence)
    }

    @Test func theStoryOfANight() throws {
        let n = night(12, 28)
        let story = NightStory([call("American Robin", at(12, 29, 6, 25)), call("Barred Owl", at(12, 29, 3), at(12, 29, 3, 2)),
                                call("Barred Owl", at(12, 29, 1, 15)), call("Northern Cardinal", at(12, 29, 7, 0)),
                                call("Snow Goose", at(12, 28, 22), hits: 1, 0.65), call("Blue Jay", at(12, 28, 12))], night: n)
        #expect(story.dark.map(\.common) == ["Snow Goose", "Barred Owl"] && story.dawn.map(\.common) == ["American Robin", "Northern Cardinal"])
        #expect(NightStory.line(story.dark[0]) == "Once, and not clearly. It may be a mistake.")
        #expect(NightStory.line(story.dark[1]).hasPrefix("2 times, until "))
        let first = try #require(story.firstSinger)
        #expect(first.0.common == "American Robin" && abs(first.minutes - 76) < 4)
        #expect(NightStory.singer("American Robin", minutes: 76) == "American Robin sang first this morning, 1 h 16 min before sunrise.")
        #expect(NightStory.singer("Blue Jay", minutes: -9) == "Blue Jay sang first this morning, 9 min after sunrise.")
        #expect(NightStory.callsAtNight("Eastern Whip-poor-will") && !NightStory.callsAtNight("Mourning Dove"))
        #expect(NightStory([], night: n).voices.isEmpty)
        #expect(NightStory.length(8 * 3600 + 600) == "8 h 10 min" && NightStory.length(7200) == "2 h" && NightStory.length(45 * 60) == "45 min")
    }

    @Test func saysWhenListeningWasCutOff() {
        let n = night(12, 28), noon = at(12, 29, 12)
        func trouble(_ spans: [ListenLog.Span], now: Date) -> String? { NightStory.trouble(.init(night: n, spans: spans), now: now) }
        #expect(trouble([span(at(12, 28, 22), at(12, 29, 2), stopped: false)], now: noon)?.hasPrefix("Listening was cut off") == true)
        #expect(trouble([span(at(12, 28, 22), at(12, 29, 2), stopped: false)], now: at(12, 29, 2, 1)) == nil) // still going
        #expect(trouble([span(at(12, 28, 22), at(12, 29, 2))], now: noon) == nil) // stopped by hand
        let broken = [span(at(12, 28, 22), at(12, 29, 2), stopped: false), span(at(12, 29, 2, 20), at(12, 29, 7))]
        #expect(trouble(broken, now: noon)?.hasPrefix("Not listening from") == true)
        let paused = [span(at(12, 28, 22), at(12, 29, 2)), broken[1]]
        #expect(trouble(paused, now: noon) == nil) // Pause, by hand, is no trouble
        #expect(trouble([broken[0], span(at(12, 29, 2, 20), at(12, 29, 7), session: "other")], now: noon) == nil)
    }

    private func clip(_ id: String, _ bird: String, _ minutes: Double, _ confidence: Double) -> NightReel.Clip {
        .init(recordingId: id, scientific: bird, common: bird, time: at(12, 28, 22) + minutes * 60, confidence: confidence)
    }

    @Test func theReelHasEveryBirdAndSpreadsOut() {
        let owls = (0..<30).map { clip("o\($0)", "Owl", Double($0) * 10, 0.7 + Double($0) / 100) }
        let picked = NightReel.pick(owls + [clip("g", "Goose", 5, 0.61), clip("o3", "Fox", 30, 0.2)], most: 6)
        #expect(picked.count == 6 && picked.contains { $0.common == "Goose" } && !picked.contains { $0.common == "Fox" })
        #expect(picked == picked.sorted { $0.time < $1.time })
        #expect(picked.last?.recordingId == "o29") // the clearest
        #expect(zip(picked, picked.dropFirst()).allSatisfy { $1.time.timeIntervalSince($0.time) < 110 * 60 })
        #expect(NightReel.pick([]).isEmpty)
    }

    @Test func theReelIsLoudSoftEdgedAndSkipsLostFiles() throws {
        let folder = URL.temporaryDirectory.appending(path: "reel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let quiet = (0..<BirdNETAudio.windowSamples).map { 0.03 * sinf(2 * .pi * 3000 * Float($0) / 48_000) }
        for id in ["a", "b"] { try WAV.encode(mono: quiet, sampleRate: 48_000).write(to: folder.appendingPathComponent("\(id).wav")) }
        let out = folder.appending(path: "reel.wav")
        let cues = try NightReel.make([clip("a", "Owl", 0, 1), clip("lost", "Jay", 1, 1), clip("b", "Goose", 2, 1)], folder: folder, to: out)
        #expect(cues.map(\.clip.common) == ["Owl", "Goose"] && cues.map(\.start) == [0, 3] && cues.last?.end == 6)
        let sound = try FileImport.decode(out).samples
        #expect(sound.count == 2 * BirdNETAudio.windowSamples)
        #expect(abs((sound.max() ?? 0) - 0.6) < 0.02 && abs(sound[0]) < 0.001)
        #expect(try NightReel.make([clip("lost", "Jay", 1, 1)], folder: folder, to: out).isEmpty)
    }
}
