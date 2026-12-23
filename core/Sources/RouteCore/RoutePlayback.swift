import Foundation

public enum TravelMode: String, Codable, Hashable, Sendable {
    case driving, walking, flight

    public var activityName: String {
        switch self {
        case .driving: return "Driving"
        case .walking: return "Walking"
        case .flight: return "Flying"
        }
    }
}

public enum TrafficControl: String, Codable, Hashable, Sendable {
    case stopSign, signal

    var delay: Double { self == .stopSign ? 3 : 12 }
}

public struct RouteSection: Codable, Hashable, Sendable {
    public let endIndex: Int
    public let seconds: Double
    public let mode: TravelMode
    public let speedLimitKPH: Double?
    public let trafficControl: TrafficControl?

    public init(endIndex: Int, seconds: Double, mode: TravelMode, speedLimitKPH: Double? = nil,
                trafficControl: TrafficControl? = nil) {
        self.endIndex = endIndex
        self.seconds = seconds
        self.mode = mode
        self.speedLimitKPH = speedLimitKPH
        self.trafficControl = trafficControl
    }
}

public struct RoutePlayback: Sendable {
    public struct Sample: Sendable {
        public let point: Point
        public let mode: TravelMode?
        public let speedKPH: Double
        public let speedLimitKPH: Double?
        public let waitingAt: TrafficControl?
    }

    private struct Segment: Sendable {
        let startTime: Double
        let endTime: Double
        let startDistance: Double
        let endDistance: Double
        let mode: TravelMode?
        let speedLimitKPH: Double?
        let initialSpeed: Double
        let finalSpeed: Double
        let waitingAt: TrafficControl?
    }

    private struct Leg {
        let distance: Double
        let speed: Double
        let mode: TravelMode
        let speedLimit: Double?
        let trafficControl: TrafficControl?
        let recordedSeconds: Double?
    }

    private struct Timeline {
        var parts: [Segment] = []
        var time = 0.0
        var distance = 0.0

        mutating func append(distance meters: Double, seconds: Double, from initial: Double, to final: Double,
                             mode: TravelMode?, limit: Double?, waitingAt control: TrafficControl? = nil) {
            guard seconds > 0, time + seconds > time else { return }
            parts.append(Segment(startTime: time, endTime: time + seconds, startDistance: distance,
                                 endDistance: distance + meters, mode: mode, speedLimitKPH: limit,
                                 initialSpeed: initial, finalSpeed: final, waitingAt: control))
            time += seconds
            distance += meters
        }
    }

    private let path: PathSampler
    private let segments: [Segment]
    public var points: [Point] { path.points }
    public var duration: Double { segments.last?.endTime ?? 0 }

    public init(_ route: Route) {
        let path = PathSampler(route.points)
        self.path = path
        let speed = route.speedRange.contains(route.speed) ? route.speed : 5
        var timeline = Timeline()
        guard route.hasValidSections, let sections = route.sections else {
            timeline.append(distance: path.meters, seconds: path.meters / (speed / 3.6), from: speed / 3.6,
                            to: speed / 3.6, mode: nil, limit: nil)
            segments = timeline.parts
            return
        }
        var legs: [Leg] = []
        var startDistance = 0.0
        for section in sections {
            let endDistance = path.meters(at: section.endIndex)
            let distance = endDistance - startDistance
            guard distance > 0 || section.mode == .flight else { continue }
            let recordedSeconds = section.mode == .flight && route.estimatedPace == true ? section.seconds : nil
            var pace = route.estimatedPace == true ? distance / section.seconds * 3.6 : speed
            if section.mode == .walking { pace = min(pace, 6) }
            if section.mode == .flight { pace = min(pace, 1200) }
            if let limit = section.speedLimitKPH { pace = min(pace, limit) }
            legs.append(Leg(distance: distance, speed: max(0.1, pace) / 3.6, mode: section.mode,
                            speedLimit: section.speedLimitKPH, trafficControl: section.trafficControl,
                            recordedSeconds: recordedSeconds))
            startDistance = endDistance
        }
        let boundaries = route.smoothDriving == true ? Self.drivingBoundaries(legs) : []
        for (index, leg) in legs.enumerated() {
            if !boundaries.isEmpty, leg.mode == .driving {
                Self.drive(leg, enter: boundaries[index], leave: boundaries[index + 1], into: &timeline)
            } else if let seconds = leg.recordedSeconds {
                let speed = leg.distance / seconds
                timeline.append(distance: leg.distance, seconds: seconds, from: speed, to: speed,
                                mode: leg.mode, limit: nil)
            } else {
                timeline.append(distance: leg.distance, seconds: leg.distance / leg.speed,
                                from: leg.speed, to: leg.speed, mode: leg.mode, limit: leg.speedLimit)
            }
        }
        segments = timeline.parts
    }

