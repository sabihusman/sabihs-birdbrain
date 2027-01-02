import CoreLocation
import AVFoundation
import Observation
import SwiftData
import UIKit

/// The Listen screen's state: microphone permission, start/stop, the live level, and BirdNET+ V3.0's verdict on each
/// 3 s window (DECISIONS.md #148, #149), filtered by the location model for where the phone is this week (#150).
@Observable
final class ListenModel {
    enum State: Equatable {
        case idle
        case starting
        case listening
        /// A call, Siri or an alarm has the microphone.
        case interrupted
        /// BirdAmp's ❚❚ (the web app's `pauseListening`, #110): the microphone is off, the session and its birds are
        /// kept, the clock holds; Start carries on and Stop ends it.
        case paused
        /// Microphone permission was refused; only Settings can change that.
        case denied
        case failed(String)
    }

    /// A bird heard since Start, with its best confidence.
    struct HeardBird: Identifiable {
        let species: Species
        var best: Float
        var windows: Int
        var lastHeard: Date
        /// Not usual here only: the best window's start and raw sound, for "Keep this sighting".
        var bestTime: Date?
        var bestAudio: [Float]?
        /// Not usual here only: saved with "Keep this sighting".
        var kept = false
        var id: Int { species.index }
    }

    private(set) var state: State = .idle
    /// Members' species clips (#187): the last 24 s of raw sound, the clip each bird is waiting for (cut once 3.5 s
    /// after its window have arrived, or at Stop), and the windows that found it while they are still in the ring.
    @ObservationIgnored private var clipRing = LiveRing(seconds: 24)
    @ObservationIgnored private var pendingClips: [String: (species: Species, confidence: Double, time: Date, position: Position?, offsetSamples: Int)] = [:]
    @ObservationIgnored private var liveWindows: [String: [(startSec: Double, confidence: Double)]] = [:]

    /// The listening conditions for the last full second (#185): Good, Windy or Too quiet; nil until measured.
    private(set) var conditions: Conditions.Assessment?
    @ObservationIgnored private var conditionsMeter = Conditions.Meter()

    /// 0–1, for the meter: the level on a -60…0 dBFS scale, smoothed.
    private(set) var meter: Double = 0
    private(set) var windowCount = 0
    /// Windows that arrived while the model was still busy with the one before (the web app skips them too, #6).
    private(set) var skipped = 0
    private(set) var inputRate: Double?
    /// When this stretch of listening began (a pause ends a stretch; Start after a pause begins a new one).
    private(set) var startedAt: Date?
    /// Seconds listened in earlier stretches of this session, before a pause.
    private(set) var elapsedBefore: TimeInterval = 0
    /// Where the visuals' clock stood when this stretch began, so a pause does not send the marks back to 0.
    private var segmentBase = 0.0
    /// The day of the first Start in this run of the app: Focus shows its big Start page until then (the web app's
    /// introduction, once per browsing session and day, #83).
    private(set) var firstStartDay: Date?
    /// Birds at or above the threshold in the newest window.
    private(set) var current: [Detection] = []
    /// The newest window's most confident bird, whatever its confidence (shown small, as a hint).
    private(set) var bestGuess: Detection?
    /// The latest window's matches, ranked, for "sounds below your minimum" (#202).
    private(set) var lastRanked: [Detection] = []
    /// Birds heard since Start, most recent first.
    private(set) var heard: [HeardBird] = []
    /// Look-alikes BirdNET also heard in a bird's own windows, with their best confidence, by V3.0's names: for "How sure
    /// is it?" (#220). Only for this listen, and only on the phone.
    private(set) var rivals: [String: [String: Float]] = [:]
    /// This listen's id, as its sightings carry it.
    var session: String { sessionId }
    /// Birds matched at or above the threshold that the location model does not expect here this week: held back
    /// from the lists above, but counted and shown on request, never dropped in silence (the web app's #93).
    private(set) var notUsual: [HeardBird] = []
    /// The location model's confidences for the phone's position and this week; `nil` = no location, no filter.
    private(set) var locationConfidences: [Float]?
    /// The birds to expect here this week, most likely first: the tree of voices' pale birds (#216).
    private(set) var expected: [TreeOfVoices.Expected] = []
    @ObservationIgnored private var expectedTask: Task<Void, Never>?
    /// The BirdNET week the filter was worked out for.
    private(set) var filterWeek: Int?
    /// Where it was worked out (on this phone only, for the checks while listening, #199).
    @ObservationIgnored private var filterPlace: CLLocation?
    /// Every `LocationRefresh.interval` while listening.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    let location = LocationService.shared
    /// Seconds the model took for the newest window.
    private(set) var lastInferenceSeconds: Double?
    private(set) var modelError: String?
    /// Shown once if the phone refuses to save (the web app's `warnSaveFailed`).
    private(set) var saveError: String?
    /// Sightings saved since Start.
    private(set) var savedCount = 0

