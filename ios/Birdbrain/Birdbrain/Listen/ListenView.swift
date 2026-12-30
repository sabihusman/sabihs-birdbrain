import SwiftData
import SwiftUI

/// Listen in the web app's three layouts (DECISIONS.md #40, #59, #83, #110; on the iPhone #156, #162, #172), picked
/// with the "Layout: …" button or in Settings:
/// - Consolidated: the Ready card with the big round button, the listening panel on top while the microphone is on,
///   then a card per bird and "How BirdNET decides".
/// - Focus (first run): the big Start page once a day until the first Start; after it, one large card for the latest
///   bird with "Earlier birds (N)" under it, and the controls pinned above the tab bar (the Start bar, or the
///   listening panel).
/// - Tree (the iPhone's own, #216): the tree of voices, today's birds in colour among the pale ones to expect, the
///   controls above the tab bar as in Focus, everything else under the tree.
/// - BirdAmp (approved members): the Winamp-style player, confidence window and playlist (`BirdAmpView`).
struct ListenView: View {
    let model: ListenModel
    @State private var showNotUsual = false
    /// Stays open for the session once opened, as on the web app.
    @State private var howOpen = false
    /// Focus: the other birds open under the latest one with a tap (#83).
    @State private var earlierOpen = false
    /// "… below your minimum · show" (#202).
    @State private var showLow = false
    /// The bird whose "Ask" sheet is open (#175).
    @State private var asking: Species?
    /// "How sure is it?" on a bird's card (#220).
    @State private var proving: Species?
    /// While the visuals are open and on screen, a new bird card above them must not move them (#169): the page is
    /// scrolled by exactly the height that was added. (#166's `scrollPosition(id:)` pulled the page back every window.)
    @State private var scroll = ScrollPosition()
    @State private var offsetY: CGFloat = 0
    /// A finger is on the page or it is still coasting: no correction then, it would cut the scroll short.
    @State private var scrolling = false
    @Environment(\.palette) private var palette
    /// The first-visit welcome (#176): shown in Listen's place until "Start identifying" or a sign-in.
    @AppStorage(Welcome.doneKey) private var welcomeDone = false
    @Query(Self.oneSighting) private var anySighting: [SightingRecord]
    @Query(Self.oneRecording) private var anyRecording: [RecordingRecord]
    private static var oneSighting: FetchDescriptor<SightingRecord> { var d = FetchDescriptor<SightingRecord>(); d.fetchLimit = 1; return d }
    private static var oneRecording: FetchDescriptor<RecordingRecord> { var d = FetchDescriptor<RecordingRecord>(); d.fetchLimit = 1; return d }
    private let settings = AppSettings.shared
    private let account = Account.shared
    /// What's new (#183): the strip on show, its cards, and a sign-in they asked for.
    @State private var whatsNewStrip: WhatsNew.Entry?
    @State private var whatsNewCards: WhatsNew.Entry?
    @State private var whatsNewSignIn: SignInSheet.Mode?
    /// The town search, from the status line (#190).
    @State private var pickingPlace = false

    private var layout: ListenLayout { .effective(settings.listenLayout, approved: ListenLayout.memberAccess(account)) }
    private var chosenLayout: Binding<ListenLayout> {
        Binding(get: { layout }, set: { settings.listenLayout = $0 })
    }

    /// Focus's big Start page: until the first Start today (states that need words still show the Ready card).
    private var focusIntro: Bool { layout == .focus && !model.isActive && model.state != .paused && !model.focusIntroDone() }
    /// The layout button shows only when not listening, so it is never next to Stop (#101).
    private var showsLayoutButton: Bool { !model.isActive && model.state != .paused }

