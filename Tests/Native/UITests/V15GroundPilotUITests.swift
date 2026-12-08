import XCTest

final class V15GroundPilotUITests:XCTestCase{
    func testRealSurveyGroundPilot()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-ground-pilot"]
        app.launch()
        let gpu=app.staticTexts["v15-pilot-gpu"]
        XCTAssertTrue(gpu.waitForExistence(timeout:30))
        let ready=NSPredicate(format:"label == %@", "GPU ready")
        let e=XCTNSPredicateExpectation(predicate:ready,object:gpu)
        XCTAssertEqual(XCTWaiter.wait(for:[e],timeout:100),.completed)
        XCTAssertEqual(app.staticTexts["v15-pilot-status"].label,"Survey walking ready")
        let screenshot=XCTAttachment(screenshot:app.screenshot())
        screenshot.name="V15SurveyGroundInitial";screenshot.lifetime = .keepAlways
        add(screenshot)
        // A direction may be blocked by a source surface edge. Try the
        // existing four diagnostic controls, not a fabricated position.
        let distance=app.staticTexts["v15-pilot-distance"]
        func metres()->Double{Double(distance.label.split(separator:" ").first ?? "") ?? 0}
        for name in ["arrow.up","arrow.right","arrow.down","arrow.left"]{
            let key=app.descendants(matching:.any)["v15-pilot-"+name].firstMatch
            XCTAssertTrue(key.exists)
            key.press(forDuration:2)
            if metres()>0.2{break}
        }
        let moved=NSPredicate{_,_ in metres()>0.2}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:moved,object:nil)],timeout:12),.completed)
        let after=XCTAttachment(screenshot:app.screenshot())
        after.name="V15SurveyGroundWalked";after.lifetime = .keepAlways
        add(after)
        app.terminate()
    }
}