    /// "● Record" (the web app's `startRecording`, #173): what the microphone hears, raw, until "■ Stop", Stop or Pause.
    @ObservationIgnored private var recordingSamples: [Float] = []
    /// When the recording began; nil when not recording.
    private(set) var recordingStartedAt: Date?
    /// Seconds recorded so far (from the samples, so a pause in the sound never counts).
    private(set) var recordingSeconds: Double = 0
    /// What happened to the last recording: "Saved …", "too short", "reached the limit".
    private(set) var recordingNote: String?
    /// The web app's `Recorder` limit: 10 minutes.
    nonisolated static let maxRecordingSeconds = 600
    var isRecording: Bool { recordingStartedAt != nil }

    /// "Listen tonight" (#219): no sound or vibration for a bird, a clip of each bird every half hour, and Stop by itself
    /// at this time, an hour after sunrise. Nil: an ordinary listen.
    private(set) var nightEnd: Date?
    @ObservationIgnored private var awake = UIBackgroundTaskIdentifier.invalid
    /// The place was known when `nightEnd` was worked out; until then it is 7 in the morning.
    @ObservationIgnored private var nightPlaced = false
    @ObservationIgnored private var nightClips = 0
    /// Owls wait for a second call (#240).
    @ObservationIgnored private var owls = OwlCheck()
    @ObservationIgnored private var unusualOwls = OwlCheck()
    @ObservationIgnored private var clock = StreamClock(start: .now)
    @ObservationIgnored let log: ListenLog

    @ObservationIgnored let store: SightingStore
    /// One id per Start, as the web app's `sessionId`.
    private var sessionId = UUID().uuidString
    /// The phone's fix used for this session's detections (the web app stamps each window with the newest fix).
    private var position: Position?
    /// Which birds count as newly found, for the vibration and sound (#153).
    private var newBirds = NewBirdTracker()
    @ObservationIgnored private let alerter = BirdAlerter.shared
    /// Each bird's last auto-saved clip this session (`lastAutoClip`).
    private var lastAutoClip: [String: (time: Date, confidence: Double)] = [:]

    @ObservationIgnored private let settings = AppSettings.shared
    /// Settings › Identification (#177).
    var threshold: Float { settings.threshold }
    /// The live waveform, spectrogram and confidence timeline (#164).
    let visuals = LiveVisuals()

    private let capture = MicrophoneCapture()
    @ObservationIgnored private let host = BirdModelHost.shared
    private var modelQueue: DispatchQueue { host.queue }
    private var classifier: (any BirdClassifier)? { host.classifier }
    /// The model's name once loaded ("BirdNET+ V3.0", as the web app for accounts; DECISIONS.md #151).
    var modelName: String? { host.name }
    /// The loaded model's species (empty until it has loaded): BirdAmp's NEAR YOU list.
    var allSpecies: [Species] { classifier?.species ?? [] }
    private var busy = false
    /// Asked before every new listen: the free trial or the purchase (#250). `ContentView` sets it.
    @ObservationIgnored var mayListen: () async -> Bool = { true }