    var body: some View {
        NavigationStack {
            Group {
                if showsWelcome {
                    WelcomeView {
                        welcomeDone = true
                        // Load the model now, so the first Start is quick (it is in the app: nothing downloads).
                        Task { _ = try? await BirdModelHost.shared.load() }
                    }
                } else if layout == .birdamp {
                    BirdAmpView(model: model, showNotUsual: $showNotUsual) {
                        if showsLayoutButton { layoutButton }
                    }
                } else {
                    page
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let e = whatsNewStrip, let text = e.strip[audience ?? .signedOut], !showsWelcome, !model.isActive, model.state != .paused {
                    WhatsNewStrip(text: text, onSee: { whatsNewCards = e }, onClose: { withAnimation { whatsNewStrip = nil } })
                        .padding(.horizontal, Metrics.s3).padding(.top, Metrics.s2)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // One strip per launch, never over the welcome or while listening; it counts as seen when it appears.
            .task(id: showsWelcome || model.isActive || model.state == .paused) { await offerWhatsNew() }
            .sheet(item: $whatsNewCards) { e in
                WhatsNewCards(entry: e, audience: audience ?? .signedOut) { action in
                    switch action {
                    case .mute: WhatsNewService.shared.setMuted(true)
                    case .signUp: whatsNewSignIn = .create
                    case .signIn: whatsNewSignIn = .signIn
                    }
                    whatsNewStrip = nil
                }
            }
            .sheet(item: $whatsNewSignIn) { mode in SignInSheet(account: .shared, mode: mode) }
            .onChange(of: model.isActive) { _, active in if active { whatsNewStrip = nil } }
            // The status line's town: a position only when location is already allowed (no question on opening), then
            // the town for its ~1 km cell; again whenever the position changes (#184).
            .task {
                if LocationService.shared.isAllowed, LocationService.shared.location == nil { _ = await LocationService.shared.currentLocation() }
            }
            .task(id: LocationService.shared.location?.timestamp) {
                if let here = LocationService.shared.location { await NearTown.shared.update(for: here) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Species.self) { SpeciesPage(species: $0) }
            .navigationDestination(for: NotUsualBird.self) { SpeciesPage(species: $0.species, notUsual: true) }
            .navigationDestination(for: SeasonLink.self) { _ in SeasonPage() }
            .navigationDestination(for: NightLink.self) { _ in NightPage(model: model) }
            .navigationDestination(item: $proving) { EvidencePage(species: $0, listen: model) }
            .sheet(item: $asking) { bird in
                AskSheet(species: bird)
                    // Flipped, the app stands upright while Ask is open: iOS cannot turn the sheet or the keyboard.
                    .onAppear { Flip.shared.holdUpright(true) }
                    .onDisappear { Flip.shared.holdUpright(false) }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private var audience: WhatsNew.Audience? { WhatsNew.audience(status: account.user?.status) }

    private func offerWhatsNew() async {
        guard !showsWelcome, !model.isActive, model.state != .paused, whatsNewStrip == nil else { return }
        let service = WhatsNewService.shared
        await service.ready()
        guard !model.isActive, let e = service.pick(audience: audience) else { return }
        service.markSeen(e.id)
        withAnimation { whatsNewStrip = e }
    }

    private var showsWelcome: Bool {
        #if DEBUG
        // `-birdbrain.debugWelcome YES`: show it in the simulator, where things are saved already.
        if UserDefaults.standard.bool(forKey: "birdbrain.debugWelcome") && !welcomeDone { return true }
        #endif
        return Welcome.shouldShow(done: welcomeDone, signedIn: account.user != nil,
                                  hasSaved: !anySighting.isEmpty || !anyRecording.isEmpty)
    }

    private var layoutButton: some View {
        LayoutButton(layout: layout, approved: ListenLayout.memberAccess(account), chosen: chosenLayout)
    }

    /// Consolidated and Focus: one scrolling page.
    private var page: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: Metrics.s3) {
                    switch layout {
                    case .focus: focusContent(geo)
                    case .tree: treeContent(geo)
                    default: consolidatedContent(geo)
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
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .background(palette.page)
    }

    /// The layout button at the bottom right, and in Focus the controls above the tab bar under it.
    @ViewBuilder private var bottomBar: some View {
        let focusBar = layout == .tree || (layout == .focus && !focusIntro)
        if showsLayoutButton || focusBar {
            VStack(alignment: .trailing, spacing: Metrics.s2) {
                if showsLayoutButton { layoutButton.frame(maxWidth: .infinity, alignment: .trailing) }
                if focusBar {
                    // The 3 s bubble after Start, above Focus's low panel, pointing down at ⇅ Flip (#174).
                    if model.isActive && Flip.shared.hintShowing { FlipHint(pointsUp: false).padding(.trailing, Metrics.s2) }
                    if model.isActive { listeningPanel(compact: layout == .tree) } else { startBar }
                }
            }
            .padding(.horizontal, Metrics.s3)
            .padding(.bottom, Metrics.s2)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func consolidatedContent(_ geo: GeometryProxy) -> some View {
        let hasResults = model.isActive || !model.heard.isEmpty || !model.notUsual.isEmpty
        if model.isActive {
            listeningPanel().id("panel")
                // The 3 s bubble after Start, under Consolidated's panel, pointing up (#174); it covers, never pushes.
                .overlay(alignment: .bottomTrailing) {
                    if Flip.shared.hintShowing {
                        FlipHint().padding(.trailing, Metrics.s2).fixedSize(horizontal: false, vertical: true).offset(y: 70)
                    }
                }
                .zIndex(1)
        } else {
            // With nothing else on screen the Ready card takes the room, its button in the middle (#162).
            readyCard(showsButton: true).frame(maxHeight: hasResults ? nil : .infinity).id("ready")
            NightRow(log: model.log).id("night")
        }
        if hasResults {
            locationLine.id("location")
            results(model.heard).id("results")
            Spacer(minLength: 0)
        }
        howItWorks(geo)
    }

    @ViewBuilder private func focusContent(_ geo: GeometryProxy) -> some View {
        if focusIntro {
            readyCard(showsButton: true).frame(maxHeight: .infinity).id("ready")
            NightRow(log: model.log).id("night")
        } else {
            if [.denied].contains(model.state) || isFailed {
                readyCard(showsButton: false).id("ready")
            }
            locationLine.id("location")
            focusLatest.id("latest")
            if !model.isActive && model.state != .paused { NightRow(log: model.log).id("night") }
            if !model.isActive && model.state == .idle { statusLine.frame(maxWidth: .infinity, alignment: .leading) }
            if model.heard.count > 1 {
                Button(earlierOpen ? "Hide earlier birds" : "Earlier birds (\(model.heard.count - 1))") { earlierOpen.toggle() }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityValue(earlierOpen ? "Open" : "Closed")
            }
            results(earlierOpen ? Array(model.heard.dropFirst()) : [], hint: false).id("results")
            Spacer(minLength: 0)
        }
        howItWorks(geo)
    }

    /// The tree of voices fills the page; the location line shows under it, so the page reads as one that scrolls.
    @ViewBuilder private func treeContent(_ geo: GeometryProxy) -> some View {
        if [.denied].contains(model.state) || isFailed {
            readyCard(showsButton: false).id("ready")
        }
        let placed = !model.expected.isEmpty || LocationService.shared.filterLocation != nil
        TreeOfVoicesView(model: model, height: max(430, geo.size.height - (placed ? 44 : 110)))
            .padding([.horizontal, .top], -Metrics.s3)
            .id("tree")
        if !model.isActive && model.state != .paused { NightRow(log: model.log).id("night") }
        if model.isActive || !model.notUsual.isEmpty { locationLine.id("location") }
        if model.state == .idle { statusLine.frame(maxWidth: .infinity, alignment: .leading) }
        results(model.heard).id("results")
        howItWorks(geo)
    }

    /// Focus: the latest bird, large, or what will appear here.
    @ViewBuilder private var focusLatest: some View {
        if let bird = model.heard.first {
            NavigationLink(value: bird.species) {
                ResultCard(species: bird.species, confidence: bird.best, windows: bird.windows, lastHeard: bird.lastHeard,
                           live: model.isActive && model.current.contains { $0.species == bird.species }, large: true,
                           onAsk: { asking = bird.species }, onProof: { proving = bird.species }, conditions: model.isActive ? model.conditions?.title : nil,
                           clip: Clips.collecting, listening: model.isActive)
            }
            .buttonStyle(.plain)
        } else {
            Text(model.isActive ? (model.current.isEmpty ? nowHint : "Listening… the latest bird appears here.")
                                : "No birds yet. Tap Start listening below.")
                .font(.body).foregroundStyle(palette.muted)
                .frame(maxWidth: .infinity, minHeight: 120)
                .multilineTextAlignment(.center)
                .card()
        }
    }

    /// Focus's Start bar above the tab bar (the web app's dock): the state and a full-width Start.
    private var startBar: some View {
        VStack(spacing: Metrics.s2) {
            if model.state == .paused {
                HStack(spacing: Metrics.s2) {
                    Button("Carry on") { Task { await model.start() } }.buttonStyle(PrimaryButtonStyle())
                    Button("Stop") { model.stop() }.buttonStyle(SecondaryButtonStyle()).frame(maxWidth: 120)
                }
            } else {
                Button { Task { await model.start() } } label: {
                    Label(model.state == .starting ? "Starting…" : "Start listening", systemImage: "mic.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.state == .starting || model.state == .denied)
            }
        }
        .padding(Metrics.s2)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius).stroke(palette.line))
    }

    // MARK: Status line (#184)

    /// "Near Johnston · December birds · Only matches 60% or more", or no location with a way to turn it on.
    private var statusLine: some View {
        let line = StatusLine.text(hasLocation: LocationService.shared.filterLocation != nil,
                                   place: LocationService.shared.picked?.shortName ?? NearTown.shared.name,
                                   threshold: model.threshold)
        return VStack(alignment: .leading, spacing: 4) {
            Text(line.text).font(.footnote).foregroundStyle(palette.muted)
            if let link = line.link {
                Button(link) {
                    Task {
                        // Asks for location (the first time); refused before, only Settings can change it.
                        let here = await LocationService.shared.currentLocation()
                        if here == nil && LocationService.shared.status == .denied { model.openSettings() }
                        await model.updateLocationFilter()
                    }
                }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderless)
                    .disabled(LocationService.shared.status == .locating)
                Button("Or pick a place by name ›") { pickingPlace = true }
                    .font(.footnote.weight(.semibold)).buttonStyle(.borderless)
            } else if let place = LocationService.shared.picked {
                Button("📍 \(place.name) · Change") { pickingPlace = true }
                    .font(.footnote).buttonStyle(.borderless)
            }
        }
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $pickingPlace) { PlacePickerSheet() }
        // A place picked (or given up) while not listening: the filter follows at once.
        .onChange(of: LocationService.shared.picked) { Task { await model.updateLocationFilter() } }
    }

    // MARK: Ready

    private func readyCard(showsButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: Metrics.s3) {
            HStack(spacing: 12) {
                Image(systemName: readyIcon).font(.title2).foregroundStyle(readyTint)
                Text(readyTitle).font(.system(size: 32, weight: .bold)).foregroundStyle(palette.text)
            }
            Text(readyText).font(.title3).foregroundStyle(palette.muted)
            if model.state == .idle { statusLine }
            if showsButton {
                Spacer(minLength: Metrics.s2)
                startButton.frame(maxWidth: .infinity)
                Spacer(minLength: Metrics.s2)
            }
            if model.state == .paused {
                Button("Stop listening") { model.stop() }.buttonStyle(SecondaryButtonStyle())
            }
            if focusIntro, let bird = model.heard.first {
                Text("Last bird: \(bird.species.common) · \(bird.lastHeard.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(palette.muted)
            }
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
        case .paused: "Paused"
        default: "Ready"
        }
    }

    private var readyIcon: String {
        switch model.state {
        case .denied, .failed: "exclamationmark.triangle"
        case .paused: "pause.fill"
        default: "checkmark"
        }
    }

    private var readyTint: Color { [.denied].contains(model.state) || isFailed ? palette.error : palette.accent }

    private var isFailed: Bool { if case .failed = model.state { true } else { false } }

    private var readyText: String {
        switch model.state {
        case .denied: "Birdbrain needs the microphone to hear birds."
        case .failed(let message): message
        case .paused: "Your birds are kept. Carry on listening, or stop to end the session."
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
                Text(model.state == .paused ? "Carry on" : "Start listening").font(.title3.weight(.bold))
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
    /// `compact`: the tree's, without the advice under the meter, so the tree keeps its room.
    private func listeningPanel(compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: compact ? Metrics.s2 : Metrics.s3) {
            HStack(spacing: 8) {
                Circle().fill(model.state == .interrupted ? palette.warn : palette.live).frame(width: 10, height: 10)
                if model.startedAt != nil {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("\(model.state == .interrupted ? "Paused" : "Listening") · \(Text(Self.clock(model.elapsed(at: context.date))).bold())")
                            .monospacedDigit()
                    }
                } else {
                    Text("Starting…")
                }
                Spacer()
                if compact, let c = model.conditions, c.label != .good { Text(c.title).font(.subheadline.bold()).foregroundStyle(palette.warn) }
                FlipButton(tint: palette.onPanel)
            }
            .font(.title3)
            LevelMeter(value: model.meter, fill: palette.live, track: palette.onPanel.opacity(0.18))
                .frame(height: 10)
                .accessibilityLabel("Sound level")
                .accessibilityValue("\(Int(model.meter * 100)) percent")
            if !compact { conditionsLine }
            if !compact || model.state == .interrupted || model.nightEnd != nil {
                Text(model.state == .interrupted ? "Another app has the microphone; listening carries on when it lets go."
                                                 : model.nightEnd.map { "Listens all night without a chime. Stops by itself at \(NightStory.time($0)). Let the screen go dark." }
                                                 ?? "Keeps listening with the screen off.")
                    .font(.subheadline).foregroundStyle(palette.onPanel.opacity(0.8))
            }
            HStack(spacing: Metrics.s2) {
                Button { model.stop() } label: {
                    Text("Stop listening").font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(palette.onPanel.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                recordButton
            }
        }
        .foregroundStyle(palette.onPanel)
        .padding(compact ? Metrics.s3 : Metrics.s4)
        .background(RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(palette.panel))
    }

    /// "Conditions: Windy · guidance only · Rumble from wind…" with a coloured edge (the web app's panel line, #26, #185).
    private var conditionsLine: some View {
        let c = model.conditions
        return HStack(spacing: 8) {
            Rectangle().fill(c == nil ? palette.onPanel.opacity(0.5) : c?.label == .good ? palette.live : palette.warn)
                .frame(width: 4)
            Text("\(Text("Conditions: \(c?.title ?? "–")").bold()) · guidance only · \(c?.advice ?? "measuring…")")
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // As tall as its words: the edge alone would stretch to fill the panel.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// "● Record" saves what the microphone hears to Recordings; while recording it reads "■ Stop (0:12)" (#173).
    private var recordButton: some View {
        Button { model.toggleRecording() } label: {
            HStack(spacing: 6) {
                if model.isRecording {
                    Image(systemName: "stop.fill")
                    Text(ListenModel.duration(model.recordingSeconds)).monospacedDigit()
                } else {
                    Circle().fill(palette.error).frame(width: 12, height: 12)
                    Text("Record")
                }
            }
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(model.isRecording ? palette.error.opacity(0.85) : .clear))
            .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(palette.onPanel.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(model.state == .starting)
        .accessibilityLabel(model.isRecording ? "Stop recording and save it" : "Record")
        .accessibilityValue(model.isRecording ? "Recording, \(ListenModel.duration(model.recordingSeconds))" : "")
    }

    // MARK: Results

    /// The bird cards, then the birds held back, problems and the saved count. `hint`: the "No bird above …" line.
    private func results(_ birds: [ListenModel.HeardBird], hint: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: Metrics.s3) {
            if hint && model.isActive && model.current.isEmpty {
                Text(nowHint).font(.subheadline).foregroundStyle(palette.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(birds) { bird in
                NavigationLink(value: bird.species) {
                    ResultCard(species: bird.species, confidence: bird.best, windows: bird.windows, lastHeard: bird.lastHeard,
                               live: model.isActive && model.current.contains { $0.species == bird.species },
                               onAsk: { asking = bird.species }, onProof: { proving = bird.species }, clip: Clips.collecting, listening: model.isActive)
                }
                .buttonStyle(.plain)
            }
            lowSounds
            if showNotUsual && !model.notUsual.isEmpty {
                NotUsualList(model: model).card()
            }
            if let error = model.saveError ?? model.modelError {
                Text(error).font(.footnote).foregroundStyle(palette.error)
            }
            if let note = model.recordingNote {
                Text(note).font(.footnote).foregroundStyle(palette.text)
            }
            if model.savedCount > 0 {
                Text("Saved to Sightings: \(model.savedCount) window\(model.savedCount == 1 ? "" : "s") · kept on this phone only")
                    .font(.footnote).foregroundStyle(palette.muted)
            }
        }
    }

    /// The latest window's weaker matches: the line, and the rows once it is opened (the web app's, #202).
    @ViewBuilder private var lowSounds: some View {
        let threshold = model.threshold, nonBird = AppSettings.shared.includeNonBird
        let count = LowSounds.count(model.lastRanked, threshold: threshold, includeNonBird: nonBird)
        if count > 0 {
            if showLow {
                let shown = Set(model.current.map(\.species.scientific)) // the window's own shown birds, as the web app's
                VStack(alignment: .leading, spacing: Metrics.s2) {
                    ForEach(LowSounds.rows(model.lastRanked, threshold: threshold, includeNonBird: nonBird, shown: shown)) { LowSoundRow(row: $0) }
                }
                .card()
            }
            Button(LowSounds.toggle(count: count, open: showLow)) { showLow.toggle() }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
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
    private func howItWorks(_ geo: GeometryProxy) -> some View {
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
                // The seven steps in words, on the Help page (the web app's "How BirdNET decides ›", #189).
                NavigationLink { HelpView() } label: { Text("The steps in words ›").font(.footnote.weight(.semibold)) }
                    .foregroundStyle(palette.accent)
            }
            .font(.footnote).foregroundStyle(palette.muted).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Metrics.s2)
        }
        .tint(palette.text)
        .card()
        .id("how")
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("listen")).minY }) { old, new in
            let delta = new - old
            // Only while listening with the visuals open and in view; closed, a new card shows as before.
            guard howOpen, model.isActive, !scrolling, abs(delta) > 0.5, old - offsetY < geo.size.height else { return }
            // After this layout pass: at the bottom of the page there is nowhere to scroll to until
            // the page has grown (seen in the simulator: the correction was lost one run in two).
            let target = max(0, offsetY + delta)
            DispatchQueue.main.async { scroll.scrollTo(y: target) }
        }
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

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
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
    /// Focus's card for the latest bird: a taller picture.
    var large = false
    /// The translucent "Ask" on the picture (#175).
    var onAsk: (() -> Void)?
    var onProof: (() -> Void)?
    /// Focus's large card adds the listening conditions ("· Windy"), as the web app's.
    var conditions: String?
    /// Members: the bird's saved clip under the line (#198); it plays once listening stops.
    var clip = false
    var listening = false
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            // The picture fills a box of the card's width; it never widens the card.
            Color.clear.frame(maxWidth: .infinity).frame(height: large ? 260 : 190)
                .overlay { BirdPicture(species: species) }
                .overlay(alignment: .bottomTrailing) {
                    if let onAsk { AskPill(action: onAsk).padding(10) }
                }
                .clipShape(RoundedRectangle(cornerRadius: Metrics.controlRadius))
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 4).fill(species.color.color).frame(width: 18, height: 18)
                Text(species.common).font(.system(size: 24, weight: .semibold)).foregroundStyle(palette.text)
                if live { Text("now").font(.caption.weight(.bold)).foregroundStyle(palette.accent) }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(palette.muted)
            }
            Text(species.scientific).italic().font(.subheadline).foregroundStyle(palette.muted)
            TimelineView(.periodic(from: lastHeard, by: 10)) { context in
                Text("best \(Text("\(Int((confidence * 100).rounded()))%").bold()) · \(windows == 1 ? "Heard once" : "Heard \(windows) times") · \(Self.ago(lastHeard, context.date))\(conditions.map { " · \($0)" } ?? "")")
                    .font(.subheadline).foregroundStyle(palette.muted).monospacedDigit()
            }
            if let onProof, species.isBird {
                Button(action: onProof) {
                    Label("How sure is it?", systemImage: "checkmark.seal").font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if clip { ListenClip(species: species, listening: listening) }
        }
        .card()
        .accessibilityElement(children: .contain)
    }

    /// "just now", "0:40 ago", as the web app's cards say it.
    static func ago(_ date: Date, _ now: Date) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 10 { return "just now" }
        return s < 3600 ? String(format: "%d:%02d ago", s / 60, s % 60) : date.formatted(date: .omitted, time: .shortened)
    }
}

/// Birds matched by sound that the location filter holds back, each with "Keep this sighting" (the web app's #93).
struct NotUsualList: View {
    let model: ListenModel
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            Text(LocationBanner.notUsualSubtitle).font(.headline).foregroundStyle(palette.text)
            ForEach(model.notUsual) { bird in
                HStack(spacing: Metrics.s2) {
                    NavigationLink(value: NotUsualBird(species: bird.species)) {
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
