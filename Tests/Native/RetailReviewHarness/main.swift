import Foundation

func check(_ condition:@autoclosure ()->Bool,_ label:String){precondition(condition(),label)}
func expect(_ expected:V15RetailError,_ body:()throws->Void){
    do{try body();fatalError("expected failure \(expected)")}
    catch let error as V15RetailError{check(error==expected,"unexpected retail error \(error)")}
    catch{fatalError("unexpected error \(error)")}
}
let catalogue=try V15RetailCatalog.standard()
let a=V15RetailStockContext(outlet:"market-10-0",period:1)
let b=V15RetailStockContext(outlet:"market-15-2",period:1)
let nextPeriod=V15RetailStockContext(outlet:a.outlet,period:2)
let drinks=V15RetailLayout.position(.shelf(.drinks))!
let bakery=V15RetailLayout.position(.shelf(.bakery))!
func sample(_ frame:UInt64,_ position:V15RetailPoint,context:V15RetailStockContext=a,
            epoch:UInt64=1,room:Int=2,layout:Int?=15,ready:Bool=true)->V15RetailObservation{
    .init(epoch:epoch,frame:frame,room:room,layout:layout,x:position.x,z:position.z,
          sourceReady:ready,time:Double(frame),context:context)
}
func open(_ session:inout V15RetailSession,_ observation:V15RetailObservation){
    session.observe(observation)
    check(session.open(now:observation.time,eligible:true),"physical station admitted")
}
func prepare(_ action:V15RetailInteraction,_ session:V15RetailSession,_ account:V15RetailAccount,
             revision:UInt64=4,id:UInt64=1,balance:Int=20,hp:Int=50,eligible:Bool=true)throws->V15RetailReview{
    try V15RetailReview.prepare(action:action,session:session,profileRevision:revision,
        confirmationID:id,account:account,catalog:catalogue,credits:balance,hp:hp,eligible:eligible)
}
var account=V15RetailAccount.fresh(catalog:catalogue)
var session=V15RetailSession()
let original=account
open(&session,sample(1,drinks))
expect(.unavailable){_=try prepare(.checkout,session,account)}
try session.add("water",catalog:catalogue,account:account,eligible:true)
try session.add("water",catalog:catalogue,account:account,eligible:true)
session.close()
open(&session,sample(2,bakery))
try session.add("bread",catalog:catalogue,account:account,eligible:true)
session.close()
open(&session,sample(3,V15RetailLayout.checkout))
check(session.cart.units==3,"basket preserved between same-world stations")
let proposal=try prepare(.checkout,session,account)
check(proposal.projectedBalance==11 && proposal.projectedUnits==3 && proposal.projectedHP==50,"purchase preview")
check(proposal.lease==session.lease && proposal.accountRevision==0 && proposal.profileRevision==4,"exact review fence")
check(proposal.transactionAmount==9 && proposal.lines.count==2,"actual reviewed lines")
check(account==original && session.cart.units==3,"review cannot mutate account or basket")
expect(.credits){_=try prepare(.checkout,session,account,balance:8)}
expect(.unavailable){_=try prepare(.checkout,session,account,eligible:false)}
expect(.unavailable){_=try prepare(.checkout,session,account,id:0)}
expect(.unavailable){_=try prepare(.checkout,session,account,balance:-1)}
expect(.unavailable){_=try prepare(.checkout,session,account,hp:101)}
expect(.unavailable){_=try prepare(.clear,session,account)}
var gate=V15RetailReviewGate()
try gate.begin(proposal)
expect(.stale){try gate.begin(proposal)}
gate.cancel()
check(gate.pending==nil && gate.nextID==2,"cancel invalidates identity")
let replacement=try prepare(.checkout,session,account,id:gate.nextID!)
try gate.begin(replacement)
expect(.stale){_=try gate.consume(proposal)}
check(gate.pending==nil,"old callback cannot approve a recreated quote")
let approved=try prepare(.checkout,session,account,id:gate.nextID!)
try gate.begin(approved)
gate.reconcile(lease:session.lease,revision:4,accountRevision:0,balance:20,hp:50,eligible:true)
check(gate.pending==approved,"unchanged context preserves review")
let consumed=try gate.consume(approved)
check(consumed==approved && gate.pending==nil,"single-use confirmation")
expect(.stale){_=try gate.consume(approved)}
guard case .purchase(let quote)=consumed.kind else{fatalError("purchase review")}
let receipt=try account.buy(quote,catalog:catalogue,credits:20)
session.didCheckout()
check(account.ownedUnits==3 && account.spent==9 && session.cart.empty,"commit actual purchase")
let beforeRefund=account
let refund=try prepare(.refund(receipt.id),session,account,revision:5,id:4,balance:11)
check(refund.projectedBalance==20 && refund.projectedUnits==0 && refund.transactionAmount==9,"exact refund preview")
check(account==beforeRefund,"refund preview read only")
expect(.stale){_=try prepare(.refund(receipt.id+1),session,account,balance:11)}
expect(.capacity){_=try prepare(.refund(receipt.id),session,account,balance:99999)}
let use=try prepare(.consume("water"),session,account,revision:5,id:4,balance:11,hp:96)
check(use.projectedHP==100 && use.projectedUnits==2 && use.projectedBalance==11,"game HP preview clamp")
expect(.unavailable){_=try prepare(.consume("water"),session,account,hp:0)}
expect(.unavailable){_=try prepare(.consume("water"),session,account,hp:100)}
expect(.unavailable){_=try prepare(.consume("soap"),session,account,hp:50)}
try account.consume("water",catalog:catalogue)
expect(.stale){_=try prepare(.refund(receipt.id),session,account,balance:11)}
check(account.ownedUnits==2 && account.consumedUnits==1,"consumption invalidates refund")
print("V15_RETAIL_REVIEW_PURCHASE_REFUND_USE PASS")

