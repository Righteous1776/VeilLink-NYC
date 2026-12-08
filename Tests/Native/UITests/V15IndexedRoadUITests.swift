import XCTest
final class V15IndexedRoadUITests:XCTestCase{
    func testIndexedRoad()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-indexed-road"]
        app.launch()
        let status=app.staticTexts["v15-index-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","Indexed GPU ready"),object:status)],timeout:120),.completed)
        XCTAssertEqual(app.staticTexts["v15-index-contact"].label,"Native contact ready")
        XCTAssertGreaterThan(Int(app.staticTexts["v15-index-triangles"].value as? String ?? "") ?? 0,0)
        XCTAssertGreaterThan(Int(app.staticTexts["v15-index-frames"].value as? String ?? "") ?? 0,0)
        let a=XCTAttachment(screenshot:app.screenshot());a.name="V15IndexedRoadActual";a.lifetime = .keepAlways;add(a)
        app.terminate()
    }
}
