import AppIntents
import SwiftUI
import WidgetKit

/// Birdbrain's widgets (DECISIONS.md #192): one tap opens the app already listening (Sabih chose this over starting
/// in the background). Home Screen (small, medium), Lock Screen (round, rectangular, one line) and a Control Center
/// button, which can also go on the Action button. They all open `birdbrain://listen`.
@main
struct BirdbrainWidgets: WidgetBundle {
    var body: some Widget {
        ListenWidget()
        ListenControl()
    }
}

/// The link every widget opens; the app starts listening when it receives it (`ContentView.onOpenURL`).
enum ListenLink {
    static let url = URL(string: "birdbrain://listen")!
}

/// The app's colours: the light "Field Guide" and dark "Forest Night" palettes (Theme.swift).
private enum Look {
    static func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(red: 0x5F / 255, green: 0xCB / 255, blue: 0x97 / 255) : Color(red: 0x2F / 255, green: 0x5A / 255, blue: 0x48 / 255) }
    static func text(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(red: 0xE4 / 255, green: 0xED / 255, blue: 0xE8 / 255) : Color(red: 0x24 / 255, green: 0x30 / 255, blue: 0x2A / 255) }
    static func muted(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(red: 0x93 / 255, green: 0xA3 / 255, blue: 0x9C / 255) : Color(red: 0x5F / 255, green: 0x66 / 255, blue: 0x5C / 255) }
}

struct ListenEntry: TimelineEntry { let date: Date }

/// Nothing changes over time: one entry, never refreshed.
struct ListenProvider: TimelineProvider {
    func placeholder(in context: Context) -> ListenEntry { ListenEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (ListenEntry) -> Void) { completion(ListenEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ListenEntry>) -> Void) {
        completion(Timeline(entries: [ListenEntry(date: .now)], policy: .never))
    }
}

struct ListenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BirdbrainListen", provider: ListenProvider()) { _ in
            ListenWidgetView()
                .containerBackground(Color("WidgetBackground"), for: .widget)
                .widgetURL(ListenLink.url)
        }
        .configurationDisplayName("Listen")
        .description("Opens Birdbrain already listening for birds.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct ListenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "mic.fill").font(.title2)
            }
            .accessibilityLabel("Listen for birds")
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: "mic.fill").font(.title3)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Birdbrain").font(.headline).widgetAccentable()
                    Text("Tap to listen").font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            Label("Listen for birds", systemImage: "mic.fill")
        case .systemMedium:
            HStack(spacing: 14) {
                HStack(spacing: 2) {
                    logo(100)
                    waves(.right, size: 36)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("What’s singing?").font(.system(size: 19, weight: .bold)).foregroundStyle(Look.text(scheme))
                    Text("Tap to listen and name the birds near you.").font(.system(size: 13)).foregroundStyle(Look.muted(scheme))
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("What’s singing? Tap to listen and name the birds near you.")
        default:
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    waves(.left, size: 26)
                    logo(76)
                    waves(.right, size: 26)
                }
                Text("Tap to listen").font(.system(size: 14, weight: .semibold)).foregroundStyle(Look.text(scheme))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Tap to listen for birds")
        }
    }

    /// The app's bird, large: Sabih chose this look (#192).
    private func logo(_ size: CGFloat) -> some View {
        Image("Logo").resizable().scaledToFit().frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }

    private enum Side { case left, right }

    /// Sound coming from the bird.
    private func waves(_ side: Side, size: CGFloat) -> some View {
        Image(systemName: side == .left ? "wave.3.left" : "wave.3.right")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Look.accent(scheme).opacity(0.7))
            .accessibilityHidden(true)
    }
}

/// Control Center (and the Action button): "Listen for birds".
struct ListenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "BirdbrainListenControl") {
            ControlWidgetButton(action: OpenURLIntent(ListenLink.url)) {
                Label("Listen for birds", systemImage: "mic.fill")
            }
        }
        .displayName("Listen for birds")
        .description("Opens Birdbrain already listening.")
    }
}

#Preview(as: .systemSmall) { ListenWidget() } timeline: { ListenEntry(date: .now) }
#Preview(as: .systemMedium) { ListenWidget() } timeline: { ListenEntry(date: .now) }
