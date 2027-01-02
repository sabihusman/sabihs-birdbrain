import SwiftData
import SwiftUI

/// The first-visit welcome (the web app's `src/ui/components/welcome.ts`, DECISIONS.md #68, #94; on the iPhone #176):
/// shown in Listen's place until "Start identifying" or a sign-in. The header and tabs stay, so everything else works
/// behind it. The iPhone app carries its bird model inside, so unlike the web app nothing waits to download.
nonisolated enum Welcome {
    /// Set by "Start identifying".
    static let doneKey = "birdbrain.welcome.v1"

    /// The web app's rule (`shouldShowWelcome`): only when nothing says this phone has used Birdbrain before. Here
    /// the signals are the choice itself, a signed-in account, and anything saved (sightings or recordings), so
    /// people who used the app before the welcome existed never see it.
    static func shouldShow(done: Bool, signedIn: Bool, hasSaved: Bool) -> Bool {
        !done && !signedIn && !hasSaved
    }

    static let title = "Who’s singing out there?"
    static let pitch = "Birdbrain listens and tells you which birds are singing. It runs on your phone, so your audio never leaves it."
    /// The three lines with their icons: bold start, then the rest (the web app's, with the iPhone's model on board).
    static let features: [(icon: String, strong: String, rest: String)] = [
        ("mic", "Identifies birds by sound", ", live, and shows you why it thinks so."),
        ("checkmark.shield", "Private by design.", " Listening works with no account and no signal: the bird model is already on your phone."),
        ("person", "An account is optional.", " It adds Ask about this bird and sharing your sightings with friends."),
    ]
    static let start = "Start identifying"
    static let signIn = "Sign in"
    static let signUp = "Create account"
    static let fine = "Free for 7 days, then one purchase. No ads, no subscription. An account is optional, and ready as soon as you confirm your email."
    /// The bundled photo and its credit, as the licence asks (CC BY-SA 4.0).
    static let photoAlt = "A song thrush standing on a mossy stump"
    static let credit = "Song thrush: Dion Art, CC BY-SA 4.0"
    static let creditURL = URL(string: "https://commons.wikimedia.org/wiki/File:%D0%9F%D0%B5%D0%B2%D1%87%D0%B8%D0%B9_%D0%B4%D1%80%D0%BE%D0%B7%D0%B4_%D0%BD%D0%B0_%D0%BF%D0%B5%D0%BD%D1%8C%D0%BA%D0%B5_(Turdus_philomelos),_%D0%91%D0%B8%D1%82%D1%86%D0%B5%D0%B2%D1%81%D0%BA%D0%B8%D0%B9_%D0%BB%D0%B5%D1%81.jpg")!
}

/// The welcome card: photo with its credit, title, pitch, three lines with icons, the one filled button, Sign in and
/// Create account side by side, and the small print.
struct WelcomeView: View {
    /// "Start identifying" was tapped.
    let onStart: () -> Void
    @State private var signingIn: SignInSheet.Mode?
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.s3) {
                VStack(alignment: .trailing, spacing: 4) {
                    Color.clear.frame(maxWidth: .infinity).frame(height: 150)
                        .overlay {
                            Image("WelcomeThrush").resizable().scaledToFill().allowsHitTesting(false)
                                .accessibilityLabel(Welcome.photoAlt)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: Metrics.controlRadius))
                    Text(Welcome.credit)
                        .font(.caption2).foregroundStyle(palette.muted)
                }
                Text(Welcome.title)
                    .font(.system(size: 30, weight: .bold)).foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                Text(Welcome.pitch).font(.body).foregroundStyle(palette.muted)
                VStack(alignment: .leading, spacing: Metrics.s2) {
                    ForEach(Welcome.features, id: \.strong) { f in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: f.icon).font(.body.weight(.semibold)).foregroundStyle(palette.accent)
                                .frame(width: 22)
                            Text("\(Text(f.strong).bold())\(f.rest)").foregroundStyle(palette.text)
                        }
                    }
                }
                VStack(spacing: Metrics.s2) {
                    Button(Welcome.start, action: onStart).buttonStyle(PrimaryButtonStyle())
                    HStack(spacing: Metrics.s2) {
                        Button { signingIn = .signIn } label: { Text(Welcome.signIn).lineLimit(1).minimumScaleFactor(0.75) }
                            .buttonStyle(SecondaryButtonStyle())
                        Button { signingIn = .create } label: { Text(Welcome.signUp).lineLimit(1).minimumScaleFactor(0.75) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(.top, Metrics.s1)
                Text(Welcome.fine).font(.footnote).foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .padding(Metrics.s4)
            .card(padding: 0)
            .padding(Metrics.s3)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(palette.page)
        .sheet(item: $signingIn) { mode in SignInSheet(account: .shared, mode: mode) }
    }
}

extension SignInSheet.Mode: Identifiable {
    var id: String { "\(self)" }
}
