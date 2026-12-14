import XCTest

final class V15ParkingPixelUITests:XCTestCase {
    func testOriginalParkingPixels()throws{
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-parking-pixel-test"]
        app.launch()
        let result=app.staticTexts["nyc.parking.pixelTest"]
        XCTAssertTrue(result.waitForExistence(timeout:45))
        let finished=NSPredicate(format:"label BEGINSWITH %@ OR label BEGINSWITH %@","PASS","FAIL")
        expectation(for:finished,evaluatedWith:result)
        waitForExpectations(timeout:120)
        let label=result.label
        XCTAssertTrue(label.hasPrefix("PASS models=4 views=8 triangles=394940"),label)
        let attachment=XCTAttachment(string:label)
        attachment.name="V15 original parking GPU readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
