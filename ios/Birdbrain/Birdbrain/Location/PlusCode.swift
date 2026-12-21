import SwiftUI
import UIKit

/// Plus Codes (Open Location Code) and the web app's location details (DECISIONS.md #182): `src/geo/pluscode.ts`
/// (which uses Google's `open-location-code` 1.0.3), the accuracy words of `src/app/position-watch.ts`, and
/// `src/ui/components/location-block.ts`. `PlusCodeTests` checks them against the web app's own output.
nonisolated enum PlusCode {
    private static let alphabet = Array("23456789CFGHJMPQRVWX")
    private static let resolutions = [20.0, 1.0, 0.05, 0.0025, 0.000125]

    /// The full 10-character code ("86H8J72G+69"), about 14 m × 14 m, as `OpenLocationCode.encode` makes it.
    static func encode(latitude: Double, longitude: Double) -> String {
        var lat = min(90, max(-90, latitude))
        var lon = longitude
        while lon < -180 { lon += 360 }
        while lon >= 180 { lon -= 360 }
        // Latitude 90 is moved just inside, so the code can be decoded (computeLatitudePrecision(10) = 20^-3).
        if lat == 90 { lat -= pow(20, -3) }
        var adjLat = lat + 90, adjLon = lon + 180
        var code = ""
        for pair in 0..<5 {
            let place = resolutions[pair]
            var digit = Int((adjLat / place).rounded(.down))
            adjLat -= Double(digit) * place
            code.append(alphabet[digit])
            digit = Int((adjLon / place).rounded(.down))
            adjLon -= Double(digit) * place
            code.append(alphabet[digit])
            if pair == 3 { code.append("+") }
        }
        return code
    }

    /// "41.60050, -93.72410" (`formatLatLon`).
    static func coordinates(latitude: Double, longitude: Double) -> String {
        String(format: "%.5f, %.5f", latitude, longitude)
    }

    /// A Google Maps search for the spot (`googleMapsUrl`); it opens the Maps app when installed.
    static func googleMapsURL(latitude: Double, longitude: Double) -> URL {
        let query = String(format: "%.6f,%.6f", latitude, longitude).replacingOccurrences(of: ",", with: "%2C")
        return URL(string: "https://www.google.com/maps/search/?api=1&query=\(query)")!
    }

    static let help = "Google's short code for this spot; works in Google Maps."
    static let imprecise = "Precise Location looks off: Settings › Privacy & Security › Location Services › Sabih’s Birdbrain."
    static let legacy = "Older sighting: position may be from when listening started."

    /// A fix older than this at the moment of the sighting is only "approximate" (`STALE_FIX_MS`).
    static let staleFix: TimeInterval = 60
    /// A fix worse than this many metres is only "approximate" (`COARSE_ACCURACY_M`).
    static let coarseAccuracy = 100.0
    /// iOS with Precise Location off lands around 1–3 km (`IMPRECISE_ACCURACY_M`).
    static let impreciseAccuracy = 1000.0

    static func isApproximate(accuracy: Double?, fixTime: Date?, at time: Date) -> Bool {
        guard let fixTime else { return true }
        guard let accuracy, accuracy <= coarseAccuracy else { return true }
        return time.timeIntervalSince(fixTime) > staleFix
    }

    /// "±12 m", "approximate (±1.4 km)", "approximate" (`describeAccuracy`).
    static func describe(accuracy: Double?, fixTime: Date?, at time: Date) -> String {
        let rough = isApproximate(accuracy: accuracy, fixTime: fixTime, at: time)
        let reading = accuracy.map { a -> String in
            let metres = Int((a + 0.5).rounded(.down))
            return metres >= 1000 ? "±" + String(format: "%.1f", Double(metres) / 1000) + " km" : "±\(metres) m"
        }
        guard rough else { return reading ?? "" }
        return reading.map { "approximate (\($0))" } ?? "approximate"
    }

    static func looksImprecise(accuracy: Double?) -> Bool { (accuracy ?? 0) >= impreciseAccuracy }
}

/// Coordinates with their accuracy and a Copy button, a Google Maps link, and the Plus Code folded under "More location
/// details" with one line saying what it is (the web app's location block).
struct LocationDetails: View {
    let latitude: Double
    let longitude: Double
    let accuracy: Double?
    let fixTime: Date?
    /// When the bird was heard, against which the fix's age counts.
    let time: Date
    @State private var copied: String?
    @Environment(\.palette) private var palette

    var body: some View {
        let coords = PlusCode.coordinates(latitude: latitude, longitude: longitude)
        let code = PlusCode.encode(latitude: latitude, longitude: longitude)
        let reading = PlusCode.describe(accuracy: accuracy, fixTime: fixTime, at: time)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Coordinates").font(.caption).foregroundStyle(palette.muted)
                    Text(coords).font(.callout.monospaced()).textSelection(.enabled)
                    if !reading.isEmpty {
                        Text(reading).font(.caption)
                            .foregroundStyle(PlusCode.isApproximate(accuracy: accuracy, fixTime: fixTime, at: time) ? palette.warn : palette.muted)
                    }
                }
                Spacer()
                copyButton(coords, label: "Copy coordinates")
            }
            if fixTime == nil { note(PlusCode.legacy) }
            if PlusCode.looksImprecise(accuracy: accuracy) { note(PlusCode.imprecise) }
            // Borderless: in a list row, a tap elsewhere in the row must not open Google Maps.
            Link("Open in Google Maps", destination: PlusCode.googleMapsURL(latitude: latitude, longitude: longitude))
                .font(.footnote)
                .buttonStyle(.borderless)
            DisclosureGroup("More location details") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Plus Code").font(.caption).foregroundStyle(palette.muted)
                            Text(code).font(.callout.monospaced()).textSelection(.enabled)
                        }
                        Spacer()
                        copyButton(code, label: "Copy Plus Code")
                    }
                    note(PlusCode.help)
                }
                .padding(.top, 4)
            }
            .font(.footnote)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(palette.muted)
    }

    /// "Copy", then "Copied" for 1.5 s (`copyText`).
    private func copyButton(_ text: String, label: String) -> some View {
        Button(copied == text ? "Copied" : "Copy") {
            UIPasteboard.general.string = text
            copied = text
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copied == text { copied = nil }
            }
        }
        .font(.footnote.weight(.semibold))
        .buttonStyle(.bordered)
        .accessibilityLabel(label)
    }
}
