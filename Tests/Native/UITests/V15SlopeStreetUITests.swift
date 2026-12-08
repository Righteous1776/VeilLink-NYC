import XCTest

final class V15SlopeStreetUITests:XCTestCase{
    private func receipt(_ app:XCUIApplication,_ identifier:String)->Int{
        let field=app.staticTexts[identifier]
        XCTAssertTrue(field.exists)
        guard let value=field.value as? String,let n=Int(value) else{
            XCTFail("Missing numeric receipt \(identifier): \(String(describing:field.value))")
            return -1
        }
        return n
    }
    func testIncrementalSlopeStreetPilot()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-slope-street-pilot"]
        app.launch()
        let ready=app.staticTexts["v15-pilot-gpu"]
        XCTAssertTrue(ready.waitForExistence(timeout:30))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","GPU ready"),object:ready)],timeout:100),.completed)
        XCTAssertEqual(app.staticTexts["v15-pilot-status"].label,"Survey walking ready")
        XCTAssertGreaterThan(receipt(app,"v15-urban-buildings"),0)
        XCTAssertGreaterThan(receipt(app,"v15-urban-foundations"),0)
        XCTAssertGreaterThan(receipt(app,"v15-street-triangles"),0)
        XCTAssertGreaterThan(receipt(app,"v15-street-frames"),0)
        let initial=XCTAttachment(screenshot:app.screenshot())
        initial.name="V15SlopeStreetInitial";initial.lifetime = .keepAlways;add(initial)
        let distance=app.staticTexts["v15-pilot-distance"]
        func metres()->Double{Double(distance.label.split(separator:" ").first ?? "") ?? 0}
        for direction in ["arrow.up","arrow.right","arrow.down","arrow.left"]{
            let control=app.descendants(matching:.any)["v15-pilot-"+direction].firstMatch
            XCTAssertTrue(control.exists)
            control.press(forDuration:2)
            if metres()>0.2{break}
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in metres()>0.2},object:nil)],timeout:12),.completed)
        let walked=XCTAttachment(screenshot:app.screenshot())
        walked.name="V15SlopeStreetWalked";walked.lifetime = .keepAlways;add(walked)
        app.terminate()
    }
}
