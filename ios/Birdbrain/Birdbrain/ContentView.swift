import SwiftData
import SwiftUI
import UIKit

/// The app's shell (DECISIONS.md #156): the web app's header on every screen, the tabs, the theme, and the eclipse's
/// veil over everything under the header.
struct ContentView: View {
    @AppStorage(ThemeChoice.key) private var storedTheme = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var listen: ListenModel = {
        let m = ListenModel()
        m.mayListen = { await TrialPass.shared.mayListen() } // set from the start: a widget can ask at once (#250)
        return m
    }()
    /// The tab on show, so a widget's link can bring Listen to the front (#192).
    @State private var tab = AppTab.listen
    @Bindable private var pass = TrialPass.shared
    @State private var eclipse = Eclipse(dark: ThemeChoice.resolve(stored: UserDefaults.standard.string(forKey: ThemeChoice.key) ?? "",
                                                                   system: ContentView.systemScheme) == .dark)

    var body: some View {
        #if DEBUG
        if ShotDemo.isPage {
            ShotDemo.page.environment(\.palette, eclipse.showsDark ? .dark : .light).preferredColorScheme(eclipse.showsDark ? .dark : .light)
                .tint((eclipse.showsDark ? Palette.dark : .light).accent).statusBarHidden()
        } else if NightDemo.wanted {
            NightDemo().environment(\.palette, eclipse.showsDark ? .dark : .light).preferredColorScheme(eclipse.showsDark ? .dark : .light)
        } else if EvidenceDemo.wanted {
            EvidenceDemo().environment(\.palette, eclipse.showsDark ? .dark : .light).preferredColorScheme(eclipse.showsDark ? .dark : .light)
        } else if FlywayDemo.wanted {
            FlywayDemo().environment(\.palette, eclipse.showsDark ? .dark : .light).preferredColorScheme(eclipse.showsDark ? .dark : .light)
        } else if let tab = ShotDemo.tab {
            shell.statusBarHidden().onAppear { self.tab = tab }
        } else { shell.statusBarHidden(ShotDemo.wanted) }
        #else
        shell
        #endif
    }

