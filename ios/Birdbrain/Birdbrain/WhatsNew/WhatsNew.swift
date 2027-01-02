import Foundation
import Observation

/// "What's new" on the iPhone (DECISIONS.md #112, #183), as the web app's `src/app/whats-new.ts`: one quiet strip on
/// Listen that opens a few swipe cards, once per person, while an announcement runs; afterwards it stays readable in
/// Settings › What's new. The iPhone has its own list (Sabih, Dec 20), with ids starting "ios-", so they never mix
/// with the web app's; the account keeps both apps' seen ids and the one "Don't show me this again" switch.
///
/// The rules that keep people from seeing the same thing twice (the web app's):
/// - an announcement counts as seen the moment its strip appears, not when it is closed;
/// - seen ids live on the phone and, when signed in, on the account (`/v1/me/whats-new`);
/// - at most one strip per visit (app launch), the newest unseen one; never while listening;
/// - after its last day an announcement never pops up again, it is only listed.
nonisolated enum WhatsNew {
    enum Audience: Equatable, Sendable { case signedOut, pending, member }

    enum Kind: String, Sendable { case new, fixed, coming }

    /// The picture on a card: an SF Symbol in a round badge.
    struct Card: Equatable, Sendable {
        let title: String
        let text: String
        let symbol: String
    }

    struct Entry: Equatable, Sendable {
        let id: String
        /// Local calendar days (YYYY-MM-DD): the first day it shows, and the day after it stops.
        let from: String
        var until: String?
        let kind: Kind
        /// The line in Settings › What's new.
        let title: String
        let text: String
        /// The strip's words and the cards, per audience; no strip for an audience missing here.
        var strip: [Audience: String] = [:]
        var cards: [Audience: [Card]] = [:]
    }

    // MARK: The iPhone's list (newest first). DRAFT wording, for Sabih to approve.

    private static let screenOff = Card(
        title: "Keeps listening with the screen off",
        text: "Lock the phone or switch apps: Birdbrain keeps listening and saving birds.",
        symbol: "moon.zzz.fill")
    private static let threeD = Card(
        title: "See the sound in 3D",
        text: "Open How BirdNET decides on Listen: the sound as glowing strips, with the birds it hears in their colours.",
        symbol: "cube.transparent")

    static let entries: [Entry] = [
        Entry(id: "ios-2027-01-trial", from: "2027-01-02", kind: .new,
              title: "Free for 7 days",
              text: "Listening is free for 7 days, then a single purchase keeps it. Your saved birds and recordings stay open either way."),
        Entry(id: "ios-2027-01-settings", from: "2027-01-01", kind: .new,
              title: "Simpler Settings and sign-in",
              text: "Settings shows what everything is set to, a tap from changing it. Questions you ask about a bird are kept with their answers."),
        Entry(id: "ios-2026-12-iphone", from: "2026-12-20", until: "2027-02-01", kind: .new,
              title: "Birdbrain for iPhone",
              text: "The app now runs natively on iPhone: it keeps listening with the screen off, shows the sound in 3D and works without a connection.",
              strip: [.signedOut: "New: Birdbrain for iPhone", .pending: "New: Birdbrain for iPhone", .member: "New: Birdbrain for iPhone"],
              cards: [
                  .signedOut: [screenOff, threeD,
                               Card(title: "Ask about any bird you hear",
                                    text: "Members tap Ask on a bird’s picture; AI answers from its Wikipedia article and other sources.",
                                    symbol: "bubble.left.and.text.bubble.right.fill")],
                  .pending: [screenOff, threeD,
                             Card(title: "More once you’re approved",
                                  text: "Ask about a bird and your sighting history unlock once Sabih approves your account.",
                                  symbol: "person.crop.circle.badge.checkmark")],
                  .member: [screenOff, threeD,
                            Card(title: "Why this ID",
                                 text: "On a recording’s page, see which part of the sound the ID relied on.",
                                 symbol: "waveform.badge.magnifyingglass")],
              ]),
        Entry(id: "ios-2026-12-why-this-id", from: "2026-12-20", kind: .new,
              title: "Why this ID",
              text: "On a recording’s page, Why this ID mutes one part of the sound at a time and shows what the ID relied on."),
        Entry(id: "ios-2026-12-history", from: "2026-12-20", kind: .new,
              title: "Sighting history and Plus Codes",
              text: "Members see every sighting of a bird on a map. Each place has its coordinates and a Plus Code to copy."),
        Entry(id: "ios-2026-12-coming", from: "2026-12-20", kind: .new,
              title: "The nearest town and listening conditions",
              text: "Listen names the nearest town and says when wind or noise makes listening hard."),
    ]

    // MARK: The rules (ported)

    static func audience(status: String?) -> Audience? {
        switch status {
        case nil: .signedOut
        case "approved": .member
        case "pending": .pending
        default: nil // Blocked accounts get no strip.
        }
    }

    /// Local calendar day as YYYY-MM-DD (`localDay`).
    static func localDay(_ now: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func isRunning(_ e: Entry, now: Date, calendar: Calendar = .current) -> Bool {
        let day = localDay(now, calendar: calendar)
        return day >= e.from && (e.until.map { day < $0 } ?? true)
    }

    /// The phone's record, stored as the web app stores it (`birdbrain.whatsnew.v1`).
    struct State: Codable, Equatable, Sendable {
        var seen: [String] = []
        var muted = false
        /// The newest listed entry when Settings › What's new was last opened (the dot shows until then).
        var opened: String?
    }

    static let key = "birdbrain.whatsnew.v1"

    /// Lenient, as `parseState`: anything unreadable is a fresh start.
    static func parse(_ data: Data?) -> State {
        guard let data, let any = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return State() }
        return State(seen: (any["seen"] as? [Any])?.compactMap { $0 as? String } ?? [],
                     muted: any["muted"] as? Bool == true,
                     opened: any["opened"] as? String)
    }

    /// The strip to show now, or nil: the newest running announcement for this audience that is not seen, unless muted.
    static func pick(entries: [Entry] = entries, now: Date, audience: Audience?, state: State, calendar: Calendar = .current) -> Entry? {
        guard let audience, !state.muted else { return nil }
        return entries.first { e in
            e.strip[audience] != nil && !(e.cards[audience] ?? []).isEmpty && isRunning(e, now: now, calendar: calendar)
                && !state.seen.contains(e.id)
        }
    }

    /// What Settings › What's new lists: everything that has started, newest first.
    static func listed(_ now: Date, entries: [Entry] = entries, calendar: Calendar = .current) -> [Entry] {
        let day = localDay(now, calendar: calendar)
        return entries.filter { $0.from <= day }
    }

    /// The dot on the Settings row: something listed since the page was last opened.
    static func hasDot(_ state: State, now: Date, entries: [Entry] = entries, calendar: Calendar = .current) -> Bool {
        guard let newest = listed(now, entries: entries, calendar: calendar).first else { return false }
        return state.opened != newest.id
    }

    /// Phone and account copies combined: every seen id from either; off if either says off.
    static func merge(_ local: State, remoteSeen: [String], remoteMuted: Bool) -> State {
        var seen = local.seen
        for id in remoteSeen where !seen.contains(id) { seen.append(id) }
        return State(seen: seen, muted: local.muted || remoteMuted, opened: local.opened)
    }
}

