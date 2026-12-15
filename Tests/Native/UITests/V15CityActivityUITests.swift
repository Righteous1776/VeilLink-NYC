import XCTest

final class V15CityActivityUITests:XCTestCase{
    override func setUpWithError()throws{continueAfterFailure=false}
    private func launch(_ id:String,reduced:Bool=false,exhausted:Bool=false,statusFixture:Bool=false)->XCUIApplication{
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-activity-ui-test",id]
        if reduced{app.launchArguments.append("--nyc-v15-activity-ui-reduced")}
        if exhausted{app.launchArguments.append("--nyc-v15-activity-ui-exhausted")}
        if statusFixture{app.launchArguments.append("--nyc-v15-activity-ui-status")}
        app.launch()
        XCTAssertTrue(app.staticTexts["nyc.fixture.state"].waitForExistence(timeout:20))
        return app
    }
    private func state(_ app:XCUIApplication,_ value:String){
        let label=app.staticTexts["nyc.fixture.state"]
        let expectation=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@",value),object:label)
        XCTAssertEqual(XCTWaiter.wait(for:[expectation],timeout:10),.completed,label.label)
    }
    private func tap(_ app:XCUIApplication,_ id:String){
        let button=app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout:10),id)
        // XCTest scrolls the identified child into view before tapping.
        // Whole-app swipes are unreliable in landscape with a nested scroll view.
        // The following exact state assertions prove the action was delivered.
        button.tap()
    }
    private func firstTourID(_ landmark:String="alpha")->String{
        var hash:UInt64=14695981039346656037
        for byte in landmark.utf8{hash=(hash ^ UInt64(byte)) &* 1099511628211}
        return "nyc.v15.play.tour.visit-"+String(hash,radix:16)
    }
    func testTouchPauseRestartCompletionAndRevisit(){
        let id=UUID().uuidString
        var app=launch(id)
        state(app,"route=idle paused=false credits=0 visits=0 records=0 completed=0")
        tap(app,firstTourID())
        state(app,"route=first paused=false credits=0 visits=0 records=0 completed=0")
        tap(app,"nyc.v15.play.suspend")
        state(app,"route=first paused=true credits=0 visits=0 records=0 completed=0")
        tap(app,"nyc.fixture.arrive")
        state(app,"route=first paused=true credits=0 visits=0 records=0 completed=0")
        app.terminate()
        app=launch(id)
        state(app,"route=first paused=true credits=0 visits=0 records=0 completed=0")
        tap(app,"nyc.v15.play.suspend")
        tap(app,"nyc.fixture.arrive")
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        tap(app,firstTourID())
        state(app,"route=revisit paused=false credits=20 visits=1 records=1 completed=1")
        tap(app,"nyc.fixture.arrive")
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        app.terminate()
        app=launch(id)
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        let evidence=XCTAttachment(screenshot:app.screenshot())
        evidence.name="Persisted first completion and unrewarded revisit"
        evidence.lifetime = .keepAlways
        add(evidence)
    }
    func testControllerCommandsPauseResumeAndCancel(){
        let app=launch(UUID().uuidString)
        state(app,"route=idle paused=false credits=0 visits=0 records=0 completed=0")
        tap(app,"nyc.fixture.controller")
        tap(app,"nyc.fixture.a")
        state(app,"route=first paused=false credits=0 visits=0 records=0 completed=0")
        tap(app,"nyc.fixture.x")
        tap(app,"nyc.fixture.y")
        state(app,"route=first paused=true credits=0 visits=0 records=0 completed=0")
        tap(app,"nyc.fixture.a")
        state(app,"route=first paused=false credits=0 visits=0 records=0 completed=0")
        tap(app,"nyc.fixture.x")
        tap(app,"nyc.fixture.x")
        state(app,"route=idle paused=false credits=0 visits=0 records=0 completed=0")
    }
    func testProtectedMapRecoveryRequiresConfirmation(){
        let id=UUID().uuidString
        var app=launch(id)
        state(app,"route=idle paused=false credits=0 visits=0 records=0 completed=0")
        tap(app,firstTourID())
        tap(app,"nyc.fixture.arrive")
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        tap(app,firstTourID("beta"))
        state(app,"route=first paused=false credits=20 visits=1 records=1 completed=1")
        app.terminate()
        app=launch(id,reduced:true)
        state(app,"protected credits=20 visits=1 completed=1")
        // Reopening with the original map must still find the old route.
        app.terminate()
        app=launch(id)
        state(app,"route=first paused=false credits=20 visits=1 records=1 completed=1")
        app.terminate()
        app=launch(id,reduced:true)
        state(app,"protected credits=20 visits=1 completed=1")
        tap(app,"nyc.fixture.controller")
        tap(app,"nyc.fixture.a")
        state(app,"protected credits=20 visits=1 completed=1")
        tap(app,"nyc.fixture.b")
        state(app,"protected credits=20 visits=1 completed=1")
        tap(app,"nyc.fixture.a")
        tap(app,"nyc.fixture.a")
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        app.terminate()
        app=launch(id,reduced:true)
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        let evidence=XCTAttachment(screenshot:app.screenshot())
        evidence.name="Recovered incompatible route with retained first completion"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    private func hp(_ app:XCUIApplication,_ value:Int){
        let label=app.staticTexts["nyc.fixture.hp"]
        let predicate=NSPredicate(format:"label == %@",String(value))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:predicate,object:label)],timeout:10),
            .completed,label.label)
    }
    func testHPActivityRestartTouchAndControllerConfirmation(){
        let id=UUID().uuidString
        var app=launch(id,exhausted:true)
        state(app,"route=first paused=false credits=20 visits=1 records=1 completed=1")
        hp(app,0)
        tap(app,"nyc.v15.play.restart")
        hp(app,0)
        tap(app,"nyc.v15.play.restart.cancel")
        hp(app,0)
        app.terminate()
        app=launch(id,exhausted:true)
        hp(app,0)
        tap(app,"nyc.fixture.controller")
        tap(app,"nyc.fixture.a")
        hp(app,0)
        tap(app,"nyc.fixture.b")
        hp(app,0)
        tap(app,"nyc.fixture.a")
        hp(app,0)
        tap(app,"nyc.fixture.a")
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        hp(app,100)
        app.terminate()
        app=launch(id,exhausted:true)
        state(app,"route=idle paused=false credits=20 visits=1 records=1 completed=1")
        hp(app,100)
        let evidence=XCTAttachment(screenshot:app.screenshot())
        evidence.name="HP restored while city progress and wallet retained"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testQualifiedStatusNoticePauseAndDurableProfile(){
        let id=UUID().uuidString
        var app=launch(id,statusFixture:true)
        let unchanged="route=idle paused=false credits=0 visits=0 records=0 completed=0"
        state(app,unchanged)
        hp(app,100)
        tap(app,"nyc.fixture.status.blocked")
        hp(app,100)
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.pause")
        tap(app,"nyc.fixture.status.blocked")
        hp(app,100)
        tap(app,"nyc.fixture.status.pause")
        tap(app,"nyc.fixture.status.blocked")
        hp(app,100)
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.unknown")
        tap(app,"nyc.fixture.status.blocked")
        hp(app,100)
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.blocked")
        hp(app,95)
        state(app,unchanged)
        let notice=app.descendants(matching:.any)["nyc.v15.play.feedback"]
        XCTAssertTrue(notice.waitForExistence(timeout:10))
        let report=XCTAttachment(screenshot:app.screenshot())
        report.name="Game-only status update on actual CityPlay HUD"
        report.lifetime = .keepAlways
        add(report)
        tap(app,"nyc.fixture.status.blocked")
        hp(app,95)
        tap(app,"nyc.fixture.status.epoch")
        tap(app,"nyc.fixture.status.blocked")
        hp(app,95)
        app.terminate()
        app=launch(id,statusFixture:true)
        hp(app,95)
        state(app,unchanged)
        tap(app,"nyc.fixture.status.blocked")
        hp(app,95)
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.clear")
        tap(app,"nyc.fixture.status.blocked")
        hp(app,90)
        state(app,unchanged)
    }

}
