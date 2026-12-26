import XCTest
import Foundation
import CoreGraphics

// Exercises actual accessibility controls in NativeRC, not direct model calls.
final class NYCV10UITests:XCTestCase {
    private func revealInSettings(_ element: XCUIElement, scroll: XCUIElement) {
        for _ in 0..<12 {
            let viewport = scroll.frame
            let frame = element.exists ? element.frame : .null
            let target = !frame.isEmpty && frame.midY.isFinite ? frame : .null
            let safeViewport = viewport.insetBy(dx: 0, dy: 12)
            if !target.isNull, safeViewport.contains(CGPoint(x: target.midX, y: target.midY)),
               element.isHittable {
                return
            }
            let centerDelta = target.isNull ? viewport.height : target.midY - viewport.midY
            let travel = min(viewport.height * 0.45, max(40, abs(centerDelta)))
            // The settings list keeps a clear trailing gutter so this pan
            // cannot be intercepted by a Slider, Toggle or segmented picker.
            let anchor = scroll.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            let start = anchor.withOffset(CGVector(dx: -8, dy: centerDelta >= 0 ? travel / 2 : -travel / 2))
            let end = anchor.withOffset(CGVector(dx: -8, dy: centerDelta >= 0 ? -travel / 2 : travel / 2))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(element.exists && element.isHittable && scroll.frame.intersects(element.frame),
                      "Settings item did not enter the viewport: " + element.debugDescription)
    }

    func testV14SettingsLanguageAndAudioControls(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-simulation-candidate"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let phase=app.staticTexts["nyc.runtime.phase"]
        expectation(for:NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME"),evaluatedWith:phase)
        waitForExpectations(timeout:100)
        let fps=app.staticTexts["nyc.hud.fps"]
        XCTAssertTrue(fps.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertFalse(app.staticTexts["NY"].exists)
        XCTAssertFalse(app.staticTexts["NEW YORK"].exists)
        XCTAssertLessThan(fps.frame.midX,app.frame.midX)
        XCTAssertLessThan(fps.frame.midY,app.frame.midY)
        let settings=app.buttons["nyc.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout:10))
        XCTAssertGreaterThan(settings.frame.midX,app.frame.midX)
        XCTAssertLessThan(settings.frame.midY,app.frame.midY)
        XCTAssertTrue(settings.isHittable,app.debugDescription);settings.tap()
        let title=app.staticTexts["nyc.settings.title"]
        XCTAssertTrue(title.waitForExistence(timeout:10),app.debugDescription)
        let scroll=app.scrollViews["nyc.settings.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout:8),app.debugDescription)
        let chinese=app.buttons["nyc.settings.language.simplifiedChinese"],english=app.buttons["nyc.settings.language.english"]
        XCTAssertTrue(chinese.waitForExistence(timeout:8) && chinese.isHittable,app.debugDescription)
        XCTAssertGreaterThanOrEqual(chinese.frame.height,44)
        XCTAssertGreaterThanOrEqual(english.frame.height,44)
        XCTAssertGreaterThanOrEqual(chinese.frame.width,44)
        XCTAssertGreaterThanOrEqual(english.frame.width,44)
        XCTAssertFalse(chinese.frame.intersects(english.frame))
        XCTAssertFalse(chinese.frame.intersects(app.buttons["nyc.settings.close"].frame))
        XCTAssertFalse(english.frame.intersects(app.buttons["nyc.settings.close"].frame))
        chinese.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@","设置"),object:title)],timeout:8),.completed,app.debugDescription)
        // Verify real persistent language/audio controls, not a mock screen.
        let music=app.switches["nyc.settings.music"]
        revealInSettings(music, scroll:scroll)
        let initial=music.value as? String
        XCTAssertNotNil(initial);music.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in (music.value as? String) != initial},object:nil)],timeout:8),.completed)
        music.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in (music.value as? String) == initial},object:nil)],timeout:8),.completed)
        let effects=app.sliders["nyc.settings.effectsVolume"],volume=app.sliders["nyc.settings.musicVolume"]
        revealInSettings(effects, scroll:scroll)
        revealInSettings(volume, scroll:scroll)
        guard let originalVolume=volume.value as? String,
              let percent=Int(originalVolume.compactMap { $0.wholeNumberValue }.map { String($0) }.joined()),
              (0...100).contains(percent) else{
            XCTFail("Missing numeric music volume")
            return
        }
        volume.adjust(toNormalizedSliderPosition:percent<50 ? 0.75:0.25)
        XCTAssertNotEqual(volume.value as? String,originalVolume)
        volume.adjust(toNormalizedSliderPosition:Double(percent)/100)
        XCTAssertTrue(english.exists && english.isHittable,app.debugDescription)
        XCTAssertTrue(app.descendants(matching:.any)["nyc.settings.paint"].exists)
        english.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","NYC SETTINGS"),object:title)],timeout:8),.completed)
        let close=app.buttons["nyc.settings.close"]
        XCTAssertTrue(close.isHittable);close.tap()
        XCTAssertTrue(settings.waitForExistence(timeout:8))
        settings.tap()
        XCTAssertTrue(title.waitForExistence(timeout:8),app.debugDescription)
        XCTAssertEqual(title.label,"NYC SETTINGS")
        XCTAssertTrue(chinese.isHittable && english.isHittable,app.debugDescription)
        chinese.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@","设置"),object:title)],timeout:8),.completed)
        english.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","NYC SETTINGS"),object:title)],timeout:8),.completed)
        close.tap()
    }

    func testV14WeatherSelectionReachesRenderedFrame(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-simulation-candidate"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let phase=app.staticTexts["nyc.runtime.phase"]
        expectation(for:NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME"),evaluatedWith:phase)
        waitForExpectations(timeout:100)
        let menu=app.buttons["nyc.time"]
        XCTAssertTrue(menu.waitForExistence(timeout:10))
        // Exercise an actual in-game panel, including explicit cancellation.
        menu.tap()
        let close=app.buttons["nyc.environment.close"]
        XCTAssertTrue(close.waitForExistence(timeout:10),app.debugDescription)
        close.tap()
        XCTAssertTrue(menu.waitForExistence(timeout:10))
        func select(_ raw:String,_ label:String){
            menu.tap()
            let choice=app.buttons["nyc.weather."+raw]
            XCTAssertTrue(choice.waitForExistence(timeout:10),app.debugDescription)
            XCTAssertTrue(choice.isHittable)
            choice.tap()
            XCTAssertTrue(menu.waitForExistence(timeout:10))
            let applied=NSPredicate{_,_ in
                guard let value=menu.value as? String else{return false}
                return value.contains(label+" · Applied: "+raw)
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:applied,object:nil)],timeout:30),.completed,"Weather not GPU-completed: "+String(describing:menu.value))
        }
        select("rain","Rain")
        select("fog","Fog")
        select("overcast","Overcast")
        select("clear","Clear")
    }

    func testCandidatePhotoAndExplorerAtlas(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-simulation-candidate"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let phase=app.staticTexts["nyc.runtime.phase"]
        let running=NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME")
        expectation(for:running,evaluatedWith:phase);waitForExpectations(timeout:100)
        app.buttons["nyc.map.open"].tap()
        XCTAssertTrue(app.buttons["nyc.map.landmarks"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["nyc.map.profile"].exists)
        XCTAssertTrue(app.staticTexts["nyc.profile.summary"].exists)
        app.buttons["nyc.map.close"].tap()
        let settings=app.buttons["nyc.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout:8));settings.tap()
        let photo=app.buttons["nyc.settings.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout:8));XCTAssertTrue(photo.isHittable);photo.tap()
        let shutter=app.buttons["nyc.photo.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout:10))
        let enabled=NSPredicate{_,_ in shutter.isHittable && shutter.isEnabled}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:enabled,object:nil)],timeout:60),.completed)
        let count=app.staticTexts["nyc.photo.count"]
        let old=count.label
        shutter.tap()
        let status=app.staticTexts["nyc.photo.status"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@","PNG saved"),object:status)],timeout:60),.completed,"Photo status: "+status.label)
        let changed=NSPredicate{_,_ in count.label != old}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:changed,object:nil)],timeout:10),.completed)
        XCTAssertTrue(app.buttons["nyc.photo.export"].exists)
        let savedCount=count.label
        app.buttons["nyc.photo.exit"].tap()
        app.terminate();app.launch()
        expectation(for:running,evaluatedWith:phase);waitForExpectations(timeout:100)
        settings.tap();XCTAssertTrue(photo.waitForExistence(timeout:8));photo.tap()
        XCTAssertTrue(count.waitForExistence(timeout:10));XCTAssertEqual(count.label,savedCount)
        XCTAssertTrue(app.buttons["nyc.photo.export"].exists)
        app.buttons["nyc.photo.exit"].tap()
    }
    private func selectWalkingFromBaseVehicleWheel(in app: XCUIApplication) {
        let wheel = app.buttons["nyc.control.vehicleWheel"]
        let ready = NSPredicate { _, _ in wheel.exists && wheel.isEnabled && wheel.isHittable }
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 25) == .completed else {
            XCTFail("Vehicle wheel never became ready: " + app.debugDescription)
            return
        }
        // These launches do not opt into the authored road fleet. The base
        // six-sector wheel places walking at six o'clock. Start above center
        // to keep the downward slide on-screen by the bottom edge of the HUD.
        let start = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = start.withOffset(CGVector(dx: 0, dy: 28))
        start.press(forDuration: 0.5, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        let pedestrian = app.staticTexts["nyc.interior.room"]
        let walking = NSPredicate { _, _ in pedestrian.exists && pedestrian.label == "PEDESTRIAN" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: walking, object: nil)], timeout: 30),
                       .completed, "Walking clearance required: " + app.debugDescription)
    }

    func testV14AllAuthoredInteriorGPU(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-simulation-candidate","--nyc-v14-interior-gpu-probe"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let phase=app.staticTexts["nyc.runtime.phase"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME"),object:phase)],timeout:120),.completed)
        selectWalkingFromBaseVehicleWheel(in:app)
        let interact=app.buttons["nyc.interior.interact"]
        XCTAssertTrue(interact.waitForExistence(timeout:10))
        interact.tap()
        let evidence=app.staticTexts["nyc.qa.interiorGPU"]
        XCTAssertTrue(evidence.waitForExistence(timeout:30))
        let next=app.buttons["nyc.qa.interiorDoor"]
        // Compute exact source triangle totals from scene assembly, not
        // fallback room mesh counts. All five require completed GPU receipts.
        // The V15 authored first-aid fixture contributes exactly 10,570
        // source triangles. The cafe espresso machine contributes 12,656.
        let expected=[14812+10570,17484,5118+12656,9108,7512]
        for (room,triangles) in expected.enumerated(){
            let receipt=NSPredicate{_,_ in
                evidence.exists && evidence.label.hasPrefix("room=\(room) source=\(triangles) frame=")
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:receipt,object:nil)],timeout:100),.completed,"Source GPU room \(room) expected \(triangles); last: "+evidence.label)
            // The previous app-level XCUI capture was rotated/cropped with
            // a large black area despite a valid GPU receipt. Preserve both
            // capture paths for independent review; do not crop out defects.
            let capture=XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            capture.name="V14 full screen room \(room) — \(triangles) source triangles"
            capture.lifetime = .keepAlways;add(capture)
            let appCapture=XCTAttachment(screenshot:app.screenshot())
            appCapture.name="V14 app capture room \(room)"
            appCapture.lifetime = .keepAlways;add(appCapture)
            if room<4{XCTAssertTrue(next.isHittable);next.tap()}
        }
    }
    func testCandidatePavilionEntryAndReturn(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-simulation-candidate","--nyc-v12-test-lifecycle"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let evidence=app.staticTexts["nyc.qa.lifecycle"]
        func fields()->[String:String]{
            guard evidence.exists else{return [:]}
            return Dictionary(uniqueKeysWithValues:evidence.label.split(separator:" ").compactMap{part -> (String,String)? in
                let pair=part.split(separator:"=",maxSplits:1)
                return pair.count==2 ? (String(pair[0]),String(pair[1])):nil
            })
        }
        func keepCheckpoint(_ name:String,_ value:[String:String]){
            do{
                let data=try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys])
                let attachment=XCTAttachment(data:data,uniformTypeIdentifier:"public.json")
                attachment.name=name
                attachment.lifetime = .keepAlways
                add(attachment)
            }catch{
                XCTFail("Cannot encode checkpoint witness "+name+": "+error.localizedDescription)
            }
        }
        func requireCheckpoint(room:String,after previousSession:String?=nil,restored:Bool=false,view:String?=nil){
            let predicate=NSPredicate{_,_ in
                let value=fields()
                guard let session=value["session"],!session.isEmpty,
                      let epoch=value["epoch"].flatMap(UInt64.init),
                      let frame=value["checkpointFrame"].flatMap(UInt64.init),frame>0 else{return false}
                return value["proof"]=="1" && value["checkpoint"]=="1" && value["checkpointRoom"]==room &&
                    value["proofEpoch"].flatMap(UInt64.init)==epoch &&
                    (previousSession.map{session != $0} ?? true) &&
                    (!restored || value["restored"]=="1") &&
                    (view.map{value["checkpointView"]==$0} ?? true) &&
                    value["checkpointX"].flatMap(Double.init)?.isFinite==true &&
                    value["checkpointZ"].flatMap(Double.init)?.isFinite==true &&
                    value["checkpointHeading"].flatMap(Double.init)?.isFinite==true
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:predicate,object:nil)],timeout:100),.completed,"Readback-qualified domain "+room+"; last evidence: "+(evidence.exists ? evidence.label:"absent"))
        }
        let phase=app.staticTexts["nyc.runtime.phase"]
        let running=NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME")
        expectation(for:running,evaluatedWith:phase);waitForExpectations(timeout:100)
        selectWalkingFromBaseVehicleWheel(in:app)
        let room=app.staticTexts["nyc.interior.room"]
        let interact=app.buttons["nyc.interior.interact"]
        XCTAssertTrue(interact.waitForExistence(timeout:8))
        // Allow native walking readiness to appear after the mode commit.
        let outdoor=NSPredicate{_,_ in
            // Mode selection can publish before SwiftUI lays out the button.
            // Do not query hittability for a transient zero/invalid frame.
            guard room.exists,room.label=="PEDESTRIAN",interact.exists else{return false}
            let frame=interact.frame,window=app.windows.firstMatch.frame
            guard !frame.isEmpty,!frame.isNull,frame.midX.isFinite,frame.midY.isFinite,
                  window.contains(CGPoint(x:frame.midX,y:frame.midY)) else{return false}
            return interact.isHittable
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:outdoor,object:nil)],timeout:25),.completed,app.debugDescription)
        // Exercise the actual touch camera, and require the same mode in
        // each readback-qualified checkpoint across the scene handoff.
        let camera=app.buttons["nyc.camera"]
        XCTAssertTrue(camera.waitForExistence(timeout:10))
        if camera.value as? String != "1P"{camera.tap()}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in
            camera.value as? String=="1P"
        },object:nil)],timeout:12),.completed)
        requireCheckpoint(room:"outdoor",view:"1P")
        let exterior=fields()
        keepCheckpoint("Pavilion 1 exterior readback",exterior)
        func requireAnchor(_ value:[String:String],_ label:String){
            guard let x=exterior["checkpointX"].flatMap(Double.init),
                  let z=exterior["checkpointZ"].flatMap(Double.init),
                  let actualX=value["checkpointX"].flatMap(Double.init),
                  let actualZ=value["checkpointZ"].flatMap(Double.init),
                  let heading=exterior["checkpointHeading"].flatMap(Double.init),
                  let actualHeading=value["checkpointHeading"].flatMap(Double.init)
            else{XCTFail("Missing real checkpoint coordinates: "+label);return}
            XCTAssertLessThanOrEqual(hypot(actualX-x,actualZ-z),0.10,label+" outdoor anchor")
            let delta=atan2(sin(actualHeading-heading),cos(actualHeading-heading))
            XCTAssertLessThanOrEqual(abs(delta),0.10,label+" camera/body heading")
            XCTAssertEqual(value["checkpointView"],"1P",label+" perspective")
        }
        interact.tap()
        let indoor=NSPredicate{_,_ in room.exists && room.label=="CITY PAVILION" && interact.label=="Return outdoors"}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:indoor,object:nil)],timeout:12),.completed,"Actual indoor GPU receipt did not publish")
        let wheel=app.buttons["nyc.control.vehicleWheel"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in
            !wheel.exists
        },object:nil)],timeout:8),.completed,"The vehicle wheel must be unavailable indoors")
        XCTAssertTrue(app.staticTexts["nyc.interior.progress"].exists)
        let pavilionMap=app.descendants(matching:.any)["nyc.interior.map"]
        XCTAssertTrue(pavilionMap.exists)
        // Wait for an actual indoor disk readback, not a previous outdoor save.
        requireCheckpoint(room:"0",view:"1P")
        let entered=fields()
        keepCheckpoint("Pavilion 2 interior readback",entered)
        requireAnchor(entered,"Entered pavilion")
        guard let previousSession=entered["session"] else{XCTFail("Missing indoor owner identity");return}
        let settings=app.buttons["nyc.settings"]
        XCTAssertTrue(settings.isHittable);settings.tap()
        let resume=app.buttons["nyc.settings.resumeObserver"]
        let settingsScroll=app.scrollViews["nyc.settings.scroll"]
        XCTAssertTrue(settingsScroll.waitForExistence(timeout:8))
        revealInSettings(resume, scroll:settingsScroll)
        XCTAssertTrue(resume.isEnabled);resume.tap()
        // The old owner must retire; the new owner must restore native motion
        // and the indoor state, then produce a new qualified GPU+disk receipt.
        requireCheckpoint(room:"0",after:previousSession,restored:true,view:"1P")
        let restored=fields()
        keepCheckpoint("Pavilion 3 new owner interior readback",restored)
        requireAnchor(restored,"Restored pavilion")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:indoor,object:nil)],timeout:20),.completed,"Restored indoor GPU receipt did not publish")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in
            !wheel.exists
        },object:nil)],timeout:8),.completed,"The restored interior must keep the vehicle wheel unavailable")
        interact.tap()
        let returned=NSPredicate{_,_ in room.exists && room.label=="PEDESTRIAN" && interact.label=="Enter city pavilion"}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:returned,object:nil)],timeout:12),.completed,"Return clearance or exterior receipt failed")
        let wheelReady=NSPredicate{_,_ in wheel.exists && wheel.isEnabled && wheel.isHittable}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:wheelReady,object:nil)],timeout:12),
                       .completed,"The exterior must restore the actual vehicle wheel")
        XCTAssertFalse(pavilionMap.exists)
        XCTAssertTrue(app.buttons["nyc.map.minimap"].exists)
        requireCheckpoint(room:"outdoor",view:"1P")
        let returnedCheckpoint=fields()
        keepCheckpoint("Pavilion 4 returned exterior readback",returnedCheckpoint)
        requireAnchor(returnedCheckpoint,"Returned outdoors")
        XCTAssertEqual(camera.value as? String,"1P")
    }
    func testHUDMapRoundTripAndModeRequest(){
        exerciseHUD(candidate:false)
    }
    func testCandidateHUDMapRoundTripAndModeRequest(){
        exerciseHUD(candidate:true)
    }
    private func exerciseHUD(candidate:Bool){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview"]+(candidate ? ["--nyc-v12-simulation-candidate"]:["--nyc-v12-legacy-runtime"])
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let phase=app.staticTexts["nyc.runtime.phase"]
        let running=NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME")
        expectation(for:running,evaluatedWith:phase)
        waitForExpectations(timeout:100)
        XCTAssertEqual(app.staticTexts["nyc.runtime.selection"].label,candidate ? "V14 CANDIDATE":"LEGACY")
        let modes=["orbit","sedan","walk","bicycle","motorcycle","helicopter"]
        for mode in modes{
            XCTAssertTrue(app.buttons["nyc.mode."+mode].exists,"Missing mode "+mode)
        }
        let map=app.buttons["nyc.map.open"]
        XCTAssertTrue(map.isHittable)
        map.tap()
        let close=app.buttons["nyc.map.close"]
        XCTAssertTrue(close.waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["nyc.map.title"].exists)
        app.buttons["nyc.map.zoomIn"].tap()
        app.buttons["nyc.map.zoomOut"].tap()
        app.buttons["nyc.map.center"].tap()
        app.buttons["nyc.map.clear"].tap()
        close.tap()
        XCTAssertTrue(map.waitForExistence(timeout:8))
        XCTAssertTrue(map.isHittable)
        let orbit=app.buttons["nyc.mode.orbit"]
        XCTAssertEqual(orbit.value as? String,"Selected")
        let status=app.staticTexts["nyc.mobility.message"]
        var accepted=[String](),rejected=[String]()
        for mode in modes.dropFirst(){
            let button=app.buttons["nyc.mode."+mode]
            XCTAssertTrue(button.isHittable)
            button.tap()
            let resolved=NSPredicate{_,_ in
                let value=button.value as? String ?? ""
                return value=="Selected" || value.hasPrefix("Rejected: ")
            }
            let result=XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:resolved,object:nil)],timeout:25)
            XCTAssertEqual(result,.completed,"Unresolved request: "+mode+" value="+(button.value as? String ?? "nil")+" status="+(status.exists ? status.label:"absent")+" phase="+phase.label)
            if button.value as? String == "Selected" {
                accepted.append(mode)
                let camera=app.buttons["nyc.camera"]
                XCTAssertTrue(camera.isHittable)
                camera.tap()
                XCTAssertEqual(camera.value as? String,"1P")
                camera.tap()
                XCTAssertEqual(camera.value as? String,"3P")
            } else {
                let value=button.value as? String ?? ""
                XCTAssertTrue(value.hasPrefix("Rejected: "))
                rejected.append(mode+": "+value)
                XCTAssertEqual(orbit.value as? String,"Selected")
            }
            orbit.tap()
            let returned=NSPredicate{_,_ in orbit.value as? String == "Selected" && !status.exists}
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:returned,object:nil)],timeout:10),.completed,"Return to orbit")
        }
        let outcomes=XCTAttachment(string:"Accepted: "+accepted.joined(separator:", ")+"; Rejected: "+rejected.joined(separator:", "))
        outcomes.name="Actual spawn outcomes; rejected does not prove travel";outcomes.lifetime = .keepAlways;add(outcomes)
        let evidence=XCTAttachment(screenshot:app.screenshot());evidence.name=(candidate ? "V13 candidate":"V10 legacy")+" HUD map and mode round trip";evidence.lifetime = .keepAlways;add(evidence)
    }
    func testRuntimeOptInColdLaunchAndRollback(){
        continueAfterFailure=false
        let app=XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        let selection=app.staticTexts["nyc.runtime.selection"]
        let settings=app.buttons["nyc.settings"]
        func ready(_ expected:String){
            XCTAssertTrue(selection.waitForExistence(timeout:100))
            XCTAssertEqual(selection.label,expected)
            let phase=app.staticTexts["nyc.runtime.phase"]
            let predicate=NSPredicate(format:"label == %@ OR label == %@","RUNNING","FIRSTFRAME")
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:predicate,object:phase)],timeout:100),.completed)
        }
        func preference(_ candidate:Bool){
            XCTAssertTrue(settings.waitForExistence(timeout:8));XCTAssertTrue(settings.isHittable,"Settings must be a visible real control");settings.tap()
            let desired=app.buttons[candidate ? "Use V14 candidate on next launch":"Use legacy on next launch"]
            let opposite=app.buttons[candidate ? "Use legacy on next launch":"Use V14 candidate on next launch"]
            if desired.waitForExistence(timeout:5){XCTAssertTrue(desired.isHittable);desired.tap()}
            else{XCTAssertTrue(opposite.exists);app.buttons["nyc.settings.close"].tap()}
            XCTAssertTrue(settings.waitForExistence(timeout:8))
        }
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-legacy-runtime"]
        app.launch();ready("LEGACY")
        preference(true)
        XCTAssertEqual(selection.label,"LEGACY","Preference must not replace a live owner")
        app.terminate()
        app.launchArguments=["--nyc-v8-native-preview"]
        app.launch();ready("V14 CANDIDATE")
        preference(false)
        XCTAssertEqual(selection.label,"V14 CANDIDATE","Rollback must wait for process relaunch")
        app.terminate();app.launch();ready("LEGACY")
        let evidence=XCTAttachment(screenshot:app.screenshot())
        evidence.name="Explicit candidate opt-in and cold-launch legacy rollback";evidence.lifetime = .keepAlways;add(evidence)
    }
    func testCandidateMapBackgroundAndCheckpointRestart(){
        continueAfterFailure=false
        let app=XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-simulation-candidate","--nyc-v12-test-lifecycle"]
        app.launch()
        let evidence=app.staticTexts["nyc.qa.lifecycle"]
        XCTAssertTrue(evidence.waitForExistence(timeout:100))
        func fields()->[String:String]{
            Dictionary(uniqueKeysWithValues:evidence.label.split(separator:" ").compactMap{part -> (String,String)? in
                let pieces=part.split(separator:"=",maxSplits:1)
                return pieces.count==2 ? (String(pieces[0]),String(pieces[1])):nil
            })
        }
        func wait(_ condition:@escaping([String:String])->Bool,_ label:String){
            let predicate=NSPredicate{_,_ in evidence.exists && condition(fields())}
            let result=XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:predicate,object:nil)],timeout:100)
            XCTAssertEqual(result,.completed,label+"; last evidence: "+evidence.label)
        }
        func qualified(_ value:[String:String])->Bool{
            guard let epoch=value["epoch"].flatMap(UInt64.init),
                  let frame=value["checkpointFrame"].flatMap(UInt64.init),frame>0 else{return false}
            return value["proof"]=="1" && value["checkpoint"]=="1" && value["proofEpoch"].flatMap(UInt64.init)==epoch
        }
        func startupGPU(_ value:[String:String])->Bool{
            guard let ms=value["startupGPUMS"].flatMap(Double.init),ms.isFinite,ms>=0,
                  let epoch=value["startupGPUEpoch"].flatMap(UInt64.init),
                  let frame=value["startupGPUFrame"].flatMap(UInt64.init),frame>0 else{return false}
            return value["epoch"].flatMap(UInt64.init)==epoch
        }
        func keep(_ name:String){
            let attachment=XCTAttachment(string:evidence.label)
            attachment.name=name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        wait({qualified($0) && startupGPU($0)},"Fresh process qualified GPU completion and V3 checkpoint")
        let before=fields()
        keep("Lifecycle 1 fresh process GPU completion")
        app.buttons["nyc.map.open"].tap()
        let close=app.buttons["nyc.map.close"]
        XCTAssertTrue(close.waitForExistence(timeout:8));close.tap()
        wait({qualified($0) && $0["session"]==before["session"] && $0["epoch"] != before["epoch"]},
             "Map resume current-epoch proof and persisted checkpoint")
        let afterMap=fields()
        keep("Lifecycle 2 map resume")
        XCUIDevice.shared.press(.home)
        let background=NSPredicate{_,_ in
            app.state == .runningBackground || app.state == .runningBackgroundSuspended
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:background,object:nil)],timeout:8),.completed)
        app.activate()
        wait({qualified($0) && $0["session"]==afterMap["session"] && $0["epoch"] != afterMap["epoch"]},
             "Foreground current-epoch proof")
        let afterBackground=fields()
        keep("Lifecycle 3 warm foreground resume")
        let settings=app.buttons["nyc.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout:8));XCTAssertTrue(settings.isHittable);settings.tap()
        let scroll=app.scrollViews["nyc.settings.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout:8))
        let restore=app.buttons["nyc.settings.resumeObserver"]
        revealInSettings(restore,scroll:scroll)
        XCTAssertTrue(restore.isEnabled);restore.tap()
        wait({qualified($0) && startupGPU($0) && $0["session"] != afterBackground["session"] && $0["restored"]=="1"},
             "New owner V3 native restore and qualified GPU completion")
        keep("Lifecycle 4 new owner GPU completion and restore")
    }
    // Real candidate simulation, actual offline world, no new render admission.
    // This does not hold physical GPU commands or simulate a hardware hang.
    func testCandidateSimulationDuringRenderAdmissionHold(){
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v8-native-preview","--nyc-v12-simulation-candidate","--nyc-v12-test-render-admission-hold"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let probe=app.staticTexts["nyc.architecture.probe"]
        XCTAssertTrue(probe.waitForExistence(timeout:100))
        expectation(for:NSPredicate(format:"label BEGINSWITH %@","hold tick="),evaluatedWith:probe)
        waitForExpectations(timeout:100)
        func sample()->(UInt64,UInt64)?{
            let parts=probe.label.split(separator:" ")
            guard parts.count==3,parts[0]=="hold",parts[1].hasPrefix("tick="),parts[2].hasPrefix("frames="),
                  let tick=UInt64(parts[1].dropFirst(5)),let frames=UInt64(parts[2].dropFirst(7)) else{return nil}
            return (tick,frames)
        }
        // Allow commands admitted before the hold to finish normally.
        Thread.sleep(forTimeInterval:1)
        guard let before=sample() else{XCTFail("Missing first hold sample");return}
        Thread.sleep(forTimeInterval:1.5)
        guard let after=sample() else{XCTFail("Missing second hold sample");return}
        XCTAssertGreaterThan(after.0,before.0,"Candidate world tick must advance with no new render admissions")
        XCTAssertEqual(after.1,before.1,"No additional qualifying render completions during measured window")
        let attachment=XCTAttachment(string:"same session hold tick \(before.0)->\(after.0), GPU completed frame count \(before.1)->\(after.1)")
        attachment.name="Actual independent simulation evidence";attachment.lifetime = .keepAlways;add(attachment)
        expectation(for:NSPredicate(format:"label BEGINSWITH %@","resumed tick="),evaluatedWith:probe)
        waitForExpectations(timeout:20)
        let evidence=XCTAttachment(screenshot:app.screenshot());evidence.name="Candidate after admission hold";evidence.lifetime = .keepAlways;add(evidence)
    }
}
