import Foundation
func check(_ value:@autoclosure ()->Bool,_ name:String){precondition(value(),name)}
func expect(_ error:V15RetailError,_ body:()throws->Void){
    do{try body();fatalError("missing retail error")}catch let e as V15RetailError{check(e==error,"error type")}catch{fatalError("wrong error")}
}
let catalog=try V15RetailCatalog.standard()
var account=V15RetailAccount.fresh(catalog:catalog)
check(account.valid(catalog:catalog),"fresh ledger")
let water=catalog.product("water")!
let bread=catalog.product("bread")!
var cart=V15RetailCart()
try cart.add(water,account:account)
try cart.add(water,account:account)
try cart.add(bread,account:account)
let quote=try cart.quote(catalog:catalog,account:account)
check(quote.total==9 && quote.units==3,"quote")
let initial=account
expect(.credits){_ = try account.buy(quote,catalog:catalog,credits:8)}
check(account==initial,"failed transaction unchanged")
let receipt=try account.buy(quote,catalog:catalog,credits:9)
check(receipt.total==9 && account.owned("water")==2 && account.available("water")==28,"stock and inventory")
expect(.stale){_ = try account.buy(quote,catalog:catalog,credits:100)}
try account.consume("water",catalog:catalog)
check(account.ownedUnits==2 && account.consumedUnits==1,"use")
let bytes=try JSONEncoder().encode(account)
check(try! JSONDecoder().decode(V15RetailAccount.self,from:bytes)==account,"round trip")
var session=V15RetailSession()
func observed(_ frame:UInt64,_ position:V15RetailPoint,room:Int=2,epoch:UInt64=1,ready:Bool=true,time:Double=10)->V15RetailObservation{
    .init(epoch:epoch,frame:frame,room:room,layout:15,x:position.x,z:position.z,sourceReady:ready,time:time)
}
let station=V15RetailLayout.position(.shelf(.drinks))!
session.observe(observed(1,station,ready:false))
check(!session.open(now:10,eligible:true),"source gate")
session.observe(observed(2,station))
check(!session.open(now:12,eligible:true),"stale gate")
session.observe(observed(3,station,time:12))
check(session.open(now:12,eligible:true),"shelf lease")
expect(.unavailable){try session.add("bread",catalog:catalog,account:account,eligible:true)}
try session.add("water",catalog:catalog,account:account,eligible:true)
expect(.unavailable){_ = try session.checkout(catalog:catalog,account:account,eligible:true)}
session.close()
session.observe(observed(4,V15RetailLayout.checkout,time:13))
check(session.open(now:13,eligible:true),"checkout lease")
let second=try session.checkout(catalog:catalog,account:account,eligible:true)
check(second.total==2,"basket retained")
_ = try account.buy(second,catalog:catalog,credits:100)
session.didCheckout()
check(session.cart.empty,"paid basket cleared")
session.observe(observed(5,station,room:1,time:14))
check(session.lease==nil,"room transition closes")
var controller=V15RetailController()
check(controller.poll([.confirm],eligible:true,count:4)==nil,"neutral rearm")
_ = controller.poll([],eligible:true,count:4)
check(controller.poll([.down],eligible:true,count:4) == .move(1) && controller.index==1,"navigation")
check(controller.poll([.down],eligible:true,count:4)==nil,"no repeat")
_ = controller.poll([],eligible:true,count:4)
check(controller.poll([.confirm],eligible:true,count:4) == .confirm,"confirm")
print("V15 retail stock, cart, checkout lease and controller checks passed")

do{
    let catalogue=try V15RetailCatalog.standard()
    var account=V15RetailAccount.fresh(catalog:catalogue)
    var basket=V15RetailCart()
    let water=catalogue.product("water")!
    let site=V15RetailStockContext(outlet:"market-200-1",period:10)
    try basket.add(water,account:account,context:site,catalog:catalogue)
    let receipt=try account.buy(basket.quote(catalog:catalogue,account:account,context:site),catalog:catalogue,credits:100)
    precondition(account.available("water",context:site,catalog:catalogue)==water.stock-1)
    precondition(account.refundable(context:.pavilion,catalog:catalogue)==nil)
    let returned=try account.refund(id:receipt.id,context:site,catalog:catalogue)
    precondition(returned.returned && account.spent==0 && account.ownedUnits==0)
    precondition(account.available("water",context:site,catalog:catalogue)==water.stock)
    precondition(account.refundable(context:site,catalog:catalogue)==nil && account.valid(catalog:catalogue))
    let next=try account.buy(basket.quote(catalog:catalogue,account:account,context:site),catalog:catalogue,credits:100)
    try account.consume("water",catalog:catalogue)
    precondition(account.refundable(context:site,catalog:catalogue)==nil && next.id>receipt.id)
    let encoded=try JSONEncoder().encode(account)
    let decoded=try JSONDecoder().decode(V15RetailAccount.self,from:encoded)
    precondition(decoded==account)
}

do{
    let catalogue=try V15RetailCatalog.standard()
    let account=V15RetailAccount.fresh(catalog:catalogue)
    var basket=V15RetailCart()
    try basket.add(catalogue.product("water")!,account:account)
    try basket.add(catalogue.product("bread")!,account:account)
    let firstRows=V15RetailControls.rows(station:.checkout,catalog:catalogue,account:account,cart:basket,credits:100)
    var pad=V15RetailController()
    precondition(pad.poll([.confirm],eligible:true,rows:firstRows)==nil)
    _=pad.poll([],eligible:true,rows:firstRows)
    _=pad.poll([.down],eligible:true,rows:firstRows)
    _=pad.poll([],eligible:true,rows:firstRows)
    _=pad.poll([.down],eligible:true,rows:firstRows)
    precondition(pad.focusedID=="checkout")
    try basket.remove("bread")
    let reduced=V15RetailControls.rows(station:.checkout,catalog:catalogue,account:account,cart:basket,credits:100)
    pad.reconcile(reduced)
    precondition(pad.focusedID=="checkout" && pad.index==1)
    pad.suspend()
    precondition(pad.poll([.confirm],eligible:true,rows:reduced)==nil)
    _=pad.poll([],eligible:true,rows:reduced)
    precondition(pad.poll([.confirm],eligible:true,rows:reduced) == .confirm)
    precondition(pad.poll([.confirm],eligible:true,rows:reduced)==nil)
    basket.clear()
    let empty=V15RetailControls.rows(station:.checkout,catalog:catalogue,account:account,cart:basket,credits:100)
    pad.reconcile(empty)
    precondition(pad.focusedID==nil && pad.index==0)
}
print("V15 stable controller row identity passed")
