import AVFoundation

/// Microphone → mono 48 kHz → 150 Hz low-cut → overlapping 3 s windows: the iPhone side of the web app's `AudioEngine`
/// (`src/audio/engine.ts`, DECISIONS.md #148).
///
/// - The audio session uses `.measurement` mode, which turns off the iPhone's voice processing (echo cancellation,
///   noise suppression, automatic gain): the web app asks the browser for the same and often cannot get it.
/// - With the `audio` background mode in Info.plist, capture carries on with the screen off or in another app.
/// - Calls, Siri and alarms interrupt it; it starts again when iOS lets it, however long that takes (#224). A new microphone (headset, external
///   mic) restarts the tap with the new format.
///
/// Events arrive on a private queue; `ListenModel` moves them to the main actor.
nonisolated final class MicrophoneCapture: @unchecked Sendable {
    enum Event: Sendable {
        /// RMS level of the latest buffer, 0–1.
        case level(Float)
        /// The raw sound of the latest buffer, mono 48 kHz (for the live visuals, #164).
        case samples([Float])
        /// A window for the model (low-cut) and the same 3 s of raw sound, for saving (the web app saves raw audio).
        case window(Windower.Window, raw: [Float])
        /// The hardware's own rate (before conversion to 48 kHz), each time capture (re)starts.
        case inputRate(Double)
        /// A call, Siri or an alarm took the microphone.
        case interrupted
        case resumed
        /// Capture ended without being asked to and cannot come back (the error says why).
        case failed(String)
    }

    enum CaptureError: LocalizedError {
        case noMicrophone
        case unsupportedFormat
        var errorDescription: String? {
            switch self {
            case .noMicrophone: "No microphone is available."
            case .unsupportedFormat: "The microphone's audio format is not supported."
            }
        }
    }

    var onEvent: (@Sendable (Event) -> Void)?

    private var engine = AVAudioEngine()
    /// Everything below is touched only on this queue.
    private let queue = DispatchQueue(label: "Birdbrain.MicrophoneCapture")
    private var windower: Windower
    /// The same windows of the raw sound.
    private var rawWindower: Windower
    /// The web app's 150 Hz low-cut, on the windows only (the level reads the raw sound).
    private var lowCut = LowCutFilter()
    /// Settings › Microphone › Low-cut filter (#177): off, BirdNET hears the sound as it is.
    private var useLowCut = true
    private var resampler: MonoResampler?
    private var running = false
    /// Something else has the microphone: `running`, but no sound comes in.
    private var waiting = false
    private var attempts = 0
    private var retry: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    #if DEBUG
    /// Debug builds only: `-birdbrain.fakeMic <file>` plays a sound file, looped, in place of the microphone (the web
    /// app's e2e fake microphone; for trying Listen in the simulator, #169).
    static var fakeFile: String? { UserDefaults.standard.string(forKey: "birdbrain.fakeMic") }
    private var fakeTimer: DispatchSourceTimer?
    #endif

    init(overlapSeconds: Double = BirdNETAudio.defaultOverlapSeconds) {
        windower = Windower(windowSamples: BirdNETAudio.windowSamples,
                            hopSamples: BirdNETAudio.hopSamples(overlapSeconds: overlapSeconds))!
        rawWindower = windower
    }

    /// Settings for the next start (#177): the window overlap and the low-cut. Ignored while running.
    func configure(overlapSeconds: Double, lowCut on: Bool) {
        queue.sync {
            guard !running else { return }
            windower = Windower(windowSamples: BirdNETAudio.windowSamples,
                                hopSamples: BirdNETAudio.hopSamples(overlapSeconds: overlapSeconds))!
            rawWindower = windower
            useLowCut = on
        }
    }

    /// Starts capture. Ask for microphone permission first (`ListenModel` does).
    func start() throws {
        try queue.sync {
            guard !running else { return }
            #if DEBUG
            if let path = Self.fakeFile {
                let clip = try FileImport.decode(URL(fileURLWithPath: path)).samples
                guard !clip.isEmpty else { throw CaptureError.noMicrophone }
                windower.reset(); rawWindower.reset(); lowCut.reset()
                running = true
                onEvent?(.inputRate(Double(BirdNETAudio.sampleRate)))
                var at = 0
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now(), repeating: .milliseconds(85)) // 4,080 samples every 85 ms = 48 kHz
                timer.setEventHandler { [weak self] in
                    let chunk = (0..<4080).map { clip[(at + $0) % clip.count] }
                    at = (at + 4080) % clip.count
                    self?.feed(chunk)
                }
                timer.resume()
                fakeTimer = timer
                return
            }
            #endif
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            // iOS mutes vibration and system sounds while recording unless asked: the bird alert needs them (#153).
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try? session.setPreferredSampleRate(Double(BirdNETAudio.sampleRate))
            try session.setActive(true)
            windower.reset()
            rawWindower.reset()
            lowCut.reset()
            try startEngine()
            running = true
            waiting = false
            observe()
        }
    }

    func stop() {
        queue.sync {
            guard running else { return }
            running = false
            waiting = false
            retry?.cancel()
            #if DEBUG
            if let fakeTimer {
                fakeTimer.cancel()
                self.fakeTimer = nil
                return
            }
            #endif
            removeObservers()
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            resampler = nil
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            // Out of recording, or every Play button would go on saying "Stop listening to play it." (#219).
            // The mode by name: `setCategory` alone leaves `.measurement` on, which plays everything very quietly (#238).
            try? session.setCategory(.soloAmbient, mode: .default)
        }
    }

    // MARK: - On `queue`

    private func startEngine() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noMicrophone }
        guard let resampler = MonoResampler(inputFormat: format) else { throw CaptureError.unsupportedFormat }
        self.resampler = resampler
        // About 85 ms at 48 kHz; iOS may hand over a different size.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            // The tap runs on an audio thread; copy the buffer (iOS may reuse it) and work on our queue, in order.
            guard let copy = buffer.copy() as? AVAudioPCMBuffer else { return }
            self?.queue.async { self?.process(copy) }
        }
        engine.prepare()
        try engine.start()
        onEvent?(.inputRate(format.sampleRate))
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard running, let resampler, buffer.format == resampler.inputFormat else { return }
        feed(resampler.convert(buffer))
    }

    /// Mono 48 kHz sound into the level, the visuals and the windows.
    private func feed(_ samples: [Float]) {
        guard running, !samples.isEmpty else { return }
        var sum: Float = 0
        for s in samples { sum += s * s }
        onEvent?(.level((sum / Float(samples.count)).squareRoot()))
        onEvent?(.samples(samples))
        let raw = rawWindower.push(samples)
        for (i, window) in windower.push(useLowCut ? lowCut.process(samples) : samples).enumerated() {
            onEvent?(.window(window, raw: raw[i].samples))
        }
    }

    /// Back on screen: iOS gives the microphone back to an app in front that it refused in the background.
    func retryNow() {
        queue.async {
            guard self.running, self.waiting else { return }
            self.attempts = 0
            self.restartAfterChange()
        }
    }

    /// Seconds before the next try after `attempt` refusals: an alarm lets go within seconds, a call takes minutes.
    static func retryDelay(_ attempt: Int) -> TimeInterval { min(30, pow(2, Double(max(0, attempt - 1)))) }

    /// iOS's codes for "something else has the sound", in words; nil for anything else.
    static func busyWords(_ error: Error) -> String? {
        let codes: [AVAudioSession.ErrorCode] = [.cannotInterruptOthers, .insufficientPriority, .isBusy, .cannotStartRecording, .siriIsRecording]
        return codes.contains { $0.rawValue == (error as NSError).code }
            ? "Something else is using the microphone, such as a call or an alarm. Try again when it has finished." : nil
    }

    /// A refusal is not the end: before #224 one alarm ended the listen for good.
    private func restartAfterChange() {
        guard running else { return }
        retry?.cancel()
        do {
            try activate()
            try startEngine()
            (waiting, attempts) = (false, 0)
            onEvent?(.resumed)
        } catch CaptureError.unsupportedFormat {
            running = false
            removeObservers()
            onEvent?(.failed("The microphone could not start again: \(CaptureError.unsupportedFormat.localizedDescription)"))
        } catch {
            if !waiting { waiting = true; onEvent?(.interrupted) }
            attempts += 1
            let next = DispatchWorkItem { [weak self] in self?.restartAfterChange() }
            retry = next
            queue.asyncAfter(deadline: .now() + Self.retryDelay(attempts), execute: next)
        }
    }

    private func activate() throws {
        let session = AVAudioSession.sharedInstance()
        do { try session.setActive(true) } catch {
            // In the background iOS refuses (`cannotInterruptOthers`) a session that would silence other apps, even when
            // nothing plays; one that shares the sound may start. Only `.playAndRecord` can share. `start()` goes back.
            guard (error as NSError).code == AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue else { throw error }
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true)
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) {
            [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            queue.async {
                switch type {
                case .began:
                    guard self.running else { return }
                    self.waiting = true
                    self.onEvent?(.interrupted)
                case .ended:
                    // Try even without `.shouldResume`: a bird app should keep listening after a call if iOS allows.
                    self.restartAfterChange()
                @unknown default:
                    break
                }
            }
        })
        // A headset or external mic plugged in or out changes the input format; the engine stops itself.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) {
            [weak self] _ in
            self?.queue.async { self?.restartAfterChange() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: nil) { [weak self] _ in
            self?.queue.async {
                // iOS's audio service died and took the engine with it.
                guard let self, self.running else { return }
                self.removeObservers()
                self.engine = AVAudioEngine()
                try? session.setCategory(.record, mode: .measurement, options: [])
                self.observe()
                self.restartAfterChange()
            }
        })
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}
