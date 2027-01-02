import StoreKit
import SwiftUI

/// Free trial, days left, or the purchase (DECISIONS.md #250), over Listen when someone taps Start listening, or from
/// Settings. It says what it costs and what stops before the trial begins, as Apple's rule 3.1.1 asks.
struct TrialSheet: View {
    var pass: TrialPass = .shared
    var account: Account = .shared
    @State private var signingIn = false
    @State private var enteringCode = false
    @State private var height: CGFloat = 560
    @Environment(\.palette) private var palette

    /// "pay $1.99 once"; before Apple has told the price, no number is made up.
    private var cost: String { pass.price.map { "pay \($0) once" } ?? "buy it once" }

    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.s3) {
                switch pass.access {
                case .new: new
                case .trial(let days): trial(days)
                case .ended: ended
                case .owned: owned
                }
                if let note = pass.note {
                    Text(note).font(.callout).foregroundStyle(palette.text).multilineTextAlignment(.center)
                }
                if pass.access != .owned { links }
            }
            .padding(.horizontal, Metrics.s4)
            .padding(.top, 28)
            .padding(.bottom, Metrics.s3)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(palette.page.ignoresSafeArea())
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(pass.busy)
        .task { await pass.loadPrice() }
        .sheet(isPresented: $signingIn) { SignInSheet(account: account) }
        // Apple's own page for a code made in App Store Connect; the app never sees the code.
        .offerCodeRedemption(options: [], isPresented: $enteringCode) { result in
            Task {
                guard case .success(.verified(let t)) = result else { return await pass.codeEntered() }
                await t.finish()
                await pass.codeEntered(t.productID)
            }
        }
    }

    // MARK: The four states

    @ViewBuilder private var new: some View {
        picture
        words("Try it free for 7 days", "After that, \(cost) to keep listening. No subscription.")
        points(["Everything works during the trial", "You are not charged when it ends; listening stops until you buy", "Birds and recordings you save stay yours"])
        Button("Start 7-day free trial") { Task { await pass.startTrial() } }.buttonStyle(PrimaryButtonStyle()).disabled(!ready)
        buyButton(SecondaryButtonStyle())
    }

    @ViewBuilder private func trial(_ days: Int) -> some View {
        VStack(spacing: 4) {
            Text("\(days)").font(.system(size: 84, weight: .heavy)).foregroundStyle(palette.accent)
            Text(TrialRules.leftText(days)).font(.title2.weight(.bold)).foregroundStyle(palette.text).multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        HStack(spacing: 6) {
            ForEach(0..<TrialRules.days, id: \.self) { i in
                Capsule().fill(i < TrialRules.days - days ? palette.line : palette.accent).frame(height: 10)
            }
        }
        .accessibilityHidden(true)
        Text("After that, \(cost) to keep listening.").foregroundStyle(palette.muted).multilineTextAlignment(.center)
        if pass.asked == .settings {
            buyButton(PrimaryButtonStyle())
            Button("Not now") { pass.notNow() }.buttonStyle(SecondaryButtonStyle())
        } else {
            Button { pass.carryOn() } label: { Label("Continue trial", systemImage: "mic.fill") }.buttonStyle(PrimaryButtonStyle())
            buyButton(SecondaryButtonStyle())
        }
    }

    @ViewBuilder private var ended: some View {
        picture
        words("Your free trial has ended", "\(cost.prefix(1).uppercased() + cost.dropFirst()) to keep listening. No subscription.")
        points(["Your saved birds and recordings are still here"])
        buyButton(PrimaryButtonStyle())
        Button("Not now") { pass.notNow() }.buttonStyle(SecondaryButtonStyle())
    }

    @ViewBuilder private var owned: some View {
        picture
        words("Birdbrain is yours", "Thank you. It works on every iPhone with this Apple Account.")
        Button("Done") { pass.notNow() }.buttonStyle(PrimaryButtonStyle())
    }

    // MARK: Parts

    private var ready: Bool { pass.price != nil && !pass.busy }

    private var picture: some View {
        BirdsOnABranch().frame(height: 150).clipShape(.rect(cornerRadius: Metrics.cardRadius))
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title.weight(.bold)).foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(palette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func points(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(palette.accent).accessibilityHidden(true)
                    Text(line).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buyButton(_ style: some ButtonStyle) -> some View {
        Button(pass.price.map { "Buy for \($0)" } ?? "Buy") { Task { await pass.buyFull() } }.buttonStyle(style).disabled(!ready)
    }

    private var links: some View {
        VStack(spacing: 2) {
            HStack(spacing: Metrics.s3) {
                link("Enter a code") { enteringCode = true }
                link("Restore purchase") { Task { await pass.restore() } }
            }
            if account.user == nil && pass.access != .ended {
                link("Have an account? Sign in") { signingIn = true }
            }
            if pass.price == nil && pass.note != nil { link("Try again") { Task { await pass.loadPrice() } } }
        }
        .disabled(pass.busy)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.subheadline.weight(.semibold)).underline().frame(minHeight: 44).contentShape(.rect) }
            .buttonStyle(.borderless)
    }
}
