import CoreLocation
import Foundation
import MapKit
import RouteCore
import SwiftUI
import UniformTypeIdentifiers

extension Point {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    var label: String { String(format: "%.5f, %.5f", lat, lon) }
    init(_ location: CLLocationCoordinate2D) throws { try self.init(lat: location.latitude, lon: location.longitude) }
}

@MainActor
final class ActualLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var point: Point?
    @Published var issue: String?
    private let manager = CLLocationManager()
    private var permitted = true

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func suppress(_ active: Bool) {
        permitted = !active
        if active { point = nil }
    }

    func request() {
        guard permitted else { issue = "Restore GPS before fetching a new real fix."; return }
        issue = nil
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: issue = "Allow RoutePilot location access in iOS Settings."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if permitted && [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) {
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard permitted, let location = locations.last, location.horizontalAccuracy >= 0,
              abs(location.timestamp.timeIntervalSinceNow) < 30,
              location.sourceInformation?.isSimulatedBySoftware != true else {
            issue = "No fresh non-simulated device fix is available."
            return
        }
        point = try? Point(location.coordinate)
        issue = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        issue = "Core Location could not obtain a fresh device fix."
    }
}

extension UTType {
    static var routeGPX: UTType { UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml }
}

struct DataDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data, .json, .routeGPX]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw RouteError.data }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw RouteError.data }
        return data
    }
}
