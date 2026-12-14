import XCTest

final class V15WalkerGPUUITests:XCTestCase{
    func testOriginalWalkerGPUAndEnvironment()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-walker-gpu-test"]
        app.launch()
        let result=app.staticTexts["nyc.walker.gpu.status"]
        XCTAssertTrue(result.waitForExistence(timeout:45))
        let predicate=NSPredicate(format:"label BEGINSWITH %@ OR label BEGINSWITH %@","PASS","FAIL")
        expectation(for:predicate,evaluatedWith:result)
        waitForExpectations(timeout:180)
        let label=result.label
        XCTAssertTrue(label.hasPrefix("PASS lods=3 views=30"),label)
        let report=XCTAttachment(string:label)
        report.name="Original walker GPU vertex and HDR evidence"
        report.lifetime = .keepAlways
        add(report)
        for i in 0..<3{
            let screenshot=XCTAttachment(screenshot:app.screenshot())
            screenshot.name="Actual GPU walker contact sheet part "+String(i+1)
            screenshot.lifetime = .keepAlways
            add(screenshot)
            if i<2{app.swipeUp()}
        }
    }
}
