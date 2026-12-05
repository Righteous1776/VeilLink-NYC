import XCTest

// Exercises actual accessibility controls in NativeRC, not direct model calls.
final class NYCV10UITests:XCTestCase {
    func testHUDMapRoundTripAndModeRequest(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview"]
        app.launch()
        let phase=app.staticTexts["nyc.runtime.phase"]
        let running=NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME")
        expectation(for:running,evaluatedWith:phase)
        waitForExpectations(timeout:100)
        let modes=["orbit","sedan","walk","bicycle","motorcycle","helicopter"]
        for mode in modes{
            XCTAssertTrue(app.buttons["nyc.mode."+mode].exists,"Missing mode "+mode)
        }
        let map=app.buttons["nyc.map.open"]
        XCTAssertTrue(map.isHittable)
        map.tap()
        let close=app.buttons["nyc.map.close"]
        XCTAssertTrue(close.waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["nyc.map.title"].exists)
        app.buttons["nyc.map.zoomIn"].tap()
        app.buttons["nyc.map.zoomOut"].tap()
        app.buttons["nyc.map.center"].tap()
        app.buttons["nyc.map.clear"].tap()
        close.tap()
        XCTAssertTrue(map.waitForExistence(timeout:8))
        XCTAssertTrue(map.isHittable)
        let orbit=app.buttons["nyc.mode.orbit"],walk=app.buttons["nyc.mode.walk"]
        XCTAssertEqual(orbit.value as? String,"Selected")
        walk.tap()
        // Real spawn checks may reject at the current position; require a
        // resolved outcome, never falsely assert that the mode entered.
        let resolved=NSPredicate(format:"value != %@", "Pending")
        expectation(for:resolved,evaluatedWith:walk)
        waitForExpectations(timeout:20)
        if walk.value as? String == "Selected" {
            let camera=app.buttons["nyc.camera"]
            XCTAssertTrue(camera.isHittable)
            camera.tap()
            XCTAssertEqual(camera.value as? String,"1P")
            camera.tap()
            XCTAssertEqual(camera.value as? String,"3P")
        } else {
            XCTAssertTrue(app.staticTexts["nyc.mobility.status"].exists || app.descendants(matching:.any)["nyc.mobility.status"].exists)
            XCTAssertEqual(orbit.value as? String,"Selected")
        }
        orbit.tap()
        let returned=NSPredicate(format:"value == %@","Selected")
        expectation(for:returned,evaluatedWith:orbit)
        waitForExpectations(timeout:10)
        let evidence=XCTAttachment(screenshot:app.screenshot());evidence.name="V10 HUD map and mode round trip";evidence.lifetime = .keepAlways;add(evidence)
    }
}
