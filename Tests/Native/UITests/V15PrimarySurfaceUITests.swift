import XCTest

final class V15PrimarySurfaceUITests: XCTestCase {
    private struct Position {
        let y: Double
        let z: Double
        init?(_ text: String) {
            let tokens = text.components(separatedBy: " · ")
            guard tokens.count >= 4, tokens[0] == "V15", tokens[1] == "3×3",
                  let y = Double(tokens[2].replacingOccurrences(of: " m NAVD88", with: "")),
                  tokens[3].hasPrefix("Z "),
                  let z = Double(tokens[3].dropFirst(2)),
                  y.isFinite, z.isFinite else { return nil }
            self.y = y; self.z = z
        }
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let evidence = XCTAttachment(screenshot: app.screenshot())
        evidence.name = name
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testPrimaryWalk() throws {
        try exercise(street:false,night:false)
    }

    func testPrimaryStreetWalk() throws {
        try exercise(street:true,night:false)
    }

    func testPrimaryNightWalk() throws {
        try exercise(street:true,night:true)
    }

    func testPrimaryStreamingWalk() throws{
        try streamingWalk(street:false)
    }
    func testPrimaryStreamingStreetWalk() throws{
        try streamingWalk(street:true)
    }
    func testExpandedPrimaryHDRStreamingWalk() throws{
        try streamingWalk(street:false,expanded:true)
    }
    private func streamingWalk(street:Bool,expanded:Bool=false) throws{
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=expanded ? ["--nyc-v15-primary-expanded"]:["--nyc-v15-primary-surface","--nyc-v15-primary-streaming"]
        if street{
            app.launchArguments += ["--nyc-v15-primary-street-paint","--nyc-v15-primary-street-furniture",
                "--nyc-v15-primary-trees","--nyc-v15-primary-lamps","--nyc-v15-primary-night"]
        }
        app.launch()
        let hud=app.staticTexts["v15-primary-walk"]
        XCTAssertTrue(hud.waitForExistence(timeout:30))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in
            hud.label.contains("22.97 m NAVD88") && hud.label.contains("Halo 0,0 · Moves 0")
        },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:120),.completed,hud.label)
        attach(app,name:street ? "streaming-street-start":"streaming-start")
        let start=app.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:0.78))
        let end=app.coordinate(withNormalizedOffset:CGVector(dx:0.22,dy:0.32))
        // This particular neighbor is ownership-qualified in the real
        // audit. Require an actual GPU-completed crossing, not a safe hold.
        start.press(forDuration:0.1,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:24)
        let settled=XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in
            guard let p=Position(hud.label) else{return false}
            return p.z < -1 && hud.label.contains("Halo 0,-1 · Moves 1")
        },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[settled],timeout:45),.completed,hud.label)
        let p=try XCTUnwrap(Position(hud.label))
        let line=hud.label
        XCTAssertTrue(line.contains("Halo 0,-1 · Moves 1"),line)
        XCTAssertLessThan(p.z,-1)
        // Lookahead can legitimately finish the next preparation before
        // the touch ends. One committed move still requires one or more
        // preparations; do not equate prepared count with published count.
        let preparedField=line.components(separatedBy:" · ").first{$0.hasPrefix("Prepared ")}
        let prepared=try XCTUnwrap(Int(preparedField?.dropFirst(9) ?? ""),line)
        XCTAssertGreaterThanOrEqual(prepared,1,line)
        XCTAssertEqual(line.contains("Expanded110"),expanded,line)
        let resident=line.components(separatedBy:" · ").first{$0.hasPrefix("Resident ")}
        let bytes=try XCTUnwrap(Int(resident?.dropFirst(9) ?? ""))
        XCTAssertTrue((1...128*1024*1024).contains(bytes),line)
        if street{
            for prefix in ["Paint ","Street ","Trees ","TreeFaces ","Lamps "]{
                let item=line.components(separatedBy:" · ").first{$0.hasPrefix(prefix)}
                let value=try XCTUnwrap(Int(item?.dropFirst(prefix.count) ?? ""),line)
                XCTAssertGreaterThan(value,0,line)
            }
        }
        let completed=line.components(separatedBy:" · ").first{$0.hasPrefix("Frames ")}
        let frames=try XCTUnwrap(Int(completed?.dropFirst(7) ?? ""),line)
        XCTAssertGreaterThan(frames,0,line)
        let retired=line.components(separatedBy:" · ").first{$0.hasPrefix("Retired ")}
        XCTAssertEqual(Int(retired?.dropFirst(8) ?? ""),3,line)
        XCTAssertTrue(line.contains("IntervalP95 "),line)
        XCTAssertTrue(line.contains("CPU P95 "),line)
        // Attach exact completed-frame telemetry separately from pixels.
        let metrics=XCTAttachment(string:line)
        metrics.name=expanded ? "expanded-HDR-streaming-frame-evidence":(street ? "street-streaming-frame-evidence":"streaming-frame-evidence")
        metrics.lifetime = .keepAlways
        add(metrics)
        print("PRIMARY_STREAM_EVIDENCE "+line)
        attach(app,name:street ? "streaming-street-actual-cross":"streaming-actual-cross")
    }

    private func exercise(street:Bool,night:Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nyc-v15-primary-surface"]
        if street{
            app.launchArguments += ["--nyc-v15-primary-street-paint","--nyc-v15-primary-street-furniture","--nyc-v15-primary-trees","--nyc-v15-primary-lamps"]
            app.launchArguments += [night ? "--nyc-v15-primary-night" : "--nyc-v15-primary-day"]
        }
        let label=night ? "primary-night" : (street ? "primary-day" : "primary-surface")
        func checkLayers(_ text:String){
            let lamp=text.components(separatedBy:" · ").first{$0.hasPrefix("Lamps ")}
            let count=Int(lamp?.dropFirst(6) ?? "") ?? -1
            if night{XCTAssertTrue((1...12).contains(count),text)}
            else{XCTAssertEqual(count,0,text)}
            XCTAssertTrue(text.contains(street ? "Paint 14475" : "Paint 0"),text)
            if street{
                let value=text.components(separatedBy:" · ").first{$0.hasPrefix("Street ")}
                XCTAssertGreaterThan(Int(value?.dropFirst(7) ?? "") ?? 0,0,text)
                let trees=text.components(separatedBy:" · ").first{$0.hasPrefix("Trees ")}
                let faces=text.components(separatedBy:" · ").first{$0.hasPrefix("TreeFaces ")}
                XCTAssertGreaterThan(Int(trees?.dropFirst(6) ?? "") ?? 0,0,text)
                XCTAssertGreaterThan(Int(faces?.dropFirst(10) ?? "") ?? 0,0,text)
            }else{
                XCTAssertTrue(text.contains("Street 0"),text)
                XCTAssertTrue(text.contains("Trees 0 · TreeFaces 0"),text)
            }
        }
        app.launch()
        let hud = app.staticTexts["v15-primary-walk"]
        XCTAssertTrue(hud.waitForExistence(timeout: 30))
        // The label is only published from the Metal completion callback.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            hud.label.contains("22.97 m NAVD88") || hud.label.hasPrefix("FAIL:")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 120), .completed, hud.label)
        let spawn = try XCTUnwrap(Position(hud.label))
        XCTAssertEqual(spawn.y, 22.97, accuracy: 0.02)
        XCTAssertEqual(spawn.z, 50, accuracy: 0.02)
        checkLayers(hud.label)
        attach(app, name: label+"-spawn-GPU-completed")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx:0.22,dy:0.78))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx:0.22,dy:0.32))
        start.press(forDuration:0.1,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:2)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            guard let position = Position(hud.label) else { return false }
            return position.z < 49
        }, object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[moved],timeout:30), .completed, hud.label)
        let walked = try XCTUnwrap(Position(hud.label))
        XCTAssertGreaterThan(spawn.z - walked.z, 1)
        checkLayers(hud.label)
        attach(app, name: label+"-walk-GPU-completed")
        // A released touch must not keep the review moving indefinitely.
        // Allow native walking deceleration, then observe a stable label.
        let stopped = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            guard let position = Position(hud.label) else { return false }
            return abs(position.z - walked.z) < 0.8
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for:[stopped],timeout:15), .completed, hud.label)
        let idle = try XCTUnwrap(Position(hud.label))
        let settle = expectation(description: "GPU-backed idle sample")
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { settle.fulfill() }
        wait(for:[settle],timeout:5)
        let later = try XCTUnwrap(Position(hud.label))
        XCTAssertEqual(later.z, idle.z, accuracy: 0.8, hud.label)
        checkLayers(hud.label)
        attach(app, name: label+"-idle-GPU-completed")
    }
}
