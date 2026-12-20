import AVFoundation
import Observation
import UIKit

/// The Listen screen's state: microphone permission, start/stop, the live level and the windows made so far.
/// Windows are only counted for now; the BirdNET model will take them next (DECISIONS.md #148).
@Observable
final class ListenModel {
    enum State: Equatable {
        case idle
        case starting
        case listening
        /// A call, Siri or an alarm has the microphone.
        case interrupted
        /// Microphone permission was refused; only Settings can change that.
        case denied
        case failed(String)
    }

    private(set) var state: State = .idle
    /// 0–1, for the meter: the level on a -60…0 dBFS scale, smoothed.
    private(set) var meter: Double = 0
    private(set) var windowCount = 0
    /// The newest window's loudest sample, 0–1 (a check that windows carry sound).
    private(set) var lastWindowPeak: Float = 0
    private(set) var inputRate: Double?
    private(set) var startedAt: Date?

    private let capture = MicrophoneCapture()

    init() {
        capture.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

    var isActive: Bool { [.starting, .listening, .interrupted].contains(state) }

    func toggle() async {
        if isActive { stop() } else { await start() }
    }

    func start() async {
        state = .starting
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .denied
            return
        }
        do {
            windowCount = 0
            lastWindowPeak = 0
            try capture.start()
            startedAt = .now
            state = .listening
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        capture.stop()
        state = .idle
        meter = 0
        startedAt = nil
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    private func handle(_ event: MicrophoneCapture.Event) {
        switch event {
        case .level(let rms):
            guard state == .listening else { return }
            let db = 20 * log10(max(Double(rms), 1e-6))
            let target = min(1, max(0, (db + 60) / 60))
            // Rise fast, fall slowly, like a level meter.
            meter = target > meter ? target : meter * 0.85 + target * 0.15
        case .window(let window):
            windowCount += 1
            lastWindowPeak = window.samples.reduce(0) { max($0, abs($1)) }
        case .inputRate(let rate):
            inputRate = rate
        case .interrupted:
            state = .interrupted
            meter = 0
        case .resumed:
            if state == .interrupted { state = .listening }
        case .failed(let message):
            state = .failed(message)
            meter = 0
            startedAt = nil
        }
    }
}
