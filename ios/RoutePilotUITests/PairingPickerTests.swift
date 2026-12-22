import XCTest

final class PairingPickerTests: XCTestCase {
    func testRemotePairingButtonPresentsFilesPicker() {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Connection"].tap()
        let importer = app.buttons["importRemotePairing"]
        for _ in 0..<3 where !importer.isHittable { app.swipeUp() }
        XCTAssertTrue(importer.isHittable)
        importer.tap()

        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 12), "The Files picker should show its Cancel button.")
        if cancel.exists { cancel.tap() }
        XCTAssertTrue(importer.waitForExistence(timeout: 5))
    }
}
