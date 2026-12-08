import XCTest

final class V15ExpandedUrbanUITests:XCTestCase{
    func testExpandedUrban()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-expanded-urban"]
        app.launch()
        let ready=app.staticTexts["v15-pilot-gpu"]
        XCTAssertTrue(ready.waitForExistence(timeout:30))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","GPU ready"),object:ready)],timeout:120),.completed)
        for identifier in ["v15-urban-buildings","v15-urban-foundations","v15-street-triangles","v15-street-frames"]{
            let field=app.staticTexts[identifier]
            XCTAssertTrue(field.exists)
            XCTAssertGreaterThan(Int(field.value as? String ?? "") ?? 0,0)
        }
        let initial=XCTAttachment(screenshot:app.screenshot())
        initial.name="V15ExpandedUrbanInitial";initial.lifetime = .keepAlways;add(initial)
        let distance=app.staticTexts["v15-pilot-distance"]
        func metres()->Double{Double(distance.label.split(separator:" ").first ?? "") ?? 0}
        for direction in ["arrow.up","arrow.right","arrow.down","arrow.left"]{
            let control=app.descendants(matching:.any)["v15-pilot-"+direction].firstMatch
            XCTAssertTrue(control.exists)
            control.press(forDuration:2)
            if metres()>0.2{break}
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in metres()>0.2},object:nil)],timeout:15),.completed)
        let after=XCTAttachment(screenshot:app.screenshot())
        after.name="V15ExpandedUrbanWalked";after.lifetime = .keepAlways;add(after)
        app.terminate()
    }
}
