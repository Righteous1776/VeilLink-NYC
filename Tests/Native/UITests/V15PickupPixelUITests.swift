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
        XCTAssertTrue(label.hasPrefix("PASS views=8 triangles=145400 resident=17792032 coexist=20295432 fleet=4"),label)
        guard label.hasPrefix("PASS") else{return}
        let index=app.staticTexts["nyc.pickup.viewIndex"]
        let digest=app.staticTexts["nyc.pickup.viewDigest"]
        let next=app.buttons["nyc.pickup.nextView"]
        XCTAssertTrue(index.waitForExistence(timeout:10))
        var hashes=[String]()
        for i in 1...8{
            XCTAssertEqual(index.label,"View \(i)/8")
            XCTAssertTrue(digest.label.hasPrefix("SHA256 "))
            XCTAssertEqual(digest.label.count,71)
            hashes.append(digest.label)
            let attachment=XCTAttachment(screenshot:app.screenshot())
            attachment.name="V15 pickup focused GPU evidence \(i)"
            attachment.lifetime = .keepAlways;add(attachment)
            if i<8{XCTAssertTrue(next.isEnabled);next.tap()}
        }
        XCTAssertTrue(hashes[1] != hashes[6] || hashes[4] != hashes[7],"matched neutral steering roll response")
        XCTAssertFalse(next.isEnabled)
    }
}
