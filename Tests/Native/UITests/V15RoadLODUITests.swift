import XCTest
final class V15RoadLODUITests:XCTestCase{
    func testNearFarNear()throws{
        continueAfterFailure=false
        let app=XCUIApplication();app.launchArguments=["--nyc-v15-road-lod"];app.launch()
        let status=app.staticTexts["v15-index-status"],lod=app.staticTexts["v15-index-lod"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        func wait(_ item:XCUIElement,_ label:String){
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@",label),object:item)],timeout:120),.completed)
        }
        func count(_ id:String)->Int{Int(app.staticTexts[id].value as? String ?? "") ?? 0}
        func capture(_ name:String){let a=XCTAttachment(screenshot:app.screenshot());a.name=name;a.lifetime = .keepAlways;add(a)}
        wait(status,"Indexed GPU ready");wait(lod,"LOD near")
        let near=count("v15-index-triangles")
        XCTAssertGreaterThan(near,0);capture("NearIndexedRoad")
        app.buttons["v15-lod-far"].tap();wait(lod,"LOD far")
        let far=count("v15-index-triangles")
        XCTAssertGreaterThan(far,0);XCTAssertLessThan(far,near)
        XCTAssertGreaterThan(count("v15-far-frames"),0);capture("FarIndexedRoad")
        app.buttons["v15-lod-middle"].tap()
        let frames=count("v15-far-frames")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in count("v15-far-frames")>frames},object:nil)],timeout:10),.completed)
        XCTAssertEqual(lod.label,"LOD far")
        app.buttons["v15-lod-near"].tap();wait(lod,"LOD near")
        XCTAssertEqual(count("v15-index-triangles"),near)
        XCTAssertEqual(app.staticTexts["v15-lod-contact"].label,"Contact unchanged")
        capture("ReturnedNearIndexedRoad");app.terminate()
    }
}
