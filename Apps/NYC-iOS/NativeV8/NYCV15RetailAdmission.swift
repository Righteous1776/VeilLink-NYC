import Foundation

/// A receipt is issued only by a qualified native interior GPU completion.
/// A shelf/checkout operation is scoped to the exact acknowledged room,
/// source layout, epoch and service location. No external geographic data.
struct V15RetailObservation:Equatable {
    let epoch:UInt64
    let frame:UInt64
    let room:Int
    let layout:Int?
    let x,z:Double
    let sourceReady:Bool
    let time:Double
    var context:V15RetailStockContext = .pavilion
    var valid:Bool{
        context.valid && epoch>0 && frame>0 && (0...4).contains(room) &&
        x.isFinite && z.isFinite && abs(x)<=100 && abs(z)<=100 &&
        time.isFinite && time>=0
    }
    var station:V15RetailStation?{
        guard valid,room==2,layout==15,sourceReady else{return nil}
        return V15RetailLayout.station(x,z)
    }
}
struct V15RetailLease:Equatable {
    let epoch:UInt64
    let frame:UInt64
    let station:V15RetailStation
    let context:V15RetailStockContext
    let generation:UInt64
    fileprivate init(epoch:UInt64,frame:UInt64,station:V15RetailStation,context:V15RetailStockContext,generation:UInt64){
        self.epoch=epoch
        self.frame=frame
        self.station=station
        self.context=context
        self.generation=generation
    }
}
struct V15RetailAdmission {
    private(set) var observation:V15RetailObservation?
    private(set) var lease:V15RetailLease?
    private var epoch:UInt64=0
    private var frame:UInt64=0
    private var generation:UInt64=0
    static let maxAge=1.5
    mutating func observe(_ value:V15RetailObservation)->Bool{
        guard value.valid,value.epoch>=epoch else{return false}
        if value.epoch==epoch && value.frame<=frame{return false}
        if let lease,lease.epoch != value.epoch || value.station != lease.station || value.context != lease.context{
            self.lease=nil
        }
        epoch=value.epoch
        frame=value.frame
        observation=value
        return true
    }
    func available(now:Double,eligible:Bool)->V15RetailStation?{
        guard eligible,lease==nil,let observation,
              now.isFinite,now>=observation.time,now-observation.time<=Self.maxAge else{return nil}
        return observation.station
    }
    mutating func open(now:Double,eligible:Bool)->V15RetailLease?{
        guard let station=available(now:now,eligible:eligible),
              let observation,generation<UInt64.max else{return nil}
        generation+=1
        let lease=V15RetailLease(epoch:observation.epoch,frame:observation.frame,
                                 station:station,context:observation.context,generation:generation)
        self.lease=lease
        return lease
    }
    func authorizes(_ lease:V15RetailLease,station:V15RetailStation,eligible:Bool)->Bool{
        eligible && self.lease==lease && lease.station==station
    }
    mutating func close(){
        lease=nil
        observation=nil
    }
    mutating func invalidate(){
        close()
    }
}
enum V15RetailInteraction:Equatable {
    case add(String),remove(String),clear,checkout,consume(String),refund(UInt64),close
}
struct V15RetailSession {
    private(set) var admission=V15RetailAdmission()
    private(set) var cart=V15RetailCart()
    private var basketEpoch:UInt64?
    private(set) var lease:V15RetailLease?
    private(set) var context:V15RetailStockContext = .pavilion
    var station:V15RetailStation?{lease?.station}
    mutating func observe(_ value:V15RetailObservation){
        guard admission.observe(value) else{return}
        if admission.lease != lease{lease=nil}
        // Leaving the actual retail room drops unpaid basket items.
        if value.room != 2 || value.layout != 15 || !value.sourceReady || value.context != context || (basketEpoch != nil && basketEpoch != value.epoch){cart.clear();basketEpoch=nil}
        context=value.context
    }
    func available(now:Double,eligible:Bool)->V15RetailStation?{
        admission.available(now:now,eligible:eligible)
    }
    mutating func open(now:Double,eligible:Bool)->Bool{
        guard lease==nil,let next=admission.open(now:now,eligible:eligible) else{return false}
        lease=next
        return true
    }
    private func permits(_ station:V15RetailStation,eligible:Bool)->Bool{
        guard let lease else{return false}
        return admission.authorizes(lease,station:station,eligible:eligible)
    }
    mutating func add(_ id:String,catalog:V15RetailCatalog,account:V15RetailAccount,eligible:Bool)throws{
        guard let product=catalog.product(id),
              permits(.shelf(product.department),eligible:eligible) else{throw V15RetailError.unavailable}
        try cart.add(product,account:account,context:context,catalog:catalog)
        basketEpoch=lease?.epoch
    }
    mutating func remove(_ id:String,catalog:V15RetailCatalog,eligible:Bool)throws{
        guard let product=catalog.product(id),
              permits(.checkout,eligible:eligible) || permits(.shelf(product.department),eligible:eligible) else{
            throw V15RetailError.unavailable
        }
        try cart.remove(id)
        if cart.empty{basketEpoch=nil}
    }
    mutating func clear(eligible:Bool)throws{
        guard permits(.checkout,eligible:eligible) else{throw V15RetailError.unavailable}
        cart.clear();basketEpoch=nil
    }
    func checkout(catalog:V15RetailCatalog,account:V15RetailAccount,eligible:Bool)throws->V15RetailQuote{
        guard permits(.checkout,eligible:eligible) else{throw V15RetailError.unavailable}
        return try cart.quote(catalog:catalog,account:account,context:context)
    }
    func canConsume(eligible:Bool)->Bool{permits(.checkout,eligible:eligible)}
    func canRefund(eligible:Bool)->Bool{permits(.checkout,eligible:eligible) && cart.empty}
    mutating func didCheckout(){cart.clear();basketEpoch=nil}
    mutating func close(){
        admission.close()
        lease=nil
    }
    mutating func invalidate(dropCart:Bool){
        admission.invalidate()
        lease=nil
        if dropCart{cart.clear();basketEpoch=nil}
    }
}
