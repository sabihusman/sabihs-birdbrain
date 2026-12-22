import SwiftData
import SwiftUI

/// BirdAmp Hybrid (the web app's `src/ui/birdamp/view.ts`, DECISIONS.md #110, #111; on the iPhone #172): Listen as a
/// classic Winamp 2.x player for approved members. Three docked windows with gold ridged title bars: the player
/// (play-state and big clock over the oscilloscope, the scrolling bird, LCD info boxes, the level meter, the
/// spectrogram strip, the transport keys with EQ and PL, the area line), Confidence (the 3D view, the legend and your
/// minimum) and the BirdAmp Playlist (HEARD / TODAY / ALL BIRDS / NEAR YOU, green on black, the marquee's bird on a
/// navy bar). Each window can be windowshaded (_), restored (▢), closed (×) or moved (⠿); the arrangement is kept on
/// the phone. Presentation only: the same session, birds and controls as the other layouts. Dark in both themes.
struct BirdAmpView<Trailing: View>: View {
    let model: ListenModel
    @Binding var showNotUsual: Bool
    @ViewBuilder let trailing: () -> Trailing

    @State private var windows = BirdAmp.Windows.load()
    @State private var tab: BirdAmp.Tab = .heard
    @State private var query = ""
    /// Which session bird the marquee shows: 0 is the newest; PREV and NEXT step through them.
    @State private var selected = 0
    @Query(sort: \SightingRecord.lastTime, order: .reverse) private var sightings: [SightingRecord]

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if needsWords { wordsBlock }
                if let note = model.recordingNote { lcdNote(note) }
                if !windows.hidden.isEmpty { hiddenBar }
                VStack(spacing: 0) {
                    ForEach(windows.order.filter { windows[$0] != .closed }) { id in window(id).zIndex(id == .player ? 1 : 0) }
                }
                if showNotUsual && !model.notUsual.isEmpty {
                    NotUsualList(model: model)
                        .padding(10)
                        .background(Amp.win2)
                        .overlay(Rectangle().stroke(Amp.edgeDark))
                }
                credit.padding(.top, 6)
            }
            .padding(8)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack { Spacer(); trailing() }.padding(.horizontal, Metrics.s3).padding(.bottom, Metrics.s2)
        }
        .background(Amp.bg)
        .environment(\.palette, .dark)
        .environment(\.colorScheme, .dark)
        .onChange(of: model.heard.count) { selected = 0 }
    }

    // MARK: Windows

    private func save(_ next: BirdAmp.Windows) {
        withAnimation(.easeOut(duration: 0.18)) { windows = next }
        next.save()
    }

    private func window(_ id: BirdAmp.WindowID) -> some View {
        VStack(spacing: 5) {
            if windows[id] == .min {
                shade(id)
            } else {
                titleBar(id)
                switch id {
                case .player: playerBody
                case .confidence: confidenceBody
                case .library: libraryBody
                }
            }
        }
        .padding(.horizontal, 5)
        .padding(.bottom, 5)
        .background(LinearGradient(colors: [Color(hex: 0x3B3F4B), Color(hex: 0x2B2E38)], startPoint: .top, endPoint: .bottom))
        .overlay(Rectangle().stroke(Color(hex: 0x0B0C10)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(id.title)
    }

    private func titleBar(_ id: BirdAmp.WindowID) -> some View {
        HStack(spacing: 6) {
            grip(id)
            Ridges()
            Text(id.title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(2.2)
                .foregroundStyle(Amp.gold).lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            Ridges()
            HStack(spacing: 0) {
                windowButton("_", "Windowshade \(id.title)", disabled: windows[id] == .min) { save(windows.setting(id, .min)) }
                windowButton("▢", "Full size \(id.title)", disabled: windows[id] == .open) { save(windows.setting(id, .open)) }
                windowButton("×", "Close \(id.title)") { save(windows.setting(id, .closed)) }
            }
        }
        .frame(minHeight: 30)
    }

    /// ⠿ moves the window one place up or down (a menu: a drag on a phone fights the page's scrolling).
    private func grip(_ id: BirdAmp.WindowID) -> some View {
        let i = windows.order.firstIndex(of: id) ?? 0
        return Menu {
            Button("Move up", systemImage: "arrow.up") { save(windows.moved(id, by: -1)) }.disabled(i == 0)
            Button("Move down", systemImage: "arrow.down") { save(windows.moved(id, by: 1)) }.disabled(i == windows.order.count - 1)
        } label: {
            Text("⠿").font(.system(size: 16)).foregroundStyle(Color(hex: 0x8A90A0)).frame(width: 30, height: 36)
        }
        .accessibilityLabel("Move the \(id.title) window")
    }

    private func windowButton(_ symbol: String, _ label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(symbol)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(hex: 0xCFD3DB))
                .frame(width: 20, height: 18)
                .background(Amp.keyFill)
                .overlay(Rectangle().stroke(Color(hex: 0x0C0D11)))
                .frame(width: 26, height: 40) // a bigger touch area round the small key
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .accessibilityLabel(label)
    }

    /// Windowshade: the whole window as one thin bar; the player keeps its clock, bird and ▶ ❚❚ ■.
    private func shade(_ id: BirdAmp.WindowID) -> some View {
        HStack(spacing: 5) {
            grip(id)
            if id == .player {
                Text(stateSymbol).font(.system(size: 11)).foregroundStyle(clockColor)
                clockText(size: 14).padding(.horizontal, 4).background(Amp.lcd)
                lcdLine(marqueePlain)
                miniKey("▶", "Listen", disabled: !canListen) { Task { await model.start() } }
                miniKey("❚❚", "Pause", disabled: !canPause) { model.pause() }
                miniKey("■", "Stop", disabled: !canStop) { model.stop() }
            } else {
                Text(id.title.uppercased()).font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(2)
                    .foregroundStyle(Amp.gold).lineLimit(1).fixedSize()
                lcdLine(id == .confidence ? confidenceSummary : BirdAmp.totalText(tab, rows: rows.count, detections: detections))
            }
            windowButton("▢", "Full size \(id.title)") { save(windows.setting(id, .open)) }
        }
        .frame(minHeight: 36)
    }

    private func lcdLine(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Amp.green)
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 4).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Amp.lcd)
    }

    private func miniKey(_ symbol: String, _ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(symbol).font(.system(size: 11)).foregroundStyle(Color(hex: 0xE3E7EE))
                .frame(width: 30, height: 26).background(Amp.keyFill).overlay(Rectangle().stroke(Color(hex: 0x0C0D11)))
                .frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .accessibilityLabel(label)
    }

    private var hiddenBar: some View {
        HStack(spacing: 6) {
            Text("WINDOWS HIDDEN:")
            ForEach(windows.hidden) { id in
                Button("\(id.title) ▢") { save(windows.setting(id, .open)) }
                    .foregroundStyle(Amp.green)
                    .frame(minHeight: 36)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(Color(hex: 0xAAB1BE))
        .padding(.horizontal, 6)
        .background(Amp.win2)
        .overlay(Rectangle().stroke(Amp.edgeDark))
    }

    // MARK: Player

    private var playerBody: some View {
        VStack(spacing: 5) {
            HStack(alignment: .top, spacing: 5) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(stateSymbol).font(.system(size: 13)).foregroundStyle(clockColor)
                            .accessibilityLabel(stateWord)
                        clockText(size: 30)
                    }
                    Oscilloscope(visuals: model.visuals, running: model.state == .listening).frame(height: 44)
                        .accessibilityLabel("Live waveform, auto-scaled")
                }
                .padding(.horizontal, 6).padding(.vertical, 4)
                .containerRelativeFrame(.horizontal, alignment: .leading) { w, _ in w * 0.42 }
                .background(Amp.lcd)
                .overlay(Rectangle().stroke(Amp.edge))

                VStack(alignment: .leading, spacing: 5) {
                    Marquee(text: marqueeText.uppercased())
                    infoBoxes
                    levelMeter
                }
                .padding(.horizontal, 6).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Amp.lcd)
                .overlay(Rectangle().stroke(Amp.edge))
            }
            .fixedSize(horizontal: false, vertical: true)
            SpectrogramStrip(visuals: model.visuals, corner: 0)
                .frame(height: 60)
                .overlay(Rectangle().stroke(Amp.edge))
            transport
                .overlay(alignment: .bottomTrailing) {
                    if Flip.shared.hintShowing {
                        FlipHint().fixedSize(horizontal: false, vertical: true).offset(y: 80).environment(\.palette, .light)
                    }
                }
                .zIndex(1)
            areaLine
        }
    }

    private func clockText(size: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(BirdAmp.lcdClock(model.elapsed(at: context.date)))
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(clockColor)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .accessibilityLabel("Session time")
    }

    /// Winamp's kHz and kbps boxes and its mono / stereo lights, with the app's true values.
    private var infoBoxes: some View {
        HStack(spacing: 3) {
            infoBox("48"); infoWord("kHz")
            infoBox(modelShort); infoWord("BirdNET")
            Text("MONO").foregroundStyle(Amp.green)
            Text("STEREO").foregroundStyle(Color(hex: 0x2B4A35))
        }
        .font(.system(size: 8, design: .monospaced))
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("48 kHz, BirdNET \(modelShort), mono")
    }

    private func infoBox(_ text: String) -> some View {
        Text(text).font(.system(size: 10, design: .monospaced)).foregroundStyle(Amp.green)
            .padding(.horizontal, 3).background(Color(hex: 0x0B1A10)).overlay(Rectangle().stroke(Color(hex: 0x2A3A44)))
    }

    private func infoWord(_ text: String) -> some View { Text(text.uppercased()).foregroundStyle(Color(hex: 0x9AA1AF)) }

    private var modelShort: String { model.modelName == "BirdNET V2.4" ? "2.4" : "3.0" }

    /// Shaped like Winamp's volume slider, with no knob: the waveform gain is automatic, so this is display only.
    private var levelMeter: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color(hex: 0x14171D)
                LinearGradient(stops: [.init(color: Color(hex: 0x00B82E), location: 0), .init(color: Color(hex: 0xC8D400), location: 0.7),
                                       .init(color: Color(hex: 0xE04A1A), location: 1)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width)
                    .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * model.meter) }
                Text("GAIN ×\(gainText) · AUTO")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(hex: 0xE8ECF2)).shadow(color: .black, radius: 1)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 4)
            }
        }
        .frame(height: 14)
        .overlay(Rectangle().stroke(Amp.edge))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sound level")
        .accessibilityValue("\(Int(model.meter * 100)) percent, gain times \(gainText), automatic")
    }

    private var gainText: String {
        let g = (model.visuals.waveGain * 10).rounded() / 10
        return g == g.rounded() ? String(Int(g)) : String(format: "%.1f", g)
    }

    private var transport: some View {
        HStack(spacing: 3) {
            key("backward.end.fill", "Prev", "Previous bird", disabled: model.heard.count < 2) { selected = (selected + 1) % max(1, model.heard.count) }
            key("play.fill", "Listen", "Listen", lit: model.state == .listening, disabled: !canListen) { Task { await model.start() } }
            key("pause.fill", "Pause", "Pause", lit: model.state == .paused, litColor: Amp.amber, disabled: !canPause) { model.pause() }
            key("stop.fill", "Stop", "Stop", disabled: !canStop) { model.stop() }
            key("forward.end.fill", "Next", "Next bird", disabled: model.heard.count < 2) {
                let n = max(1, model.heard.count)
                selected = (selected - 1 + n) % n
            }
            recKey
            key("arrow.up.arrow.down", Flip.shared.on ? "Back" : "Flip", Flip.labels(Flip.shared.on).accessibility,
                lit: Flip.shared.on, disabled: !(model.isActive || model.state == .paused)) { Flip.shared.toggle() }
            HStack(spacing: 3) {
                toggle("EQ", "Show or hide the Confidence window", on: windows[.confidence] == .open) { save(windows.toggled(.confidence)) }
                toggle("PL", "Show or hide the Playlist window", on: windows[.library] == .open) { save(windows.toggled(.library)) }
            }
            .padding(.leading, 3)
        }
    }

    /// ● REC (the web app's #119): only while listening; a tap starts the recording (dark red, pulsing dot, the time in
    /// place of "Rec"), a second tap saves it to Recordings. Pause and Stop save one in progress.
    private var recKey: some View {
        Button { model.toggleRecording() } label: {
            VStack(spacing: 1) {
                PulsingDot(on: model.isRecording)
                Text(model.isRecording ? ListenModel.duration(model.recordingSeconds) : "REC")
                    .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(model.isRecording ? Color(hex: 0xFFD2CC) : Color(hex: 0xAAB1BE))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(model.isRecording
                        ? LinearGradient(colors: [Color(hex: 0x5A2320), Color(hex: 0x3A1614)], startPoint: .top, endPoint: .bottom)
                        : Amp.keyFill)
            .overlay(Rectangle().stroke(Color(hex: 0x0C0D11)))
            .contentShape(Rectangle())
        }
        .buttonStyle(AmpKeyStyle())
        .disabled(!canPause)
        .opacity(canPause ? 1 : 0.45)
        .accessibilityLabel(model.isRecording ? "Stop recording and save it" : "Record")
    }

    /// `icon`: an SF Symbol (the Unicode ⏮ ⏭ draw as coloured emoji on iOS).
    private func key(_ icon: String, _ word: String, _ label: String, lit: Bool = false, litColor: Color = Amp.green,
                     disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 14)).foregroundStyle(lit ? litColor : Color(hex: 0xE3E7EE))
                Text(word.uppercased()).font(.system(size: 8, design: .monospaced)).foregroundStyle(Color(hex: 0xAAB1BE))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Amp.keyFill)
            .overlay(Rectangle().stroke(Color(hex: 0x0C0D11)))
            .contentShape(Rectangle())
        }
        .buttonStyle(AmpKeyStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel(label)
    }

    private func toggle(_ word: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(word).font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(on ? Amp.green : Color(hex: 0x2F6E45))
                .frame(width: 34, height: 44)
                .background(Amp.lcd)
                .overlay(Rectangle().stroke(on ? Amp.greenDim : Amp.edge))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    /// The location filter's words (shown, not set, here) and the held-back count, which opens their list.
    private var areaLine: some View {
        let banner = model.banner(open: showNotUsual)
        // Before listening the area line is Listen's status line (the web app's, #108, #184).
        let idle = !model.isActive && model.state == .idle && banner.count == nil
        let text = idle ? StatusLine.text(hasLocation: LocationService.shared.filterLocation != nil,
                                   place: LocationService.shared.picked?.shortName ?? NearTown.shared.name,
                                          threshold: model.threshold).text : banner.text
        return HStack(spacing: 6) {
            Text(text.uppercased()).frame(maxWidth: .infinity, alignment: .leading)
            if let count = banner.count {
                Button(count.uppercased()) { showNotUsual.toggle() }.foregroundStyle(Amp.amber).frame(minHeight: 32)
            }
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(Amp.green)
        .padding(.horizontal, 6).frame(minHeight: 32)
        .background(Amp.lcd)
        .overlay(Rectangle().stroke(Amp.edge))
    }

    // MARK: Confidence

    private var confidenceBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                BirdField3DView(visuals: model.visuals).frame(height: 220)
                Text("MIN \(BirdAmp.pct(Double(model.threshold)))")
                    .font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(hex: 0xC8A400))
                    .padding(5)
            }
            .background(Amp.lcd)
            .overlay(Rectangle().stroke(Amp.edge))
            let tracked = model.visuals.tracked(threshold: model.threshold)
            if !tracked.isEmpty {
                FlowLegend(items: tracked.map { ($0.common, $0.color.color) })
                    .font(.system(size: 11, design: .monospaced))
            }
        }
    }

    private var confidenceSummary: String {
        let n = model.visuals.tracked(threshold: model.threshold).count
        return "\(n) bird\(n == 1 ? "" : "s") over \(BirdAmp.pct(Double(model.threshold)))"
    }

    // MARK: Playlist

    private var detections: Int { model.heard.reduce(0) { $0 + $1.windows } }

    private var rows: [BirdAmp.Row] {
        let all: [BirdAmp.Row]
        switch tab {
        case .heard:
            all = BirdAmp.heardRows(model.heard.map {
                .init(scientific: $0.species.scientific, common: $0.species.common, best: Double($0.best), windows: $0.windows, lastHeard: $0.lastHeard)
            })
        case .today, .all:
            let saved = sightings.map { BirdAmp.SavedSighting(scientific: $0.scientific, common: $0.common, lastTime: $0.lastTime, peakConfidence: $0.peakConfidence) }
            all = BirdAmp.sightingRows(saved, since: tab == .today ? Calendar.current.startOfDay(for: .now) : nil)
        case .near:
            guard let conf = model.locationConfidences else { return [] }
            let near = model.allSpecies.filter { $0.isBird && $0.index < conf.count && conf[$0.index] >= Detections.locationThreshold }
            all = BirdAmp.nearRows(near.map { ($0.common, $0.scientific) }, spotted: Set(sightings.map(\.scientific)))
        }
        return BirdAmp.filter(all, query: query)
    }

    private var libraryBody: some View {
        let rows = rows
        let shown = rows.prefix(120)
        return VStack(spacing: 5) {
            HStack(spacing: 2) {
                ForEach(BirdAmp.Tab.allCases) { t in
                    Button(t.label.uppercased()) { tab = t }
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(tab == t ? Amp.green : Color(hex: 0xAAB1BE))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(tab == t ? AnyShapeStyle(Amp.lcd) : AnyShapeStyle(Amp.tabFill))
                        .overlay(Rectangle().stroke(Color(hex: 0x0C0D11)))
                        .accessibilityAddTraits(tab == t ? [.isSelected] : [])
                }
            }
            if rows.isEmpty {
                note(BirdAmp.emptyText(tab, noLocation: query.isEmpty ? nearMissing : "Nothing matches “\(query)”."))
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { n, row in
                        NavigationLink(value: Species(index: -1, scientific: row.scientific, common: row.common, isBird: true)) {
                            playlistRow(n + 1, row, current: tab == .heard && n == selected && query.isEmpty)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(Amp.lcd)
                .overlay(Rectangle().stroke(Amp.edge))
                if rows.count > shown.count { note("Showing \(shown.count) of \(rows.count). Search to narrow.") }
            }
            HStack(spacing: 4) {
                HStack(spacing: 5) {
                    Text("⌕").accessibilityHidden(true)
                    TextField(tab.search.uppercased(), text: $query)
                        .font(.system(size: 16, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("Search the playlist")
                }
                .foregroundStyle(Amp.green)
                .padding(.horizontal, 6).frame(minHeight: 36)
                .background(Amp.lcd).overlay(Rectangle().stroke(Amp.edge))
                Text(BirdAmp.totalText(tab, rows: rows.count, detections: detections).uppercased())
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Amp.green)
                    .lineLimit(1).padding(.horizontal, 6).frame(minHeight: 36)
                    .background(Amp.lcd).overlay(Rectangle().stroke(Amp.edge))
            }
        }
    }

    private var nearMissing: String? {
        model.locationConfidences == nil ? "Start listening with location on to list the birds near you." : nil
    }

    private func lcdNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Amp.green)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Amp.lcd).overlay(Rectangle().stroke(Amp.edge))
    }

    private func note(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, design: .monospaced)).foregroundStyle(Amp.greenDim)
            .padding(.horizontal, 7).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Amp.lcd).overlay(Rectangle().stroke(Amp.edge))
    }

    /// Winamp's playlist editor: number and name, the percentage where the track length goes, the detail under it.
    private func playlistRow(_ n: Int, _ row: BirdAmp.Row, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text("\(n). \(row.common)").lineLimit(1)
                Spacer()
                Text(row.right).monospacedDigit()
            }
            .font(.system(size: 15))
            .foregroundStyle(current ? .white : Color(hex: 0x00E83A))
            Text(row.detail.isEmpty ? row.scientific : row.detail)
                .font(.system(size: 11)).lineLimit(1)
                .foregroundStyle(current ? Color(hex: 0xC9D2FF) : Color(hex: 0x19A83A))
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(current ? Color(hex: 0x000080) : .clear)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: State

    private var canListen: Bool { [.idle, .paused, .denied].contains(model.state) || isFailed }
    private var canPause: Bool { model.state == .listening || model.state == .interrupted }
    private var canStop: Bool { model.isActive || model.state == .paused }
    private var isFailed: Bool { if case .failed = model.state { true } else { false } }
    private var needsWords: Bool { model.state == .denied || model.state == .paused || isFailed }

    private var stateSymbol: String {
        switch model.state {
        case .listening, .starting: "▶"
        case .paused, .interrupted: "❚❚"
        default: "■"
        }
    }

    private var stateWord: String {
        switch model.state {
        case .listening: "Listening"
        case .starting: "Starting"
        case .paused, .interrupted: "Paused"
        default: "Stopped"
        }
    }

    private var clockColor: Color { model.state == .paused || model.state == .interrupted ? Amp.amber : Amp.green }

    private var marqueeBird: ListenModel.HeardBird? {
        model.heard.isEmpty ? nil : model.heard[min(selected, model.heard.count - 1)]
    }

    private var marqueeText: String {
        if let b = marqueeBird { return BirdAmp.marquee(common: b.species.common, scientific: b.species.scientific, best: Double(b.best)) }
        switch model.state {
        case .listening, .starting: return "*** Listening… the newest bird plays here ***"
        case .paused: return "*** Paused ***"
        default: return "*** BirdbrainAmp — press ▶ Listen ***"
        }
    }

    private var marqueePlain: String { marqueeBird?.species.common ?? stateWord }

    /// The states that need words (the web app keeps its Ready block for them above the player).
    private var wordsBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.state {
            case .denied:
                Text("MIC BLOCKED").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Amp.amber)
                Text("Birdbrain needs the microphone to hear birds.")
                Button("Allow the microphone in Settings") { model.openSettings() }.foregroundStyle(Amp.green)
            case .paused:
                Text("PAUSED").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Amp.amber)
                Text("Your birds are kept. ▶ Listen carries on; ■ Stop ends the session.")
            case .failed(let message):
                Text("SOMETHING WENT WRONG").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Amp.amber)
                Text(message)
            default:
                EmptyView()
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Amp.text)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Amp.win)
        .overlay(Rectangle().stroke(Amp.edge))
    }

    private var credit: some View {
        Text("Bird identification by BirdNET \(model.modelName == "BirdNET V2.4" ? "V2.4 (CC BY-NC-SA 4.0)" : "+ V3.0 (Apache 2.0)")")
            .font(.caption).foregroundStyle(Color(hex: 0x8A90A0))
            .multilineTextAlignment(.center)
    }
}

