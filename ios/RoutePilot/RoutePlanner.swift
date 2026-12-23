import Foundation
import MapKit
import RouteCore

enum DirectionsMode: String, CaseIterable, Hashable, Identifiable {
    case driving, walking, driveThenWalk
    var id: Self { self }
    var title: String {
        switch self {
        case .driving: return "Driving"
        case .walking: return "Walking"
        case .driveThenWalk: return "Drive, then walk"
        }
    }
    var minimumStops: Int { self == .driveThenWalk ? 3 : 2 }
}

@MainActor
enum RoutePlanner {
    struct Result {
        var points: [Point] = []
        var sections: [RouteSection] = []

        mutating func append(_ leg: Result) throws {
            guard leg.points.count >= 2 else { throw LinkError.failure("Directions returned an empty leg.") }
            let sharedEndpoint = !points.isEmpty && points.last == leg.points.first
            let offset = sharedEndpoint ? points.count - 1 : points.count
            if let end = points.last, end != leg.points[0] {
                // Routing services can snap a shared waypoint to different sides of the street.
                let distance = end.distance(to: leg.points[0])
                guard distance < 100 else {
                    throw LinkError.failure("The route legs do not meet. Move the shared waypoint closer to the road or path.")
                }
            }
            points.append(contentsOf: sharedEndpoint ? leg.points.dropFirst() : leg.points[...])
            guard points.count <= 50_000 else { throw LinkError.failure("This route exceeds 50,000 points.") }
            sections.append(contentsOf: leg.sections.map {
                RouteSection(endIndex: $0.endIndex + offset, seconds: $0.seconds, mode: $0.mode,
                             speedLimitKPH: $0.speedLimitKPH, trafficControl: $0.trafficControl)
            })
        }
    }

    static func directions(_ stops: [Place], mode: DirectionsMode, roadLimits: Bool) async throws -> Result {
        guard stops.count >= mode.minimumStops else { throw LinkError.failure("Add the required waypoints first.") }
        var result = Result()
        for index in 1..<stops.count {
            try Task.checkCancellation()
            let walk = mode == .walking || (mode == .driveThenWalk && index == stops.count - 1)
            let start = stops[index - 1].point
            let end = stops[index].point
            let leg: Result
            if roadLimits && !walk { leg = try await RoadDirections.leg(from: start, to: end) }
            else { leg = try await appleLeg(from: start, to: end, walking: walk) }
            try result.append(leg)
        }
        return result
    }

    private static func appleLeg(from start: Point, to end: Point, walking: Bool) async throws -> Result {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: start.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end.coordinate))
        request.transportType = walking ? .walking : .automobile
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { throw LinkError.failure("Maps returned no route for this leg.") }
        let polyline = route.polyline
        var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: polyline.pointCount))
        let points = try coordinates.map { try Point($0) }
        let section = RouteSection(endIndex: points.count - 1, seconds: max(1, route.expectedTravelTime),
                                   mode: walking ? .walking : .driving)
        return Result(points: points, sections: [section])
    }
}

@MainActor
private enum RoadDirections {
    private static let base = URL(string: "https://valhalla1.openstreetmap.de")!
    private static var nextRequest = ContinuousClock.now

    private struct RoadRoute: Decodable {
        struct Trip: Decodable {
            struct Leg: Decodable { let shape: String }
            let legs: [Leg]
        }
        let trip: Trip
    }

    private struct RoadTrace: Decodable {
        struct Edge: Decodable {
            struct EndNode: Decodable { let trafficSignal: Bool? }
            let beginShapeIndex: Int
            let endShapeIndex: Int
            let speed: Double
            let speedLimit: Double?
            let wayId: UInt64?
            let endNode: EndNode?
        }
        let shape: String
        let edges: [Edge]
    }