    init(store: SightingStore? = nil, log: ListenLog = .shared) {
        self.log = log
        self.store = store ?? SightingStore(context: SightingStore.container.mainContext)
        capture.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        #if DEBUG
        // `-birdbrain.debugHeld YES`: a finished listen with birds held back, to look at (nothing is saved).
        if UserDefaults.standard.bool(forKey: "birdbrain.debugHeld") {
            func bird(_ scientific: String, _ common: String, _ best: Float) -> HeardBird {
                HeardBird(species: Species(index: -1, scientific: scientific, common: common, isBird: true), best: best, windows: 1, lastHeard: .now)
            }
            heard = [bird("Cyanocitta cristata", "Blue Jay", 0.85)] // a tall photo: it must not take the taps above it (#241)
            notUsual = [bird("Turdus merula", "Eurasian Blackbird", 0.88), bird("Corvus corone", "Carrion Crow", 0.83), bird("Parus major", "Great Tit", 0.81)]
            locationConfidences = []
            firstStartDay = .now
        }
        if ShotDemo.scene == "listen" { showShot() }
        #endif
    }

    #if DEBUG
    /// The App Store's picture of listening (#234): the state and made-up birds, with the microphone off and nothing saved.
    private func showShot() {
        heard = ShotDemo.heard
        current = heard.prefix(2).map { Detection(species: $0.species, confidence: $0.best, inRange: true) }
        conditions = Conditions.assess(rmsDb: -32, lowFreqRatio: 0.1)
        firstStartDay = .now
        startedAt = .now.addingTimeInterval(-14 * 60 - 8)
        meter = 0.6
        state = .listening
        Task {
            try? await loadModel()
            await runFilter(at: CLLocation(latitude: ShotDemo.place.latitude, longitude: ShotDemo.place.longitude))
        }
    }
    #endif

    var isActive: Bool { [.starting, .listening, .interrupted].contains(state) }

    func toggle() async {
        if isActive { stop() } else { await start() }
    }

