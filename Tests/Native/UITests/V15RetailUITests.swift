import XCTest

final class V15RetailUITests:XCTestCase{
    private func launch(_ id:String)->XCUIApplication{
        let app=XCUIApplication()
        app.launchArguments=["--nyc-v15-retail-ui-test",id]
        app.launch()
        XCTAssertTrue(app.staticTexts["nyc.retail.fixture.state"].waitForExistence(timeout:20))
        return app
    }
    private func state(_ app:XCUIApplication,credits:Int=20,hp:Int=50,owned:Int=0,spent:Int=0,
                       receipts:Int=0,cart:Int=0,review:Bool=false){
        let label=app.staticTexts["nyc.retail.fixture.state"]
        let value="credits=\(credits) hp=\(hp) owned=\(owned) spent=\(spent) receipts=\(receipts) cart=\(cart) review=\(review)"
        let match=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@",value),object:label)
        XCTAssertEqual(XCTWaiter.wait(for:[match],timeout:12),.completed,label.label)
    }
    private func tap(_ app:XCUIApplication,_ id:String){
        let button=app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout:12),id)
        button.tap()
    }
    private func station(_ app:XCUIApplication,_ name:String){tap(app,"nyc.retail.fixture."+name)}
    private func attach(_ app:XCUIApplication,_ name:String){
        let screenshot=XCTAttachment(screenshot:app.screenshot())
        screenshot.name=name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    override func setUpWithError()throws{continueAfterFailure=false}
    func testTouchPurchaseReturnAndPersistentJournal(){
        let id=UUID().uuidString
        var app=launch(id)
        state(app)
        station(app,"drinks")
        tap(app,"nyc.v15.retail.add.water")
        tap(app,"nyc.v15.retail.add.water")
        state(app,cart:2)
        station(app,"bakery")
        tap(app,"nyc.v15.retail.add.bread")
        state(app,cart:3)
        station(app,"counter")
        tap(app,"nyc.v15.retail.checkout")
        state(app,cart:3,review:true)
        attach(app,"Exact unpaid game-credit review")
        tap(app,"nyc.v15.retail.review.cancel")
        state(app,cart:3)
        tap(app,"nyc.v15.retail.checkout")
        state(app,cart:3,review:true)
        tap(app,"nyc.v15.retail.review.confirm")
        state(app,credits:11,owned:3,spent:9,receipts:1)
        tap(app,"nyc.v15.retail.refund")
        state(app,credits:11,owned:3,spent:9,receipts:1,review:true)
        tap(app,"nyc.v15.retail.review.cancel")
        state(app,credits:11,owned:3,spent:9,receipts:1)
        tap(app,"nyc.v15.retail.refund")
        tap(app,"nyc.v15.retail.review.confirm")
        state(app,receipts:1)
        app.terminate()
        app=launch(id)
        state(app,receipts:1)
        station(app,"wallet")
        tap(app,"nyc.v15.journal.receipt.1")
        attach(app,"Persisted returned receipt in read-only city journal")
        tap(app,"nyc.v15.journal.close")
        state(app,receipts:1)
    }
    func testControllerReviewAndGameSupplyUse(){
        let id=UUID().uuidString
        var app=launch(id)
        state(app)
        station(app,"pad")
        station(app,"drinks")
        station(app,"a")
        state(app,cart:1)
        station(app,"counter")
        station(app,"down")
        station(app,"a")
        state(app,cart:1,review:true)
        station(app,"b")
        state(app,cart:1)
        station(app,"a")
        state(app,cart:1,review:true)
        station(app,"a")
        state(app,credits:18,owned:1,spent:2,receipts:1)
        station(app,"pad")
        tap(app,"nyc.v15.retail.use.water")
        state(app,credits:18,owned:1,spent:2,receipts:1,review:true)
        tap(app,"nyc.v15.retail.review.confirm")
        state(app,credits:18,hp:60,owned:0,spent:2,receipts:1)
        XCTAssertFalse(app.buttons["nyc.v15.retail.refund"].exists)
        app.terminate()
        app=launch(id)
        state(app,credits:18,hp:60,owned:0,spent:2,receipts:1)
        station(app,"wallet")
        station(app,"pad")
        station(app,"a")
        attach(app,"Controller-selected saved purchase detail")
        station(app,"b")
        state(app,credits:18,hp:60,owned:0,spent:2,receipts:1)
    }
    func testUnpaidReviewInvalidatedByStoreAndEpoch(){
        let app=launch(UUID().uuidString)
        state(app)
        station(app,"drinks")
        tap(app,"nyc.v15.retail.add.water")
        station(app,"counter")
        tap(app,"nyc.v15.retail.checkout")
        state(app,cart:1,review:true)
        station(app,"store")
        state(app)
        XCTAssertFalse(app.buttons["nyc.v15.retail.review.confirm"].exists)
        station(app,"drinks")
        tap(app,"nyc.v15.retail.add.water")
        station(app,"counter")
        tap(app,"nyc.v15.retail.checkout")
        state(app,cart:1,review:true)
        station(app,"epoch")
        state(app)
        XCTAssertFalse(app.buttons["nyc.v15.retail.review.confirm"].exists)
        attach(app,"Invalidated review leaves paid ledger unchanged")
    }
}
