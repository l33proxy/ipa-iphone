import Foundation

public enum RouteError: LocalizedError {
    case coordinate, gpx, data
    public var errorDescription: String? {
        switch self {
        case .coordinate: return "Enter finite latitude (±90) and longitude (±180)."
        case .gpx: return "The GPX file is invalid, empty, or exceeds RoutePilot’s limits."
        case .data: return "This is not a valid RoutePilot backup."
        }
    }
}

public struct Point: Codable, Hashable, Sendable {
    public let lat: Double
    public let lon: Double

    public init(lat: Double, lon: Double) throws {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { throw RouteError.coordinate }
        self.lat = lat
        self.lon = lon
    }

    private enum CodingKeys: String, CodingKey { case lat, lon }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(lat: values.decode(Double.self, forKey: .lat), lon: values.decode(Double.self, forKey: .lon))
    }

    public func distance(to point: Point) -> Double {
        let rad = Double.pi / 180
        let latitude = sin((point.lat - lat) * rad / 2)
        let longitude = sin((point.lon - lon) * rad / 2)
        let h = latitude * latitude + cos(lat * rad) * cos(point.lat * rad) * longitude * longitude
        return 12_742_000 * asin(sqrt(min(1, max(0, h))))
    }

    func toward(_ point: Point, fraction: Double) -> Point {
        let delta = (point.lon - lon + 540).truncatingRemainder(dividingBy: 360) - 180
        let next = (lon + delta * fraction + 540).truncatingRemainder(dividingBy: 360) - 180
        return (try? Point(lat: lat + (point.lat - lat) * fraction, lon: next)) ?? self
    }
}

public struct Place: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var name: String
    public var point: Point
    public init(name: String, point: Point) { self.name = name; self.point = point }
}

public struct Route: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var name: String
    public var stops: [Place]
    public var geometry: [Point]
    public var speed: Double
    public var sections: [RouteSection]?
    public var estimatedPace: Bool?
    public var smoothDriving: Bool?
    public var flightPlan: FlightPlanSource?

    public init(name: String, stops: [Place] = [], geometry: [Point] = [], speed: Double = 5) {
        self.name = name
        self.stops = stops
        self.geometry = geometry
        self.speed = speed
    }

    public var points: [Point] { geometry.isEmpty ? stops.map(\.point) : geometry }
    public var speedRange: ClosedRange<Double> { flightPlan == nil ? 0.5...300 : 0.5...1200 }

    var hasValidSections: Bool {
        guard let sections else { return true }
        guard !geometry.isEmpty, sections.last?.endIndex == geometry.count - 1 else { return false }
        var previous = 0
        for section in sections {
            guard section.endIndex > previous, section.seconds.isFinite, section.seconds > 0,
                  section.speedLimitKPH.map({ (1...300).contains($0) }) ?? true,
                  section.trafficControl == nil || section.mode == .driving else { return false }
            previous = section.endIndex
        }
        return true
    }
}

public struct FlightPlanSource: Codable, Hashable, Sendable {
    public let recordID: String
    public let callsign: String
    public let departure: String?
    public let arrival: String?
    public let recordedAt: Date
    public let hasGaps: Bool

    public init(recordID: String, callsign: String, departure: String?, arrival: String?, recordedAt: Date, hasGaps: Bool) {
        self.recordID = recordID
        self.callsign = callsign
        self.departure = departure
        self.arrival = arrival
        self.recordedAt = recordedAt
        self.hasGaps = hasGaps
    }
}

public struct PathSampler: Sendable {
    public let points: [Point]
    private let distances: [Double]
    public var meters: Double { distances.last ?? 0 }
    func meters(at index: Int) -> Double { distances[index] }

    public init(_ points: [Point]) {
        self.points = points
        var cumulative = [0.0]
        for (a, b) in zip(points, points.dropFirst()) {
            cumulative.append(cumulative[cumulative.count - 1] + a.distance(to: b))
        }
        distances = cumulative
    }

    public func sample(meters: Double) -> Point? {
        guard let first = points.first, let last = points.last else { return nil }
        if meters <= 0 { return first }
        if meters >= self.meters || !meters.isFinite { return last }
        var low = 1
        var high = distances.count - 1
        while low < high {
            let middle = (low + high) / 2
            if distances[middle] <= meters { low = middle + 1 } else { high = middle }
        }
        let start = distances[low - 1]
        if meters == start { return points[low - 1] }
        return points[low - 1].toward(points[low], fraction: (meters - start) / (distances[low] - start))
    }
}

public struct PlaybackClock: Sendable {
    public private(set) var elapsed: Double = 0
    private var anchor: Double?
    public init() {}
    public mutating func resume(at now: Double) { if anchor == nil { anchor = now } }
    public mutating func pause(at now: Double) { elapsed = time(at: now); anchor = nil }
    public func time(at now: Double) -> Double { elapsed + (anchor.map { max(0, now - $0) } ?? 0) }
}
