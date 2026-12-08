import XCTest

final class V15PaintedUrbanUITests:XCTestCase{
    func testPaintedUrban()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-painted-urban"]
        app.launch()
        let ready=app.staticTexts["v15-pilot-gpu"]
        XCTAssertTrue(ready.waitForExistence(timeout:30))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","GPU ready"),object:ready)],timeout:120),.completed)
        for id in ["v15-urban-buildings","v15-street-triangles","v15-paint-triangles","v15-paint-frames"]{
            let field=app.staticTexts[id]
            XCTAssertTrue(field.exists)
            XCTAssertGreaterThan(Int(field.value as? String ?? "") ?? 0,0)
        }
        let a=XCTAttachment(screenshot:app.screenshot())
        a.name="V15PaintedUrbanInitial";a.lifetime = .keepAlways;add(a)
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
        b.name="V15PaintedUrbanWalked";b.lifetime = .keepAlways;add(b)
        app.terminate()
    }
}
