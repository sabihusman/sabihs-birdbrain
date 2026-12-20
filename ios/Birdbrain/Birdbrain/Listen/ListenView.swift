import SwiftUI

/// First Listen screen: Start/Stop, a live level meter and the windows made so far (DECISIONS.md #148).
struct ListenView: View {
    @State private var model = ListenModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Spacer()
                statusText
                LevelMeter(value: model.meter)
                    .frame(height: 14)
                    .padding(.horizontal, 32)
                    .accessibilityLabel("Sound level")
                    .accessibilityValue("\(Int(model.meter * 100)) percent")
                startButton
                details
                Spacer()
            }
            .padding()
            .navigationTitle("Listen")
        }
    }

    @ViewBuilder private var statusText: some View {
        switch model.state {
        case .idle:
            Text("Tap Start to listen for birds.").foregroundStyle(.secondary)
        case .starting:
            Text("Starting the microphone…").foregroundStyle(.secondary)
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
                .frame(width: 150, height: 150)
                .background(Circle().fill(model.isActive ? Color.red : Color.accentColor))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(model.state == .starting)
        .accessibilityHint(model.isActive ? "Stops listening" : "Starts listening with the microphone")
    }

    private var details: some View {
        VStack(spacing: 6) {
            Text("3 s windows: \(model.windowCount), a new one every 1.5 s")
            if model.windowCount > 0 {
                Text("Loudest sound in the last window: \(Int(model.lastWindowPeak * 100))%")
            }
            if let rate = model.inputRate {
                Text("Microphone: \(Int(rate / 1000)) kHz, converted to 48 kHz")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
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
