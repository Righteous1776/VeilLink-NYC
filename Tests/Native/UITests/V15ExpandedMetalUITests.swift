import XCTest
final class V15ExpandedMetalUITests:XCTestCase{
    func testExpandedMetalRoundtrip()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-expanded-metal-lab"]
        app.launch()
        let status=app.staticTexts["v15-expanded-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        let done=NSPredicate{_,_ in
            status.label=="Expanded Metal roundtrip PASS" || status.label.hasPrefix("Expanded Metal held:")
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:done,object:nil)],timeout:600),.completed)
        XCTAssertEqual(status.label,"Expanded Metal roundtrip PASS")
        let center=app.staticTexts["v15-expanded-center"].label
        let transfer=app.staticTexts["v15-expanded-transfer"].label
        let memory=app.staticTexts["v15-expanded-memory"].label
        XCTAssertTrue(center.contains("Center 0,0 · Cells 9"),center)
        XCTAssertTrue(transfer.contains("Outer 1"),transfer)
        let values=transfer.split(separator:" ").compactMap{Int($0)}
        XCTAssertEqual(values.count,3)
        XCTAssertGreaterThan(values[1],0)
        XCTAssertEqual(values[0]-values[1],9)
        let bytes=memory.split(separator:" ").compactMap{Int($0)}
        XCTAssertEqual(bytes.count,3)
        XCTAssertGreaterThan(bytes[0],0);XCTAssertGreaterThan(bytes[1],0)
        XCTAssertLessThanOrEqual(bytes[2],128*1024*1024)
        print("EXPANDED METAL ROUNDTRIP "+center+" · "+transfer+" · "+memory)
        let shot=XCTAttachment(screenshot:app.screenshot())
        shot.name="ExpandedMetalRoundtrip";shot.lifetime = .keepAlways;add(shot)
    }
}
