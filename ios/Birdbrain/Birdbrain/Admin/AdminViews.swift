import Charts
import SwiftUI

/// The admin's pages (DECISIONS.md #163), as the web app's: User management (the only entry, from Settings ›
/// Account), and from it Ask costs and Usage.
struct UserManagementView: View {
    let account: Account
    @State private var users: [Admin.User] = []
    @State private var status = "Loading…"
    @State private var notice: String?
    @State private var pending: (user: Admin.User, action: Admin.Action)?
    @State private var typedEmail = ""
    @State private var busy = false
    @Environment(\.palette) private var palette

    var body: some View {
        List {
            Group {
                Section {
                    Text("New accounts are let in once their email is confirmed. Disable signs someone out and keeps them out; after Delete they could sign up again.")
                        .font(.footnote).foregroundStyle(palette.muted)
                    Text(status).font(.footnote).foregroundStyle(palette.muted)
                    if let notice { Text(notice).font(.subheadline) }
                }
                Section {
                    NavigationLink { UsageView(account: account) } label: {
                        VStack(alignment: .leading) { Text("Usage"); Text("Anonymous counts: screens, listens, devices, errors").font(.caption).foregroundStyle(palette.muted) }
                    }
                    NavigationLink { AskCostsView(account: account) } label: {
                        VStack(alignment: .leading) { Text("Ask costs"); Text("Which service answered and what it cost").font(.caption).foregroundStyle(palette.muted) }
                    }
                }
                Section("Accounts") {
                    ForEach(users) { u in row(u) }
                }
            }
            .cardRows()
        }
        .themedList()
        .disabled(busy)
        .navigationTitle("User management")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .alert(pending.map { $0.action.label } ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil; typedEmail = "" } })) {
            if let p = pending {
                if p.action == .delete {
                    TextField("Their email", text: $typedEmail).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Delete", role: .destructive) { Task { await run(p.user, p.action) } }
                        .disabled(!Admin.deleteConfirmed(typedEmail, email: p.user.email))
                } else {
                    Button(p.action.label, role: p.action == .approve || p.action == .reset ? nil : .destructive) { Task { await run(p.user, p.action) } }
                }
                Button("Cancel", role: .cancel) {}
            }
        } message: {
            if let p = pending { Text(Admin.confirmText(p.action, email: p.user.email)) }
        }
    }

    private func row(_ u: Admin.User) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(u.email).font(.subheadline.weight(.semibold))
                Spacer()
                Text(u.role == "admin" ? "Admin" : Admin.statusLabel(u.status)).font(.caption)
                    .foregroundStyle(u.status == "pending" ? palette.warn : palette.muted)
            }
            Text([u.name, u.createdAt.flatMap(WebImport.date).map { "signed up \($0.formatted(date: .abbreviated, time: .omitted))" }]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(palette.muted)
            let actions = Admin.actions(for: u, isSelf: u.id == account.user?.id)
            if !actions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(actions, id: \.self) { a in
                            Button(a.label) { pending = (u, a) }
                                .buttonStyle(.bordered).font(.caption)
                                .tint(a == .approve ? palette.accent : a == .delete ? palette.error : palette.text)
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        do {
            let r: Admin.Users = try await API.call("/v1/admin/users", token: account.session?.token)
            users = r.users
            status = "\(users.count) account\(users.count == 1 ? "" : "s")"
        } catch {
            status = error.localizedDescription
        }
    }

    private func run(_ u: Admin.User, _ a: Admin.Action) async {
        struct Empty: Encodable {}
        struct Confirm: Encodable { let confirm: String }
        busy = true
        defer { busy = false; pending = nil; typedEmail = "" }
        do {
            let body: any Encodable = a == .delete ? Confirm(confirm: typedEmail.trimmingCharacters(in: .whitespaces)) : Empty()
            let r: Admin.ActionReply = try await API.call("/v1/admin/users/\(u.id)/\(a.path)", body: body, token: account.session?.token)
            notice = Admin.resultText(a, email: u.email, emailed: r.emailed)
            await load()
        } catch let f as API.Failure where f.status == 404 {
            notice = "That account no longer exists."
            await load()
        } catch {
            notice = error.localizedDescription
        }
    }
}

/// Ask costs: which service answered and the monthly Gemini cap, then the estimated Gemini cost per UTC day.
struct AskCostsView: View {
    let account: Account
    @State private var costs: Admin.Costs?
    @State private var error: String?
    @Environment(\.palette) private var palette

    var body: some View {
        List {
            Group {
                Section {
                    Text("Last 30 days: which service answered (Claude with its estimated cost), then estimated Gemini cost per UTC day. Ollama uses its plan allowance; cache hits are free.")
                        .font(.footnote).foregroundStyle(palette.muted)
                    if let error { Text(error).foregroundStyle(palette.error) }
                }
                if let c = costs {
                    Section("Services") {
                        ForEach(Admin.providerRows(c)) { r in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text(r.provider).bold(); Text(r.model).font(.caption).foregroundStyle(palette.muted); Spacer(); Text(r.cost).monospacedDigit() }
                                Text("\(r.requests) answers · \(r.fallbacks) after fallback · \(r.promptTokens) prompt / \(r.answerTokens) answer tokens")
                                    .font(.caption).foregroundStyle(palette.muted).monospacedDigit()
                            }
                        }
                    }
                    if let m = c.month { Section { Text(Admin.capLine(m)).font(.subheadline) } }
                    Section("Gemini per day") {
                        let t = Admin.sum(c.days)
                        if c.days.isEmpty {
                            Text("No questions in the last 30 days (model \(c.model)).").foregroundStyle(palette.muted)
                        } else {
                            Text("Model \(c.model) · \(t.requests) model call\(t.requests == 1 ? "" : "s"), \(t.cacheHits) cache hit\(t.cacheHits == 1 ? "" : "s"), \(Admin.usd(t.costMicros)) in total"
                                 + (t.unpricedRequests > 0 ? " (\(t.unpricedRequests) unpriced)" : ""))
                                .font(.footnote).foregroundStyle(palette.muted)
                            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
                                GridRow { Text("Day").gridColumnAlignment(.leading); Text("Calls"); Text("Cached"); Text("Tokens"); Text("USD") }
                                    .font(.caption.weight(.semibold))
                                ForEach(c.days + [t], id: \.day) { d in
                                    GridRow {
                                        Text(d.day == "total" ? "Total" : d.day).gridColumnAlignment(.leading)
                                        Text("\(d.requests)"); Text("\(d.cacheHits)")
                                        Text("\(d.promptTokens + d.answerTokens + d.thinkingTokens)")
                                        Text(Admin.usd(d.costMicros))
                                    }
                                    .font(d.day == "total" ? .caption.weight(.semibold) : .caption)
                                }
                            }
                            .monospacedDigit()
                        }
                    }
                }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Ask costs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do { costs = try await API.call("/v1/admin/ask-costs", token: account.session?.token); error = nil } catch { self.error = error.localizedDescription }
    }
}

