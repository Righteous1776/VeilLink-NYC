import XCTest

final class V15PrimarySurfaceUITests: XCTestCase {
    func testPrimaryWalk() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nyc-v15-primary-surface"]
        app.launch()
        let hud = app.staticTexts["v15-primary-walk"]
        XCTAssertTrue(hud.waitForExistence(timeout: 30))
        // The label is only published from the Metal completion callback.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            hud.label.contains("22.97 m NAVD88") || hud.label.hasPrefix("FAIL:")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 120), .completed, hud.label)
        XCTAssertTrue(hud.label.contains("Z 50.00"), hud.label)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx:0.22,dy:0.78))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx:0.22,dy:0.32))
        start.press(forDuration:0.1,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:2)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            guard let suffix = hud.label.components(separatedBy:" · Z ").last,
                  let value = suffix.split(separator:" ").first, let z = Double(value) else { return false }
            return z < 49
        }, object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[moved],timeout:30), .completed, hud.label)
    }
}
