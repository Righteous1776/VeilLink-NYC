import XCTest
final class V15FrozenUrbanUITests:XCTestCase{
    func testFrozenUrbanFullTraversal()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-frozen-urban"]
        app.launch()
        let status=app.staticTexts["v15-complete-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        func value(_ name:String)->Int{
            let item=app.descendants(matching:.any)["v15-complete-"+name].firstMatch
            return Int(item.value as? String ?? "") ?? -1
        }
        var heights=Set<Int>()
        for index in 0..<49{
            let z=index/7-3,x=(index/7)%2==0 ? index%7-3:3-index%7
            let center="\(x),\(z)",generation=index+1
            let expectation=XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in
                status.label=="Complete urban halo rendered" &&
                value("rendered")==generation && value("generation")==generation &&
                value("visited")==generation
            },object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[expectation],timeout:180),.completed,status.label+" "+center)
            XCTAssertEqual(app.staticTexts["v15-compact-center"].label,center)
            XCTAssertEqual(value("cells"),9)
            XCTAssertGreaterThan(value("triangles"),0);XCTAssertGreaterThan(value("contacts"),0)
            XCTAssertGreaterThan(value("gpu"),0);XCTAssertGreaterThan(value("native"),0)
            XCTAssertLessThanOrEqual(value("peak"),128*1024*1024)
            heights.insert(value("height-mm"))
            if [0,6,24,42,48].contains(index){
                let capture=XCTAttachment(screenshot:app.screenshot())
                capture.name="Frozen-\(generation)-\(center)";capture.lifetime = .keepAlways;add(capture)
            }
            if index<48{app.buttons["v15-compact-next"].tap()}
        }
        XCTAssertGreaterThan(heights.count,1,"surveyed heights should not be a constant plane")
        XCTAssertGreaterThanOrEqual(value("installs"),81)
        XCTAssertGreaterThan(value("releases"),0)
        XCTAssertEqual(value("visited"),49)
        app.terminate()
    }
}
