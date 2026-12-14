import XCTest

final class V15CityActivityUITests:XCTestCase{
    private func launch(_ id:String)->XCUIApplication{
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-activity-ui-test",id]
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
        for _ in 0..<5{
            if button.isHittable{break}
            app.swipeUp()
        }
        XCTAssertTrue(button.isHittable,id)
        button.tap()
    }
    private func firstTourID()->String{
        var hash:UInt64=14695981039346656037
        for byte in "alpha".utf8{hash=(hash ^ UInt64(byte)) &* 1099511628211}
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
}
