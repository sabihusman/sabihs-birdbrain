import SwiftUI

/// The web app's two themes (docs/DESIGN_GUIDE.md §3, `src/styles.css`; DECISIONS.md #156): "Forest Night" (dark) and
/// "Field Guide, cream" (light), as colour tokens. The app's own colours come only from here.
struct Palette: Equatable {
    let page, panel, onPanel, card, surface2, line, text, muted, accent, onAccent, live, ok, warn, error, focus: Color

    /// "Forest Night".
    static let dark = Palette(
        page: Color(hex: 0x121A17), panel: Color(hex: 0x1C2A25), onPanel: Color(hex: 0xE4EDE8), card: Color(hex: 0x1A2420),
        surface2: Color(hex: 0x1C2A25), line: Color(hex: 0x2A3833), text: Color(hex: 0xE4EDE8), muted: Color(hex: 0x93A39C),
        accent: Color(hex: 0x5FCB97), onAccent: Color(hex: 0x0B1F16), live: Color(hex: 0x5FCB97), ok: Color(hex: 0x5FCB97),
        warn: Color(hex: 0xE8B36A), error: Color(hex: 0xE07A5F), focus: Color(hex: 0xE8B36A))

    /// "Field Guide, cream" (styles.css values, which the guide's table follows except --muted and --warn: the
    /// stylesheet is what the web app shows).
    static let light = Palette(
        page: Color(hex: 0xF4ECDA), panel: Color(hex: 0x2F5A48), onPanel: Color(hex: 0xF8F3E6), card: Color(hex: 0xFBF6EC),
        surface2: Color(hex: 0xF1E9D6), line: Color(hex: 0xE3D9C2), text: Color(hex: 0x24302A), muted: Color(hex: 0x5F665C),
        accent: Color(hex: 0x2F5A48), onAccent: .white, live: Color(hex: 0xB9D3B0), ok: Color(hex: 0x2F7A55),
        warn: Color(hex: 0x8F5614), error: Color(hex: 0xB5432C), focus: Color(hex: 0xA8661B))

    static func of(_ scheme: ColorScheme) -> Palette { scheme == .dark ? .dark : .light }
}

/// Spacing, radii and type sizes (design guide §4).
enum Metrics {
    static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 16, s4: CGFloat = 24, s5: CGFloat = 32
    static let cardRadius: CGFloat = 20, controlRadius: CGFloat = 14
}

/// Which theme shows, as the web app decides it (#145): the stored choice, else the phone's setting.
enum ThemeChoice {
    static let key = "birdbrain.theme"

    static func resolve(stored: String, system: ColorScheme) -> ColorScheme {
        switch stored {
        case "dark": .dark
        case "light": .light
        default: system
        }
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.dark
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

// MARK: - Components (design guide §5)

/// A card: the card colour, a 1 pt border in the line colour, 20 pt corners.
struct CardStyle: ViewModifier {
    @Environment(\.palette) private var palette
    var padding: CGFloat = Metrics.s3

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius).stroke(palette.line, lineWidth: 1))
    }
}

/// A secondary button: card background with a border, at least 48 pt tall.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(palette.text)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: Metrics.controlRadius).stroke(palette.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The primary button: filled with the accent, at least 52 pt tall (Focus's Start bar, the layout sheet's Done).
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.bold))
            .lineLimit(1).minimumScaleFactor(0.7) // whole at larger text sizes
            .foregroundStyle(palette.onAccent)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(palette.accent))
            .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.5)
    }
}

/// A status pill: a dot and a short label ("Model ready", "Listening"); the text is always there.
struct StatusPill: View {
    enum Tone { case ok, warn, error, neutral }
    @Environment(\.palette) private var palette
    let text: String
    let tone: Tone

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(text).lineLimit(1).truncationMode(.tail)
        }
        .font(.caption)
        .foregroundStyle(tone == .ok ? palette.accent : tone == .error ? palette.error : palette.muted)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(palette.surface2))
    }

    private var dot: Color {
        switch tone {
        case .ok: palette.ok
        case .warn: palette.warn
        case .error: palette.error
        case .neutral: palette.muted
        }
    }
}

/// A List or Form on the page colour, its rows on the card colour (apply `cardRows()` to the rows' group).
struct ThemedList: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(palette.page)
    }
}

struct CardRows: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View { content.listRowBackground(palette.card) }
}

extension View {
    func card(padding: CGFloat = Metrics.s3) -> some View { modifier(CardStyle(padding: padding)) }
    func themedList() -> some View { modifier(ThemedList()) }
    func cardRows() -> some View { modifier(CardRows()) }
}
