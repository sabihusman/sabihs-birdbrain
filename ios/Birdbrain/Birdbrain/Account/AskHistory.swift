import Foundation
import Observation

/// The questions someone asked and the answers they got (DECISIONS.md #248), kept on this phone only, one file per account
/// in Application Support/Ask, so they can be read again and another account on the same phone never sees them.
@Observable
final class AskHistory {
    static let shared: AskHistory = {
        #if DEBUG
        if ShotDemo.wanted { return ShotDemo.questions }
        #endif
        return AskHistory()
    }()

    nonisolated struct Entry: Codable, Identifiable, Sendable {
        var id = UUID()
        /// Under BirdNET+ V3.0's name, as sightings are.
        let scientific: String
        let common: String
        let question: String
        let answer: API.Answer
        let askedAt: Date
    }

    /// The newest this many are kept.
    nonisolated static let most = 300

    private(set) var entries: [Entry] = []
    @ObservationIgnored private var userId: String?
    private let folder: URL

    init(folder: URL = .applicationSupportDirectory.appending(path: "Ask", directoryHint: .isDirectory)) { self.folder = folder }

    private func file(_ userId: String) -> URL {
        folder.appending(path: userId.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } + ".json")
    }

    /// Shows this account's questions; nobody's when signed out.
    func open(_ userId: String?) {
        guard userId != self.userId else { return }
        self.userId = userId
        entries = userId.flatMap { try? Data(contentsOf: file($0)) }.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// Oldest first, as a chat reads.
    func about(_ species: Species) -> [Entry] {
        let name = BirdNames.v3(species).scientific
        return entries.filter { $0.scientific == name }
    }

    func add(_ species: Species, question: String, answer: API.Answer, now: Date = .now) {
        guard let userId else { return }
        let named = BirdNames.v3(species)
        entries = Array((entries + [Entry(scientific: named.scientific, common: named.common, question: question, answer: answer, askedAt: now)]).suffix(Self.most))
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(userId), options: [.atomic, .completeFileProtection])
    }

    /// "Clear past questions", and deleting the account.
    func clear() {
        if let userId { try? FileManager.default.removeItem(at: file(userId)) }
        entries = []
    }

    /// What the last answer said is left, while it is still the server's (UTC) day: for when the server can't be asked.
    func leftToday(now: Date = .now) -> Int? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard let last = entries.last, utc.isDate(last.askedAt, inSameDayAs: now) else { return nil }
        return last.answer.left
    }
}
