import Foundation

public enum PlanLaunchMode: String, Codable, CaseIterable, Hashable, Sendable {
    case reminder, foregroundPreview, foregroundDevice
}

public struct Plan: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var routeID: UUID
    public var enabled = true
    public var weekdays: Set<Int> = []
    public var startMinute = 540
    public var endMinute = 600
    public var timeZone = TimeZone.current.identifier
    public var onceStart = Date()
    public var onceEnd = Date().addingTimeInterval(3600)
    public var launchMode: PlanLaunchMode?

    public init(name: String, routeID: UUID) { self.name = name; self.routeID = routeID }
    public var recurring: Bool { !weekdays.isEmpty }
    public var startsInForeground: Bool { launchMode == .foregroundDevice || launchMode == .foregroundPreview }
    public var valid: Bool {
        guard TimeZone(identifier: timeZone) != nil,
              weekdays.isSubset(of: Set(1...7)) else { return false }
        if !recurring { return onceEnd > onceStart }
        return (0...1439).contains(startMinute) && (0...1439).contains(endMinute) && startMinute != endMinute
    }

    public func occurrences(from lower: Date, through upper: Date) -> [DateInterval] {
        guard valid, enabled, lower < upper, let zone = TimeZone(identifier: timeZone) else { return [] }
        if !recurring {
            return onceStart < upper && onceEnd > lower ? [DateInterval(start: onceStart, end: onceEnd)] : []
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: lower)
        var cursor = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        var result: [DateInterval] = []
        for _ in 0..<400 {
            if cursor >= upper { break }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else { break }
            if weekdays.contains(calendar.component(.weekday, from: cursor)),
               let start = localTime(startMinute, day: cursor, calendar: calendar),
               let end = localTime(endMinute, day: endMinute < startMinute ? next : cursor, calendar: calendar),
               start < upper, end > lower, start < end {
                result.append(DateInterval(start: start, end: end))
            }
            cursor = next
        }
        return result
    }

    public func activeOccurrence(at now: Date) -> DateInterval? {
        occurrences(from: now, through: now.addingTimeInterval(1)).first { $0.start <= now && now < $0.end }
    }

    private func localTime(_ minutes: Int, day: Date, calendar: Calendar) -> Date? {
        let match = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0,
                                  of: day, matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        return match.flatMap { calendar.isDate($0, inSameDayAs: day) ? $0 : nil }
    }

    public func conflicts(with other: Plan, now: Date = Date()) -> Bool {
        guard id != other.id, valid, other.valid else { return false }
        let start: Date
        let end: Date
        if !recurring {
            start = max(now, onceStart)
            end = onceEnd
        } else if !other.recurring {
            start = max(now, other.onceStart)
            end = other.onceEnd
        } else {
            start = now
            end = now.addingTimeInterval(370 * 86400)
        }
        guard start < end else { return false }
        let a = occurrences(from: start, through: end)
        let b = other.occurrences(from: start, through: end)
        var i = 0
        var j = 0
        while i < a.count && j < b.count {
            if a[i].start < b[j].end && b[j].start < a[i].end { return true }
            if a[i].end <= b[j].end { i += 1 } else { j += 1 }
        }
        return false
    }
}

public struct TestHistory: Codable, Identifiable {
    public var id = UUID()
    public var title: String
    public var date: Date
    public var result: String
    public init(title: String, date: Date = Date(), result: String) {
        self.title = title; self.date = date; self.result = result
    }
}

public struct Preferences: Codable {
    public var appearance = "System"
    public var distance = "Kilometers"
    public var speed = "km/h"
    public var map = "Standard"
    public var notifications = false
    public var keepScreenAwake: Bool?
    public var keepLocationInBackground: Bool?
    public init() {}
}

public struct Library: Codable {
    public var version = 1
    public var places: [Place] = []
    public var recent: [Place] = []
    public var routes: [Route] = []
    public var plans: [Plan] = []
    public var history: [TestHistory] = []
    public var preferences = Preferences()
    public init() {}

    public func encode() throws -> Data { try JSONEncoder().encode(self) }

    public static func decode(_ data: Data) throws -> Library {
        guard data.count <= 32 * 1024 * 1024 else { throw RouteError.data }
        let model = try JSONDecoder().decode(Library.self, from: data)
        guard model.version == 1,
              Set(model.routes.map(\.id)).count == model.routes.count,
              Set(model.plans.map(\.id)).count == model.plans.count,
              Set(model.places.map(\.id)).count == model.places.count,
              model.routes.allSatisfy({ $0.speedRange.contains($0.speed) && $0.points.count <= 50_000
                  && $0.hasValidSections && Set($0.stops.map(\.id)).count == $0.stops.count }),
              model.plans.allSatisfy({ plan in plan.valid && model.routes.contains { $0.id == plan.routeID } }),
              ["System", "Light", "Dark"].contains(model.preferences.appearance),
              ["Kilometers", "Miles"].contains(model.preferences.distance),
              ["km/h", "mph", "m/s"].contains(model.preferences.speed),
              ["Standard", "Satellite", "Hybrid"].contains(model.preferences.map) else { throw RouteError.data }
        return model
    }
}
