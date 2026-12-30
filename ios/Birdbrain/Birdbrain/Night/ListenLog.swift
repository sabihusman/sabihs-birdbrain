import Foundation
import Observation

/// When the phone was listening (DECISIONS.md #219), so the night page can say how long, and show where it could not
/// (a call, the app closed by iOS). Only times, the battery and the place to a tenth of a degree, for sunrise; one small
/// file on this phone, never sent anywhere.
@Observable
final class ListenLog {
    /// One unbroken stretch of listening.
    nonisolated struct Span: Codable, Equatable, Sendable {
        var start: Date, end: Date
        var session: String
        /// Started with "Listen tonight".
        var night = false
        /// Ended by Stop or by the morning; false: the listening was cut off (or still goes on).
        var stopped = false
        var latitude: Double?, longitude: Double?
        /// 0 to 1, at the start and the end; nil when the phone would not say.
        var batteryStart: Double?, batteryEnd: Double?
        /// The phone was charging at some time in it.
        var charging = false
    }

    static let shared = ListenLog(url: URL.applicationSupportDirectory.appending(path: "listen-log.json"))
    /// A window every 1.5 s keeps a stretch going; nothing for this long is a gap.
    nonisolated static let gap: TimeInterval = 60
    nonisolated static let keepDays = 400.0

    private(set) var spans: [Span]
    @ObservationIgnored private let url: URL
    @ObservationIgnored private var lastWrite = Date.distantPast

    init(url: URL) {
        self.url = url
        spans = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Span].self, from: $0) } ?? []
    }

    /// Sound from `start` to `end` was listened to.
    func heard(from start: Date, to end: Date, session: String, night: Bool, latitude: Double?, longitude: Double?,
               battery: Double?, charging: Bool) {
        if let i = spans.indices.last, spans[i].session == session, spans[i].night == night, !spans[i].stopped,
           start.timeIntervalSince(spans[i].end) <= Self.gap, end >= spans[i].start {
            // The screen reads the log: change it once a minute, not for every window.
            guard end.timeIntervalSince(spans[i].end) >= 30 else { return }
            var span = spans[i]
            span.end = end
            span.batteryEnd = battery ?? span.batteryEnd
            span.charging = span.charging || charging
            if span.latitude == nil { (span.latitude, span.longitude) = (Self.coarse(latitude), Self.coarse(longitude)) }
            spans[i] = span
        } else {
            spans.removeAll { start.timeIntervalSince($0.end) > Self.keepDays * 86_400 }
            spans.append(Span(start: start, end: end, session: session, night: night, latitude: Self.coarse(latitude),
                              longitude: Self.coarse(longitude), batteryStart: battery, batteryEnd: battery, charging: charging))
        }
        if abs(end.timeIntervalSince(lastWrite)) >= 60 { lastWrite = end; write() }
    }

    /// Listening ended on purpose.
    func stopped(session: String, at time: Date) {
        guard let i = spans.indices.last, spans[i].session == session else { return }
        if time > spans[i].end, time.timeIntervalSince(spans[i].end) <= Self.gap { spans[i].end = time }
        spans[i].stopped = true
        write()
    }

    func deleteAll() {
        spans = []
        try? FileManager.default.removeItem(at: url)
    }

    private func write() {
        guard let data = try? JSONEncoder().encode(spans) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Readable while the phone is locked: most nights it is.
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private nonisolated static func coarse(_ degrees: Double?) -> Double? { degrees.map { ($0 * 10).rounded() / 10 } }
}

/// A night that was listened to.
nonisolated struct ListenedNight: Identifiable, Equatable, Sendable {
    let night: Night
    /// The stretches inside the night, in order.
    let spans: [ListenLog.Span]
    var id: Date { night.id }

    var seconds: TimeInterval { spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } }

    /// A night counts once "Listen tonight" ran for five minutes, or any listening for an hour.
    static func all(_ log: [ListenLog.Span], calendar: Calendar = .current) -> [ListenedNight] {
        var found: [Date: (night: Night, spans: [ListenLog.Span])] = [:]
        for span in log {
            // A long listen can reach into two nights.
            var day = calendar.startOfDay(for: span.start.addingTimeInterval(-86_400))
            while day <= span.end {
                let night = Night(eveningOf: day, latitude: span.latitude, longitude: span.longitude, calendar: calendar)
                var part = span
                part.start = max(span.start, night.start)
                part.end = min(span.end, night.end)
                if part.end > part.start {
                    // The first stretch's place gives the night its sunrise, or the first that has one.
                    let key = calendar.startOfDay(for: day)
                    let known = found[key]
                    found[key] = (known.map { $0.night.sunrise == nil ? night : $0.night } ?? night, (known?.spans ?? []) + [part])
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return found.values.map { ListenedNight(night: $0.night, spans: $0.spans.sorted { $0.start < $1.start }) }
            .filter { n in n.seconds >= 3600 || (n.seconds >= 300 && n.spans.contains(where: \.night)) }
            .sorted { $0.night.start > $1.night.start }
    }
}

/// Clock time for sounds counted in samples: a call or an alarm stops the samples but not the clock, and without this
/// every bird after it would be written down too early.
nonisolated struct StreamClock: Sendable {
    /// Later than this is a gap in the sound, not a busy phone.
    static let slack: TimeInterval = 5
    private let start: Date
    private var lost: TimeInterval = 0

    init(start: Date) { self.start = start }

    /// When the window that has just come in began. `end`: seconds of sound up to the window's end.
    mutating func began(end: TimeInterval, seconds: TimeInterval, now: Date) -> Date {
        let late = now.timeIntervalSince(start) - lost - end
        if late > Self.slack { lost += late }
        return start.addingTimeInterval(lost + end - seconds)
    }
}

/// Clips through a night: the everyday rule keeps a bird's clip only when it beats the last one, so a bird that calls
/// all night would leave one or two. At night each bird also gets one every half hour, up to a limit for the night.
nonisolated enum NightClips {
    static let every: TimeInterval = 30 * 60
    /// About 17 MB.
    static let limit = 60

    static func extra(last: Date?, now: Date, saved: Int) -> Bool {
        guard saved < limit, let last else { return false }
        return now.timeIntervalSince(last) >= every
    }
}
