import SwiftData
import SwiftUI

/// Settings (DECISIONS.md #153, #177, redesigned in #248): who you are on top, then one short row per subject with what
/// it is set to now. Every row opens a page of its own; only Light and dark is changed right here.
struct SettingsView: View {
    @Bindable var settings: AppSettings = .shared
    var account: Account = .shared
    var pass: TrialPass = .shared
    /// Opens on one of its pages (the pictures in debug builds).
    var opensOn: Page?
    @AppStorage(ThemeChoice.key) private var storedTheme = ""
    @Environment(\.palette) private var palette
    @Environment(\.modelContext) private var context
    @State private var path: [Page] = []
    @State private var signingIn = false
    @State private var totals = SightingStore.Totals()

    enum Page: Hashable { case account, layout, alerts, identification, recording, data, whatsNew, help }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    PageTitle("Settings").listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
                .listSectionSpacing(4)
                Group {
                    accountSection
                    Section {
                        Button { pass.openFromSettings() } label: {
                            HStack {
                                SettingsLabel("Trial and purchase", "bird", 0x2F5A48)
                                Spacer(minLength: 8)
                                Text(TrialRules.settingsText(pass.access)).foregroundStyle(palette.muted)
                            }
                            .contentShape(.rect)
                        }
                    }
                    Section("Listening") {
                        row(.layout, "Listen screen", "square.grid.2x2", 0x3F7A5E,
                            value: ListenLayout.effective(settings.listenLayout, admin: ListenLayout.birdAmpAccess(account)).name)
                        row(.alerts, "When a bird is found", "bell", 0xC2762E, value: SettingsText.alerts(vibrate: settings.vibrateOnBird, sound: settings.soundOnBird))
                        row(.identification, "Identification", "waveform", 0x3A6F8F, value: "From \(SettingsText.percent(settings.threshold))")
                        row(.recording, "Microphone and clips", "mic", 0xA9503C, value: settings.autoSaveClips ? "Saves clips" : "Clips off")
                    }
                    Section("Appearance") {
                        VStack(alignment: .leading, spacing: 10) {
                            SettingsLabel("Light and dark", "circle.lefthalf.filled", 0x5B5F97)
                            Picker("Light and dark", selection: $storedTheme) {
                                Text("Automatic").tag("")
                                Text("Light").tag("light")
                                Text("Dark").tag("dark")
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(.vertical, 4)
                    }
                    Section("Your data") {
                        row(.data, "Birds and recordings", "internaldrive", 0x7A6A4F,
                            value: ByteCountFormatter.string(fromByteCount: Int64(totals.bytes), countStyle: .file))
                    }
                    Section("Help") {
                        NavigationLink(value: Page.whatsNew) {
                            HStack {
                                SettingsLabel("What’s new", "sparkles", 0xB08A2E)
                                Spacer()
                                // The dot shows until the page is opened (#183).
                                if WhatsNew.hasDot(WhatsNewService.shared.state, now: .now) {
                                    Circle().fill(palette.accent).frame(width: 9, height: 9).accessibilityLabel("Something new")
                                }
                            }
                        }
                        row(.help, "How it works", "questionmark", 0x3A6F8F)
                        web("Support", "envelope", 0x3F7A5E, PublicPages.support)
                        web("Privacy policy", "hand.raised", 0x6B6F72, PublicPages.privacy)
                    }
                    Section {} footer: {
                        VStack(spacing: 2) {
                            Text("Sabih’s Birdbrain \(SettingsText.version)")
                            Text("Identifies birds with BirdNET+ V3.0. Audio never leaves this phone.")
                        }
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                }
                .cardRows()
            }
            .themedList()
            .contentMargins(.top, 8, for: .scrollContent)
            .tint(palette.accent)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .account: AccountPage(account: account)
                case .layout: LayoutPage(settings: settings, account: account)
                case .alerts: AlertsPage(settings: settings)
                case .identification: IdentificationPage(settings: settings)
                case .recording: RecordingPage(settings: settings)
                case .data: DataPage()
                case .whatsNew: WhatsNewPage()
                case .help: HelpView()
                }
            }
            .sheet(isPresented: $signingIn) { SignInSheet(account: account) }
            .onAppear { totals = (try? SightingStore(context: context).totals()) ?? .init() }
            .task {
                if let opensOn, path.isEmpty { path = [opensOn] }
                await account.refresh()
                #if DEBUG
                if ShotDemo.wanted { return }
                #endif
                await pass.refresh()
            }
        }
    }

    /// Signed in: a card that opens the account. Signed out: what an account adds, and the way in.
    @ViewBuilder private var accountSection: some View {
        Section {
            if let user = account.user {
                NavigationLink(value: Page.account) {
                    HStack(spacing: 14) {
                        Avatar(user: user, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name.isEmpty ? user.email : user.name).font(.title3.weight(.semibold)).foregroundStyle(palette.text)
                            Text(account.isApproved ? "Account, friends and questions" : SettingsText.status(user))
                                .font(.subheadline).foregroundStyle(palette.muted)
                        }
                    }
                    .padding(.vertical, 6)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    BirdsOnABranch().frame(height: 120).clipShape(.rect(cornerRadius: 14))
                    Text("Ask about your birds and share them with friends").font(.headline).foregroundStyle(palette.text)
                    Text("With a free account. Everything else works without one.").font(.subheadline).foregroundStyle(palette.muted)
                    Button("Sign in or create an account") { signingIn = true }.buttonStyle(PrimaryButtonStyle())
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func row(_ page: Page, _ title: String, _ icon: String, _ color: UInt32, value: String? = nil) -> some View {
        NavigationLink(value: page) {
            // The value goes under the title when both don't fit on one line (large text).
            ViewThatFits(in: .horizontal) {
                HStack {
                    SettingsLabel(title, icon, color).fixedSize()
                    Spacer(minLength: 8)
                    if let value { Text(value).foregroundStyle(palette.muted).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    SettingsLabel(title, icon, color)
                    if let value { Text(value).foregroundStyle(palette.muted).padding(.leading, 42) }
                }
            }
        }
    }

    private func web(_ title: String, _ icon: String, _ color: UInt32, _ url: URL) -> some View {
        Link(destination: url) {
            HStack {
                SettingsLabel(title, icon, color)
                Spacer()
                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.muted).accessibilityHidden(true)
            }
        }
    }
}

/// A row's picture and name, as in the phone's own Settings.
struct SettingsLabel: View {
    let title: String, icon: String, color: UInt32
    @Environment(\.palette) private var palette

    init(_ title: String, _ icon: String, _ color: UInt32) { self.title = title; self.icon = icon; self.color = color }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: color)))
                .accessibilityHidden(true)
            Text(title).foregroundStyle(palette.text)
        }
    }
}

/// The first letter of someone's name in a circle.
struct Avatar: View {
    let user: API.User
    var size: CGFloat = 48
    @Environment(\.palette) private var palette

    var body: some View {
        Text(String((user.name.isEmpty ? user.email : user.name).prefix(1)).uppercased())
            .font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(palette.onAccent)
            .frame(width: size, height: size).background(Circle().fill(palette.accent))
            .accessibilityHidden(true)
    }
}

/// What the rows say.
enum SettingsText {
    static func alerts(vibrate: Bool, sound: Bool) -> String {
        switch (vibrate, sound) {
        case (true, true): "Vibrate, sound"
        case (true, false): "Vibrate"
        case (false, true): "Sound"
        case (false, false): "Off"
        }
    }

    static func percent(_ t: Float) -> String { "\(Int((t * 100).rounded()))%" }

    static func status(_ u: API.User) -> String {
        switch u.status {
        case "approved": u.role == "admin" ? "Admin" : "Member"
        case "pending": "Waiting for approval. Everything else works meanwhile."
        case "rejected": "This account was not approved."
        default: "This account is disabled."
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}
