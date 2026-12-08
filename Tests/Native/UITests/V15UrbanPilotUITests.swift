import XCTest

final class V15UrbanPilotUITests:XCTestCase{
    func testSurveyUrbanPilot()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-urban-pilot"]
        app.launch()
        let gpu=app.staticTexts["v15-pilot-gpu"]
        XCTAssertTrue(gpu.waitForExistence(timeout:30))
        let ready=NSPredicate(format:"label == %@", "GPU ready")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:gpu)],timeout:100),.completed)
        XCTAssertEqual(app.staticTexts["v15-pilot-status"].label,"Survey walking ready")
        func lastNumber(_ id:String)->Int{
            let field=app.staticTexts[id]
            XCTAssertTrue(field.exists)
            guard let raw=field.value as? String,let n=Int(raw) else{
                XCTFail("Missing numeric receipt: \(id), label=\(field.label), value=\(String(describing:field.value))")
                return -1
            }
            return n
        }
        XCTAssertGreaterThan(lastNumber("v15-urban-buildings"),0)
        XCTAssertGreaterThan(lastNumber("v15-urban-foundations"),0)
        XCTAssertGreaterThan(lastNumber("v15-urban-frames"),0)
        let before=XCTAttachment(screenshot:app.screenshot())
        before.name="V15SurveyUrbanInitial";before.lifetime = .keepAlways;add(before)
        let distance=app.staticTexts["v15-pilot-distance"]
        func metres()->Double{Double(distance.label.split(separator:" ").first ?? "") ?? 0}
        for name in ["arrow.up","arrow.right","arrow.down","arrow.left"]{
            let key=app.descendants(matching:.any)["v15-pilot-"+name].firstMatch
            XCTAssertTrue(key.exists)
            key.press(forDuration:2)
            if metres()>0.2{break}
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in metres()>0.2},object:nil)],timeout:12),.completed)
        let after=XCTAttachment(screenshot:app.screenshot())
        after.name="V15SurveyUrbanWalked";after.lifetime = .keepAlways;add(after)
        app.terminate()
    }
}