// Revalidate every independent part of the confirmation identity.
for changed in 0..<6{
    var fence=V15RetailReviewGate()
    let value=try prepare(.consume("bread"),session,account,balance:11)
    try fence.begin(value)
    fence.reconcile(lease:changed==0 ? nil:session.lease,revision:changed==1 ? 5:4,
        accountRevision:account.revision+(changed==2 ? 1:0),balance:changed==3 ? 10:11,
        hp:changed==4 ? 49:50,eligible:changed != 5)
    check(fence.pending==nil,"stale component \(changed) revokes review")
    expect(.stale){_=try fence.consume(value)}
}

// A closed panel retains only an unpaid basket in the exact same epoch and
// store/stock period. A new authoritative observation, even after close,
// prevents moving an old cart into a different scene or depleted stock.
for transition in 0..<5{
    var store=V15RetailSession()
    open(&store,sample(1,drinks))
    try store.add("water",catalog:catalogue,account:account,eligible:true)
    store.close()
    switch transition{
    case 0:store.observe(sample(2,V15RetailLayout.checkout,context:b))
    case 1:store.observe(sample(2,V15RetailLayout.checkout,context:nextPeriod))
    case 2:store.observe(sample(1,V15RetailLayout.checkout,epoch:2))
    case 3:store.observe(sample(2,V15RetailLayout.checkout,ready:false))
    default:store.observe(sample(2,V15RetailLayout.checkout,room:1))
    }
    check(store.cart.empty && store.lease==nil,"cart fenced transition \(transition)")
}
var stale=V15RetailSession()
open(&stale,sample(3,drinks))
try stale.add("water",catalog:catalogue,account:account,eligible:true)
stale.close()
stale.observe(sample(2,V15RetailLayout.checkout,context:b))
check(stale.cart.units==1,"outdated observation cannot clear current unpaid cart")
open(&stale,sample(4,V15RetailLayout.checkout))
check(stale.cart.units==1,"exact same shop keeps basket")
stale.invalidate(dropCart:true)
check(stale.cart.empty && stale.lease==nil,"scene retirement")
print("V15_RETAIL_REVIEW_CONTEXT_FENCES PASS")

