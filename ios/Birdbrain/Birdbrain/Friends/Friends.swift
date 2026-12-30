import Foundation
import Observation
import SwiftData

/// Friends and the account's bird list (DECISIONS.md #160), as the web app's (`src/species/sharing.ts`,
/// `friends.ts`, `device.ts`, `components/friends-panel.ts`; #44, #79, #80, #139).
///
/// For an approved member, this phone sends its whole set of birds: per bird only the scientific name and the local
/// day it was last spotted here. Nothing else: no times, places, counts or sounds. The account's list is the union of
/// its devices'. Friends see that list only while "Share my species list" is on, and each friend has their own switch.
nonisolated enum BirdList {
    static let maxSpecies = 2000 // MAX_SHARED_SPECIES

    struct Entry: Codable, Equatable, Sendable {
        let sci: String
        /// YYYY-MM-DD, the phone's local day.
        let lastSeen: String
    }

    static func localDay(_ date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// One entry per bird with the day of its most recent sighting, newest first, at most `cap`
    /// (`buildSharedSpeciesList`).
    static func build(_ sightings: [(scientific: String, lastTime: Date)], cap: Int = maxSpecies,
                      timeZone: TimeZone = .current) -> [Entry] {
        var latest: [String: Date] = [:]
        for s in sightings where !s.scientific.isEmpty {
            if let prev = latest[s.scientific], prev >= s.lastTime { continue }
            latest[s.scientific] = s.lastTime
        }
        return latest.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.localizedCompare($1.key) == .orderedAscending }
            .prefix(cap)
            .map { Entry(sci: $0.key, lastSeen: localDay($0.value, timeZone: timeZone)) }
    }

    /// A friend who spotted a bird, and when.
    struct SpottedBy: Equatable, Sendable {
        let name: String
        let lastSeen: String
    }

    /// Scientific name → friends who spotted it, newest first, one row per person (`indexFriendsSpecies`).
    static func index(_ friends: [FriendBirds]) -> [String: [SpottedBy]] {
        var by: [String: [SpottedBy]] = [:]
        for f in friends {
            var seen = Set<String>()
            for s in f.species where !s.sci.isEmpty && seen.insert(s.sci).inserted {
                by[s.sci, default: []].append(SpottedBy(name: f.displayName, lastSeen: s.lastSeen))
            }
        }
        return by.mapValues { $0.sorted { $0.lastSeen != $1.lastSeen ? $0.lastSeen > $1.lastSeen : $0.name.localizedCompare($1.name) == .orderedAscending } }
    }

    /// "Spotted by Alex, Sam and 1 more" (`describeSpottedBy`).
    static func describe(_ rows: [SpottedBy], max: Int = 3) -> String {
        guard !rows.isEmpty else { return "" }
        let names = rows.prefix(max).map(\.name)
        let rest = rows.count - names.count
        return "Spotted by \(names.joined(separator: ", "))\(rest > 0 ? " and \(rest) more" : "")"
    }

    /// "Nov 20, 2026" from a YYYY-MM-DD day, read as a local day (`fmtDay`).
    static func fmtDay(_ day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return day }
        return d.formatted(date: .abbreviated, time: .omitted)
    }

    /// The web app's consent text next to the switch (`SHARING_CONSENT_TEXT`).
    static let consent = "Friends will see which birds you’ve spotted on any of your devices and the date you last spotted each one. "
        + "Nothing else: no times, no places, no recordings, no counts. Turning this off hides the list from them at once."
}

nonisolated struct FriendBirds: Codable, Equatable, Sendable {
    let id: String
    let displayName: String
    let species: [BirdList.Entry]
}

/// Server shapes (`src/api/client.ts`).
nonisolated enum FriendsAPI {
    struct Friend: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let since: Double
        let sharing: Bool?
    }

    struct Invite: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let fromName: String
        let createdAt: Double
        let expiresAt: Double
    }

    struct Device: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let label: String
        let count: Int
        let syncedAt: Double?
    }

    struct BirdListView: Codable, Equatable, Sendable {
        /// nil for an account that never chose.
        let sharing: Bool?
        let species: [BirdList.Entry]
        let devices: [Device]
    }

    /// Someone this account blocked (#230).
    struct Blocked: Codable, Identifiable, Equatable, Sendable { let id: String; let name: String }

    struct FriendList: Codable, Sendable { let friends: [Friend]; let invites: [Invite]; var blocked: [Blocked]? = nil }
    struct InviteReply: Codable, Sendable { let ok: Bool; let message: String; let newAccount: Bool? }
    struct OK: Codable, Sendable { let ok: Bool }
    struct ShareReply: Codable, Sendable { let ok: Bool; let sharing: Bool }
    struct FriendsSpecies: Codable, Sendable { let friends: [FriendBirds] }
}

/// The friends page's data and actions, and keeping this phone's bird list on the account.
@Observable
final class FriendsModel {
    static let shared = FriendsModel()

    private(set) var friends: [FriendsAPI.Friend] = []
    private(set) var invites: [FriendsAPI.Invite] = []
    private(set) var blocked: [FriendsAPI.Blocked] = []
    private(set) var birdList: FriendsAPI.BirdListView?
    /// Scientific name → friends who spotted it (for species pages).
    private(set) var spotted: [String: [BirdList.SpottedBy]] = [:]
    private(set) var message: String?
    private(set) var error: String?
    private(set) var lastSync: Date?

