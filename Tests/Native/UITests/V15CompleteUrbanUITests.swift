import XCTest

final class V15CompleteUrbanUITests:XCTestCase{
    func testCompleteHaloOwnership()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-complete-urban"]
        app.launch()
        let status=app.staticTexts["v15-complete-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        func value(_ id:String)->Int{
            let e=app.descendants(matching:.any)["v15-complete-"+id].firstMatch
            return Int(e.value as? String ?? "") ?? -1
        }
        func waitFor(_ generation:Int){
            let predicate=NSPredicate{_,_ in
                status.label=="Complete urban halo rendered" &&
                    value("generation")==generation && value("rendered")==generation
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:predicate,object:nil)],
                                          timeout:300),.completed,status.label)
            XCTAssertEqual(value("cells"),9)
            XCTAssertGreaterThan(value("triangles"),0)
            XCTAssertGreaterThan(value("contacts"),0)
            XCTAssertGreaterThan(value("buildings"),0)
            XCTAssertGreaterThan(value("pads"),0)
            XCTAssertGreaterThan(value("gpu"),0)
            XCTAssertGreaterThan(value("native"),0)
            XCTAssertGreaterThan(value("frames"),0)
            XCTAssertGreaterThan(value("loading-frames"),0)
            XCTAssertGreaterThan(value("peak"),0)
            XCTAssertLessThanOrEqual(value("peak"),128*1024*1024)
            let shot=XCTAttachment(screenshot:app.screenshot())
            shot.name="CompleteUrban-\(generation)"
            shot.lifetime = .keepAlways
            add(shot)
        }
        waitFor(1)
        let installed=value("installs")
        app.buttons["v15-complete-b"].tap()
        waitFor(2)
        XCTAssertGreaterThan(value("installs"),installed)
        XCTAssertGreaterThan(value("releases"),0)
        let released=value("releases")
        app.buttons["v15-complete-a"].tap()
        waitFor(3)
        XCTAssertGreaterThan(value("releases"),released)
        app.terminate()
    }
}
