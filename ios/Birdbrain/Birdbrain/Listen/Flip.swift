import Observation
import SwiftUI
import UIKit

/// ⇅ Flip (the web app's `src/ui/flip.ts`, DECISIONS.md #126; on the iPhone #174): pointing the bottom of the phone (and
/// its microphone) at a bird holds the screen upside down, and iPhones with Face ID never turn an app to upside-down
/// portrait, so the app turns its own picture 180°. The window's root view is turned (a UIKit transform), so taps,
/// scrolling and the safe areas follow the turned picture; sheets and alerts are not turned, as the web app's dialogs.
/// Only while listening (kept through BirdAmp's pause); it turns back when listening stops (`ContentView`).
@Observable
final class Flip {
    static let shared = Flip()

    private(set) var on = false
    /// A sheet that needs the keyboard (Ask, #175) is open: the picture stands upright until it closes, because iOS
    /// cannot turn the keyboard or the sheet (seen on Sabih's phone: the sheet came up upside down for him).
    private(set) var paused = false
    /// Whether the picture is turned right now: Flip on and no sheet holding it upright.
    var turned: Bool { on && !paused }
    /// The 3 s bubble after a fresh Start that points at the button.
    private(set) var hintShowing = false
    @ObservationIgnored private var hintTask: Task<Void, Never>?

    static let hintText = "Pointing the bottom at a bird? Tap ⇅ Flip to turn the screen."
    static let hintSeconds: Double = 3

    /// The button's words and its VoiceOver label, for both states (the web app's `flipLabels`).
    nonisolated static func labels(_ on: Bool) -> (text: String, accessibility: String) {
        on ? ("⇅ Flipped", "Turn the screen back") : ("⇅ Flip", "Turn the screen upside down, for pointing the phone at a bird")
    }

    func toggle() { set(!on) }

    func set(_ value: Bool) {
        hideHint()
        guard value != on else { return }
        on = value
        apply()
    }

    /// Hold the picture upright while a sheet is open (`true`), and turn it again after (`false`).
    func holdUpright(_ hold: Bool) {
        guard hold != paused else { return }
        paused = hold
        if on { apply() }
    }

    /// Once per fresh Start (not after a pause): the bubble for 3 seconds, unless already flipped.
    func showHint() {
        guard !on else { return }
        hintShowing = true
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.hintSeconds))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { self?.hintShowing = false }
        }
    }

    func hideHint() {
        hintTask?.cancel()
        hintTask = nil
        if hintShowing { hintShowing = false }
    }

    /// The turn's spring (Sabih, Dec 20: "smoother and have some weight to it"): a heavy mass on a soft spring, so it
    /// starts slowly, swings round and settles with a slight overshoot, about a second in all.
    nonisolated enum Motion {
        static let mass = 1.6
        static let stiffness = 110.0
        static let damping = 21.0
        /// Below 1: it overshoots a little, as something with weight does.
        static var dampingRatio: Double { damping / (2 * (stiffness * mass).squareRoot()) }
        /// How far the screen sinks halfway through the turn, as if it had depth.
        static let dip = 0.93
        /// When the settling bump is felt, seconds after the turn starts.
        static let landing = 0.42
    }

    /// The page colour of the theme showing (set by `ContentView`), behind the turning picture.
    @ObservationIgnored var pageColor: UIColor = .black
    private static var pageColor: UIColor { shared.pageColor }

    /// Turns the app's root view in every window of the app: a real rotation (`transform.rotation.z`, so it spins
    /// rather than squashing through a flat line as a 180° transform animation does), with a small dip in size and a
    /// soft bump felt as it lands. Reduce Motion: at once.
    private func apply() {
        let target: CGFloat = turned ? .pi : 0
        let reduce = UIAccessibility.isReduceMotionEnabled
        for scene in UIApplication.shared.connectedScenes {
            guard let windows = (scene as? UIWindowScene)?.windows else { continue }
            for window in windows {
                guard let view = window.rootViewController?.view else { continue }
                // The corners uncovered mid-turn show the window: the page's colour, not black.
                window.backgroundColor = Self.pageColor
                let layer = view.layer
                // Start from where it is now, so a second tap mid-turn swings back from there.
                var from = (layer.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? (turned ? 0 : .pi)
                if abs(abs(from) - .pi) < 0.001 { from = .pi } // a turned layer can read as -π
                layer.removeAllAnimations()
                view.transform = CGAffineTransform(rotationAngle: target)
                guard !reduce else { continue }

                let spin = CASpringAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = from
                spin.toValue = target
                spin.mass = Motion.mass
                spin.stiffness = Motion.stiffness
                spin.damping = Motion.damping
                spin.duration = spin.settlingDuration

                let sink = CAKeyframeAnimation(keyPath: "transform.scale")
                sink.values = [1, Motion.dip, 1]
                sink.keyTimes = [0, 0.4, 1]
                sink.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
                sink.duration = Motion.landing * 1.6

                layer.add(spin, forKey: "flip.spin")
                layer.add(sink, forKey: "flip.sink")
            }
        }
        guard !reduce else { return }
        let start = UIImpactFeedbackGenerator(style: .light)
        let land = UIImpactFeedbackGenerator(style: .medium)
        start.impactOccurred(intensity: 0.5)
        land.prepare()
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.landing) { land.impactOccurred(intensity: 0.8) }
    }
}

/// The panel's Flip button: "⇅ Flip", pressed "⇅ Flipped".
struct FlipButton: View {
    var flip = Flip.shared
    var tint: Color

    var body: some View {
        let l = Flip.labels(flip.on)
        Button { flip.toggle() } label: {
            Text(l.text)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(Capsule().fill(flip.on ? tint.opacity(0.25) : .clear))
                .overlay(Capsule().stroke(tint.opacity(0.45)))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .accessibilityLabel(l.accessibility)
        .accessibilityAddTraits(flip.on ? [.isSelected] : [])
    }
}

/// The 3 s bubble pointing up at the Flip button (it takes no taps).
struct FlipHint: View {
    /// Under the button, pointing up; or above its panel, pointing down (Focus's panel low on the screen).
    var pointsUp = true
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if pointsUp { Triangle().fill(palette.text).frame(width: 14, height: 7).padding(.trailing, 28) }
            Text("Pointing the bottom at a bird? Tap \(Text("⇅ Flip").bold()) to turn the screen.")
                .font(.subheadline)
                .foregroundStyle(palette.page)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(palette.text))
            if !pointsUp { Triangle().fill(palette.text).frame(width: 14, height: 7).rotationEffect(.degrees(180)).padding(.trailing, 28) }
        }
        .frame(maxWidth: 300, alignment: .trailing)
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .transition(.opacity)
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                p.closeSubpath()
            }
        }
    }
}
