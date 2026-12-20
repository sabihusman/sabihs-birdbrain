import SwiftUI

/// Listen: Start/Stop, a live level meter, the birds in the newest 3 s window and the birds heard since Start
/// (DECISIONS.md #148, #149).
struct ListenView: View {
    @State private var model = ListenModel()
    @State private var showNotUsual = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    statusText
                    LevelMeter(value: model.meter)
                        .frame(height: 14)
                        .padding(.horizontal, 32)
                        .accessibilityLabel("Sound level")
                        .accessibilityValue("\(Int(model.meter * 100)) percent")
                    startButton
                    if model.isActive || !model.heard.isEmpty || !model.notUsual.isEmpty {
                        locationLine
                        results
                    }
                    details
                }
                .padding()
            }
            .navigationTitle("Listen")
            .navigationDestination(for: Species.self) { SpeciesPage(species: $0) }
        }
    }

    @ViewBuilder private var statusText: some View {
        switch model.state {
        case .idle:
            Text(model.heard.isEmpty ? "Tap Start to listen for birds." : "Stopped.").foregroundStyle(.secondary)
        case .starting:
            Text("Starting…").foregroundStyle(.secondary)
        case .listening:
            if let startedAt = model.startedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    Text("Listening · \(Self.elapsed(from: startedAt, to: context.date))")
                        .monospacedDigit()
                }
            }
        case .interrupted:
            Text("Paused: another app is using the microphone.").foregroundStyle(.orange)
        case .denied:
            VStack(spacing: 12) {
                Text("Birdbrain can't use the microphone.")
                Button("Allow it in Settings") { model.openSettings() }
            }
        case .failed(let message):
            Text(message).foregroundStyle(.red).multilineTextAlignment(.center)
        }
    }

    private var startButton: some View {
        Button {
            Task { await model.toggle() }
        } label: {
            Text(model.isActive ? "Stop" : "Start")
                .font(.title2.bold())
                .frame(width: 120, height: 120)
                .background(Circle().fill(model.isActive ? Color.red : Color.accentColor))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(model.state == .starting)
        .accessibilityHint(model.isActive ? "Stops listening" : "Starts listening with the microphone")
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.isActive {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Now").font(.headline)
                    if model.current.isEmpty {
                        Text(nowHint).font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        ForEach(model.current) { d in
                            NavigationLink(value: d.species) { BirdRow(species: d.species, confidence: d.confidence) }
                        }
                    }
                }
            }
            if !model.heard.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Heard since Start").font(.headline)
                    ForEach(model.heard) { bird in
                        NavigationLink(value: bird.species) {
                            BirdRow(species: bird.species, confidence: bird.best,
                                    note: bird.windows == 1 ? "once" : "\(bird.windows) times")
                        }
                    }
                }
            }
            if showNotUsual && !model.notUsual.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(LocationBanner.notUsualSubtitle).font(.headline)
                    ForEach(model.notUsual) { bird in
                        HStack {
                            NavigationLink(value: bird.species) {
                                BirdRow(species: bird.species, confidence: bird.best,
                                        note: bird.windows == 1 ? "once" : "\(bird.windows) times")
                            }
                            // The web app's KEEP_SIGHTING / KEPT_SIGHTING.
                            Button(bird.kept ? "Kept" : "Keep this sighting") { model.keep(bird) }
                                .buttonStyle(.bordered)
                                .font(.caption)
                                .disabled(bird.kept)
                        }
                    }
                }
                .opacity(0.75)
            }
            if let error = model.saveError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if model.savedCount > 0 {
                Text("Saved to Sightings: \(model.savedCount) window\(model.savedCount == 1 ? "" : "s")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let error = model.modelError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the location filter is doing (the web app's banner), with "show / hide" for birds held back.
    @ViewBuilder private var locationLine: some View {
        let banner = model.banner(open: showNotUsual)
        HStack(spacing: 6) {
            Image(systemName: banner.kind == .none ? "location.slash" : "location")
            Text(banner.text)
            if let count = banner.count {
                Button(count) { showNotUsual.toggle() }
            }
            if model.location.status == .denied {
                Button("Allow in Settings") { model.openSettings() }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.plain) // bird rows open their species page but read as rows, not blue links
    }

    private var nowHint: String {
        guard let guess = model.bestGuess, guess.confidence >= 0.1 else { return "No bird above \(Int(model.threshold * 100))%." }
        return "No bird above \(Int(model.threshold * 100))%. Closest: \(guess.species.common), "
            + "\(Int((guess.confidence * 100).rounded()))%."
    }

    private var details: some View {
        VStack(spacing: 6) {
            Text("3 s windows: \(model.windowCount), a new one every 1.5 s"
                 + (model.skipped > 0 ? " · \(model.skipped) skipped while busy" : ""))
            if let seconds = model.lastInferenceSeconds {
                Text("\(model.modelName ?? "BirdNET") took \(Int((seconds * 1000).rounded())) ms for the last window")
            }
            if let rate = model.inputRate {
                Text("Microphone: \(Int(rate / 1000)) kHz, converted to 48 kHz")
            }
            if let week = model.filterWeek {
                Text("Location filter: where you are, BirdNET week \(week) of 48")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .monospacedDigit()
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A bird with its colour dot (the web app's colour for that species), names and confidence.
private struct BirdRow: View {
    let species: Species
    let confidence: Float
    var note: String?

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(species.color.color).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(species.common).font(.body)
                Text(species.scientific).font(.caption).italic().foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Int((confidence * 100).rounded()))%").font(.body.monospacedDigit())
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A horizontal bar for the live level, 0–1.
private struct LevelMeter: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(value > 0.9 ? Color.red : Color.green)
                    .frame(width: geo.size.width * value)
                    .animation(.linear(duration: 0.08), value: value)
            }
        }
    }
}

#Preview {
    ListenView()
}
