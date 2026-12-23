import CoreLocation
import Foundation
import RouteCore

enum LocationHoldState: Equatable {
    case off, permissionNeeded, monitoring, denied

    var label: String {
        switch self {
        case .off: return "Location monitoring off"
        case .permissionNeeded: return "Allow location access to keep the pin"
        case .monitoring: return "Background location monitoring on"
        case .denied: return "Allow location access in iOS Settings"
        }
    }
}

struct SessionLocationFix {
    let point: Point
    let accuracy: Double
    let timestamp: Date
}

@MainActor
protocol SessionLocationMonitoring: AnyObject {
    var onState: ((LocationHoldState) -> Void)? { get set }
    var onFix: ((SessionLocationFix) -> Void)? { get set }
    func start()
    func stop()
}

@MainActor
final class SessionLocationMonitor: NSObject, SessionLocationMonitoring, CLLocationManagerDelegate {
    var onState: ((LocationHoldState) -> Void)?
    var onFix: ((SessionLocationFix) -> Void)?
    private let manager = CLLocationManager()
    private var active = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 150
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
    }

    func start() {
        guard !active else { return }
        active = true
        updateAuthorization()
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    func stop() {
        guard active else { return }
        active = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        onState?(.off)
    }

    private func updateAuthorization() {
        guard active else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
            onState?(.monitoring)
        case .notDetermined:
            onState?(.permissionNeeded)
        default:
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            onState?(.denied)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { updateAuthorization() }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active, let fix = locations.last, fix.horizontalAccuracy >= 0,
              let point = try? Point(fix.coordinate) else { return }
        onFix?(SessionLocationFix(point: point, accuracy: fix.horizontalAccuracy, timestamp: fix.timestamp))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied { updateAuthorization() }
    }
}