    /// The session's clock: every stretch of listening so far, paused time left out.
    func elapsed(at now: Date) -> TimeInterval {
        elapsedBefore + (startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    /// Whether Focus has shown its big Start page today (#83).
    func focusIntroDone(now: Date = .now, calendar: Calendar = .current) -> Bool {
        firstStartDay.map { calendar.isDate($0, inSameDayAs: now) } ?? false
    }

    /// `night`: "Listen tonight" (#219).
    func start(night: Bool = false) async {
        if state == .paused {
            await resume()
            return
        }
        #if DEBUG
        // Pictures and interface tests over made-up birds never switch the microphone on, whatever gets tapped.
        if ShotDemo.wanted || UserDefaults.standard.bool(forKey: "birdbrain.debugHeld") { return }
        #endif
        guard await mayListen(), state != .starting, !isActive else { return }
        state = .starting
        var allowed = false
        #if DEBUG
        allowed = MicrophoneCapture.fakeFile != nil // a sound file stands in for the microphone
        #endif
        if !allowed { allowed = await AVAudioApplication.requestRecordPermission() }
        guard allowed else {
            state = .denied
            return
        }
        do {
            try await loadModel()
            // Scores worked out with the other model belong to another list of birds (#216).
            if let scores = locationConfidences, scores.count != allSpecies.count { locationConfidences = nil }
            windowCount = 0
            skipped = 0
            current = []
            bestGuess = nil
            lastRanked = []
            heard = []
            rivals = [:]
            notUsual = []
            sessionId = UUID().uuidString
            position = nil
            lastAutoClip = [:]
            newBirds.reset()
            owls.reset()
            unusualOwls.reset()
            visuals.reset()
            conditionsMeter.reset()
            conditions = nil
            savedCount = 0
            saveError = nil
            elapsedBefore = 0
            segmentBase = 0
            resetClips()
            capture.configure(overlapSeconds: settings.overlapSeconds, lowCut: settings.lowCut)
            try capture.start()
            startedAt = .now
            clock = StreamClock(start: .now)
            nightClips = 0
            let here = location.filterLocation?.coordinate
            nightEnd = night ? Night.coming(.now, latitude: here?.latitude, longitude: here?.longitude).end : nil
            nightPlaced = here != nil
            UIDevice.current.isBatteryMonitoringEnabled = true
            if !focusIntroDone() { firstStartDay = .now }
            state = .listening
            Flip.shared.showHint() // once per fresh Start, not after a pause (#174)
            filterPlace = nil
            Task { await updateLocationFilter() }
            startLocationChecks()
        } catch {
            state = .failed(MicrophoneCapture.busyWords(error) ?? error.localizedDescription)
        }
    }

    /// Back on screen: a microphone iOS kept from the app in the background can come back now (#224).
    func backOnScreen() async {
        guard isActive else { return }
        capture.retryNow()
        await refreshLocationFilter(maxAge: 0)
    }

    /// While something else has the microphone nothing keeps the app awake: about half a minute to get it back.
    private func holdAwake(_ on: Bool) {
        if on {
            guard awake == .invalid else { return }
            awake = UIApplication.shared.beginBackgroundTask(withName: "Microphone") { [weak self] in
                MainActor.assumeIsolated { self?.holdAwake(false) }
            }
        } else if awake != .invalid {
            UIApplication.shared.endBackgroundTask(awake)
            awake = .invalid
        }
    }

    func stop() {
        holdAwake(false)
        refreshTask?.cancel()
        finishRecording()
        capture.stop()
        flushClips(final: true)
        log.stopped(session: sessionId, at: .now)
        nightEnd = nil
        state = .idle
        meter = 0
        conditionsMeter.reset()
        conditions = nil
        startedAt = nil
        elapsedBefore = 0
    }

    /// BirdAmp's ❚❚: the microphone is released and nothing is analysed, but the birds, the session and its clock stay.
    func pause() {
        guard state == .listening || state == .interrupted else { return }
        holdAwake(false)
        refreshTask?.cancel()
        finishRecording()
        capture.stop()
        flushClips(final: true)
        log.stopped(session: sessionId, at: .now)
        elapsedBefore = elapsed(at: .now)
        startedAt = nil
        meter = 0
        state = .paused
    }

    /// Start after a pause: the same session carries on (its window times count from the new stretch).
    private func resume() async {
        state = .starting
        do {
            segmentBase = visuals.nowSec
            resetClips() // The capture counts its samples from 0 again.
            capture.configure(overlapSeconds: settings.overlapSeconds, lowCut: settings.lowCut)
            try capture.start()
            startedAt = .now
            clock = StreamClock(start: .now)
            state = .listening
            startLocationChecks()
            Task { await refreshLocationFilter() } // the phone may have moved, or the week changed, while paused
        } catch {
            state = .failed(MicrophoneCapture.busyWords(error) ?? error.localizedDescription)
            elapsedBefore = 0
        }
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    private func loadModel() async throws { try await host.load() }

    /// Finds the phone's position and runs the location model for this BirdNET week. Listening does not wait for it:
    /// until it is ready (or if location is refused) every species can show, as the banner says.
    /// The phone locked right after Start gets no position (iOS gives a "while using" app none in the background), and the
    /// whole listen went unfiltered: the last known place filters until a new one arrives (#225).
    func updateLocationFilter() async {
        if location.picked == nil, let known = location.lastKnown { await runFilter(at: known) }
        guard let here = await place() else { return }
        await runFilter(at: here)
    }

    /// The check every few minutes while listening (#199): a fresh fix for new sightings, and the filter worked out
    /// again only when the phone moved a kilometre or a new BirdNET week began. No fix (in the background iOS gives a
    /// "while using" app none): the filter stays, and only a new week changes it.
    /// `maxAge` 0 asks for a new fix whatever the last one's age (back on screen).
    func refreshLocationFilter(maxAge: TimeInterval = LocationRefresh.maxAge) async {
        guard isActive else { return }
        let here = await place(maxAge: maxAge) ?? filterPlace
        guard let here, isActive else { return }
        if LocationRefresh.needsRefilter(from: filterPlace, weekThen: filterWeek, to: here, weekNow: BirdNETWeek.of(.now)) {
            await runFilter(at: here)
        }
    }

    /// The tree of voices shows the birds to expect before listening starts (#216): loads the model and works out the
    /// filter for a picked place or, when location is already allowed, the phone's; it never asks for location.
    func prepareExpected() async {
        guard !isActive, state != .paused, location.picked != nil || location.isAllowed else { return }
        guard (try? await loadModel()) != nil, !isActive, let here = await place(), !isActive else { return }
        if locationConfidences?.count != allSpecies.count
            || LocationRefresh.needsRefilter(from: filterPlace, weekThen: filterWeek, to: here, weekNow: BirdNETWeek.of(.now)) {
            await runFilter(at: here)
        }
    }

    private func startLocationChecks() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(LocationRefresh.interval))
                guard !Task.isCancelled else { return }
                await self?.refreshLocationFilter()
            }
        }
    }

    /// The filter's place: a picked place (it sets the filter only: sightings keep a real fix, or none, #190), else a
    /// fix of the phone, which also becomes new sightings' position.
    private func place(maxAge: TimeInterval = 5 * 60) async -> CLLocation? {
        if let picked = location.picked {
            position = nil
            return CLLocation(latitude: picked.latitude, longitude: picked.longitude)
        }
        guard let fix = await location.currentLocation(maxAge: maxAge) else { return nil }
        position = Position(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                            accuracy: fix.horizontalAccuracy >= 0 ? fix.horizontalAccuracy : nil, fixTime: fix.timestamp)
        return fix
    }

    private func runFilter(at here: CLLocation) async {
        guard let classifier else { return }
        let lat = here.coordinate.latitude, lon = here.coordinate.longitude
        let week = BirdNETWeek.of(.now)
        let result: Result<[Float], Error> = await withCheckedContinuation { done in
            modelQueue.async { done.resume(returning: Result { try classifier.locationConfidences(latitude: lat, longitude: lon, week: week) }) }
        }
        if case .success(let confidences) = result {
            locationConfidences = confidences
            filterWeek = week
            filterPlace = here
            // The filter does not wait for the year (#236).
            expectedTask?.cancel()
            expectedTask = Task { [weak self] in
                guard let year = await SeasonModel.shared.load(at: here), !Task.isCancelled else { return }
                self?.expected = year.expected(week - 1)
            }
        }
    }

    func banner(open: Bool) -> LocationBanner {
        LocationBanner(hasLocation: locationConfidences != nil, locating: location.status == .locating,
                       heldBack: notUsual.count, open: open)
    }

    /// `time`: when the window began.
    private func analyse(_ window: Windower.Window, raw: [Float], time: Date) {
        guard let classifier else { return }
        if busy {
            skipped += 1
            return
        }
        busy = true
        modelQueue.async { [weak self] in
            let start = Date()
            let result = Result { try classifier.confidences(for: window.samples) }
            let seconds = Date().timeIntervalSince(start)
            Task { @MainActor [weak self] in
                self?.finish(result, seconds: seconds, species: classifier.species, window: window, raw: raw, time: time)
            }
        }
    }

    private func finish(_ result: Result<[Float], Error>, seconds: Double, species: [Species],
                        window: Windower.Window, raw: [Float], time: Date) {
        busy = false
        lastInferenceSeconds = seconds
        guard isActive else { return }
        switch result {
        case .success(let confidences):
            modelError = nil
            let ranked = Detections.ranked(confidences, species: species, location: locationConfidences)
            let checked = owls.check(Detections.selected(ranked, threshold: threshold, includeNonBird: settings.includeNonBird), raw: raw, at: time)
            current = checked.birds
            lastRanked = ranked
            visuals.addResult(startSec: segmentBase + Double(window.offsetSamples) / Double(BirdNETAudio.sampleRate), ranked: ranked, found: current)
            bestGuess = ranked.first { $0.species.isBird && $0.inRange }
            let held = unusualOwls.check(Detections.selected(ranked, threshold: threshold, applyLocation: false,
                                                             includeNonBird: settings.includeNonBird).filter { !$0.inRange }, raw: [], at: time).birds
            let now = Date.now
            for m in checked.earlier { Self.add(m.detection, at: m.time, to: &heard) }
            for d in current { Self.add(d, at: now, to: &heard) }
            noteRivals(ranked)
            for d in held {
                Self.add(d, at: now, to: &notUsual)
                if let i = notUsual.firstIndex(where: { $0.species == d.species }),
                   notUsual[i].bestAudio == nil || d.confidence >= notUsual[i].best {
                    notUsual[i].bestTime = time
                    notUsual[i].bestAudio = raw
                }
            }
            dropOldAudio()
            let kept = Set(notUsual.filter(\.kept).map(\.species))
            let found = newBirds.check((current + held.filter { kept.contains($0.species) }).map(\.species.scientific), at: time)
            if !found.isEmpty, nightEnd == nil { alerter.birdFound() } // nobody is woken by a robin (#219)
            for m in checked.earlier { save([m.detection], keptAgain: [], time: m.time, raw: m.raw, offsetSamples: nil) }
            save(current, keptAgain: held.filter { kept.contains($0.species) }, time: time, raw: raw, offsetSamples: window.offsetSamples)
            keepLog(from: time)
        case .failure(let error):
            modelError = error.localizedDescription
        }
    }

    /// Remembers which look-alikes were heard in the same window as each bird shown (#220).
    private func noteRivals(_ ranked: [Detection]) {
        for d in current {
            let bird = BirdNames.v3(d.species).scientific, alike = Set(SoundAlikes.alike(bird).map(\.scientific))
            guard !alike.isEmpty else { continue }
            for r in ranked where r.confidence >= Evidence.rivalFloor {
                let other = BirdNames.v3(r.species).scientific
                if alike.contains(other) { rivals[bird, default: [:]][other] = max(r.confidence, rivals[bird]?[other] ?? 0) }
            }
        }
    }

    /// Notes that this window was listened to, and ends a night's listening when its time has come (#219).
    private func keepLog(from time: Date) {
        let device = UIDevice.current, here = location.filterLocation?.coordinate
        let end = time.addingTimeInterval(Double(BirdNETAudio.windowSeconds))
        log.heard(from: time, to: end, session: sessionId, night: nightEnd != nil, latitude: here?.latitude, longitude: here?.longitude,
                  battery: device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil,
                  charging: device.batteryState == .charging || device.batteryState == .full)
        if nightEnd != nil, !nightPlaced, let here {
            nightEnd = Night.coming(time, latitude: here.latitude, longitude: here.longitude).end
            nightPlaced = true
        }
        if let nightEnd, end >= nightEnd { stop() }
    }

    /// "Not usual here" keeps each bird's best 3 s for "Keep this sighting", half a megabyte each: over a night, only for
    /// the 20 surest.
    private func dropOldAudio() {
        let withSound = notUsual.indices.filter { notUsual[$0].bestAudio != nil }
        guard withSound.count > 20, let least = withSound.min(by: { notUsual[$0].best < notUsual[$1].best }) else { return }
        notUsual[least].bestAudio = nil
    }

    /// Saves a window's birds as detections and sightings, with its raw sound when the web app's clip rule says so
    /// (DECISIONS.md #152). Birds kept with "Keep this sighting" count as sightings for the rest of the session.
    /// `offsetSamples` nil: an owl's first call, saved late (#240); its sound may have left the ring the species clips are cut from.
    private func save(_ shown: [Detection], keptAgain: [Detection], time: Date, raw: [Float], offsetSamples: Int?) {
        var birds = shown.map { SightingStore.Heard(species: $0.species, confidence: Double($0.confidence)) }
        birds += keptAgain.map { SightingStore.Heard(species: $0.species, confidence: Double($0.confidence), soundOnly: true) }
        guard let best = birds.max(by: { $0.confidence < $1.confidence }) else { return }
        let key = best.species.scientific
        var clip: (samples: [Float], name: String)?
        let last = lastAutoClip[key]
        let better = SightingRules.shouldAutoSaveClip(last: last, confidence: best.confidence, minConfidence: Double(threshold), now: time)
        if settings.autoSaveClips, better || (nightEnd != nil && NightClips.extra(last: last?.time, now: time, saved: nightClips)) {
            lastAutoClip[key] = (time, max(best.confidence, last?.confidence ?? 0))
            nightClips += 1
            clip = (raw, SightingRules.autoClipName(best.species.common))
        }
        do {
            let saved = try store.saveLive(birds, time: time, position: position, sessionId: sessionId,
                                           model: modelTag, clip: clip)
            savedCount += saved.count
            if Clips.collecting, let offsetSamples {
                for d in shown { queueClip(d, time: time, offsetSamples: offsetSamples) }
            }
        } catch {
            if saveError == nil { saveError = "Couldn’t save sightings (\(error.localizedDescription)). Identifying still works." }
        }
    }

    private var modelTag: String { host.tag }

    // MARK: Species clips (#187; the web app's queueLiveClip / flushPendingClips)

    private func resetClips() {
        clipRing.reset()
        pendingClips = [:]
        liveWindows = [:]
    }

    /// Remembers a found bird whose clip is cut once the sound after its window has arrived; a more confident find of
    /// the same bird takes the place of the waiting one, and one no better than the bird's kept clip is not waited for.
    private func queueClip(_ d: Detection, time: Date, offsetSamples: Int) {
        let sci = d.species.scientific, confidence = Double(d.confidence)
        let oldest = Double(clipRing.start) / Double(BirdNETAudio.sampleRate)
        liveWindows[sci, default: []].removeAll { $0.startSec + Clips.windowSeconds <= oldest }
        liveWindows[sci, default: []].append((Double(offsetSamples) / Double(BirdNETAudio.sampleRate), confidence))
        if let waiting = pendingClips[sci] {
            guard Clips.shouldReplace(existing: waiting.confidence, candidate: confidence) else { return }
        } else {
            guard Clips.shouldReplace(existing: store.clip(for: sci)?.confidence, candidate: confidence) else { return }
        }
        pendingClips[sci] = (d.species, confidence, time, position, offsetSamples)
    }

    /// Cuts and offers the clips whose 3.5 s after the window have arrived (or all of them, at Stop or Pause).
    private func flushClips(final: Bool) {
        let rate = Double(BirdNETAudio.sampleRate)
        let pad = Int(((Clips.maxSeconds - Clips.windowSeconds) / 2 * rate).rounded())
        for (sci, p) in pendingClips {
            let windowEnd = p.offsetSamples + BirdNETAudio.windowSamples
            if !final && windowEnd + pad > clipRing.end { continue }
            pendingClips[sci] = nil
            let range = Clips.range(focus: .init(start: Double(p.offsetSamples) / rate, end: Double(windowEnd) / rate),
                                    available: .init(start: Double(clipRing.start) / rate, end: Double(clipRing.end) / rate))
            guard let samples = clipRing.slice(from: Int((range.start * rate).rounded()), count: Int(((range.end - range.start) * rate).rounded())) else { continue }
            let windows = Clips.windowsInClip((liveWindows[sci] ?? []) + [(Double(p.offsetSamples) / rate, p.confidence)], range: range)
            try? store.offerClip(.init(species: p.species, confidence: p.confidence, time: p.time, position: p.position, source: "live",
                                       recordingId: nil, windows: windows, samples: samples))
        }
    }

    /// "● Record" / "■ Stop": starts saving what the microphone hears, or saves it to Recordings.
    func toggleRecording() {
        if isRecording { finishRecording() } else { startRecording() }
    }

    func startRecording() {
        guard state == .listening || state == .interrupted, !isRecording else { return }
        recordingSamples = []
        recordingSamples.reserveCapacity(BirdNETAudio.sampleRate * 60)
        recordingSeconds = 0
        recordingNote = nil
        recordingStartedAt = .now
    }

    /// Saves the recording as "Recording <date and time>" (source "mic", not analysed yet), as the web app's
    /// `stopRecording`; under half a second is not kept.
    func finishRecording(limitReached: Bool = false) {
        guard let started = recordingStartedAt else { return }
        let samples = recordingSamples
        recordingSamples = []
        recordingStartedAt = nil
        recordingSeconds = 0
        let seconds = Double(samples.count) / Double(BirdNETAudio.sampleRate)
        guard seconds >= 0.5 else {
            recordingNote = "Recording was too short to save."
            return
        }
        let name = Self.recordingName(started)
        do {
            _ = try store.saveRecording(samples, name: name, time: started, position: position, source: "mic")
            try store.context.save()
            recordingNote = (limitReached ? "Recording reached the 10 minute limit and was saved. " : "")
                + "Saved “\(name)” (\(Self.duration(seconds))). Find it under Recordings."
        } catch {
            recordingNote = "Couldn’t save the recording (\(error.localizedDescription))."
        }
    }

    /// "Recording Dec 20, 2026 at 2:25 PM", as the web app names it.
    nonisolated static func recordingName(_ date: Date) -> String {
        "Recording \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    /// "0:12", "1:05:00".
    nonisolated static func duration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "Keep this sighting": saves a held-back bird's best window as a sighting verified by sound only (#93).
    func keep(_ bird: HeardBird) {
        guard let i = notUsual.firstIndex(where: { $0.species == bird.species }), !notUsual[i].kept else { return }
        let time = notUsual[i].bestTime ?? .now
        let clip = notUsual[i].bestAudio.map { ($0, SightingRules.autoClipName(bird.species.common)) }
        do {
            try store.saveLive([SightingStore.Heard(species: bird.species, confidence: Double(bird.best), soundOnly: true)],
                               time: time, position: position, sessionId: sessionId, model: modelTag, clip: clip)
            notUsual[i].kept = true
            notUsual[i].bestAudio = nil
            savedCount += 1
        } catch {
            saveError = "Couldn’t save that sighting (\(error.localizedDescription))."
        }
    }

    /// Counts a detection into a list of birds, moving the bird to the top.
    private static func add(_ d: Detection, at time: Date, to list: inout [HeardBird]) {
        if let i = list.firstIndex(where: { $0.species == d.species }) {
            var bird = list.remove(at: i)
            bird.best = max(bird.best, d.confidence)
            bird.windows += 1
            bird.lastHeard = time
            list.insert(bird, at: 0)
        } else {
            list.insert(HeardBird(species: d.species, best: d.confidence, windows: 1, lastHeard: time), at: 0)
        }
    }

    private func handle(_ event: MicrophoneCapture.Event) {
        switch event {
        case .level(let rms):
            guard state == .listening else { return }
            let db = 20 * log10(max(Double(rms), 1e-6))
            let target = min(1, max(0, (db + 60) / 60))
            // Rise fast, fall slowly, like a level meter.
            meter = target > meter ? target : meter * 0.85 + target * 0.15
        case .samples(let samples):
            // With the screen off nobody sees them, and working them out all night would cost battery (#219).
            if UIApplication.shared.applicationState == .background { visuals.skip(samples.count) } else { visuals.push(samples) }
            if Clips.collecting {
                clipRing.push(samples)
                if !pendingClips.isEmpty { flushClips(final: false) }
            }
            // Raw sound, so the verdict sees the rumble the low-cut would hide (the web app's raw tap, #25).
            if state == .listening, let latest = conditionsMeter.push(samples).last, latest != conditions { conditions = latest }
            if isRecording {
                recordingSamples += samples
                recordingSeconds = Double(recordingSamples.count) / Double(BirdNETAudio.sampleRate)
                if recordingSamples.count >= Self.maxRecordingSeconds * BirdNETAudio.sampleRate { finishRecording(limitReached: true) }
            }
        case .window(let window, let raw):
            windowCount += 1
            let time = clock.began(end: Double(window.offsetSamples + BirdNETAudio.windowSamples) / Double(BirdNETAudio.sampleRate),
                                   seconds: Double(BirdNETAudio.windowSeconds), now: .now)
            analyse(window, raw: raw, time: time)
        case .inputRate(let rate):
            inputRate = rate
        case .interrupted:
            guard state == .listening || state == .interrupted else { return } // stopped meanwhile
            holdAwake(true)
            state = .interrupted
            meter = 0
        case .resumed:
            holdAwake(false)
            if state == .interrupted { state = .listening }
        case .failed(let message):
            holdAwake(false)
            finishRecording()
            nightEnd = nil
            state = .failed(message)
            meter = 0
            startedAt = nil
        }
    }
}