    @ViewBuilder private var shell: some View {
        let palette = eclipse.showsDark ? Palette.dark : Palette.light
        let flipped = Flip.shared.turned
        GeometryReader { geo in
            let inset = geo.safeAreaInsets
            VStack(spacing: 0) {
                AppHeader(listen: listen, eclipse: eclipse)
                TabView(selection: $tab) {
                    Tab("Listen", systemImage: "mic", value: AppTab.listen) { ListenView(model: listen) }
                    Tab("Recordings", systemImage: "record.circle", value: AppTab.recordings) { RecordingsView(listen: listen) }
                    Tab("Sightings", systemImage: "binoculars", value: AppTab.sightings) { SightingsView() }
                    Tab("Map", systemImage: "map", value: AppTab.map) { MapTabView() }
                    Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsView() }
                }
                .overlay(EclipseVeil(eclipse: eclipse).ignoresSafeArea())
            }
            // ⇅ Flip turns the whole picture (#174); the Dynamic Island and the home bar change ends, so the safe areas
            // are swapped by hand: the phone still reports them for the screen the right way up.
            .padding(.top, flipped ? inset.bottom : 0)
            .padding(.bottom, flipped ? inset.top : 0)
            .ignoresSafeArea(.container, edges: flipped ? .vertical : [])
            .animation(UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.8, bounce: 0.1), value: flipped)
        }
        .background(palette.page.ignoresSafeArea())
        .onChange(of: palette.page, initial: true) { Flip.shared.pageColor = UIColor(palette.page) }
        .environment(\.palette, palette)
        .tint(palette.accent)
        .preferredColorScheme(eclipse.showsDark ? .dark : .light)
        .modelContainer(SightingStore.container)
        // The free trial and the purchase, whichever button or widget asked to listen (#250).
        .sheet(item: $pass.asked, onDismiss: { pass.closed() }) { _ in
            TrialSheet(pass: pass).environment(\.palette, palette).tint(palette.accent)
        }
        .onAppear { eclipse.onChoose = { storedTheme = $0 ? "dark" : "light" } }
        #if DEBUG
        // `-birdbrain.debugTab sightings`: opens there, for a picture of it.
        .onAppear { if UserDefaults.standard.string(forKey: "birdbrain.debugTab") == "sightings" { tab = .sightings } }
        #endif
        // Chosen in Settings: the same glide as the eclipse switch (#248).
        .onChange(of: storedTheme) { eclipse.follow(dark: ThemeChoice.resolve(stored: storedTheme, system: Self.systemScheme) == .dark) }
        // Until a choice is stored, the app follows the phone's setting (#145); checked whenever the app comes back.
        .onChange(of: scenePhase) {
            if scenePhase == .active && storedTheme.isEmpty { eclipse.follow(dark: Self.systemScheme == .dark) }
            if scenePhase == .active { Task { await syncBirdList() } }
            // Back on screen during a listen: iOS gives a fresh position now (#199).
            if scenePhase == .active && listen.isActive { Task { await listen.backOnScreen() } }
        }
        // After a listening session, this phone's set of birds goes to the account (members only; #160).
        .onChange(of: listen.isActive) { if !listen.isActive { Task { await syncBirdList() } } }
        // ⇅ Flip lasts while listening, through a pause; stopping turns the screen back (#174).
        // The screen stays in portrait for as long (#215).
        .onChange(of: listen.state) {
            let inUse = listen.isActive || listen.state == .paused
            if !inUse { Flip.shared.set(false) }
            PortraitLock.set(inUse)
        }
        .task {
            #if DEBUG
            if ShotDemo.wanted { return }
            #endif
            SightingStore(context: SightingStore.container.mainContext).renameToV3Once() // Birds saved under V2.4 names (#193).
            await syncBirdList()
        }
        .task {
            pass.watch()
            await pass.refresh()
        }
        // The widgets and the Control Center button open birdbrain://listen: Listen comes to the front and starts.
        .onOpenURL { url in
            guard WidgetLink.isListen(url) else { return }
            tab = .listen
            UserDefaults.standard.set(true, forKey: Welcome.doneKey) // Straight past the first-visit welcome.
            Task { await WidgetLink.startListening(listen) }
        }
    }

    @MainActor private func syncBirdList() async {
        #if DEBUG
        if ShotDemo.wanted { return }
        #endif
        let context = SightingStore.container.mainContext
        await FriendsModel.shared.sync(context: context)
        await FriendsModel.shared.refreshSpotted()
    }

    /// The phone's own light/dark setting (the screen's, which the app's own choice does not change).
    static var systemScheme: ColorScheme {
        let style = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.traitCollection.userInterfaceStyle
            ?? UITraitCollection.current.userInterfaceStyle
        return style == .light ? .light : .dark // dark when the phone says nothing, as the web app
    }
}

/// A main page's title, as the web app's `pageTitle()` (not on Listen).
struct PageTitle: View {
    let text: String
    @Environment(\.palette) private var palette

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview {
    ContentView()
}

/// The eclipse's dimming, in a view of its own (#171): it changes on every frame of the glide, and read in
/// `ContentView` it made the whole app's body run again each time.
struct EclipseVeil: View {
    let eclipse: Eclipse

    var body: some View {
        Color(hex: 0x070403).opacity(eclipse.look.veil).allowsHitTesting(false)
    }
}

/// The app's tabs.
enum AppTab: Hashable { case listen, recordings, sightings, map, settings }

/// What the widgets open (#192): `birdbrain://listen`.
nonisolated enum WidgetLink {
    static func isListen(_ url: URL) -> Bool { url.scheme == "birdbrain" && url.host == "listen" }

    /// Starts listening unless it already is; carries on after a pause.
    @MainActor static func startListening(_ listen: ListenModel) async {
        guard !listen.isActive, listen.state != .starting else { return }
        await listen.start()
    }
}
