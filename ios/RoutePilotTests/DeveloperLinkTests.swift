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
        for _ in 0..<20 where model.testPoint != second { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.testPoint, second)
        XCTAssertTrue(model.playing)
        XCTAssertFalse(model.restoreNeeded)
        await model.stop()
        XCTAssertNil(model.testPoint)
        XCTAssertFalse(model.playing)
    }
}
