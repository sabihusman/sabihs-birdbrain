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
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Location is already allowed, so asking for a position shows no question (Listen's status line asks only then, #184).
    var isAllowed: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }

    /// A position, asking for permission the first time; `nil` if refused or not found.
    func currentLocation() async -> CLLocation? {
        if let location, location.timestamp.timeIntervalSinceNow > -5 * 60 { return location }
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
            let denied = (error as? CLError)?.code == .denied
            finish(nil, denied ? .denied : .unavailable)
        }
    }
}
