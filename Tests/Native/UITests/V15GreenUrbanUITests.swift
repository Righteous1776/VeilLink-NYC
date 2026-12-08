import XCTest

final class V15GreenUrbanUITests:XCTestCase{
    func testGreenUrban()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-green-urban"]
        app.launch()
        let ready=app.staticTexts["v15-pilot-gpu"]
        XCTAssertTrue(ready.waitForExistence(timeout:30))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","GPU ready"),object:ready)],timeout:120),.completed)
        func value(_ id:String)->Int{
            let field=app.staticTexts[id]
            XCTAssertTrue(field.exists)
            return Int(field.value as? String ?? "") ?? 0
        }
        XCTAssertGreaterThan(value("v15-roof-triangles"),0)
        XCTAssertGreaterThan(value("v15-paint-triangles"),0)
        // The original trees need not occur in the initial camera view;
        // the GPU draw receipt proves actual resident instance submission.
        XCTAssertGreaterThan(value("v15-tree-count"),0)
        XCTAssertGreaterThan(value("v15-tree-triangles"),0)
        XCTAssertGreaterThan(value("v15-tree-frames"),0)
        let a=XCTAttachment(screenshot:app.screenshot())
        a.name="V15GreenUrbanInitial";a.lifetime = .keepAlways;add(a)
        let distance=app.staticTexts["v15-pilot-distance"]
        func metres()->Double{Double(distance.label.split(separator:" ").first ?? "") ?? 0}
        for direction in ["arrow.up","arrow.right","arrow.down","arrow.left"]{
            let control=app.descendants(matching:.any)["v15-pilot-"+direction].firstMatch
            XCTAssertTrue(control.exists)
            control.press(forDuration:2)
            if metres()>0.2{break}
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in metres()>0.2},object:nil)],timeout:15),.completed)
        let b=XCTAttachment(screenshot:app.screenshot())
        b.name="V15GreenUrbanWalked";b.lifetime = .keepAlways;add(b)
        app.terminate()
    }
}