/// The phone's record, kept in step with the account's when signed in (`WhatsNewService`). A server that cannot be
/// reached changes nothing.
@Observable
final class WhatsNewService {
    static let shared = WhatsNewService()

    private(set) var state: WhatsNew.State
    /// One strip per visit (app launch).
    var shownThisVisit = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var syncedFor: String?
    @ObservationIgnored private let account: Account

    init(defaults: UserDefaults = .standard, account: Account = .shared) {
        self.defaults = defaults
        self.account = account
        state = WhatsNew.parse(defaults.data(forKey: WhatsNew.key))
        #if DEBUG
        // `-birdbrain.debugWhatsNew YES`: start from nothing seen, for the simulator (never in the App Store build).
        if defaults.bool(forKey: "birdbrain.debugWhatsNew") {
            state = WhatsNew.State()
            defaults.removeObject(forKey: WhatsNew.key)
        }
        #endif
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: WhatsNew.key) }
    }

    private struct Remote: Codable { var seen: [String]?; var muted: Bool? }
    private struct RemoteState: Decodable { let seen: [String]; let muted: Bool }

    private func post(_ patch: Remote) {
        guard let token = account.session?.token else { return }
        Task { let _: RemoteState? = try? await API.call("/v1/me/whats-new", body: patch, token: token) }
    }

    /// Brings in the account's copy once per signed-in person, waiting at most `timeout` so Listen never stalls.
    func ready(timeout: Duration = .milliseconds(1500)) async {
        guard let user = account.user, let token = account.session?.token, syncedFor != user.id else { return }
        let fetch = Task { () -> RemoteState? in try? await API.call("/v1/me/whats-new", token: token) }
        let timer = Task { try? await Task.sleep(for: timeout); fetch.cancel() }
        let remote = await fetch.value
        timer.cancel()
        guard let remote else { return }
        let merged = WhatsNew.merge(state, remoteSeen: remote.seen, remoteMuted: remote.muted)
        state = merged
        save()
        syncedFor = user.id
        if remote.seen.count != merged.seen.count || remote.muted != merged.muted { post(Remote(seen: merged.seen, muted: merged.muted)) }
    }

    func pick(audience: WhatsNew.Audience?, now: Date = .now) -> WhatsNew.Entry? {
        shownThisVisit ? nil : WhatsNew.pick(now: now, audience: audience, state: state)
    }

    func markSeen(_ id: String) {
        shownThisVisit = true
        if !state.seen.contains(id) {
            state.seen.append(id)
            save()
        }
        post(Remote(seen: [id]))
    }

    func setMuted(_ muted: Bool) {
        state.muted = muted
        save()
        post(Remote(muted: muted))
    }

    func markOpened(now: Date = .now) {
        guard let newest = WhatsNew.listed(now).first, state.opened != newest.id else { return }
        state.opened = newest.id
        save()
    }
}