/// BirdAmp's skin colours (the web app's `--ba-*` tokens).
enum Amp {
    static let bg = Color(hex: 0x15171B)
    static let win = Color(hex: 0x2A2E36)
    static let win2 = Color(hex: 0x20232A)
    static let edge = Color(hex: 0x4A505C)
    static let edgeDark = Color(hex: 0x0E1013)
    static let lcd = Color.black
    static let green = Color(hex: 0x5CFF8A)
    static let greenDim = Color(hex: 0x2F9C55)
    static let amber = Color(hex: 0xFFB400)
    static let text = Color(hex: 0xC9CFDA)
    static let gold = Color(hex: 0xE6D7A0)
    static let keyFill = LinearGradient(colors: [Color(hex: 0x4A4F5B), Color(hex: 0x2A2E35)], startPoint: .top, endPoint: .bottom)
    static let tabFill = LinearGradient(colors: [Color(hex: 0x3A3F49), Color(hex: 0x262A31)], startPoint: .top, endPoint: .bottom)
}

/// A transport key sinks a little while pressed.
private struct AmpKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(configuration.isPressed ? Color.black.opacity(0.25) : .clear)
            .offset(y: configuration.isPressed ? 1 : 0)
    }
}

/// The gold ridged stripes either side of a window's title.
private struct Ridges: View {
    var body: some View {
        Canvas { ctx, size in
            var y: CGFloat = 0
            while y < size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Color(hex: 0xC9A64A).opacity(0.85)))
                y += 3
            }
        }
        .frame(minWidth: 12, maxWidth: .infinity)
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}

