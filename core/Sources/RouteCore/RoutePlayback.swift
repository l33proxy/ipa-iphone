import Foundation

public enum TravelMode: String, Codable, Hashable, Sendable {
    case driving, walking
}

public struct RouteSection: Codable, Hashable, Sendable {
    public let endIndex: Int
    public let seconds: Double
    public let mode: TravelMode
    public let speedLimitKPH: Double?

    public init(endIndex: Int, seconds: Double, mode: TravelMode, speedLimitKPH: Double? = nil) {
        self.endIndex = endIndex
        self.seconds = seconds
        self.mode = mode
        self.speedLimitKPH = speedLimitKPH
    }
}

public struct RoutePlayback: Sendable {
    public struct Sample: Sendable {
        public let point: Point
        public let mode: TravelMode?
        public let speedKPH: Double
        public let speedLimitKPH: Double?
    }

    private struct Segment: Sendable {
        let startTime: Double
        let endTime: Double
        let startDistance: Double
        let endDistance: Double
        let mode: TravelMode?
        let speedLimitKPH: Double?
    }

    private let path: PathSampler
    private let segments: [Segment]
    public var points: [Point] { path.points }
    public var duration: Double { segments.last?.endTime ?? 0 }

    public init(_ route: Route) {
        let path = PathSampler(route.points)
        self.path = path
        let speed = (0.5...300).contains(route.speed) ? route.speed : 5
        guard route.hasValidSections, let sections = route.sections else {
            segments = path.meters > 0 ? [Segment(startTime: 0, endTime: path.meters / (speed / 3.6),
                                                  startDistance: 0, endDistance: path.meters,
                                                  mode: nil, speedLimitKPH: nil)] : []
            return
        }
        var output: [Segment] = []
        var startDistance = 0.0
        var startTime = 0.0
        for section in sections {
            let endDistance = path.meters(at: section.endIndex)
            let distance = endDistance - startDistance
            guard distance > 0 else { continue }
            var pace = route.estimatedPace == true ? distance / section.seconds * 3.6 : speed
            if section.mode == .walking { pace = min(pace, 6) }
            if let limit = section.speedLimitKPH { pace = min(pace, limit) }
            let endTime = startTime + distance / (max(0.1, pace) / 3.6)
            output.append(Segment(startTime: startTime, endTime: endTime,
                                  startDistance: startDistance, endDistance: endDistance,
                                  mode: section.mode, speedLimitKPH: section.speedLimitKPH))
            startTime = endTime
            startDistance = endDistance
        }
        segments = output
    }

    public func sample(at elapsed: Double) -> Sample? {
        guard let first = points.first else { return nil }
        guard !segments.isEmpty else { return Sample(point: first, mode: nil, speedKPH: 0, speedLimitKPH: nil) }
        let time = elapsed.isNaN ? 0 : max(0, min(duration, elapsed))
        var low = 0
        var high = segments.count - 1
        while low < high {
            let middle = (low + high) / 2
            if segments[middle].endTime <= time { low = middle + 1 } else { high = middle }
        }
        let segment = segments[low]
        let seconds = segment.endTime - segment.startTime
        let meters = segment.endDistance - segment.startDistance
        let fraction = (time - segment.startTime) / seconds
        guard let point = path.sample(meters: segment.startDistance + fraction * meters) else { return nil }
        return Sample(point: point, mode: segment.mode, speedKPH: time < duration ? meters / seconds * 3.6 : 0,
                      speedLimitKPH: segment.speedLimitKPH)
    }
}