    private static let acceleration = 1.8
    private static let braking = 2.5

    private static func drivingBoundaries(_ legs: [Leg]) -> [Double] {
        var speeds = [0.0]
        for (left, right) in zip(legs, legs.dropFirst()) {
            let rolling = left.mode == .driving && right.mode == .driving && left.trafficControl == nil
            speeds.append(rolling ? min(left.speed, right.speed) : 0)
        }
        speeds.append(0)
        for (index, leg) in legs.enumerated() {
            let enter = speeds[index]
            speeds[index + 1] = min(speeds[index + 1], sqrt(enter * enter + 2 * acceleration * leg.distance))
        }
        for (index, leg) in legs.enumerated().reversed() {
            let leave = speeds[index + 1]
            speeds[index] = min(speeds[index], sqrt(leave * leave + 2 * braking * leg.distance))
        }
        return speeds
    }

    private static func drive(_ leg: Leg, enter: Double, leave: Double, into timeline: inout Timeline) {
        let peakSquared = (2 * acceleration * braking * leg.distance + braking * enter * enter + acceleration * leave * leave)
            / (acceleration + braking)
        let peak = min(leg.speed, sqrt(peakSquared))
        let up = max(0, (peak - enter) / acceleration)
        let down = max(0, (peak - leave) / braking)
        let rampUp = (enter + peak) / 2 * up
        let rampDown = (leave + peak) / 2 * down
        let cruise = max(0, leg.distance - rampUp - rampDown)
        timeline.append(distance: rampUp, seconds: up, from: enter, to: peak, mode: .driving, limit: leg.speedLimit)
        timeline.append(distance: cruise, seconds: cruise / peak, from: peak, to: peak, mode: .driving, limit: leg.speedLimit)
        timeline.append(distance: rampDown, seconds: down, from: peak, to: leave, mode: .driving, limit: leg.speedLimit)
        if let control = leg.trafficControl {
            timeline.append(distance: 0, seconds: control.delay, from: 0, to: 0, mode: .driving,
                            limit: leg.speedLimit, waitingAt: control)
        }
    }

    public func sample(at elapsed: Double) -> Sample? {
        guard let first = points.first else { return nil }
        guard !segments.isEmpty else { return Sample(point: first, mode: nil, speedKPH: 0, speedLimitKPH: nil, waitingAt: nil) }
        let time = elapsed.isNaN ? 0 : max(0, min(duration, elapsed))
        var low = 0
        var high = segments.count - 1
        while low < high {
            let middle = (low + high) / 2
            if segments[middle].endTime <= time { low = middle + 1 } else { high = middle }
        }
        let segment = segments[low]
        let seconds = segment.endTime - segment.startTime
        let fraction = (time - segment.startTime) / seconds
        let speed = segment.initialSpeed + fraction * (segment.finalSpeed - segment.initialSpeed)
        let distance = segment.startDistance + (segment.initialSpeed + speed) / 2 * (time - segment.startTime)
        let point = time >= duration ? points.last : path.sample(meters: min(segment.endDistance, distance))
        guard let point else { return nil }
        return Sample(point: point, mode: segment.mode, speedKPH: time < duration ? speed * 3.6 : 0,
                      speedLimitKPH: segment.speedLimitKPH, waitingAt: segment.waitingAt)
    }
}
