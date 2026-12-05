import XCTest

// Exercises actual accessibility controls in NativeRC, not direct model calls.
final class NYCV10UITests:XCTestCase {
    func testHUDMapRoundTripAndModeRequest(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview"]
        XCUIDevice.shared.orientation = .landscapeLeft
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
        let orbit=app.buttons["nyc.mode.orbit"]
        XCTAssertEqual(orbit.value as? String,"Selected")
        let status=app.staticTexts["nyc.mobility.message"]
        var accepted=[String](),rejected=[String]()
        for mode in modes.dropFirst(){
            let button=app.buttons["nyc.mode."+mode]
            XCTAssertTrue(button.isHittable)
            button.tap()
            let resolved=NSPredicate{_,_ in
                let selected=button.value as? String == "Selected"
                let rejection=status.exists && !status.label.isEmpty && status.label != "Checking spawn…"
                return selected || rejection
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:resolved,object:nil)],timeout:25),.completed,"Unresolved request: "+mode)
            if button.value as? String == "Selected" {
                accepted.append(mode)
                let camera=app.buttons["nyc.camera"]
                XCTAssertTrue(camera.isHittable)
                camera.tap()
                XCTAssertEqual(camera.value as? String,"1P")
                camera.tap()
                XCTAssertEqual(camera.value as? String,"3P")
            } else {
                rejected.append(mode+": "+status.label)
                XCTAssertEqual(orbit.value as? String,"Selected")
            }
            orbit.tap()
            let returned=NSPredicate{_,_ in orbit.value as? String == "Selected" && !status.exists}
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:returned,object:nil)],timeout:10),.completed,"Return to orbit")
        }
        let outcomes=XCTAttachment(string:"Accepted: "+accepted.joined(separator:", ")+"; Rejected: "+rejected.joined(separator:", "))
        outcomes.name="Actual spawn outcomes; rejected does not prove travel";outcomes.lifetime = .keepAlways;add(outcomes)
        let evidence=XCTAttachment(screenshot:app.screenshot());evidence.name="V10 HUD map and mode round trip";evidence.lifetime = .keepAlways;add(evidence)
    }
}
