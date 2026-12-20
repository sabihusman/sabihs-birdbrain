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

    /// Turns the app's root view in every window of the app.
    private func apply() {
        let turn = turned ? CGAffineTransform(rotationAngle: .pi) : .identity
        let reduce = UIAccessibility.isReduceMotionEnabled
        for scene in UIApplication.shared.connectedScenes {
            guard let windows = (scene as? UIWindowScene)?.windows else { continue }
            for window in windows {
                guard let view = window.rootViewController?.view else { continue }
                if reduce {
                    view.transform = turn
                } else {
                    UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) { view.transform = turn }
                }
            }
        }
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
