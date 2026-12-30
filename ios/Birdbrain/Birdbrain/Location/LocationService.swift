import CoreLocation

/// The phone's position for BirdNET's location filter (DECISIONS.md #150), as the web app's `getCurrentPosition`
/// (`src/app/location.ts`): one approximate fix (about a kilometre is plenty for a species range), a reading up to
/// five minutes old is fine, and an "Approximate location" choice in iOS works too. The position stays on the phone,
/// except what "Ask about this bird" sends for a member's question: a region code, and for a "near me" question the
/// position rounded to about 10 km, shown in the Ask box before sending (`AskRegion`, #159).
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    /// One for the app: Listen's filter and Ask's region read the same fix.
    static let shared = LocationService()
    enum Status: Equatable {
        case idle
        case locating
        case located
        /// Refused in Settings (or restricted): only Settings can change it.
        case denied
        /// Allowed, but no position could be found.
        case unavailable
    }

    private(set) var status: Status = .idle
    private(set) var location: CLLocation?

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        super.init()
        #if DEBUG
        if ShotDemo.wanted { picked = ShotDemo.place }
        #endif
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    // MARK: A picked place (#190; the web app's manual location, #105)

    /// A town picked by name when the phone's location is off or not wanted: the location filter, the local species
    /// list and "Near …" use it; sightings are never stamped with it (they keep only a real fix).
    struct PickedPlace: Codable, Equatable, Sendable {
        /// "Ithaca, NY".
        let name: String
        let latitude: Double
        let longitude: Double
        /// "Ithaca": the first part, for "Near …" (`pickedName`).
        var shortName: String { name.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? name }
    }

    private static let placeKey = "birdbrain.location.place.v1"
    private(set) var picked: PickedPlace? = UserDefaults.standard.data(forKey: LocationService.placeKey)
        .flatMap { try? JSONDecoder().decode(PickedPlace.self, from: $0) }

    func pick(_ place: PickedPlace?) {
        picked = place
        if let place, let data = try? JSONEncoder().encode(place) { UserDefaults.standard.set(data, forKey: Self.placeKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.placeKey) }
    }

    /// Where the location filter works for: the picked place, else the phone's last fix.
    var filterLocation: CLLocation? {
        picked.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) } ?? location
    }

    /// Whether iOS refuses location for the app (Settings › Privacy & Security › Location Services).
    var isRefused: Bool { [.denied, .restricted].contains(manager.authorizationStatus) }

    /// Location is already allowed, so asking for a position shows no question (Listen's status line asks only then, #184).
    var isAllowed: Bool {
        #if DEBUG
        if ShotDemo.wanted { return false }
        #endif
        return [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
    }

    /// The last place the phone was known to be, the app's or iOS's own, while location is allowed: what the filter works
    /// for until a new fix arrives (#225). Never a sighting's position.
    var lastKnown: CLLocation? { isAllowed ? LocationRefresh.lastKnown([location, manager.location], now: .now) : nil }

    /// A position, asking for permission the first time; `nil` if refused or not found.
    /// `maxAge`: a reading this recent is used as it is (five minutes for Start; a minute for the checks while
    /// listening, #199).
    func currentLocation(maxAge: TimeInterval = 5 * 60) async -> CLLocation? {
        #if DEBUG
        if ShotDemo.wanted { return nil }
        #endif
        if let location, location.timestamp.timeIntervalSinceNow > -maxAge { return location }
        return await withCheckedContinuation { done in
            waiting.append(done)
            guard waiting.count == 1 else { return } // already asking
            status = .locating
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization() // continues in locationManagerDidChangeAuthorization
            case .denied, .restricted:
                finish(nil, .denied)
            default:
                manager.requestLocation()
            }
        }
    }

    private func finish(_ location: CLLocation?, _ status: Status) {
        if let location { self.location = location }
        self.status = status
        let all = waiting
        waiting = []
        all.forEach { $0.resume(returning: location) }
    }

    // MARK: CLLocationManagerDelegate (delivered on the main thread: the manager was made there)

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard !waiting.isEmpty else { return }
            switch manager.authorizationStatus {
            case .notDetermined: break
            case .denied, .restricted: finish(nil, .denied)
            default: manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            if let last = locations.last { finish(last, .located) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            // In the background iOS answers "denied" to an app allowed "While Using": not a refusal by the listener, and
            // after a night's listen it put "Allow in Settings" on Listen (#224).
            finish(nil, isRefused ? .denied : .unavailable)
        }
    }
}
