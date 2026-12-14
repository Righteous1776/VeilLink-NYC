import XCTest
final class V15PickupPixelUITests:XCTestCase{
    func testIntactPickupPixels()throws{
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-pickup-pixel-test"]
        app.launch()
        let result=app.staticTexts["nyc.pickup.pixelTest"]
        XCTAssertTrue(result.waitForExistence(timeout:45))
        expectation(for:NSPredicate(format:"label BEGINSWITH %@ OR label BEGINSWITH %@","PASS","FAIL"),evaluatedWith:result)
        waitForExpectations(timeout:150)
        let label=result.label
        let text=XCTAttachment(string:label)
        text.name="V15 pickup actual GPU receipt";text.lifetime = .keepAlways;add(text)
        let image=XCTAttachment(screenshot:app.screenshot())
        image.name="V15 pickup six-view actual GPU evidence";image.lifetime = .keepAlways;add(image)
        XCTAssertTrue(label.hasPrefix("PASS views=6 triangles=109050 resident=17792032"),label)
    }
}
