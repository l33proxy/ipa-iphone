import Foundation
import XCTest
@testable import RouteCore

final class CoreTests: XCTestCase {
    private func point(_ lat: Double, _ lon: Double) throws -> Point { try Point(lat: lat, lon: lon) }
    private func date(_ string: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: string)) }

    func testCoordinateRejection() throws {
        XCTAssertThrowsError(try point(.nan, 1))
        XCTAssertThrowsError(try point(90.01, 0))
        XCTAssertThrowsError(try point(0, -180.01))
        XCTAssertThrowsError(try JSONDecoder().decode(Point.self, from: Data(#"{"lat":95,"lon":0}"#.utf8)))
        XCTAssertNoThrow(try point(-90, 180))
    }

    func testDistanceDatelineAndDuplicates() throws {
        let a = try point(0, 179.9)
        let b = try point(0, -179.9)
        let route = PathSampler([a, a, b])
        XCTAssertEqual(route.meters, 22_239, accuracy: 2)
        let middle = try XCTUnwrap(route.sample(meters: route.meters / 2))
        XCTAssertEqual(abs(middle.lon), 180, accuracy: 0.001)
        XCTAssertEqual(route.sample(meters: -1), a)
        XCTAssertEqual(route.sample(meters: route.meters + 1), b)
        XCTAssertNil(PathSampler([]).sample(meters: 0))
    }

    func testPlaybackClockPauseResumeAndReset() {
        var clock = PlaybackClock()
        clock.resume(at: 100)
        XCTAssertEqual(clock.time(at: 103), 3)
        clock.pause(at: 108)
        XCTAssertEqual(clock.time(at: 114), 8)
        clock.resume(at: 200)
        XCTAssertEqual(clock.time(at: 202), 10)
        clock = PlaybackClock()
        XCTAssertEqual(clock.time(at: 202), 0)
    }

    func testDrivingLimitAndWalkingArrivalAreAppliedAcrossTimedSections() throws {
        let points = try [point(0, 0), point(0, 0.01), point(0, 0.011)]
        var route = Route(name: "Drive and walk", geometry: points, speed: 70)
        route.estimatedPace = true
        route.sections = [RouteSection(endIndex: 1, seconds: 10, mode: .driving, speedLimitKPH: 40),
                          RouteSection(endIndex: 2, seconds: 82, mode: .walking)]
        let drivingSeconds = points[0].distance(to: points[1]) / (40 / 3.6)
        let playback = RoutePlayback(route)
        XCTAssertEqual(playback.duration, drivingSeconds + 82, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(playback.sample(at: 10)).speedKPH, 40, accuracy: 0.001)
        XCTAssertEqual(playback.sample(at: drivingSeconds)?.mode, .walking)
        XCTAssertEqual(playback.sample(at: drivingSeconds)?.point, points[1])
        XCTAssertEqual(playback.sample(at: playback.duration)?.point, points[2])
        XCTAssertEqual(playback.sample(at: playback.duration)?.speedKPH, 0)
        route.estimatedPace = false
        XCTAssertEqual(try XCTUnwrap(RoutePlayback(route).sample(at: 10)).speedKPH, 40, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(RoutePlayback(route).sample(at: drivingSeconds + 10)).speedKPH, 6, accuracy: 0.001)
    }

    func testActiveOccurrenceUsesExclusiveEndAndRespectsDisabledPlans() throws {
        var plan = Plan(name: "One time", routeID: UUID())
        plan.onceStart = try date("2026-12-22T08:00:00Z")
        plan.onceEnd = try date("2026-12-22T09:00:00Z")
        XCTAssertEqual(plan.activeOccurrence(at: plan.onceStart)?.end, plan.onceEnd)
        XCTAssertNil(plan.activeOccurrence(at: plan.onceEnd))
        XCTAssertNil(plan.activeOccurrence(at: plan.onceStart.addingTimeInterval(-0.5)))
        plan.enabled = false
        XCTAssertNil(plan.activeOccurrence(at: plan.onceStart))
    }

    func testSmoothDriveStopsAndObeysEachPostedLimit() throws {
        let points = try [point(0, 0), point(0, 0.004), point(0, 0.009)]
        var route = Route(name: "City drive", geometry: points, speed: 90)
        route.smoothDriving = true
        route.sections = [RouteSection(endIndex: 1, seconds: 20, mode: .driving, speedLimitKPH: 30, trafficControl: .stopSign),
                          RouteSection(endIndex: 2, seconds: 60, mode: .driving, speedLimitKPH: 50)]
        let playback = RoutePlayback(route)
        XCTAssertEqual(playback.sample(at: 0)?.speedKPH, 0)
        XCTAssertLessThan(try XCTUnwrap(playback.sample(at: 1)).speedKPH, 30)
        let samples = stride(from: 0.0, to: playback.duration, by: 0.1).compactMap { playback.sample(at: $0) }
        XCTAssertTrue(samples.allSatisfy { $0.speedKPH <= ($0.speedLimitKPH ?? 0) + 0.001 })
        let stops = samples.filter { $0.waitingAt == .stopSign }
        XCTAssertGreaterThanOrEqual(stops.count, 29)
        XCTAssertTrue(stops.allSatisfy { $0.point.distance(to: points[1]) < 0.01 && $0.speedKPH == 0 })
        XCTAssertEqual(playback.sample(at: playback.duration)?.point, points[2])
        XCTAssertEqual(playback.sample(at: playback.duration)?.speedKPH, 0)
    }

    func testRecordedFlightTimingAndScheduleSurviveBackup() throws {
        let start = try point(40, -74)
        let end = try point(41, -73)
        let recorded = try date("2026-12-21T10:00:00Z")
        var route = Route(name: "Recorded flight", geometry: [start, start, end], speed: 830)
        route.estimatedPace = true
        route.flightPlan = FlightPlanSource(recordID: "a12345", callsign: "AAL100", departure: "KJFK", arrival: "EGLL",
                                           recordedAt: recorded, hasGaps: false)
        route.sections = [RouteSection(endIndex: 1, seconds: 60, mode: .flight), RouteSection(endIndex: 2, seconds: 600, mode: .flight)]
        var library = Library()
        library.routes = [route]
        library.plans = [Plan(name: "Replay", routeID: route.id)]
        let restored = try Library.decode(library.encode())
        XCTAssertEqual(restored.plans.first?.routeID, route.id)
        let replay = RoutePlayback(try XCTUnwrap(restored.routes.first))
        XCTAssertEqual(replay.duration, 660)
        XCTAssertEqual(replay.sample(at: 30)?.point, start)
        XCTAssertEqual(replay.sample(at: 30)?.speedKPH, 0)
        XCTAssertEqual(replay.sample(at: 300)?.mode, .flight)
        XCTAssertEqual(replay.sample(at: 660)?.point, end)
    }

    func testGPXSegmentsRoundTripAndValidation() throws {
        let contents = """
        <gpx xmlns="http://www.topografix.com/GPX/1/1"><trk><name>Test &amp; trail</name>
        <trkseg><trkpt lat="1" lon="2"/><trkpt lat="3" lon="4"/></trkseg>
        <trkseg><trkpt lat="5" lon="6"/></trkseg></trk>
        <rte><name>Next</name><rtept lat="7" lon="8"/></rte>
        <wpt lat="9" lon="10"/></gpx>
        """
        let routes = try GPX.read(Data(contents.utf8))
        XCTAssertEqual(routes.map { $0.points.count }, [2, 1, 1, 1])
        XCTAssertEqual(routes.map(\.name), ["Test & trail (1)", "Test & trail (2)", "Next", "Imported route"])
        XCTAssertEqual(try GPX.read(GPX.write(routes[0]))[0].points, routes[0].points)
        XCTAssertThrowsError(try GPX.read(Data(#"<gpx><wpt lat="91" lon="2"/></gpx>"#.utf8)))
        XCTAssertThrowsError(try GPX.read(Data(#"<!DOCTYPE gpx><gpx/>"#.utf8)))
        XCTAssertThrowsError(try GPX.read(Data(#"<other><gpx><wpt lat="0" lon="0"/></gpx></other>"#.utf8)))
    }

    func testFixedTimeZoneAndDST() throws {
        var plan = Plan(name: "Sunday", routeID: UUID())
        plan.weekdays = [1]
        plan.timeZone = "America/New_York"
        plan.startMinute = 540
        plan.endMinute = 600
        let start = try date("2026-03-01T00:00:00Z")
        let end = try date("2026-03-16T00:00:00Z")
        let starts = plan.occurrences(from: start, through: end).map(\.start)
        XCTAssertEqual(starts, try [
            date("2026-03-01T14:00:00Z"), date("2026-03-08T13:00:00Z"), date("2026-03-15T13:00:00Z")
        ])
        plan.timeZone = "Europe/London"
        XCTAssertEqual(plan.occurrences(from: start, through: end).first?.start, try date("2026-03-01T09:00:00Z"))
    }

    func testOvernightConflictsAndTouchingIntervals() throws {
        var plan = Plan(name: "Overnight", routeID: UUID())
        plan.weekdays = [2]
        plan.timeZone = "Etc/UTC"
        plan.startMinute = 23 * 60
        plan.endMinute = 60
        var once = Plan(name: "Tuesday", routeID: plan.routeID)
        once.onceStart = try date("2026-03-03T00:30:00Z")
        once.onceEnd = try date("2026-03-03T02:00:00Z")
        let now = try date("2026-03-01T01:30:00Z")
        XCTAssertTrue(plan.conflicts(with: once, now: now))
        once.onceStart = try date("2026-03-03T01:00:00Z")
        XCTAssertFalse(plan.conflicts(with: once, now: now))
        once.onceStart = try date("2026-03-03T00:30:00Z")
        once.enabled = false
        XCTAssertFalse(plan.conflicts(with: once, now: now))
    }

    func testAtomicStorageAndBadSchema() throws {
        var library = Library()
        let track = Route(name: "Local route", stops: [Place(name: "Here", point: try point(0, 0))])
        library.routes = [track]
        library.plans = [Plan(name: "Test", routeID: track.id)]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try library.encode().write(to: url, options: .atomic)
        let saved = try Library.decode(Data(contentsOf: url))
        XCTAssertEqual(saved.routes, library.routes)
        XCTAssertEqual(saved.plans, library.plans)
        library.version = 2
        XCTAssertThrowsError(try Library.decode(library.encode()))
        library.version = 1
        library.routes = []
        XCTAssertThrowsError(try Library.decode(library.encode()))
    }
}