// Actual retained journal, including receipts whose line items have been
// consumed. The lifetime summary must not pretend those are still owned.
var journal=V15RetailAccount.fresh(catalog:catalogue)
func purchase(_ productID:String,_ context:V15RetailStockContext,_ count:Int=1)throws->V15RetailReceipt{
    var basket=V15RetailCart()
    let product=catalogue.product(productID)!
    for _ in 0..<count{try basket.add(product,account:journal,context:context,catalog:catalogue)}
    let quote=try basket.quote(catalog:catalogue,account:journal,context:context)
    return try journal.buy(quote,catalog:catalogue,credits:100000)
}
let r1=try purchase("water",a,2)
let returned=try journal.refund(id:r1.id,context:a,catalog:catalogue)
check(returned.returned,"returned receipt")
let r2=try purchase("bread",b)
let r3=try purchase("water",nextPeriod)
try journal.consume("water",catalog:catalogue)
let r4=try purchase("soap",.pavilion)
func report(_ query:V15RetailJournalQuery = .init())throws->V15RetailJournalSnapshot{
    try .make(account:journal,catalog:catalogue,balance:100,query:query)
}
let all=try report()
check(all.spent==11 && all.retainedPaid==11 && all.retainedReturned==4 && all.unattributedSpent==0,"exact accounting")
check(all.owned==2 && all.sold==3 && all.consumed==1,"inventory conservation")
check(all.receipts.map(\.id)==[r4.id,r3.id,r2.id,r1.id],"newest stable order")
check(all.outlets.count==3 && all.retainedCount==4,"outlet grouping")
let firstOutlet=all.outlets.first{$0.id==a.outlet}!
check(firstOutlet.currentPeriod==2 && firstOutlet.replenishments==1,"outlet stock period")
check(firstOutlet.retainedPaid==2 && firstOutlet.retainedReturned==4,"outlet receipt aggregation")
let water=all.products.first{$0.id=="water"}!
check(water.owned==0 && water.retainedPaidUnits==1 && water.retainedReturnedUnits==2,"historical product not current inventory")
let paid=try report(.init(filter:.paid))
check(paid.receipts.count==3 && paid.retainedCount==4,"filter does not change lifetime totals")
let returns=try report(.init(filter:.returned))
check(returns.receipts.map(\.id)==[r1.id],"returned filter")
let older=try report(.init(order:.oldest))
check(older.receipts.first?.id==r1.id,"oldest")
let highest=try report(.init(order:.highestTotal))
check(highest.receipts.first?.id==r2.id,"total ordering")
let local=try report(.init(outlet:a.outlet,productID:"water"))
check(local.receipts.map(\.id)==[r3.id,r1.id],"combined query")
expect(.invalid){_=try report(.init(outlet:"not-a-store"))}
expect(.catalog){_=try report(.init(productID:"not-a-product"))}
var cursor=V15RetailJournalCursor()
cursor.reconcile(all.receipts)
check(cursor.receiptID==r4.id,"initial receipt focus")
cursor.move(1,receipts:all.receipts)
check(cursor.receiptID==r3.id,"next receipt")
cursor.reconcile(older.receipts)
check(cursor.receiptID==r3.id,"stable identity after reorder")
cursor.reconcile(returns.receipts)
check(cursor.receiptID==r1.id,"filtered-out row replaced deterministically")
cursor.select(r4.id,receipts:returns.receipts)
check(cursor.receiptID==r1.id,"cannot select hidden receipt")
cursor.reconcile([])
check(cursor.receiptID==nil,"empty filter clears focus")
print("V15_RETAIL_JOURNAL_QUERY PASS")

// Force retained-receipt eviction through ordinary bounded outlet stock
// periods, not forged history. Old spending remains in the lifetime ledger.
for period in 3...32{
    let context=V15RetailStockContext(outlet:a.outlet,period:UInt64(period))
    _=try purchase("water",context)
    try journal.consume("water",catalog:catalogue)
}
let aged=try report()
check(aged.retainedCount==V15RetailAccount.maxReceipts,"bounded receipt history")
check(aged.unattributedSpent>0 && aged.retainedPaid+aged.unattributedSpent==aged.spent,"old detail not invented")
check(aged.owned==journal.ownedUnits && aged.sold-aged.consumed==aged.owned,"aged ledger remains exact")
let bytes=try JSONEncoder().encode(journal)
let decoded=try JSONDecoder().decode(V15RetailAccount.self,from:bytes)
check(decoded==journal && decoded.valid(catalog:catalogue),"retail journal persists existing ledger only")
let restored=try V15RetailJournalSnapshot.make(account:decoded,catalog:catalogue,balance:100,query:.init())
check(restored==aged,"same report after process reopen")
print("V15_RETAIL_JOURNAL_RETENTION PASS")
