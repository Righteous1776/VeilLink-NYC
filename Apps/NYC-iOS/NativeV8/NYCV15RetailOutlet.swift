import Foundation

/// Store identity is assigned by the game's source-backed portal registry.
/// An outlet is not a real merchant and has no network account.
struct V15RetailStockContext:Equatable,Codable {
    let outlet:String
    let period:UInt64
    static let pavilion=Self(outlet:"pavilion",period:0)
    var isPavilion:Bool{outlet=="pavilion"}
    var valid:Bool{
        if isPavilion{return period==0}
        guard V15RetailID.valid(outlet),period<=1_000_000_000 else{return false}
        let parts=outlet.split(separator:"-",omittingEmptySubsequences:false)
        guard parts.count==3,parts[0]=="market",
              let building=UInt32(parts[1]),building<=16777215,
              let face=Int(parts[2]),(0...3).contains(face) else{return false}
        return outlet=="market-\(building)-\(face)"
    }
    static func make(portal:String?,seconds:Double)->Self{
        guard let portal,seconds.isFinite,seconds>=0,seconds<=1.2e12 else{return .pavilion}
        // Monotonic native simulation time, not adjustable wall clock or
        // device date. Revisiting an earlier period never replenishes stock.
        let value=Self(outlet:portal,period:UInt64(floor(seconds/1200)))
        return value.valid ? value:.pavilion
    }
}
struct V15RetailOutletStock:Codable,Equatable,Identifiable{
    let id:String
    private(set) var period:UInt64
    private(set) var depleted:[V15RetailQuantity]=[]
    private(set) var lifetimeSold=0
    private(set) var replenishments=0
    init(context:V15RetailStockContext){
        id=context.outlet
        period=context.period
    }
    func valid(catalog:V15RetailCatalog)->Bool{
        let context=V15RetailStockContext(outlet:id,period:period)
        guard context.valid,!context.isPavilion,
              depleted.count<=catalog.products.count,
              Set(depleted.map{$0.id}).count==depleted.count,
              depleted.allSatisfy({$0.valid}),
              (0...1_000_000).contains(lifetimeSold),
              (0...1_000_000).contains(replenishments),
              depleted.reduce(0,{$0+$1.quantity})<=lifetimeSold else{return false}
        return depleted.allSatisfy{row in
            catalog.product(row.id).map{row.quantity<=$0.stock} ?? false
        }
    }
    func available(_ id:String,context:V15RetailStockContext,catalog:V15RetailCatalog)->Int{
        guard context.valid,context.outlet==self.id,let product=catalog.product(id) else{return 0}
        if context.period>period{return product.stock}
        return product.stock-(depleted.first{$0.id==id}?.quantity ?? 0)
    }
    mutating func deduct(_ lines:[V15RetailLine],context:V15RetailStockContext,
                         catalog:V15RetailCatalog)throws{
        guard context.valid,context.outlet==id,valid(catalog:catalog),
              !lines.isEmpty,lines.count<=16,lines.allSatisfy({$0.valid}),
              Set(lines.map{$0.id}).count==lines.count else{throw V15RetailError.invalid}
        let units=lines.reduce(0){$0+$1.quantity}
        guard units<=30,lifetimeSold<=1_000_000-units else{throw V15RetailError.capacity}
        var next=self
        if context.period>period{
            next.period=context.period
            next.depleted=[]
            next.replenishments=min(1_000_000,replenishments+1)
        }
        for line in lines{
            guard line.quantity<=next.available(line.id,context:context,catalog:catalog) else{
                throw V15RetailError.stock
            }
            let previous=next.depleted.first{$0.id==line.id}?.quantity ?? 0
            next.depleted.removeAll{$0.id==line.id}
            next.depleted.append(.init(id:line.id,quantity:previous+line.quantity))
        }
        next.depleted.sort{$0.id<$1.id}
        next.lifetimeSold+=units
        guard next.valid(catalog:catalog) else{throw V15RetailError.invalid}
        self=next
    }
    mutating func restore(_ lines:[V15RetailLine],context:V15RetailStockContext,
                          catalog:V15RetailCatalog)throws{
        guard context.valid,context.outlet==id,context.period==period,valid(catalog:catalog),
              !lines.isEmpty,lines.count<=16,lines.allSatisfy({$0.valid}),
              Set(lines.map{$0.id}).count==lines.count else{throw V15RetailError.invalid}
        let units=lines.reduce(0){$0+$1.quantity}
        guard units<=lifetimeSold else{throw V15RetailError.invalid}
        var next=self
        for line in lines{
            guard let row=next.depleted.first(where:{$0.id==line.id}),row.quantity>=line.quantity else{
                throw V15RetailError.invalid
            }
            next.depleted.removeAll{$0.id==line.id}
            if row.quantity>line.quantity{
                next.depleted.append(.init(id:line.id,quantity:row.quantity-line.quantity))
            }
        }
        next.depleted.sort{$0.id<$1.id}
        next.lifetimeSold-=units
        guard next.valid(catalog:catalog) else{throw V15RetailError.invalid}
        self=next
    }
}
struct V15RetailOutletBook:Codable,Equatable{
    private(set) var outlets:[V15RetailOutletStock]=[]
    // Sparse depletion records keep the full player save inside its 96 KiB cap.
    static let maximumOutlets=64
    var lifetimeSold:Int{outlets.reduce(0){$0+$1.lifetimeSold}}
    func valid(catalog:V15RetailCatalog)->Bool{
        outlets.count<=Self.maximumOutlets &&
        Set(outlets.map{$0.id}).count==outlets.count &&
        outlets.allSatisfy{$0.valid(catalog:catalog)} &&
        lifetimeSold<=1_000_000
    }
    func outlet(_ id:String)->V15RetailOutletStock?{outlets.first{$0.id==id}}
    func available(_ id:String,context:V15RetailStockContext,catalog:V15RetailCatalog)->Int{
        guard context.valid,!context.isPavilion else{return 0}
        if let existing=outlet(context.outlet){
            return existing.available(id,context:context,catalog:catalog)
        }
        guard outlets.count<Self.maximumOutlets else{return 0}
        return catalog.product(id)?.stock ?? 0
    }
    mutating func deduct(_ lines:[V15RetailLine],context:V15RetailStockContext,
                         catalog:V15RetailCatalog)throws{
        guard context.valid,!context.isPavilion,valid(catalog:catalog) else{throw V15RetailError.invalid}
        var next=self
        if let index=next.outlets.firstIndex(where:{$0.id==context.outlet}){
            try next.outlets[index].deduct(lines,context:context,catalog:catalog)
        }else{
            guard next.outlets.count<Self.maximumOutlets else{throw V15RetailError.capacity}
            var outlet=V15RetailOutletStock(context:context)
            try outlet.deduct(lines,context:context,catalog:catalog)
            next.outlets.append(outlet)
            next.outlets.sort{$0.id<$1.id}
        }
        guard next.valid(catalog:catalog) else{throw V15RetailError.capacity}
        self=next
    }
    mutating func restore(_ lines:[V15RetailLine],context:V15RetailStockContext,
                          catalog:V15RetailCatalog)throws{
        guard valid(catalog:catalog),let index=outlets.firstIndex(where:{$0.id==context.outlet}) else{
            throw V15RetailError.invalid
        }
        var next=self
        try next.outlets[index].restore(lines,context:context,catalog:catalog)
        guard next.valid(catalog:catalog) else{throw V15RetailError.invalid}
        self=next
    }
}