/// Usage: the anonymous counts the web app sends, read back from PostHog by the server (#121).
struct UsageView: View {
    let account: Account
    @State private var range = "7d"
    @State private var report: Admin.Usage?
    @State private var notConfigured = false
    @State private var error: String?
    @Environment(\.palette) private var palette

    private let ranges = [("today", "Today"), ("7d", "7 days"), ("30d", "30 days")]

    var body: some View {
        List {
            Group {
                Section {
                    Picker("Period", selection: $range) { ForEach(ranges, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented)
                    if let r = report { Text(Admin.updatedText(r.updatedAt, now: .now, stale: r.stale)).font(.caption).foregroundStyle(palette.muted) }
                    if notConfigured { Text("Usage counts are not set up on the server.").foregroundStyle(palette.muted) }
                    if let error { Text(error).foregroundStyle(palette.error) }
                }
                if let r = report { content(r) }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: range) { await load() }
    }

    @ViewBuilder private func content(_ r: Admin.Usage) -> some View {
        let failed = Set(r.failed)
        Section {
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    tile(failed.contains("days") || r.tiles.visitorsPerDay == nil ? "–" : "\(Int(r.tiles.visitorsPerDay!.rounded()))",
                         range == "today" ? "visitors today" : "visitors a day, on average")
                    tile(failed.contains("tiles") ? "–" : "\(r.tiles.listens)", "listens started")
                }
                GridRow {
                    tile(failed.contains("tiles") || r.tiles.foundShare == nil ? "–" : "\(Int((r.tiles.foundShare! * 100).rounded()))%", "of listens found a bird")
                    tile(failed.contains("tiles") ? "–" : Admin.shortDuration(r.tiles.medianListenSec), "typical listen (median)")
                }
            }
        }
        if !r.days.isEmpty {
            Section("Listens per day") {
                Chart(r.days) { d in
                    LineMark(x: .value("Day", d.day), y: .value("Listens", d.listens)).foregroundStyle(palette.accent)
                }
                .chartXAxis { AxisMarks(values: [r.days.first!.day, r.days.last!.day]) }
                .frame(height: 140)
            }
        }
        bars("Screens opened", Admin.group(r.screens, label: Admin.screenLabel), empty: "No screens opened yet.")
        bars("Listen layout used", Admin.group(r.layouts, label: Admin.layoutLabel), empty: "No listens yet.")
        bars("Model", Admin.group(r.backends, label: Admin.backendLabel), empty: "The model hasn’t loaded yet.")
        bars("Devices", Admin.group(r.devices, label: Admin.deviceLabel), empty: "No visits yet.")
        bars("Time zones", Admin.group(r.timeZones, label: Admin.timeZoneLabel), empty: "No visits yet.")
        Section("Errors") {
            ForEach(Admin.group(r.micProblems, label: Admin.micLabel)) { b in LabeledContent(b.label, value: "\(b.count)") }
            LabeledContent("Model download failed", value: "\(r.modelFailures.other)")
        }
        Section {
            Text("Counts from the web app only; the iPhone app sends none.").font(.caption).foregroundStyle(palette.muted)
        }
    }

    private func tile(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n).font(.title2.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bars(_ title: String, _ rows: [Admin.Bar], empty: String) -> some View {
        Section(title) {
            if rows.isEmpty { Text(empty).font(.footnote).foregroundStyle(palette.muted) }
            let top = rows.map(\.count).max() ?? 1
            ForEach(rows) { b in
                HStack {
                    Text(b.label).frame(width: 130, alignment: .leading).font(.subheadline)
                    GeometryReader { g in
                        Capsule().fill(palette.accent).frame(width: max(4, g.size.width * Double(b.count) / Double(top)))
                    }
                    .frame(height: 8)
                    Text("\(b.count)").font(.caption).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
        }
    }

    private func load() async {
        error = nil
        do {
            let data: UsageOrNot = try await API.call("/v1/admin/usage?range=\(range)", token: account.session?.token)
            switch data {
            case .report(let r): report = r; notConfigured = false
            case .notConfigured: report = nil; notConfigured = true
            }
        } catch let f as API.Failure {
            error = f.code == "usage_unavailable" ? "PostHog didn’t answer. Try again in a few minutes." : f.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }

    private enum UsageOrNot: Decodable {
        case report(Admin.Usage), notConfigured
        init(from d: Decoder) throws {
            if let r = try? Admin.Usage(from: d) { self = .report(r) } else { self = .notConfigured }
        }
    }
}
