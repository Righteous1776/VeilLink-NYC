import XCTest

final class V15StreetPilotUITests:XCTestCase{
    func testSurveyStreetPilot()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-street-pilot"]
        app.launch()
        let gpu=app.staticTexts["v15-pilot-gpu"]
        XCTAssertTrue(gpu.waitForExistence(timeout:30))
        let ready=NSPredicate(format:"label == %@", "GPU ready")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:gpu)],timeout:100),.completed)
        func receipt(_ id:String)->Int{
            let f=app.staticTexts[id]
            XCTAssertTrue(f.exists)
            guard let raw=f.value as? String,let n=Int(raw) else{
                XCTFail("Invalid receipt \(id): \(String(describing:f.value))");return -1
            }
            return n
        }
        XCTAssertEqual(app.staticTexts["v15-pilot-status"].label,"Survey walking ready")
        for id in ["v15-urban-buildings","v15-urban-foundations","v15-street-triangles","v15-street-solids","v15-street-frames"]{
            XCTAssertGreaterThan(receipt(id),0)
        }
        let image=XCTAttachment(screenshot:app.screenshot())
        image.name="V15SurveyStreetInitial";image.lifetime = .keepAlways;add(image)
        let distance=app.staticTexts["v15-pilot-distance"]
        func metres()->Double{Double(distance.label.split(separator:" ").first ?? "") ?? 0}
        for direction in ["arrow.up","arrow.right","arrow.down","arrow.left"]{
            let control=app.descendants(matching:.any)["v15-pilot-"+direction].firstMatch
            XCTAssertTrue(control.exists)
            control.press(forDuration:2)
            if metres()>0.2{break}
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in metres()>0.2},object:nil)],timeout:12),.completed)
        let after=XCTAttachment(screenshot:app.screenshot())
        after.name="V15SurveyStreetWalked";after.lifetime = .keepAlways;add(after)
        app.terminate()
    }
}