/// The oscilloscope: the live waveform (last 3 s, auto-scaled) in green on black.
private struct Oscilloscope: View {
    let visuals: LiveVisuals
    let running: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { _ in
            Canvas { ctx, size in
                let cols = visuals.waveColumns()
                let gain = CGFloat(visuals.waveGain)
                let mid = size.height / 2
                let step = size.width / CGFloat(max(1, cols.count))
                var path = Path()
                for (i, c) in cols.enumerated() {
                    let x = CGFloat(i) * step
                    let top = mid - min(mid, CGFloat(c.max) * gain * mid)
                    let bottom = mid - max(-mid, CGFloat(c.min) * gain * mid)
                    path.addRect(CGRect(x: x, y: top, width: max(1, step), height: max(1, bottom - top)))
                }
                ctx.fill(path, with: .color(Amp.green))
            }
        }
    }
}

/// The scrolling title: it slides back and forth when it is wider than its box (still with reduced motion).
private struct Marquee: View {
    let text: String
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let distance = max(0, textWidth - boxWidth)
        // The text sits in an overlay, so its full width never widens the window.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 16)
            .overlay(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: distance == 0 || reduceMotion)) { context in
                    let seconds = max(2, Double(distance) / 24)
                    let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: seconds * 2 + 2)
                    // Hold 1 s at each end, slide in between.
                    let phase = t < 1 ? 0 : t < 1 + seconds ? (t - 1) / seconds : t < 2 + seconds ? 1 : 1 - (t - 2 - seconds) / seconds
                    Text(text)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Amp.green)
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { textWidth = $0 }
                        .offset(x: reduceMotion ? 0 : -distance * CGFloat(max(0, min(1, phase))))
                }
            }
            .clipped()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { boxWidth = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// ● REC's dot: dim red, bright and pulsing while recording (still with reduced motion).
private struct PulsingDot: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !on || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            Circle()
                .fill(on ? Color(hex: 0xFF4A3A) : Color(hex: 0xB8473A))
                .frame(width: 13, height: 13)
                .opacity(on && !reduceMotion ? 0.35 + 0.65 * abs(cos(.pi * t)) : 1)
        }
        .frame(height: 15)
    }
}