    static func leg(from start: Point, to end: Point) async throws -> RoutePlanner.Result {
        let route: RoadRoute = try await request("route", [
            "locations": [["lat": start.lat, "lon": start.lon], ["lat": end.lat, "lon": end.lon]],
            "shape_format": "polyline6"
        ])
        guard let shape = route.trip.legs.first?.shape, !shape.isEmpty else { throw unmatched }
        let trace: RoadTrace = try await request("trace_attributes", [
            "encoded_polyline": shape, "shape_match": "edge_walk",
            "filters": ["action": "include", "attributes": [
                "shape", "edge.speed", "edge.speed_limit", "edge.begin_shape_index", "edge.end_shape_index",
                "edge.way_id", "node.traffic_signal"
            ]]
        ])
        let points = try decodePolyline(trace.shape)
        let controls = await roadControls(for: Set(trace.edges.compactMap(\.wayId)))
        try Task.checkCancellation()
        var sections: [RouteSection] = []
        var previous = 0
        for edge in trace.edges {
            guard edge.beginShapeIndex == previous, edge.endShapeIndex >= previous,
                  edge.endShapeIndex < points.count else { throw unmatched }
            if edge.endShapeIndex == previous { continue }
            let limit = edge.speedLimit.flatMap { (1..<255).contains($0) ? $0 : nil }
            let speed = edge.speed > 0 ? edge.speed : 25
            var meters = 0.0
            for index in (previous + 1)...edge.endShapeIndex {
                meters += points[index - 1].distance(to: points[index])
                let atEdgeEnd = index == edge.endShapeIndex
                let signal = atEdgeEnd && edge.endNode?.trafficSignal == true
                let control: TrafficControl? = index == points.count - 1 ? nil : controls[RoadCoordinate(points[index])] ?? (signal ? .signal : nil)
                if control != nil || atEdgeEnd {
                    sections.append(RouteSection(endIndex: index, seconds: max(0.01, meters / (speed / 3.6)),
                                                 mode: .driving, speedLimitKPH: limit, trafficControl: control))
                    meters = 0
                }
            }
            previous = edge.endShapeIndex
        }
        guard !sections.isEmpty, previous == points.count - 1 else { throw unmatched }
        return RoutePlanner.Result(points: points, sections: sections)
    }

    private struct RoadCoordinate: Hashable {
        let lat: Int
        let lon: Int
        init(_ point: Point) {
            lat = Int((point.lat * 1_000_000).rounded())
            lon = Int((point.lon * 1_000_000).rounded())
        }
    }

    private struct MappedControls: Decodable {
        struct Node: Decodable {
            let lat: Double
            let lon: Double
            let tags: [String: String]
        }
        let elements: [Node]
    }

    private static func roadControls(for ways: Set<UInt64>) async -> [RoadCoordinate: TrafficControl] {
        guard !ways.isEmpty, ways.count <= 750 else { return [:] }
        let ids = ways.sorted().map(String.init).joined(separator: ",")
        let query = "[out:json][timeout:10];way(id:\(ids))->.road;node(w.road)[\"highway\"~\"^(stop|traffic_signals)$\"];out body;"
        var body = URLComponents()
        body.queryItems = [URLQueryItem(name: "data", value: query)]
        var request = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("RoutePilot/0.6 (https://github.com/l33proxy/ipa-iphone)", forHTTPHeaderField: "User-Agent")
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [:] }
            let result = try JSONDecoder().decode(MappedControls.self, from: data)
            var controls: [RoadCoordinate: TrafficControl] = [:]
            for item in result.elements {
                guard let point = try? Point(lat: item.lat, lon: item.lon) else { continue }
                let coordinate = RoadCoordinate(point)
                if item.tags["highway"] == "traffic_signals" { controls[coordinate] = .signal }
                if item.tags["highway"] == "stop", controls[coordinate] == nil { controls[coordinate] = .stopSign }
            }
            return controls
        } catch { return [:] }
    }

    private static func request<T: Decodable>(_ path: String, _ arguments: [String: Any]) async throws -> T {
        let slot = max(.now, nextRequest)
        nextRequest = slot.advanced(by: .seconds(1.1))
        try await Task.sleep(until: slot, clock: .continuous)
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("RoutePilot", forHTTPHeaderField: "X-Client-Id")
        var body = arguments
        body["costing"] = "auto"
        body["units"] = "kilometers"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw LinkError.failure("OpenStreetMap routing was unavailable for this leg. Retry or choose Apple Maps.")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private static func decodePolyline(_ shape: String) throws -> [Point] {
        var bytes = shape.utf8.makeIterator()
        func coordinate(first: UInt8) throws -> Int64 {
            var byte = first
            var value: Int64 = 0
            var shift = 0
            while (63...126).contains(byte), shift <= 30 {
                let chunk = Int64(byte - 63)
                value |= (chunk & 31) << shift
                if chunk < 32 { return value & 1 == 1 ? ~(value >> 1) : value >> 1 }
                shift += 5
                guard let next = bytes.next() else { break }
                byte = next
            }
            throw unmatched
        }
        var lat: Int64 = 0
        var lon: Int64 = 0
        var points: [Point] = []
        while let first = bytes.next() {
            lat += try coordinate(first: first)
            guard let second = bytes.next(), points.count < 50_000 else { throw unmatched }
            lon += try coordinate(first: second)
            points.append(try Point(lat: Double(lat) / 1_000_000, lon: Double(lon) / 1_000_000))
        }
        return points
    }

    private static let unmatched = LinkError.failure("OpenStreetMap could not match this leg to roads. Try Apple Maps for this route.")
}
