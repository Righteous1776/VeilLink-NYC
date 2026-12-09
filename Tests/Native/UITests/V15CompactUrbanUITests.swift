import XCTest

final class V15CompactUrbanUITests:XCTestCase{
    func testCompactHaloTraversal()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-compact-urban"]
        app.launch()
        let status=app.staticTexts["v15-complete-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        func value(_ name:String)->Int{
            let item=app.descendants(matching:.any)["v15-complete-"+name].firstMatch
            return Int(item.value as? String ?? "") ?? -1
        }
        func ready(_ generation:Int,_ center:String){
            let expectation=XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in
                status.label=="Complete urban halo rendered" &&
                value("rendered")==generation && value("generation")==generation
            },object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[expectation],timeout:300),.completed,status.label)
            XCTAssertEqual(app.staticTexts["v15-compact-center"].label,center)
            XCTAssertEqual(value("cells"),9)
            XCTAssertGreaterThan(value("triangles"),0)
            XCTAssertGreaterThan(value("contacts"),0)
            XCTAssertGreaterThan(value("gpu"),0)
            XCTAssertGreaterThan(value("native"),0)
            XCTAssertGreaterThan(value("frames"),0)
            XCTAssertLessThanOrEqual(value("peak"),128*1024*1024)
            let capture=XCTAttachment(screenshot:app.screenshot())
            capture.name="V15-compact-\(generation)-\(center)"
            capture.lifetime = .keepAlways
            add(capture)
        }
        ready(1,"-3,-3")
        let initial=value("installs")
        app.buttons["v15-compact-next"].tap()
        ready(2,"-2,-3")
        XCTAssertGreaterThan(value("installs"),initial)
        XCTAssertGreaterThan(value("releases"),0)
        let releases=value("releases")
        app.buttons["v15-compact-previous"].tap()
        ready(3,"-3,-3")
        XCTAssertGreaterThan(value("releases"),releases)
        app.buttons["v15-compact-last"].tap()
        ready(4,"3,3")
        XCTAssertGreaterThan(value("installs"),initial+6)
        app.terminate()
    }
}
