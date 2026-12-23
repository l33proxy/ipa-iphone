import Foundation
import RouteCore
import XCTest
@testable import RoutePilot

final class DeveloperLinkTests: XCTestCase {
    func testRejectsInvalidPairingBeforeNetwork() throws {
        XCTAssertThrowsError(try PairingRecord.handle(for: Data()))
        XCTAssertThrowsError(try PairingRecord.handle(for: Data("not a pairing file".utf8)))
        let unrelated = try PropertyListSerialization.data(fromPropertyList: ["invalid": true], format: .binary, options: 0)
        XCTAssertThrowsError(try PairingRecord.handle(for: unrelated))
    }

    func testDisconnectedLinkDoesNotClaimToSetOrRestore() async throws {
        let link = DeveloperLink()
        let point = try Point(lat: 0, lon: 0)
        do {
            try await link.set(point)
            XCTFail("A disconnected link must not report that it sent coordinates.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Connect"))
        }
        do {
            try await link.clear()
            XCTFail("A disconnected link must not report a clear.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No open location channel"))
        }
    }

    @MainActor
    func testIsolatedPinCanMoveWithoutClosingSession() async throws {
        let first = try Point(lat: 10, lon: 20)
        let second = try Point(lat: 30, lon: 40)
        let model = AppModel()
        model.selectDestination(Place(name: "First", point: first))
        model.startPoint()
        for _ in 0..<20 where model.testPoint != first { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.testPoint, first)
        model.selectDestination(Place(name: "Second", point: second))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(model.testPoint, first)
        model.startPoint()
        for _ in 0..<20 where model.testPoint != second { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.testPoint, second)
        XCTAssertTrue(model.playing)
        XCTAssertFalse(model.restoreNeeded)
        await model.stop()
        XCTAssertNil(model.testPoint)
        XCTAssertFalse(model.playing)
    }

    @MainActor
    func testPairedLaunchDefaultsToDeviceGPSAndRemembersExplicitChoice() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.clean() }
        let model = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: true)
        XCTAssertTrue(model.deviceMode)
        model.setDeviceMode(false)
        let reopened = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: true)
        XCTAssertFalse(reopened.deviceMode)
        reopened.setDeviceMode(true)
        let unpaired = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: false)
        XCTAssertFalse(unpaired.deviceMode)
    }

    @MainActor
    func testForegroundScheduleStartsAndKeepsAwake() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.clean() }
        let model = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: false)
        let route = try testRoute()
        var plan = Plan(name: "Scheduled route", routeID: route.id)
        plan.onceStart = Date().addingTimeInterval(0.5)
        plan.onceEnd = Date().addingTimeInterval(60)
        plan.launchMode = .foregroundPreview
        model.modify { $0.routes = [route]; $0.plans = [plan] }
        XCTAssertTrue(model.keepsScreenAwake)
        let scheduler = Task { await model.runForegroundSchedules() }
        defer { scheduler.cancel() }
        try await awaitPlayback(in: model)
        XCTAssertEqual(model.previewPath, route.points)
        await model.stop()
        XCTAssertFalse(model.playing)
    }

    @MainActor
    func testReminderStartsActiveRouteOnceAcrossReopen() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.clean() }
        let model = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: false)
        let route = try testRoute()
        var plan = Plan(name: "Reminder route", routeID: route.id)
        plan.onceStart = Date().addingTimeInterval(-15)
        plan.onceEnd = Date().addingTimeInterval(60)
        plan.launchMode = .foregroundPreview
        model.modify { $0.routes = [route]; $0.plans = [plan] }
        let oldReminder = plan.onceStart.addingTimeInterval(-7 * 86400)
        model.openScheduleReminder(planID: plan.id, occurrenceStart: oldReminder)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.requestedPlan, plan.id)
        let deliveredStart = Date(timeIntervalSince1970: plan.onceStart.timeIntervalSince1970).addingTimeInterval(0.001)
        model.openScheduleReminder(planID: plan.id, occurrenceStart: deliveredStart)
        try await awaitPlayback(in: model)
        await model.stop()
        let reopened = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: false)
        reopened.openScheduleReminder(planID: plan.id, occurrenceStart: deliveredStart)
        XCTAssertFalse(reopened.busy)
        XCTAssertFalse(reopened.playing)
    }

    @MainActor
    func testDevicePinSurvivesAppSwitchAndCanMoveWithoutRestore() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.clean() }
        let link = RecordingLocationLink()
        let background = RecordingLocationMonitor()
        let model = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: true,
                             makeLink: { link }, locationMonitor: background)
        let first = try Point(lat: 10, lon: 20)
        let second = try Point(lat: 11, lon: 21)
        model.selectDestination(Place(name: "First", point: first))
        model.startPoint()
        try await awaitPlayback(in: model)
        let started = try XCTUnwrap(model.sessionStartedAt)
        XCTAssertEqual(model.locationHoldState, .monitoring)

        model.wentToBackground()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(model.playing)
        XCTAssertEqual(link.clears, 0)
        XCTAssertEqual(model.testPoint, first)

        model.becameActive()
        model.selectDestination(Place(name: "Second", point: second))
        XCTAssertEqual(model.testPoint, first)
        link.failNextSet = true
        model.startPoint()
        for _ in 0..<40 where model.testPoint != second { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(link.positions.last, second)
        XCTAssertEqual(link.connections, 2)
        XCTAssertEqual(link.clears, 0)
        XCTAssertEqual(model.sessionStartedAt, started)
        XCTAssertTrue(model.restoreNeeded)

        await model.stop()
        XCTAssertEqual(link.clears, 1)
        XCTAssertFalse(model.restoreNeeded)
        XCTAssertEqual(model.locationHoldState, .off)
        XCTAssertNil(model.sessionStartedAt)
    }

    @MainActor
    func testDeviceRoutePausesInBackgroundAndResumesOnReturn() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.clean() }
        let link = RecordingLocationLink()
        let model = AppModel(defaults: sandbox.defaults, libraryFile: sandbox.libraryFile, hasPairing: true,
                             makeLink: { link }, locationMonitor: RecordingLocationMonitor())
        model.startRoute(try testRoute())
        try await awaitPlayback(in: model)
        model.wentToBackground()
        XCTAssertTrue(model.paused)
        XCTAssertEqual(link.clears, 0)
        model.becameActive()
        for _ in 0..<40 where model.paused { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(model.paused)
        XCTAssertTrue(model.playing)
        XCTAssertEqual(link.clears, 0)
        await model.stop()
    }

    private func testRoute() throws -> Route {
        Route(name: "Test route", geometry: [try Point(lat: 10, lon: 20), try Point(lat: 10, lon: 21)])
    }

    @MainActor
    private func awaitPlayback(in model: AppModel) async throws {
        for _ in 0..<80 {
            if model.playing { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(model.playing)
    }
}

private final class RecordingLocationLink: DeviceLocationLink {
    var connections = 0
    var clears = 0
    var positions: [Point] = []
    var failNextSet = false

    func prepare(port: UInt16) async throws -> String { connections += 1; return "Test developer image" }
    func set(_ point: Point) async throws {
        if failNextSet {
            failNextSet = false
            throw LinkError.failure("Test tunnel closed")
        }
        positions.append(point)
    }
    func clear() async throws { clears += 1 }
    func mount(folder: URL, port: UInt16, cryptex: Bool) async throws -> String { "Test developer image" }
    func release() {}
}

private final class RecordingLocationMonitor: SessionLocationMonitoring {
    var onState: ((LocationHoldState) -> Void)?
    var onFix: ((SessionLocationFix) -> Void)?
    func start() { onState?(.monitoring) }
    func stop() { onState?(.off) }
}

private struct TestSandbox {
    let id = UUID().uuidString
    let defaults: UserDefaults
    let libraryFile: URL

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        libraryFile = FileManager.default.temporaryDirectory.appendingPathComponent(id).appendingPathComponent("RoutePilot.json")
    }

    func clean() {
        defaults.removePersistentDomain(forName: id)
        try? FileManager.default.removeItem(at: libraryFile.deletingLastPathComponent())
    }
}
