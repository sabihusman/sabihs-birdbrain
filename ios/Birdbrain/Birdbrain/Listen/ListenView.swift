import SwiftUI

/// Listen, in the web app's look (Focus layout, design guide §5; DECISIONS.md #148–#150, #156): the Ready card with
/// the one big round button, the listening panel while the microphone is on, then a card per bird with its picture.
struct ListenView: View {
    let model: ListenModel
    @State private var showNotUsual = false
    /// Stays open for the session once opened, as on the web app.
    @State private var howOpen = false
    /// While the visuals are open and on screen, a new bird card above them must not move them (#169): the page is
    /// scrolled by exactly the height that was added. (#166's `scrollPosition(id:)` pulled the page back every window.)
    @State private var scroll = ScrollPosition()
    @State private var offsetY: CGFloat = 0
    /// A finger is on the page or it is still coasting: no correction then, it would cut the scroll short.
    @State private var scrolling = false
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: Metrics.s3) {
                        let hasResults = model.isActive || !model.heard.isEmpty || !model.notUsual.isEmpty
                        if model.isActive {
                            listeningPanel.id("panel")
                        } else {
                            // With nothing else on screen the Ready card takes the room, its button in the middle (#162).
                            readyCard.frame(maxHeight: hasResults ? nil : .infinity).id("ready")
                        }
                        if hasResults {
                            locationLine.id("location")
                            results.id("results")
                            Spacer(minLength: 0)
                        }
                        howItWorks.id("how")
                            .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("listen")).minY }) { old, new in
                                let delta = new - old
                                // Only while listening with the visuals open and in view; closed, a new card shows as before.
                                guard howOpen, model.isActive, !scrolling, abs(delta) > 0.5, old - offsetY < geo.size.height else { return }
                                // After this layout pass: at the bottom of the page there is nowhere to scroll to until
                                // the page has grown (seen in the simulator: the correction was lost one run in two).
                                let target = max(0, offsetY + delta)
                                DispatchQueue.main.async { scroll.scrollTo(y: target) }
                            }
                        credit.id("credit")
                    }
                    .coordinateSpace(.named("listen"))
                    .padding(Metrics.s3)
                    .frame(maxWidth: 560)
                    .frame(minHeight: geo.size.height)
                    .frame(maxWidth: .infinity)
                }
                .scrollPosition($scroll)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in offsetY = y }
                .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            }
            .background(palette.page)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Species.self) { SpeciesPage(species: $0) }
        }
    }

    // MARK: Ready

    private var readyCard: some View {
        VStack(alignment: .leading, spacing: Metrics.s3) {
            HStack(spacing: 12) {
                Image(systemName: readyIcon).font(.title2).foregroundStyle(readyTint)
                Text(readyTitle).font(.system(size: 32, weight: .bold)).foregroundStyle(palette.text)
            }
            Text(readyText).font(.title3).foregroundStyle(palette.muted)
            Spacer(minLength: Metrics.s2)
            startButton.frame(maxWidth: .infinity)
            Spacer(minLength: Metrics.s2)
            if model.state == .denied {
                Button("Allow the microphone in Settings") { model.openSettings() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if let seconds = model.lastInferenceSeconds, model.state == .idle {
                Text("Last window analysed in \(Int((seconds * 1000).rounded())) ms.")
                    .foregroundStyle(palette.muted)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card(padding: Metrics.s4)
    }

    private var readyTitle: String {
        switch model.state {
        case .denied: "Mic blocked"
        case .failed: "Something went wrong"
        case .starting: "Starting…"
        default: "Ready"
        }
    }

    private var readyIcon: String {
        switch model.state {
        case .denied, .failed: "exclamationmark.triangle"
        default: "checkmark"
        }
    }

    private var readyTint: Color { [.denied].contains(model.state) || isFailed ? palette.error : palette.accent }

    private var isFailed: Bool { if case .failed = model.state { true } else { false } }

    private var readyText: String {
        switch model.state {
        case .denied: "Birdbrain needs the microphone to hear birds."
        case .failed(let message): message
        default: "Point the bottom of your phone toward the sound."
        }
    }

    /// The one filled button on the screen: a big accent circle with a soft ring, the mic and "Start listening".
    private var startButton: some View {
        Button {
            Task { await model.toggle() }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "mic").font(.system(size: 44, weight: .regular))
                Text("Start listening").font(.title3.weight(.bold))
            }
            .foregroundStyle(palette.onAccent)
            .frame(width: 220, height: 220)
            .background(Circle().fill(palette.accent))
            .padding(9)
            .background(Circle().fill(palette.accent.opacity(0.22)))
        }
        .buttonStyle(.plain)
        .disabled(model.state == .starting)
        .accessibilityHint("Starts listening with the microphone")
    }

    // MARK: Listening

    /// The darker panel shown only while the microphone is on.
    private var listeningPanel: some View {
        VStack(alignment: .leading, spacing: Metrics.s3) {
            HStack(spacing: 8) {
                Circle().fill(model.state == .interrupted ? palette.warn : palette.live).frame(width: 10, height: 10)
                if let startedAt = model.startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text("\(model.state == .interrupted ? "Paused" : "Listening") · \(Text(Self.elapsed(from: startedAt, to: context.date)).bold())")
                            .monospacedDigit()
                    }
                } else {
                    Text("Starting…")
                }
                Spacer()
            }
            .font(.title3)
            LevelMeter(value: model.meter, fill: palette.live, track: palette.onPanel.opacity(0.18))
                .frame(height: 10)
                .accessibilityLabel("Sound level")
                .accessibilityValue("\(Int(model.meter * 100)) percent")
            Text(model.state == .interrupted ? "Another app has the microphone; listening carries on when it lets go."
                                             : "Keeps listening with the screen off.")
                .font(.subheadline).foregroundStyle(palette.onPanel.opacity(0.8))
            Button { model.stop() } label: {
                Text("Stop listening").font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(palette.onPanel.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(palette.onPanel)
        .padding(Metrics.s4)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(palette.panel))
    }

    // MARK: Results

    private var results: some View {
        VStack(alignment: .leading, spacing: Metrics.s3) {
            if model.isActive && model.current.isEmpty {
                Text(nowHint).font(.subheadline).foregroundStyle(palette.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(model.heard) { bird in
                NavigationLink(value: bird.species) {
                    ResultCard(species: bird.species, confidence: bird.best, windows: bird.windows, lastHeard: bird.lastHeard,
                               live: model.current.contains { $0.species == bird.species })
                }
                .buttonStyle(.plain)
            }
            if showNotUsual && !model.notUsual.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.s2) {
                    Text(LocationBanner.notUsualSubtitle).font(.headline).foregroundStyle(palette.text)
                    ForEach(model.notUsual) { bird in
                        HStack(spacing: Metrics.s2) {
                            NavigationLink(value: bird.species) {
                                BirdLine(species: bird.species, confidence: bird.best,
                                         note: bird.windows == 1 ? "Heard once" : "Heard \(bird.windows) times")
                            }
                            .buttonStyle(.plain)
                            // The web app's KEEP_SIGHTING / KEPT_SIGHTING.
                            Button(bird.kept ? "Kept" : "Keep this sighting") { model.keep(bird) }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).frame(minHeight: 36)
                                .background(Capsule().stroke(palette.line))
                                .disabled(bird.kept)
                        }
                    }
                }
                .card()
            }
            if let error = model.saveError ?? model.modelError {
                Text(error).font(.footnote).foregroundStyle(palette.error)
            }
            if model.savedCount > 0 {
                Text("Saved to Sightings: \(model.savedCount) window\(model.savedCount == 1 ? "" : "s") · kept on this phone only")
                    .font(.footnote).foregroundStyle(palette.muted)
            }
        }
    }

    /// What the location filter is doing (the web app's banner), as a chip, with "show / hide" for birds held back.
    private var locationLine: some View {
        let banner = model.banner(open: showNotUsual)
        return HStack(spacing: 6) {
            Image(systemName: banner.kind == .none ? "location.slash" : "location")
            Text(banner.text)
            if let count = banner.count {
                Button(count) { showNotUsual.toggle() }.foregroundStyle(palette.accent).bold()
            }
            if model.location.status == .denied {
                Button("Allow in Settings") { model.openSettings() }.foregroundStyle(palette.accent)
            }
        }
        .font(.footnote)
        .foregroundStyle(palette.muted)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Capsule().fill(palette.surface2))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nowHint: String {
        guard let guess = model.bestGuess, guess.confidence >= 0.1 else { return "No bird above \(Int(model.threshold * 100))% right now." }
        return "No bird above \(Int(model.threshold * 100))% right now. Closest: \(guess.species.common), "
            + "\(Int((guess.confidence * 100).rounded()))%."
    }

    // MARK: Details

    /// The technical details, collapsed, as the web app keeps them behind "How BirdNET decides".
    private var howItWorks: some View {
        DisclosureGroup("How BirdNET decides", isExpanded: $howOpen) {
            if model.isActive || !model.visuals.points.isEmpty {
                LiveVisualsView(visuals: model.visuals, threshold: model.threshold).padding(.top, Metrics.s2)
            } else {
                Text("Start listening to see the live spectrogram and the 3D view here.")
                    .font(.footnote).foregroundStyle(palette.muted).padding(.top, Metrics.s2)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Microphone › 48 kHz › 3 s windows › \(model.modelName ?? "BirdNET") › location filter › result")
                Text("3 s windows: \(model.windowCount), a new one every 1.5 s" + (model.skipped > 0 ? " · \(model.skipped) skipped while busy" : ""))
                if let seconds = model.lastInferenceSeconds {
                    Text("\(model.modelName ?? "BirdNET") took \(Int((seconds * 1000).rounded())) ms for the last window")
                }
                if let rate = model.inputRate { Text("Microphone: \(Int(rate / 1000)) kHz, converted to 48 kHz") }
                if let week = model.filterWeek { Text("Location filter: where you are, BirdNET week \(week) of 48") }
                Text("Results are guesses: always check the confidence.")
            }
            .font(.footnote).foregroundStyle(palette.muted).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Metrics.s2)
        }
        .tint(palette.text)
        .card()
    }

    /// The source credit (design guide §5): small, muted, the source named as a link.
    private var credit: some View {
        // One sentence, so it wraps as text at large sizes; the source's name is an underlined link (guide §5).
        Text(creditText)
            .font(.caption)
            .foregroundStyle(palette.muted)
            .tint(palette.muted)
            .multilineTextAlignment(.center)
    }

    private var creditText: AttributedString {
        var text = AttributedString("Bird identification by ")
        var link = AttributedString("BirdNET")
        link.link = URL(string: "https://birdnet.cornell.edu/")
        link.underlineStyle = .single
        text += link
        text += AttributedString(model.modelName == "BirdNET V2.4" ? " V2.4 (CC BY-NC-SA 4.0)" : " + V3.0 (Apache 2.0)")
        return text
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A bird found while listening, as the web app's result card: its Wikipedia picture, colour dot and name,
/// scientific name, best confidence, how often and when.
private struct ResultCard: View {
    let species: Species
    let confidence: Float
    let windows: Int
    let lastHeard: Date
    let live: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            BirdPicture(species: species).frame(height: 190).clipShape(RoundedRectangle(cornerRadius: Metrics.controlRadius))
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 4).fill(species.color.color).frame(width: 18, height: 18)
                Text(species.common).font(.system(size: 24, weight: .semibold)).foregroundStyle(palette.text)
                if live { Text("now").font(.caption.weight(.bold)).foregroundStyle(palette.accent) }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(palette.muted)
            }
            Text(species.scientific).italic().font(.subheadline).foregroundStyle(palette.muted)
            TimelineView(.periodic(from: lastHeard, by: 10)) { context in
                Text("best \(Text("\(Int((confidence * 100).rounded()))%").bold()) · \(windows == 1 ? "Heard once" : "Heard \(windows) times") · \(Self.ago(lastHeard, context.date))")
                    .font(.subheadline).foregroundStyle(palette.muted).monospacedDigit()
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    /// "just now", "0:40 ago", as the web app's cards say it.
    static func ago(_ date: Date, _ now: Date) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 10 { return "just now" }
        return s < 3600 ? String(format: "%d:%02d ago", s / 60, s % 60) : date.formatted(date: .omitted, time: .shortened)
    }
}

/// A bird on one line: colour dot, names, confidence.
private struct BirdLine: View {
    let species: Species
    let confidence: Float
    var note: String?
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(species.color.color).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(species.common).foregroundStyle(palette.text)
                Text(species.scientific).font(.caption).italic().foregroundStyle(palette.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Int((confidence * 100).rounded()))%").monospacedDigit().foregroundStyle(palette.text)
                if let note { Text(note).font(.caption).foregroundStyle(palette.muted) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A bird's Wikipedia picture (cached), or the sage tile with a bird outline while there is none.
struct BirdPicture: View {
    let species: Species
    @State private var url: URL?
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            palette.surface2
            Image(systemName: "bird").font(.system(size: 40)).foregroundStyle(palette.muted.opacity(0.6))
            if let url {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear }
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: species.scientific) {
            if case .ok(let s) = await WikiClient().summary(for: species), let source = s.thumbnail?.source {
                url = URL(string: source)
            }
        }
    }
}

/// A horizontal bar for the live level, 0–1.
private struct LevelMeter: View {
    let value: Double
    let fill: Color
    let track: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill)
                    .frame(width: geo.size.width * value)
                    .animation(reduceMotion ? nil : .linear(duration: 0.08), value: value)
            }
        }
    }
}
