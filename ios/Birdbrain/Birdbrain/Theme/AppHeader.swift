import SwiftUI

/// The header on every screen, as the web app's (`src/ui/app.ts`, design guide §5; DECISIONS.md #156): the app's icon
/// and name on the left, the status pill and the eclipse switch on the right, on the card colour with a line under it.
struct AppHeader: View {
    let listen: ListenModel
    let eclipse: Eclipse
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Metrics.s2) {
            HStack(spacing: Metrics.s2) {
                Image("Logo").resizable().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
                // The title gives way (shrinks) before the status word is cut (seen on Sabih's phone, #162).
                Text("Sabih’s Birdbrain")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                StatusPill(text: pill.text, tone: pill.tone)
                    .fixedSize()
                    .layoutPriority(1)
            }
            EclipseSwitch(eclipse: eclipse)
        }
        .padding(.horizontal, Metrics.s3)
        .padding(.vertical, Metrics.s2)
        // The header dims with the page during the eclipse, through its background only: a second veil over the title
        // and pill drew a darker box around them (seen on Sabih's phone, #167). The switch draws over it, lit.
        .background(palette.card.overlay(Color(hex: 0x070403).opacity(eclipse.look.veil)).ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { palette.line.frame(height: 1) }
    }

    /// The pill's words (the web app's "Model ready", "Listening", "Paused", "Mic blocked").
    private var pill: (text: String, tone: StatusPill.Tone) {
        switch listen.state {
        case .idle: ("Ready", .ok)
        case .starting: ("Starting…", .neutral)
        case .listening: ("Listening", .ok)
        case .interrupted: ("Paused", .warn)
        case .denied: ("Mic blocked", .error)
        case .failed: ("Problem", .error)
        }
    }
}
