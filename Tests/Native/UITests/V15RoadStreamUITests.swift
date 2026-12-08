import XCTest
final class V15RoadStreamUITests:XCTestCase{
    func testTwoHalos()throws{
        continueAfterFailure=false
        let app=XCUIApplication();app.launchArguments=["--nyc-v15-road-stream"];app.launch()
        let status=app.staticTexts["v15-stream-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        func value(_ id:String)->Int{Int(app.staticTexts[id].value as? String ?? "") ?? -1}
        func wait(_ n:Int){
            let predicate=NSPredicate{_,_ in value("v15-stream-generation")==n && status.label=="Complete halo rendered"}
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:predicate,object:nil)],timeout:240),.completed)
            XCTAssertEqual(value("v15-stream-contacts"),9)
            XCTAssertGreaterThanOrEqual(value("v15-stream-near"),9)
            XCTAssertGreaterThan(value("v15-stream-triangles"),0)
            XCTAssertGreaterThan(value("v15-stream-probes"),0)
            XCTAssertGreaterThanOrEqual(value("v15-stream-prepared"),value("v15-stream-loads"))
            XCTAssertGreaterThan(value("v15-stream-loading-frames"),0)
            XCTAssertLessThanOrEqual(value("v15-stream-peak"),128*1024*1024)
            let a=XCTAttachment(screenshot:app.screenshot());a.name="RoadHalo-\(n)";a.lifetime = .keepAlways;add(a)
        }
        wait(1)
        let first=value("v15-stream-loads")
        app.buttons["v15-stream-b"].tap();wait(2)
        XCTAssertGreaterThan(value("v15-stream-loads"),first)
        XCTAssertGreaterThan(value("v15-stream-releases"),0)
        let released=value("v15-stream-releases")
        app.buttons["v15-stream-a"].tap();wait(3)
        XCTAssertGreaterThan(value("v15-stream-releases"),released)
        app.terminate()
    }
}
