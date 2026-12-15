import Foundation

func check(_ predicate:@autoclosure ()->Bool,_ message:String){precondition(predicate(),message)}
func reject(_ expected:V15RetailError,_ body:()throws->Void){
    do{try body();fatalError("accepted "+String(describing:expected))}
    catch let error as V15RetailError{check(error==expected,"unexpected retail error "+String(describing:error))}
    catch{fatalError("unexpected error "+String(describing:error))}
}
let landmarks=[V13Landmark(id:"alpha",x:0,z:0),V13Landmark(id:"beta",x:250,z:0)]
let catalog=try V15PlayCatalog(landmarks:landmarks)
let products=try V15RetailCatalog.standard()
let root=FileManager.default.temporaryDirectory.appendingPathComponent("NYC-Retail-Commit-"+UUID().uuidString)
defer{try? FileManager.default.removeItem(at:root)}
let url=root.appendingPathComponent("profile.json")
let store=V15PlayStore(url:url)
let initial=try V15PlayRuntime(catalog:catalog,store:store)
let tour=catalog.tours.first{$0.landmarks.count==1}!
let point=tour.landmarks[0]
_=try initial.beginTour(tour.id)
_=try initial.observe(.init(epoch:1,frame:1,x:point.x,z:point.z,speed:0,mode:"walk",indoors:false),paused:false,blocked:false)
var seeded=initial.profile
check(seeded.balance==20,"earned credits")
check(seeded.activity.wellbeing.applyStatus(50),"isolated abstract status fixture")
try store.save(seeded,catalog:catalog)
let runtime=try V15PlayRuntime(catalog:catalog,store:V15PlayStore(url:url))
let drinks=V15RetailLayout.position(.shelf(.drinks))!
let site=V15RetailStockContext(outlet:"market-10-0",period:1)
var session=V15RetailSession()
var frame:UInt64=0
func open(_ point:V15RetailPoint,context:V15RetailStockContext=site){
    session.close()
    frame+=1
    let observation=V15RetailObservation(epoch:1,frame:frame,room:2,layout:15,x:point.x,z:point.z,
        sourceReady:true,time:Double(frame),context:context)
    session.observe(observation)
    check(session.open(now:Double(frame),eligible:true),"admitted station")
}
func review(_ action:V15RetailInteraction,id:UInt64=1)throws->V15RetailReview{
    let p=runtime.profile
    return try .prepare(action:action,session:session,profileRevision:p.revision,confirmationID:id,
        account:runtime.retailAccount(catalog:products),catalog:products,credits:p.balance,
        hp:p.activity.wellbeing.hp,eligible:true)
}
func unchanged(_ prior:V15PlayProfile,_ bytes:Data){
    check(runtime.profile==prior,"failed commit preserves published state")
    check(try! Data(contentsOf:url)==bytes,"failed commit preserves saved bytes")
}
open(drinks)
try session.add("water",catalog:products,account:runtime.retailAccount(catalog:products),eligible:true)
open(V15RetailLayout.checkout)
let purchase=try review(.checkout)
let original=runtime.profile
let originalBytes=try Data(contentsOf:url)
let preview=try V15RetailCommitProjection.evaluate(purchase,profile:original,catalog:products)
check(preview.balance==18 && preview.hp==50 && preview.account.owned("water")==1,"exact projection")
unchanged(original,originalBytes)
func altered(_ source:V15RetailReview,kind:V15RetailReviewKind?=nil,
             projectedBalance:Int?=nil,projectedHP:Int?=nil,projectedUnits:Int?=nil)->V15RetailReview{
    .init(confirmationID:source.confirmationID,kind:kind ?? source.kind,lease:source.lease,
        profileRevision:source.profileRevision,accountRevision:source.accountRevision,
        balance:source.balance,hp:source.hp,ownedUnits:source.ownedUnits,
        projectedBalance:projectedBalance ?? source.projectedBalance,projectedHP:projectedHP ?? source.projectedHP,
        projectedUnits:projectedUnits ?? source.projectedUnits)
}
for bad in [altered(purchase,projectedBalance:19),altered(purchase,projectedHP:51),altered(purchase,projectedUnits:2)]{
    reject(.stale){_=try runtime.commitRetailReview(bad,catalog:products)}
    unchanged(original,originalBytes)
}
if case .purchase(var quote)=purchase.kind{
    quote.context=V15RetailStockContext(outlet:"market-15-2",period:1)
    reject(.stale){_=try runtime.commitRetailReview(altered(purchase,kind:.purchase(quote)),catalog:products)}
}
let committed=try runtime.commitRetailReview(purchase,catalog:products)
session.didCheckout()
check(committed.event == .retailPurchased(2) && committed.receipt==preview.receipt,"committed receipt")
check(runtime.profile.revision==original.revision+1 && committed.revision==runtime.profile.revision,"one save revision")
check(runtime.profile.retail==preview.account && runtime.profile.balance==18,"exact projected ledger")
check(runtime.profile.activity.completed==original.activity.completed && runtime.profile.tourHistory==original.tourHistory,"exploration unchanged")
let after=runtime.profile
let paidBytes=try Data(contentsOf:url)
reject(.stale){_=try runtime.commitRetailReview(purchase,catalog:products)}
unchanged(after,paidBytes)
let returnReview=try review(.refund(committed.receipt!.id),id:2)
let useReview=try review(.consume("water"),id:3)
let used=try runtime.commitRetailReview(useReview,catalog:products)
check(used.event == .retailUsed && used.receipt==nil,"no synthetic consumption receipt")
check(runtime.profile.activity.wellbeing.hp==60 && runtime.profile.retail?.ownedUnits==0,"item and HP committed together")
let afterUse=runtime.profile
let usedBytes=try Data(contentsOf:url)
reject(.stale){_=try runtime.commitRetailReview(returnReview,catalog:products)}
unchanged(afterUse,usedBytes)
let reopen=try V15PlayRuntime(catalog:catalog,store:V15PlayStore(url:url))
check(reopen.profile==runtime.profile,"exact persisted ledger")
print("V15_RETAIL_RUNTIME_COMMIT PASS")

