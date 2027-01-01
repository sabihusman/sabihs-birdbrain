import SwiftData
import SwiftUI

/// Where "Last night" and "Listen tonight" go.
struct NightLink: Hashable {}

/// "Last night" (DECISIONS.md #219): who called while you slept, when, and the night's clips in a minute; and the button
/// that listens through the next one.
struct NightPage: View {
    let model: ListenModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    /// The night on show; nil: the latest.
    @State private var chosen: Date?
    @State private var nights: [ListenedNight] = []

    private var shown: ListenedNight? { nights.first { $0.id == chosen } ?? nights.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.s3) {
                if let shown {
                    if nights.count > 1 { picker(shown) }
                    NightReport(listened: shown, model: model).id(shown.id)
                } else {
                    NightScene(title: "Who calls\nwhile you sleep?", line: "Owls, geese passing over, the first robin.", birds: [.init(scientific: "Strix varia", common: "Barred Owl")])
                }
                TonightCard(model: model) { dismiss() }
            }
            .padding(Metrics.s3)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(palette.page)
        .navigationTitle(shown.map { Self.name($0.night, now: .now) } ?? "Listen tonight")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.log.spans, initial: true) { nights = ListenedNight.all(model.log.spans) }
    }

    private func picker(_ shown: ListenedNight) -> some View {
        Menu {
            ForEach(nights.prefix(30)) { n in
                Button(Self.name(n.night, now: .now)) { chosen = n.id }
            }
        } label: {
            Label(Self.name(shown.night, now: .now), systemImage: "calendar").font(.subheadline.weight(.semibold))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .foregroundStyle(palette.accent)
        .accessibilityLabel("Night shown: \(Self.name(shown.night, now: .now)). Choose another")
    }

    /// "Tonight", "Last night", "Night of Dec 27".
    static func name(_ night: Night, now: Date, calendar: Calendar = .current) -> String {
        if night.contains(now) { return "Tonight" }
        if now >= night.end, calendar.isDate(night.end, inSameDayAs: now) { return "Last night" }
        return "Night of \(night.start.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

/// What a listened night held.
private struct NightReport: View {
    let listened: ListenedNight
    let model: ListenModel
    @Query private var sightings: [SightingRecord]
    @Query private var windows: [DetectionRecord]
    @Environment(\.modelContext) private var context
    @Environment(\.palette) private var palette
    /// Birds heard for the first time ever that night.
    @State private var new: Set<String> = []
    /// Frogs, dogs and the like, when Settings lets them in: no bird is drawn for them.
    @State private var nonBirds: Set<String> = []
    @State private var proving: SightingRecord?

    init(listened: ListenedNight, model: ListenModel) {
        self.listened = listened
        self.model = model
        let a = listened.night.start, b = listened.night.end
        _sightings = Query(filter: #Predicate<SightingRecord> { $0.lastTime >= a && $0.firstTime < b && $0.source == "live" }, sort: \.firstTime)
        _windows = Query(filter: #Predicate<DetectionRecord> { $0.time >= a && $0.time < b && $0.source == "live" && $0.recordingId != nil }, sort: \.time)
    }

    var body: some View {
        let story = NightStory(sightings.filter { !$0.fromWebApp }.map {
            .init(scientific: $0.scientific, common: $0.common, first: $0.firstTime, last: $0.lastTime, hits: $0.hits, confidence: $0.peakConfidence)
        }, night: listened.night)
        NightScene(title: NightStory.headline(story.voices.count), line: "\(NightStory.length(listened.seconds)) of listening",
                   birds: stars(story))
            .navigationDestination(item: $proving) { EvidencePage(sighting: $0) }
        if let trouble = NightStory.trouble(listened, now: .now) {
            Label(trouble, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(palette.text).card(padding: 12)
        }
        NightPlayer(clips: NightReel.pick(windows.compactMap { w in
            w.recordingId.map { .init(recordingId: $0, scientific: w.scientific, common: w.common, time: w.time, confidence: w.confidence) }
        }), listening: model.isActive, night: listened.night)
        if story.voices.isEmpty {
            Text("No birds are saved from this night. Many nights are like this, in winter most of all; a window open a little helps.")
                .foregroundStyle(palette.muted).card()
        }
        if let (bird, minutes) = story.firstSinger {
            Label(NightStory.singer(bird.common, minutes: minutes), systemImage: "sunrise.fill")
                .font(.body.weight(.semibold)).foregroundStyle(palette.text).card(padding: 12)
        }
        part("Through the night", story.dark)
        part("At dawn", story.dawn)
        if let battery = NightStory.battery(listened.spans) { Text(battery).font(.footnote).foregroundStyle(palette.muted) }
        Color.clear.frame(height: 0)
            .task(id: story.voices.map(\.id)) { new = Set(story.voices.map(\.id).filter(isNew)) }
            .task {
                guard AppSettings.shared.includeNonBird, (try? await BirdModelHost.shared.load()) != nil else { return }
                nonBirds = Set(model.allSpecies.filter { !$0.isBird }.map { BirdNames.v3($0).scientific })
            }
    }

    @ViewBuilder private func part(_ title: String, _ voices: [NightStory.Voice]) -> some View {
        if !voices.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.s2) {
                Text(title).font(.headline).foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
                VStack(spacing: 12) {
                    ForEach(voices) { v in
                        NavigationLink(value: Species(index: -1, scientific: v.scientific, common: v.common, isBird: !nonBirds.contains(v.id))) {
                            VoiceRow(voice: v, isNew: new.contains(v.id), isBird: !nonBirds.contains(v.id), listened: listened) {
                                proving = sightings.last { $0.scientific == v.scientific && !$0.fromWebApp }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    NightHours(night: listened.night)
                }
                .card(padding: 12)
            }
        }
    }

    private func isNew(_ scientific: String) -> Bool {
        let start = listened.night.start
        var d = FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.scientific == scientific && $0.firstTime < start })
        d.fetchLimit = 1
        return (try? context.fetchCount(d)) == 0
    }

    /// Up to three to sit in the picture: night birds first, then the most heard.
    private func stars(_ story: NightStory) -> [NightScene.Sitter] {
        story.voices.filter { !$0.unsure && !nonBirds.contains($0.id) }.sorted { a, b in
            let (x, y) = (NightStory.callsAtNight(a.common), NightStory.callsAtNight(b.common))
            return x != y ? x : a.calls.count > b.calls.count
        }.prefix(3).map { .init(scientific: $0.scientific, common: $0.common) }
    }
}

private struct VoiceRow: View {
    let voice: NightStory.Voice
    let isNew: Bool, isBird: Bool
    let listened: ListenedNight
    let onProof: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Group {
                    if isBird {
                        BirdArt(shape: .of(voice.common), plumage: Plumage.painted[voice.scientific],
                                pale: SpeciesColor(scientificName: voice.scientific).color, width: 42)
                    } else {
                        Image(systemName: "waveform").font(.title2).foregroundStyle(.white)
                    }
                }
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(Color(hex: scheme == .dark ? 0x56749E : 0xF7B284)))
                    .opacity(voice.unsure ? 0.5 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(NightStory.time(voice.first)).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent).monospacedDigit()
                    Text(voice.common).font(.body.weight(.bold)).foregroundStyle(palette.text).lineLimit(2)
                    Text(NightStory.line(voice)).font(.subheadline).foregroundStyle(palette.muted)
                    if isNew && !voice.unsure { Text("New for you").font(.caption.weight(.semibold)).foregroundStyle(palette.accent) }
                }
                Spacer(minLength: 0)
                if isBird { HowSureButton(bird: voice.common, action: onProof) }
                Image(systemName: "chevron.right").foregroundStyle(palette.muted)
            }
            NightLane(voice: voice, listened: listened).frame(height: 14).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The night from left to right: a line while the phone listened, a mark for each time the bird called.
private struct NightLane: View {
    let voice: NightStory.Voice
    let listened: ListenedNight
    @Environment(\.palette) private var palette

    var body: some View {
        let color = SpeciesColor(scientificName: voice.scientific).color
        Canvas { ctx, size in
            func x(_ t: Date) -> CGFloat { NightHours.x(t, listened.night, size.width) }
            for s in listened.spans {
                ctx.fill(Path(CGRect(x: x(s.start), y: size.height / 2 - 1, width: max(1, x(s.end) - x(s.start)), height: 2)), with: .color(palette.muted.opacity(0.45)))
            }
            for c in voice.calls {
                let left = x(c.first), width = max(4, x(c.last) - left)
                ctx.fill(Path(roundedRect: CGRect(x: min(left, size.width - width), y: 0, width: width, height: size.height), cornerRadius: 2), with: .color(color))
            }
        }
    }
}

/// The hours under the lanes, and the sunrise.
struct NightHours: View {
    let night: Night
    @Environment(\.palette) private var palette

    static func x(_ t: Date, _ night: Night, _ width: CGFloat) -> CGFloat {
        width * min(1, max(0, t.timeIntervalSince(night.start) / night.end.timeIntervalSince(night.start)))
    }

    var body: some View {
        Canvas { ctx, size in
            let calendar = Calendar.current
            let sun = night.sunrise.map { Self.x($0, night, size.width) }
            if let sun { ctx.draw(Text(Image(systemName: "sunrise.fill")).font(.system(size: 11)).foregroundStyle(palette.muted), at: CGPoint(x: sun, y: size.height / 2)) }
            var t = calendar.nextDate(after: night.start, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? night.end
            while t < night.end {
                let px = Self.x(t, night, size.width)
                if calendar.component(.hour, from: t) % 3 == 0, px > 14, px < size.width - 14, sun.map({ abs($0 - px) > 26 }) ?? true {
                    ctx.draw(Text(t.formatted(.dateTime.hour())).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.muted), at: CGPoint(x: px, y: size.height / 2))
                }
                t = t.addingTimeInterval(3600)
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

/// "Play the night": makes the reel when first asked, then shows who is calling and when.
private struct NightPlayer: View {
    let clips: [NightReel.Clip]
    let listening: Bool
    let night: Night
    @State private var player = ClipPlayer()
    @State private var cues: [NightReel.Cue] = []
    /// The clips the reel was made of.
    @State private var made: [NightReel.Clip] = []
    @State private var making = false
    @State private var message: String?
    @Environment(\.palette) private var palette

    private var url: URL { URL.cachesDirectory.appending(path: "night-\(Int(night.start.timeIntervalSince1970)).wav") }

    var body: some View {
        if !clips.isEmpty {
            let playing = player.playing == url
            VStack(alignment: .leading, spacing: Metrics.s2) {
                Button { Task { await toggle() } } label: {
                    Label(making ? "Getting it ready…" : playing ? "Stop" : "Play the night",
                          systemImage: playing ? "stop.fill" : "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(listening || making)
                if playing {
                    TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                        let t = player.currentTime
                        if let cue = cues.last(where: { $0.start <= t }) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(cue.clip.common).font(.title3.weight(.bold)).foregroundStyle(palette.text)
                                Spacer()
                                Text(NightStory.time(cue.clip.time)).foregroundStyle(palette.muted).monospacedDigit()
                            }
                            ProgressView(value: min(1, t / max(1, cues.last?.end ?? 1))).tint(palette.accent)
                        }
                    }
                } else {
                    Text(message ?? player.message ?? (listening ? "Stop listening to play it." : "\(clips.count == 1 ? "One clip" : "\(clips.count) clips in order"), \(clips.count * 3) seconds, made louder so you can hear."))
                        .font(.footnote).foregroundStyle(palette.muted)
                }
            }
            .card(padding: 12)
            .onDisappear { player.stop() }
            .onChange(of: listening) { _, now in if now { player.stop() } }
        }
    }

    private func toggle() async {
        if player.playing != nil { player.stop(); return }
        if made != clips || !FileManager.default.fileExists(atPath: url.path) {
            making = true
            defer { making = false }
            let clips = clips, url = url, folder = RecordingRecord.folder
            let result = await Task.detached { Result { try NightReel.make(clips, folder: folder, to: url) } }.value
            guard case .success(let new) = result, !new.isEmpty else {
                message = "The clips could not be read."
                return
            }
            (cues, made, message) = (new, clips, nil)
        }
        player.toggle(url)
    }
}

/// Listening through the night: what to do, and the button.
private struct TonightCard: View {
    let model: ListenModel
    let started: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let end = model.nightEnd, model.isActive {
                Text("Listening through the night").font(.title3.weight(.bold)).foregroundStyle(palette.text)
                Text("Stops by itself at \(NightStory.time(end)). Let the screen go dark and sleep well.").foregroundStyle(palette.muted)
            } else {
                Text("Listen tonight").font(.title3.weight(.bold)).foregroundStyle(palette.text)
                step("powerplug", "Plug the phone in, by a window that is open a little.")
                step("moon.zzz", "Tap Start and let the screen go dark. It makes no sound and does not buzz.")
                step("sunrise", "It stops by itself at \(NightStory.time(coming.end))\(coming.sunrise == nil ? "" : ", an hour after sunrise"). Then look here.")
                Button {
                    Task {
                        await model.start(night: true)
                        if model.isActive { started() }
                    }
                } label: { Label(model.state == .starting ? "Starting…" : "Start for the night", systemImage: "moon.stars.fill") }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.isActive || model.state == .paused)
                if let why { Text(why).font(.footnote).foregroundStyle(palette.muted) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var coming: Night {
        let here = LocationService.shared.filterLocation?.coordinate
        return Night.coming(.now, latitude: here?.latitude, longitude: here?.longitude)
    }

    private var why: String? {
        switch model.state {
        case .denied: "Birdbrain needs the microphone: allow it in the iPhone’s Settings."
        case .failed(let message): message
        case .listening, .interrupted, .paused: "Stop the listening that is on now first."
        default: AppSettings.shared.autoSaveClips ? nil : "Saving clips is off in Settings, so there will be nothing to play back."
        }
    }

    private func step(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(palette.accent).frame(width: 24)
            Text(text).foregroundStyle(palette.text)
        }
    }
}

/// The night sky over a branch, with the night's birds on it. Dark in both themes: it is night there.
private struct NightScene: View {
    let title: String, line: String
    /// Three at most.
    let birds: [Sitter]
    struct Sitter: Identifiable { let scientific: String, common: String; var id: String { scientific } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let w = size.width, h = size.height
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(colors: [Color(hex: 0x16243F), Color(hex: 0x40607A)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                var state: UInt64 = 11
                func random(_ top: CGFloat) -> CGFloat {
                    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    return top * CGFloat(state >> 40) / CGFloat(1 << 24)
                }
                func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ hex: UInt32) {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: hex)))
                }
                for _ in 0..<80 {
                    let x = random(w), y = random(h * 0.7), r = 0.6 + random(1.1)
                    if x > w * 0.6 || y > h * 0.52 { dot(x, y, r, 0xFFFFFF) } // none behind the words
                }
                dot(w - 52, 50, 26, 0xF6ECD0)
                dot(w - 63, 43, 23, 0x1A2947)
                for i in 0..<9 {
                    let x = w * CGFloat(i) / 8, tall = 34 + random(46), base = h + 6
                    for k in 0..<3 {
                        let y = base - tall + CGFloat(k) * tall * 0.24, half = 9 + CGFloat(k) * 6
                        ctx.fill(Path { p in
                            p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + half, y: y + tall * 0.5)); p.addLine(to: CGPoint(x: x - half, y: y + tall * 0.5)); p.closeSubpath()
                        }, with: .color(Color(hex: 0x1B2F45)))
                    }
                }
                let y = h - 46
                ctx.stroke(Path { p in
                    p.move(to: CGPoint(x: w + 8, y: y - 6)); p.addQuadCurve(to: CGPoint(x: w * 0.3, y: y + 4), control: CGPoint(x: w * 0.62, y: y + 8))
                }, with: .color(Color(hex: 0x0B1220)), style: .init(lineWidth: 8, lineCap: .round))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(.title, weight: .heavy)).lineSpacing(-2)
                Text(line).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(Metrics.s3)
            HStack(spacing: 14) {
                ForEach(birds) { b in
                    BirdArt(shape: .of(b.common), plumage: Plumage.of(b.scientific), width: 62)
                }
            }
            .padding(.trailing, 24).padding(.bottom, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .accessibilityHidden(true)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: 230)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The way in, on Listen: "Last night" in the hours after one, else "Listen tonight".
struct NightRow: View {
    let log: ListenLog
    @Environment(\.palette) private var palette

    /// The latest listened night while it is still this morning's news.
    static func fresh(_ spans: [ListenLog.Span], now: Date) -> ListenedNight? {
        ListenedNight.all(Array(spans.suffix(20))).first.flatMap { n in
            n.night.start < now && now.timeIntervalSince(n.night.end) < 10 * 3600 ? n : nil
        }
    }

    /// Looked at again each minute: it went on saying "Tonight" long after the night had ended (#241).
    var body: some View {
        TimelineView(.everyMinute) { row(now: $0.date) }
    }

    private func row(now: Date) -> some View {
        let last = Self.fresh(log.spans, now: now)
        return NavigationLink(value: NightLink()) {
            HStack(spacing: 12) {
                Image(systemName: "moon.stars.fill").font(.title2).foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(last.map { NightPage.name($0.night, now: now) } ?? "Listen tonight").font(.body.weight(.bold)).foregroundStyle(palette.text)
                    Text(last.map { "\(NightStory.length($0.seconds)) of listening. See who called." } ?? "Hear who calls while you sleep")
                        .font(.subheadline).foregroundStyle(palette.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(palette.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card(padding: 12)
    }
}
