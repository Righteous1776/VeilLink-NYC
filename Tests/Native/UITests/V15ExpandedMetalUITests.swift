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
        let transferElement=app.staticTexts["v15-expanded-transfer"]
        let memoryElement=app.staticTexts["v15-expanded-memory"]
        let transfer=transferElement.label,memory=memoryElement.label
        func numbers(_ element:XCUIElement)throws->[Int]{
            let raw=try XCTUnwrap(element.value as? String,element.debugDescription)
            let fields=raw.split(separator:",",omittingEmptySubsequences:false)
            XCTAssertEqual(fields.count,3,raw)
            return try fields.map{try XCTUnwrap(Int($0),raw)}
        }
        XCTAssertTrue(center.contains("Center 0,0 · Cells 9"),center)
        XCTAssertTrue(transfer.contains("Outer 1"),transfer)
        let values=try numbers(transferElement)
        XCTAssertEqual(values.count,3)
        XCTAssertGreaterThan(values[1],0)
        XCTAssertEqual(values[2],1)
        XCTAssertGreaterThanOrEqual(values[0],33)
        XCTAssertEqual(values[0]-values[1],9)
        let bytes=try numbers(memoryElement)
        XCTAssertEqual(bytes.count,3)
        XCTAssertGreaterThan(bytes[0],0);XCTAssertGreaterThan(bytes[1],0)
        XCTAssertLessThanOrEqual(bytes[2],128*1024*1024)
        print("EXPANDED METAL ROUNDTRIP "+center+" · "+transfer+" · "+memory+" · rawBytes="+bytes.map(String.init).joined(separator:","))
        let shot=XCTAttachment(screenshot:app.screenshot())
        shot.name="ExpandedMetalRoundtrip";shot.lifetime = .keepAlways;add(shot)
    }
    func testExpandedMetalContinuousWalk()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-expanded-metal-lab","--nyc-v15-expanded-metal-walk"]
        app.launch()
        let status=app.staticTexts["v15-expanded-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        let done=NSPredicate{_,_ in
            status.label=="Expanded Metal continuous walk PASS" || status.label.hasPrefix("Expanded Metal held:")
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:done,object:nil)],timeout:600),.completed)
        XCTAssertEqual(status.label,"Expanded Metal continuous walk PASS")
        func numbers(_ id:String)throws->[Int]{
            let element=app.staticTexts[id]
            let raw=try XCTUnwrap(element.value as? String,element.debugDescription)
            let values=try raw.split(separator:",",omittingEmptySubsequences:false).map{try XCTUnwrap(Int($0),raw)}
            XCTAssertEqual(values.count,3,raw)
            return values
        }
        let center=app.staticTexts["v15-expanded-center"].label
        XCTAssertTrue(center.contains("Center 0,0 · Cells 9 · Frames 13"),center)
        let transfer=try numbers("v15-expanded-transfer")
        XCTAssertEqual(transfer,[27,18,0])
        let walk=try numbers("v15-expanded-walk")
        XCTAssertGreaterThanOrEqual(walk[0],431900)
        XCTAssertGreaterThan(walk[1],6000)
        XCTAssertLessThanOrEqual(walk[2],350001)
        let memory=try numbers("v15-expanded-memory")
        XCTAssertGreaterThan(memory[0],0);XCTAssertGreaterThan(memory[1],0)
        XCTAssertLessThanOrEqual(memory[2],128*1024*1024)
        print("EXPANDED METAL CONTINUOUS WALK "+center+" walk="+walk.map(String.init).joined(separator:",")+" transfer="+transfer.map(String.init).joined(separator:",")+" bytes="+memory.map(String.init).joined(separator:","))
        let shot=XCTAttachment(screenshot:app.screenshot())
        shot.name="ExpandedMetalContinuousWalk";shot.lifetime = .keepAlways;add(shot)
    }
    func testExpandedInteractiveNativeWalkAndReturn()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-expanded-metal-lab","--nyc-v15-expanded-metal-interactive"]
        app.launch()
        let status=app.staticTexts["v15-expanded-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        let ready=NSPredicate{_,_ in status.label=="Expanded interactive ready" || status.label.hasPrefix("Expanded Metal held:")}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:180),.completed)
        XCTAssertEqual(status.label,"Expanded interactive ready")
        func values(_ id:String)throws->[Int]{
            let raw=try XCTUnwrap(app.staticTexts[id].value as? String)
            return try raw.split(separator:",").map{try XCTUnwrap(Int($0))}
        }
        let start=try values("v15-expanded-observer")
        XCTAssertEqual(start.count,3)
        XCTAssertEqual(start[0],5000);XCTAssertEqual(start[2],50000)
        func move(_ direction:String,index:Int)throws{
            let button=app.buttons["v15-expanded-move-"+direction]
            XCTAssertTrue(button.isEnabled)
            button.tap()
            let completed=NSPredicate{_,_ in
                let raw=app.staticTexts["v15-expanded-manual-count"].value as? String
                return status.label.hasPrefix("Expanded Metal held:") ||
                    (status.label=="Expanded interactive ready" && raw?.hasPrefix(String(index)+",")==true && button.isEnabled)
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:completed,object:nil)],timeout:180),.completed)
            XCTAssertEqual(status.label,"Expanded interactive ready")
            XCTAssertEqual(try values("v15-expanded-manual-count").first,index)
        }
        for i in 1...8{try move("north",index:i)}
        let north=try values("v15-expanded-observer")
        XCTAssertEqual(north[0],5000);XCTAssertLessThan(north[2],0)
        XCTAssertTrue(app.staticTexts["v15-expanded-center"].label.contains("Center 0,-1 · Cells 9"))
        for i in 9...16{try move("south",index:i)}
        let end=try values("v15-expanded-observer")
        XCTAssertEqual(end[0],5000);XCTAssertGreaterThan(end[2],0)
        XCTAssertLessThanOrEqual(abs(end[2]-start[2]),8400)
        XCTAssertTrue(app.staticTexts["v15-expanded-center"].label.contains("Center 0,0 · Cells 9"))
        XCTAssertEqual(try values("v15-expanded-transfer"),[15,6,0])
        let walk=try values("v15-expanded-walk")
        XCTAssertGreaterThan(walk[0],100000);XCTAssertEqual(walk[1],1920)
        XCTAssertLessThanOrEqual(walk[2],350001)
        XCTAssertEqual(try values("v15-expanded-manual-count"),[16,0])
        print("EXPANDED INTERACTIVE NATIVE WALK commands=16 start=\(start) north=\(north) end=\(end) walk=\(walk)")
        let shot=XCTAttachment(screenshot:app.screenshot())
        shot.name="ExpandedInteractiveNativeWalk";shot.lifetime = .keepAlways;add(shot)
    }
    func testExpandedAsyncPreparationCrossAndReturn()throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-expanded-metal-lab","--nyc-v15-expanded-metal-interactive","--nyc-v15-expanded-metal-prefetch"]
        app.launch()
        let status=app.staticTexts["v15-expanded-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        let ready=NSPredicate{_,_ in status.label=="Expanded interactive ready" || status.label.hasPrefix("Expanded Metal held:")}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:180),.completed)
        XCTAssertEqual(status.label,"Expanded interactive ready")
        func values(_ id:String)throws->[Int]{
            let raw=try XCTUnwrap(app.staticTexts[id].value as? String)
            return try raw.split(separator:",").map{try XCTUnwrap(Int($0))}
        }
        var command=0
        func move(_ direction:String)throws{
            command+=1
            let expected=String(command)+","
            let button=app.buttons["v15-expanded-move-"+direction]
            XCTAssertTrue(button.isEnabled)
            button.tap()
            let done=NSPredicate{_,_ in
                let raw=app.staticTexts["v15-expanded-manual-count"].value as? String
                return status.label.hasPrefix("Expanded Metal held:") ||
                    (status.label=="Expanded interactive ready" && raw?.hasPrefix(expected)==true && button.isEnabled)
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:done,object:nil)],timeout:120),.completed)
            XCTAssertEqual(status.label,"Expanded interactive ready")
        }
        let center=app.staticTexts["v15-expanded-center"]
        for _ in 0..<20{
            try move("north")
            if center.label.contains("Center 0,-1 · Cells 9"){break}
        }
        XCTAssertTrue(center.label.contains("Center 0,-1 · Cells 9"))
        let outward=try values("v15-expanded-prefetch")
        XCTAssertEqual(outward.count,4)
        XCTAssertGreaterThanOrEqual(outward[0],1)
        XCTAssertEqual(outward[1],1)
        for _ in 0..<20{
            try move("south")
            if center.label.contains("Center 0,0 · Cells 9"){break}
        }
        XCTAssertTrue(center.label.contains("Center 0,0 · Cells 9"))
        let receipt=try values("v15-expanded-prefetch")
        XCTAssertEqual(receipt.count,4)
        XCTAssertGreaterThanOrEqual(receipt[0],2)
        XCTAssertEqual(receipt[1],2)
        XCTAssertEqual(try values("v15-expanded-transfer"),[15,6,0])
        let memory=try values("v15-expanded-memory")
        XCTAssertLessThanOrEqual(memory[2],128*1024*1024)
        print("EXPANDED ASYNC PREPARATION PASS commands=\(command) receipt=\(receipt)")
        let shot=XCTAttachment(screenshot:app.screenshot())
        shot.name="ExpandedAsyncPreparation";shot.lifetime = .keepAlways;add(shot)
    }

    func testExpandedOriginalFacadeRoundtrip()throws{
        try verifyFacade(walking:false)
    }
    func testExpandedOriginalFacadeContinuousWalk()throws{
        try verifyFacade(walking:true)
    }
    func testExpandedFacadePublicationRollbackAndRetry()throws{
        try verifyFacade(walking:false,rollback:true)
    }
    private func verifyFacade(walking:Bool,rollback:Bool=false)throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-expanded-metal-lab","--nyc-v15-expanded-metal-facades"]+(walking ? ["--nyc-v15-expanded-metal-walk"]:[])+(rollback ? ["--nyc-v15-expanded-metal-rollback"]:[])
        app.launch()
        let status=app.staticTexts["v15-expanded-status"]
        XCTAssertTrue(status.waitForExistence(timeout:30))
        let expected=walking ? "Expanded Metal continuous walk PASS":"Expanded Metal roundtrip PASS"
        let done=NSPredicate{_,_ in status.label==expected || status.label.hasPrefix("Expanded Metal held:")}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:done,object:nil)],timeout:600),.completed)
        XCTAssertEqual(status.label,expected)
        let element=app.staticTexts["v15-expanded-facade"]
        let raw=try XCTUnwrap(element.value as? String,element.debugDescription)
        let v=try raw.split(separator:",").map{try XCTUnwrap(Int($0),raw)}
        XCTAssertEqual(v.count,6)
        XCTAssertGreaterThan(v[0],0);XCTAssertLessThanOrEqual(v[0],87)
        XCTAssertGreaterThan(v[1],0);XCTAssertGreaterThan(v[2],0);XCTAssertGreaterThan(v[3],0)
        XCTAssertLessThanOrEqual(v[4],256*1024);XCTAssertEqual(v[5],1)
        XCTAssertTrue(app.staticTexts["v15-expanded-center"].label.contains("Center 0,0 · Cells 9"))
        let geometry=try XCTUnwrap(app.staticTexts["v15-expanded-geometry"].value as? String)
        let drawn=try geometry.split(separator:",").map{try XCTUnwrap(Int($0),geometry)}
        XCTAssertEqual(drawn.count,5)
        XCTAssertGreaterThan(drawn[0],0);XCTAssertGreaterThan(drawn[1],0)
        XCTAssertEqual(drawn[2],v[2]);XCTAssertEqual(drawn[3],v[0]*12)
        XCTAssertEqual(drawn[4],drawn.prefix(4).reduce(0,+))
        if rollback{
            XCTAssertEqual(app.staticTexts["v15-expanded-rollback"].value as? String,"1")
            let transfer=try XCTUnwrap(app.staticTexts["v15-expanded-transfer"].value as? String)
            let counts=try transfer.split(separator:",").map{try XCTUnwrap(Int($0))}
            XCTAssertEqual(counts.count,3)
            XCTAssertEqual(counts[0]-counts[1],9)
            XCTAssertEqual(counts[2],1)
        }
        if walking{
            let walk=try XCTUnwrap(app.staticTexts["v15-expanded-walk"].value as? String)
            let values=try walk.split(separator:",").map{try XCTUnwrap(Int($0))}
            XCTAssertEqual(values.count,3);XCTAssertGreaterThanOrEqual(values[0],431900)
            XCTAssertGreaterThan(values[1],6000);XCTAssertLessThanOrEqual(values[2],350001)
        }
        print("EXPANDED ORIGINAL FACADE METAL PASS walking=\(walking) rollback=\(rollback) "+raw+" census="+geometry)
        let shot=XCTAttachment(screenshot:app.screenshot())
        shot.name=rollback ? "ExpandedFacadePublicationRollback":(walking ? "ExpandedOriginalFacadeContinuousWalk":"ExpandedOriginalFacadeRoundtrip")
        shot.lifetime = .keepAlways;add(shot)
    }
}