// A changed profile revision revokes approval even if retail account
// revision has not changed. This catches unrelated city activity changes.
open(drinks)
try session.add("water",catalog:products,account:runtime.retailAccount(catalog:products),eligible:true)
open(V15RetailLayout.checkout)
let pending=try review(.checkout,id:4)
_=try runtime.claimLodgingRest(.init(stayID:UUID().uuidString.lowercased(),
    epoch:1,frame:1,observedAt:1),now:1,currentEpoch:1)
let changed=runtime.profile
let changedBytes=try Data(contentsOf:url)
reject(.stale){_=try runtime.commitRetailReview(pending,catalog:products)}
unchanged(changed,changedBytes)
let fresh=try review(.checkout,id:5)
let second=try runtime.commitRetailReview(fresh,catalog:products)
session.didCheckout()
let refund=try review(.refund(second.receipt!.id),id:6)
let returned=try runtime.commitRetailReview(refund,catalog:products)
check(returned.event == .retailRefunded(2) && returned.receipt?.returned==true,"exact saved refund")
check(runtime.profile.balance==18 && runtime.profile.retail?.ownedUnits==0 && runtime.profile.lifetimeSpent==2,"net balance restored")
check(runtime.profile.lodgingRestClaims?.count==1,"unrelated receipt preserved")
print("V15_RETAIL_RUNTIME_STALE_AND_REFUND PASS")

// An unwritable destination cannot publish a payment or remove items.
// The approval may be re-created only after restoring a writable store.
open(drinks)
try session.add("water",catalog:products,account:runtime.retailAccount(catalog:products),eligible:true)
open(V15RetailLayout.checkout)
let failing=try review(.checkout,id:7)
let prior=runtime.profile
let backup=try Data(contentsOf:url)
try FileManager.default.removeItem(at:root)
try Data([1,2,3]).write(to:root)
do{
    _=try runtime.commitRetailReview(failing,catalog:products)
    fatalError("unwritable store accepted")
}catch{}
check(runtime.profile==prior && session.cart.units==1,"failed write retains state and unpaid cart")
try FileManager.default.removeItem(at:root)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
try backup.write(to:url)
let restored=try V15PlayRuntime(catalog:catalog,store:V15PlayStore(url:url))
check(restored.profile==prior,"previous committed file remains valid")
print("V15_RETAIL_RUNTIME_ATOMIC_FAILURE PASS")
