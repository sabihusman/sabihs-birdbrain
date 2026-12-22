import Foundation

/// The admin's server calls and the web app's wording for them (`src/api/client.ts`, `src/ui/views/admin.ts`,
/// `admin-usage.ts`, `usage-labels.ts`; DECISIONS.md #61, #48, #121, #163). The server refuses every one of these for
/// anyone but the admin; the app only hides them.
nonisolated enum Admin {
    // MARK: Users

    struct User: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let email: String
        let name: String
        let status: String
        let role: String
        let emailVerified: Bool?
        let createdAt: String?
    }

    struct Users: Codable, Sendable { let users: [User] }
    struct ActionReply: Codable, Sendable { let ok: Bool; let emailed: Bool? }

    enum Action: String, CaseIterable, Sendable {
        case approve, reject, disable, reset, delete

        var label: String {
            switch self {
            case .approve: "Approve"
            case .reject: "Reject"
            case .disable: "Disable"
            case .reset: "Send reset link"
            case .delete: "Delete"
            }
        }

        var path: String { self == .reset ? "reset-password" : rawValue }
    }

    /// The buttons a user row gets, by status; none for the admin's own account (`userActions`).
    static func actions(for u: User, isSelf: Bool) -> [Action] {
        if isSelf || u.role == "admin" { return [] }
        var out: [Action] = []
        if u.status != "approved" { out.append(.approve) }
        if u.status == "pending" { out.append(.reject) }
        if u.status == "approved" { out.append(.disable) }
        return out + [.reset, .delete]
    }

    /// The question asked before each action (`confirmText`).
    static func confirmText(_ a: Action, email: String) -> String {
        switch a {
        case .approve: "Approve \(email)? They’re emailed and get member features at next sign-in."
        case .reject: "Reject \(email)? They are signed out and cannot use member features."
        case .disable: "Disable \(email)? Signs them out until you approve them again."
        case .reset: "Email \(email) a reset link? Their password stays until they use it."
        case .delete: "Delete \(email) and all their server data? No undo. Type their email to confirm."
        }
    }

    /// What happened (`resultText`).
    static func resultText(_ a: Action, email: String, emailed: Bool?) -> String {
        switch a {
        case .approve: emailed == false ? "\(email) is approved, but the email could not be sent." : "\(email) is approved."
        case .reject: "\(email) was rejected."
        case .disable: "\(email) is disabled and signed out."
        case .reset: emailed == true ? "Reset link sent to \(email). It works once, for 60 minutes."
                                      : "The reset link could not be emailed. Nothing was changed. Try again."
        case .delete: emailed == true ? "\(email) was deleted. A confirmation email was sent to them."
                                       : "\(email) was deleted. The confirmation email could not be sent."
        }
    }

    /// Delete enables only when the typed text is their address, case and outer spaces ignored (as on the server).
    static func deleteConfirmed(_ typed: String, email: String) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == email.lowercased()
    }

    static func statusLabel(_ s: String) -> String {
        ["pending": "Waiting for approval", "approved": "Approved", "rejected": "Rejected", "disabled": "Disabled"][s] ?? s
    }

    // MARK: Ask costs

    struct CostDay: Codable, Equatable, Sendable {
        var day: String
        var requests, promptTokens, answerTokens, thinkingTokens, cachedTokens, costMicros, unpricedRequests, cacheHits: Int
    }

    struct CostMonth: Codable, Sendable { let month: String; let spentMicros: Int; let capMicros: Int; let percent: Int; let alertsSent: [Int] }

    struct ProviderTotals: Codable, Sendable { let provider: String; let requests: Int; let promptTokens: Int; let answerTokens: Int; let fallbacks: Int }

    struct Costs: Codable, Sendable {
        let model: String
        let days: [CostDay]
        let month: CostMonth?
        let providerOrder: [String]?
        let models: [String: String?]?
        let providers: [ProviderTotals]?
        let estimates: [String: Int?]?
    }

    /// Micro-dollars as "$0.0123" (`fmtUsd`).
    static func usd(_ micros: Int) -> String { String(format: "$%.4f", Double(micros) / 1_000_000) }

    static func sum(_ days: [CostDay]) -> CostDay {
        days.reduce(CostDay(day: "total", requests: 0, promptTokens: 0, answerTokens: 0, thinkingTokens: 0, cachedTokens: 0,
                            costMicros: 0, unpricedRequests: 0, cacheHits: 0)) { t, d in
            var t = t
            t.requests += d.requests; t.promptTokens += d.promptTokens; t.answerTokens += d.answerTokens
            t.thinkingTokens += d.thinkingTokens; t.cachedTokens += d.cachedTokens; t.costMicros += d.costMicros
            t.unpricedRequests += d.unpricedRequests; t.cacheHits += d.cacheHits
            return t
        }
    }

    struct ProviderRow: Equatable, Identifiable, Sendable {
        let provider, model: String
        let requests, fallbacks, promptTokens, answerTokens: Int
        let cost: String
        var id: String { provider }
    }

    /// One row per provider in the configured order (`providerRows`): Claude with its estimate, Gemini "below",
    /// Ollama "plan".
    static func providerRows(_ c: Costs) -> [ProviderRow] {
        let totals = c.providers ?? []
        let order = c.providerOrder ?? totals.map(\.provider)
        let names = order + totals.map(\.provider).filter { !order.contains($0) }
        return names.map { p in
            let t = totals.first { $0.provider == p }
            let cost: String = switch p {
            case "anthropic": (c.estimates?["anthropic"] ?? nil).map(usd) ?? "?"
            case "gemini": "below"
            default: "plan"
            }
            return ProviderRow(provider: p, model: (c.models?[p] ?? nil) ?? "?", requests: t?.requests ?? 0, fallbacks: t?.fallbacks ?? 0,
                               promptTokens: t?.promptTokens ?? 0, answerTokens: t?.answerTokens ?? 0, cost: cost)
        }
    }

    /// "Gemini this month (2026-12): $0.0123 of the $5.0000 cap (0%)" (the web app's cap line).
    static func capLine(_ m: CostMonth) -> String {
        let cap = m.capMicros > 0 ? usd(m.capMicros) : "off (Gemini disabled)"
        let alerts = m.alertsSent.isEmpty ? "" : " · alerts sent: " + m.alertsSent.map { "\($0)%" }.joined(separator: ", ")
        let head = "Gemini this month (\(m.month)): \(usd(m.spentMicros)) of the \(cap) cap"
        let reached = m.capMicros > 0 && m.spentMicros >= m.capMicros
        return reached ? head + " · cap reached, Gemini is skipped until next month" + alerts : head + " (\(m.percent)%)" + alerts
    }

    // MARK: Usage

    struct Count: Codable, Sendable { let value: String; let count: Int }

    struct Usage: Codable, Sendable {
        struct Tiles: Codable, Sendable { let visitorsPerDay: Double?; let listens: Int; let foundShare: Double?; let medianListenSec: Double? }
        struct Day: Codable, Sendable, Identifiable { let day: String; let visitors: Int; let listens: Int; var id: String { day } }
        struct Load: Codable, Sendable { let firstDownloadSec: Double?; let cachedSec: Double? }
        struct Failures: Codable, Sendable { let unsupported: Int; let other: Int }
        let range: String
        let updatedAt: String
        let stale: Bool
        let tiles: Tiles
        let days: [Day]
        let screens, layouts, backends, devices, timeZones, micProblems: [Count]
        let modelFailures: Failures
        let load: Load
        let failed: [String]
    }

    private static let screenGroup = [
        "listen": "Listen", "recordings": "Recordings", "recording": "Recordings", "species": "Species", "species-detail": "Species",
        "species-history": "Species", "map": "Map", "settings": "Settings", "account": "Settings", "whats-new": "Settings", "help": "Help",
        "signin": "Sign in & sign up", "signup": "Sign in & sign up", "forgot-password": "Sign in & sign up",
        "reset-password": "Sign in & sign up", "admin": "Admin", "admin-users": "Admin", "admin-usage": "Admin",
    ]
    static func screenLabel(_ v: String) -> String { screenGroup[v] ?? "Other" }
    static func layoutLabel(_ v: String) -> String { ["focus": "Focus", "consolidated": "Consolidated", "dock": "Dock", "birdamp": "BirdAmp"][v] ?? "Other" }
    static func backendLabel(_ v: String) -> String { ["webgl": "WebGL (fast)", "wasm": "WASM", "cpu": "CPU (slow)"][v] ?? "Other" }
    static func micLabel(_ v: String) -> String {
        ["denied": "Microphone blocked", "no-mic": "No microphone found", "insecure": "Page not secure (no HTTPS)",
         "unsupported": "Browser can’t record", "busy": "Microphone in use by another app", "other": "Other microphone problem"][v]
            ?? "Other microphone problem"
    }

    private static let zones: [(String, String)] = [
        (#"^America/(New_York|Detroit|Indiana/(?!Knox|Tell_City)|Kentucky/)"#, "US Eastern"),
        (#"^America/(Chicago|Indiana/(Knox|Tell_City)|Menominee|North_Dakota/)"#, "US Central"),
        (#"^America/(Denver|Boise|Phoenix)"#, "US Mountain"),
        (#"^America/Los_Angeles$"#, "US Pacific"),
        (#"^America/(Anchorage|Juneau|Sitka|Yakutat|Nome|Metlakatla)$"#, "Alaska"),
        (#"^Pacific/Honolulu$"#, "Hawaii"),
        (#"^America/(Toronto|Montreal|Nipigon|Thunder_Bay|Iqaluit)$"#, "Canada Eastern"),
        (#"^America/(Winnipeg|Regina|Swift_Current|Rankin_Inlet|Resolute)$"#, "Canada Central"),
        (#"^America/(Edmonton|Yellowknife|Cambridge_Bay|Inuvik|Creston|Dawson_Creek|Fort_Nelson|Whitehorse|Dawson)$"#, "Canada Mountain"),
        (#"^America/Vancouver$"#, "Canada Pacific"),
        (#"^America/(Halifax|Moncton|Glace_Bay|Goose_Bay)$"#, "Canada Atlantic"),
        (#"^America/St_Johns$"#, "Newfoundland"),
    ]
    static func timeZoneLabel(_ tz: String) -> String {
        zones.first { tz.range(of: $0.0, options: .regularExpression) != nil }?.1 ?? "Other"
    }

    /// "iOS|Safari|Mobile" → "iPhone Safari"; every desktop is "Desktop" (`deviceLabel`).
    static func deviceLabel(_ key: String) -> String {
        let p = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let os = p.count > 0 ? p[0] : "", browser = p.count > 1 ? p[1] : "", type = p.count > 2 ? p[2] : ""
        if type == "Desktop" { return "Desktop" }
        let kind = os == "iOS" ? (type == "Tablet" ? "iPad" : "iPhone") : os == "Android" ? (type == "Tablet" ? "Android tablet" : "Android") : (os.isEmpty ? "Other" : os)
        return !browser.isEmpty && browser != "Other" ? "\(kind) \(browser)" : kind
    }

    struct Bar: Equatable, Identifiable, Sendable { let label: String; let count: Int; var id: String { label } }

    /// Counts sharing a label added up, biggest first; past `max` into "Other" (`groupCounts`).
    static func group(_ rows: [Count], label: (String) -> String, max: Int = 6) -> [Bar] {
        var sums: [(String, Int)] = []
        for r in rows {
            let l = label(r.value)
            if let i = sums.firstIndex(where: { $0.0 == l }) { sums[i].1 += r.count } else { sums.append((l, r.count)) }
        }
        let sorted = sums.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map(\.element)
        let named = sorted.filter { $0.0 != "Other" }
        var other = sorted.first { $0.0 == "Other" }?.1 ?? 0
        let room = other > 0 || named.count > max ? max - 1 : max
        other += named.dropFirst(room).reduce(0) { $0 + $1.1 }
        let keep = named.prefix(room).map { Bar(label: $0.0, count: $0.1) }
        return other > 0 ? keep + [Bar(label: "Other", count: other)] : keep
    }

    /// 250 → "4m 10s"; 42 → "42s"; nil → "–" (`shortDuration`).
    static func shortDuration(_ sec: Double?) -> String {
        guard let sec, sec.isFinite else { return "–" }
        let s = Int((sec + 0.5).rounded(.down))
        if s < 60 { return "\(s)s" }
        let h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m \(s % 60)s"
    }

    /// "Updated 12 min ago (every 15 min)." (`updatedText`).
    static func updatedText(_ iso: String, now: Date, stale: Bool) -> String {
        let t = WebImport.date(iso) ?? now
        let min = Swift.max(0, Int((now.timeIntervalSince(t) / 60).rounded()))
        let when = min < 1 ? "just now" : min < 60 ? "\(min) min ago" : "\(Int((Double(min) / 60).rounded())) h ago"
        return stale ? "PostHog didn’t answer; showing the numbers from \(when)." : "Updated \(when) (every 15 min)."
    }
}
