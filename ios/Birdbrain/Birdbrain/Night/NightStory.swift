import Foundation

/// A night in words (DECISIONS.md #219): who called, from when to when, and who sang first before the sun.
nonisolated struct NightStory: Equatable, Sendable {
    /// One saved sighting: a bird calling without a break of more than 30 s.
    struct Call: Equatable, Sendable {
        let scientific: String, common: String
        let first: Date, last: Date
        /// Windows it was heard in.
        let hits: Int
        let confidence: Double
    }

    struct Voice: Identifiable, Equatable, Sendable {
        let scientific: String, common: String
        /// In order.
        let calls: [Call]
        var id: String { scientific }
        var first: Date { calls[0].first }
        var last: Date { calls.map(\.last).max() ?? first }
        /// Heard in one window only, and not clearly: it may be a mistake. A lone owl always may (#240; nights from before it).
        var unsure: Bool { calls.count == 1 && calls[0].hits == 1 && (calls[0].confidence < 0.8 || BirdShape.of(common) == .owl) }
    }

    /// Those first heard before the dawn chorus, and those that began with it, by when they were first heard.
    let dark: [Voice], dawn: [Voice]
    /// The first bird of the morning, and how many minutes before (+) or after (-) sunrise.
    let firstSinger: (Voice, minutes: Int)?
    var voices: [Voice] { dark + dawn }

    static let dawnBeforeSunrise: TimeInterval = 90 * 60

    static func == (a: Self, b: Self) -> Bool {
        a.dark == b.dark && a.dawn == b.dawn && a.firstSinger?.0 == b.firstSinger?.0 && a.firstSinger?.minutes == b.firstSinger?.minutes
    }

    init(_ calls: [Call], night: Night) {
        let inside = calls.filter { $0.last >= night.start && $0.first < night.end }
        let voices = Dictionary(grouping: inside, by: \.scientific).values
            .map { list in
                let sorted = list.sorted { $0.first < $1.first }
                return Voice(scientific: sorted[0].scientific, common: sorted[0].common, calls: sorted)
            }
            .sorted { ($0.first, $0.common) < ($1.first, $1.common) }
        guard let sunrise = night.sunrise else {
            (dark, dawn, firstSinger) = (voices, [], nil)
            return
        }
        let line = sunrise.addingTimeInterval(-Self.dawnBeforeSunrise)
        dark = voices.filter { $0.first < line }
        dawn = voices.filter { $0.first >= line }
        // A day bird that also called in the night still counts as a morning singer.
        let morning = voices.filter { !Self.callsAtNight($0.common) && !$0.unsure }
            .compactMap { v in v.calls.first { $0.last >= line }.map { (v, max($0.first, line)) } }
            .min { $0.1 < $1.1 }
        firstSinger = morning.map { ($0.0, Int((sunrise.timeIntervalSince($0.1) / 60).rounded())) }
    }

    /// Owls, nightjars and the like, by their English names.
    static func callsAtNight(_ common: String) -> Bool {
        let name = common.lowercased()
        return ["owl", "nightjar", "nighthawk", "whip-poor-will", "will's-widow", "will’s-widow", "poorwill", "pauraque", "night-heron",
                "night heron", "potoo", "frogmouth", "woodcock", "toad", "frog", "cricket", "katydid", "coyote", "fox"]
            .contains { name.contains($0) }
    }

    // MARK: Words

    static func headline(_ voices: Int) -> String {
        voices == 0 ? "A quiet night" : voices == 1 ? "One voice\nin the night" : "\(voices) voices\nin the night"
    }

    /// "8 h 10 min", "45 min".
    static func length(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// What a voice did, after the time it was first heard.
    static func line(_ v: Voice) -> String {
        if v.unsure { return "Heard once. It may be a mistake." }
        let minutes = v.last.timeIntervalSince(v.first) / 60
        if v.calls.count == 1 { return minutes < 1 ? "Once" : "For \(length(minutes * 60))" }
        return minutes < 20 ? "\(v.calls.count) times" : "\(v.calls.count) times, until \(time(v.last))"
    }

    static func singer(_ common: String, minutes: Int) -> String {
        let when = minutes == 0 ? "at sunrise" : "\(length(TimeInterval(abs(minutes) * 60))) \(minutes > 0 ? "before" : "after") sunrise"
        return "\(common) sang first this morning, \(when)."
    }

    /// Why there is less than a whole night, if there is a reason worth saying.
    static func trouble(_ listened: ListenedNight, now: Date) -> String? {
        guard let last = listened.spans.last else { return nil }
        let going = now.timeIntervalSince(last.end) < 2 * ListenLog.gap
        if !last.stopped, !going, last.end < listened.night.end.addingTimeInterval(-5 * 60) {
            return "Listening was cut off at \(time(last.end)). iOS may have closed the app, or another app took the microphone."
        }
        // A break inside one listen, not the time between two.
        for (a, b) in zip(listened.spans, listened.spans.dropFirst()) where a.session == b.session && !a.stopped && b.start.timeIntervalSince(a.end) >= 5 * 60 {
            return "Not listening from \(time(a.end)) to \(time(b.start)): something else had the microphone."
        }
        return nil
    }

    /// "Battery 92% to 61%", or nothing when the phone was charging or would not say.
    static func battery(_ spans: [ListenLog.Span]) -> String? {
        guard !spans.contains(where: \.charging), let a = spans.first?.batteryStart, let b = spans.last?.batteryEnd, a > b else { return nil }
        return "Battery \(Int((a * 100).rounded()))% to \(Int((b * 100).rounded()))%."
    }
}

/// "Play the night": its clips one after another, in the order they were heard, about a minute at most (#219).
nonisolated enum NightReel {
    struct Clip: Equatable, Sendable {
        let recordingId: String
        let scientific: String, common: String
        let time: Date
        let confidence: Double
    }

    struct Cue: Equatable, Sendable {
        let clip: Clip
        let start: TimeInterval, end: TimeInterval
    }

    /// 3 s each.
    static let most = 20

    /// Each bird's clearest clip first; then, in the room left, those furthest in time from the ones already in.
    static func pick(_ clips: [Clip], most: Int = most) -> [Clip] {
        var best: [String: Clip] = [:]
        // Two birds in one window share a clip: it goes by the surer one.
        for c in clips where c.confidence > best[c.recordingId]?.confidence ?? -1 { best[c.recordingId] = c }
        let all = best.values.sorted { ($0.confidence, $1.time) > ($1.confidence, $0.time) }
        var chosen: [Clip] = [], birds = Set<String>()
        for c in all where chosen.count < most && birds.insert(c.scientific).inserted { chosen.append(c) }
        var rest = all.filter { !chosen.contains($0) }
        while chosen.count < most, !rest.isEmpty {
            func room(_ c: Clip) -> TimeInterval { chosen.map { abs($0.time.timeIntervalSince(c.time)) }.min() ?? 0 }
            let i = rest.indices.max { room(rest[$0]) < room(rest[$1]) }!
            chosen.append(rest.remove(at: i))
        }
        return chosen.sorted { $0.time < $1.time }
    }

    /// One clip made ready: without the rumble, louder (night sounds are far away), and with soft edges.
    static func ready(_ samples: [Float], rate: Int = BirdNETAudio.sampleRate) -> [Float] {
        var filter = LowCutFilter()
        var out = filter.process(samples)
        let fade = min(out.count / 2, rate / 20)
        for i in 0..<fade {
            let k = Float(i) / Float(fade)
            out[i] *= k
            out[out.count - 1 - i] *= k
        }
        let peak = out.reduce(Float(0)) { max($0, abs($1)) }
        let gain = min(30, 0.6 / max(peak, 1e-6))
        return out.map { $0 * gain }
    }

    /// Writes the reel and says when each clip plays. A clip whose file is gone is left out.
    static func make(_ clips: [Clip], folder: URL, to url: URL) throws -> [Cue] {
        var samples: [Float] = [], cues: [Cue] = []
        let rate = Double(BirdNETAudio.sampleRate)
        for clip in clips {
            guard let sound = try? FileImport.decode(folder.appendingPathComponent("\(clip.recordingId).wav"), maxSeconds: 3).samples, !sound.isEmpty else { continue }
            let start = Double(samples.count) / rate
            samples += ready(sound)
            cues.append(Cue(clip: clip, start: start, end: Double(samples.count) / rate))
        }
        guard !cues.isEmpty else { return [] }
        try WAV.encode(mono: samples, sampleRate: BirdNETAudio.sampleRate).write(to: url, options: .atomic)
        return cues
    }
}