    private let account: Account

    init(account: Account = .shared) {
        self.account = account
    }

    var sharingOn: Bool { birdList?.sharing == true }

    /// This phone in the account's list: a random id made once, and a plain name.
    static var deviceId: String {
        let key = "birdbrain.device.v1"
        if let id = UserDefaults.standard.string(forKey: key), id.range(of: #"^[A-Za-z0-9-]{8,64}$"#, options: .regularExpression) != nil { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    static let deviceLabel = "iPhone · Birdbrain app"

    private func call<T: Decodable>(_ path: String, _ body: (any Encodable)? = nil) async throws -> T {
        try await API.call(path, body: body, token: account.session?.token)
    }

    private func run(_ work: () async throws -> Void) async {
        error = nil
        do { try await work() } catch { self.error = error.localizedDescription }
    }

    func load() async {
        guard account.isApproved else { return }
        await run {
            let list: FriendsAPI.FriendList = try await call("/v1/friends")
            friends = list.friends
            invites = list.invites
            blocked = list.blocked ?? []
            birdList = try await call("/v1/me/birds")
        }
    }

    func invite(email: String) async {
        struct Body: Encodable { let email: String }
        await run {
            let r: FriendsAPI.InviteReply = try await call("/v1/friends/invite", Body(email: email))
            message = r.message
        }
    }

    func respond(_ invite: FriendsAPI.Invite, accept: Bool) async {
        struct Empty: Encodable {}
        await run {
            let _: FriendsAPI.OK = try await call("/v1/friends/invites/\(invite.id)/\(accept ? "accept" : "decline")", Empty())
            await load()
            if accept { await refreshSpotted() }
        }
    }

    /// Share my list with one friend, or stop; their direction is theirs (#79).
    func setSharing(with friend: FriendsAPI.Friend, on: Bool) async {
        struct Body: Encodable { let on: Bool }
        await run {
            let _: FriendsAPI.ShareReply = try await call("/v1/friends/\(friend.id)/share", Body(on: on))
            // The web app's friendShareNotice.
            message = on ? "\(friend.name) can see your species list again." : "\(friend.name) no longer sees your list (you still see theirs)."
            await load()
        }
    }

    func remove(_ friend: FriendsAPI.Friend) async {
        struct Empty: Encodable {}
        await run {
            let _: FriendsAPI.OK = try await call("/v1/friends/\(friend.id)/remove", Empty())
            await load()
        }
    }

    /// Blocks a friend or the sender of an invite; with a reason, reports them to the admin too (#230).
    func block(_ kind: BlockReport.Kind, id: String, name: String, report: BlockReport.Reason?) async {
        struct Body: Encodable { let kind: String; let id: String; let report: String? }
        await run {
            var failure: Error?
            do {
                let _: FriendsAPI.OK = try await call("/v1/blocks", Body(kind: kind.rawValue, id: id, report: report?.rawValue))
                message = report == nil ? "\(name) is blocked." : "\(name) is blocked, and your report was sent."
            } catch { failure = error }
            await load() // a report whose mail failed still blocked them
            await refreshSpotted()
            if let failure { throw failure }
        }
    }

    func unblock(_ person: FriendsAPI.Blocked) async {
        struct Empty: Encodable {}
        await run {
            let _: FriendsAPI.OK = try await call("/v1/blocks/\(person.id)/remove", Empty())
            message = "\(person.name) is unblocked. To be friends again, one of you sends an invite."
            await load()
        }
    }

    /// "Share my species list" for the whole account. Returns why it failed, or nil.
    @discardableResult
    func setAccountSharing(_ on: Bool) async -> String? {
        guard account.isApproved else { return nil }
        struct Body: Encodable { let on: Bool }
        await run { birdList = try await call("/v1/me/sharing", Body(on: on)) }
        return error
    }

    func forget(_ device: FriendsAPI.Device) async {
        struct Empty: Encodable {}
        await run { birdList = try await call("/v1/me/birds/devices/\(device.id)/forget", Empty()) }
    }

    /// Sends this phone's whole set of birds, replacing what it sent before (members only; nothing otherwise).
    func sync(context: ModelContext) async {
        guard account.isApproved else { return }
        struct Body: Encodable { let deviceId: String; let label: String; let species: [BirdList.Entry] }
        let sightings = (try? context.fetch(FetchDescriptor<SightingRecord>())) ?? []
        let list = BirdList.build(sightings.map { ($0.scientific, $0.lastTime) })
        do {
            birdList = try await call("/v1/me/birds/sync", Body(deviceId: Self.deviceId, label: Self.deviceLabel, species: list))
            lastSync = .now
        } catch {
            self.error = "Your bird list could not be updated (\(error.localizedDescription)). It is sent again next time."
        }
    }

    /// Friends' shared birds, for "Spotted by" on species pages.
    func refreshSpotted() async {
        guard account.isApproved else { spotted = [:]; return }
        if let r: FriendsAPI.FriendsSpecies = try? await call("/v1/friends/species") { spotted = BirdList.index(r.friends) }
    }

    func signedOut() {
        friends = []; invites = []; blocked = []; birdList = nil; spotted = [:]; message = nil; error = nil
    }
}
