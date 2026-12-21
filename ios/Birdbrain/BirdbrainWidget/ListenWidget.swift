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
    static func onAccent(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(red: 0x0B / 255, green: 0x1F / 255, blue: 0x16 / 255) : .white }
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
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    logo
                    Text("Sabih’s Birdbrain").font(.headline).foregroundStyle(Look.text(scheme))
                    Text("Tap to start listening. Birds are named on your iPhone.").font(.caption).foregroundStyle(Look.muted(scheme))
                }
                Spacer(minLength: 0)
                micButton(size: 96)
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                logo
                Spacer(minLength: 0)
                HStack {
                    micButton(size: 58)
                    Spacer(minLength: 0)
                }
                Text("Listen").font(.headline).foregroundStyle(Look.text(scheme))
            }
        }
    }

    private var logo: some View {
        Image("Logo").resizable().scaledToFit().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7))
            .accessibilityHidden(true)
    }

    /// The app's Start button in small: an accent circle with a soft ring and the microphone.
    private func micButton(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Look.accent(scheme).opacity(0.22))
            Circle().fill(Look.accent(scheme)).padding(size * 0.07)
            Image(systemName: "mic.fill").font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(Look.onAccent(scheme))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Start listening")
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
