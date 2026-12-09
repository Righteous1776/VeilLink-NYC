import Foundation

struct V15RetailQuantity:Codable,Equatable,Identifiable {
    let id:String
    var quantity:Int
    var valid:Bool{V15RetailID.valid(id) && (1...99).contains(quantity)}
}
struct V15RetailLine:Codable,Equatable,Identifiable {
    let id:String
    let quantity:Int
    let unitPrice:Int
    var total:Int{quantity*unitPrice}
    var valid:Bool{
        V15RetailID.valid(id) && (1...30).contains(quantity) && (1...100).contains(unitPrice)
    }
}
struct V15RetailReceipt:Codable,Equatable,Identifiable {
    let id:UInt64
    let lines:[V15RetailLine]
    let total:Int
    var outlet:String?=nil
    var period:UInt64?=nil
    var returnedAt:UInt64?=nil
    var returned:Bool{returnedAt != nil}
    var units:Int{lines.reduce(0){$0+$1.quantity}}
    var valid:Bool{
        id>0 && id<=1_000_000_000 &&
        (1...16).contains(lines.count) && lines.allSatisfy{$0.valid} &&
        Set(lines.map{$0.id}).count==lines.count &&
        units<=30 && total==lines.reduce(0,{$0+$1.total}) &&
        (1...3000).contains(total) &&
        (returnedAt.map{$0>id && $0<=1_000_000_000} ?? true) &&
        ((outlet==nil && period==nil) || (outlet.flatMap{id in period.map{V15RetailStockContext(outlet:id,period:$0).valid}} ?? false))
    }
}
struct V15RetailAccount:Codable,Equatable {
    var schema=1
    private(set) var revision:UInt64=0
    private(set) var stock:[V15RetailQuantity]=[]
    private(set) var inventory:[V15RetailQuantity]=[]
    private(set) var receipts:[V15RetailReceipt]=[]
    private(set) var soldUnits=0
    private(set) var consumedUnits=0
    private(set) var spent=0
    private(set) var outletBook:V15RetailOutletBook?=nil
    static let maxReceipts=24
    static let maxUnits=60
    static let maxCumulative=1_000_000
    static func fresh(catalog:V15RetailCatalog)->Self{
        var result=Self()
        result.stock=catalog.products.map{.init(id:$0.id,quantity:$0.stock)}
            .sorted{$0.id<$1.id}
        return result
    }
    func available(_ id:String)->Int{stock.first{$0.id==id}?.quantity ?? 0}
    func available(_ id:String,context:V15RetailStockContext,catalog:V15RetailCatalog)->Int{
        context.isPavilion ? available(id):(outletBook ?? .init()).available(id,context:context,catalog:catalog)
    }
    func owned(_ id:String)->Int{inventory.first{$0.id==id}?.quantity ?? 0}
    var ownedUnits:Int{inventory.reduce(0){$0+$1.quantity}}
    func valid(catalog:V15RetailCatalog)->Bool{
        guard schema==1,revision<=1_000_000_000,
              stock.count<=catalog.products.count,inventory.count<=catalog.products.count,
              stock.allSatisfy({$0.valid}),inventory.allSatisfy({$0.valid}),
              Set(stock.map{$0.id}).count==stock.count,
              Set(inventory.map{$0.id}).count==inventory.count,
              (0...Self.maxCumulative).contains(soldUnits),
              (0...soldUnits).contains(consumedUnits),
              (0...Self.maxCumulative).contains(spent),
              ownedUnits<=Self.maxUnits,ownedUnits==soldUnits-consumedUnits,
              receipts.count<=Self.maxReceipts,
              receipts.allSatisfy({$0.valid && $0.id<=revision && ($0.returnedAt.map{$0<=revision} ?? true)}),
              zip(receipts,receipts.dropFirst()).allSatisfy({$0.0.id<$0.1.id}),
              receipts.filter{!$0.returned}.reduce(0,{$0+$1.total})<=spent else{return false}
        for row in stock{
            guard let product=catalog.product(row.id),row.quantity<=product.stock else{return false}
        }
        for row in inventory{
            guard let product=catalog.product(row.id),row.quantity<=product.maxOwned else{return false}
        }
        for receipt in receipts{
            guard receipt.lines.allSatisfy({line in
                catalog.product(line.id)?.price==line.unitPrice
            }) else{return false}
        }
        let initial=catalog.products.reduce(0){$0+$1.stock}
        let remaining=stock.reduce(0){$0+$1.quantity}
        let book=outletBook ?? .init()
        return book.valid(catalog:catalog) && initial-remaining+book.lifetimeSold==soldUnits
    }
    private static func setting(_ list:[V15RetailQuantity],id:String,count:Int)->[V15RetailQuantity]{
        var rows=list.filter{$0.id != id}
        if count>0{rows.append(.init(id:id,quantity:count))}
        return rows.sorted{$0.id<$1.id}
    }
    mutating func buy(_ quote:V15RetailQuote,catalog:V15RetailCatalog,credits:Int)throws->V15RetailReceipt{
        guard valid(catalog:catalog),quote.revision==revision else{throw V15RetailError.stale}
        guard revision<1_000_000_000,quote.valid else{throw V15RetailError.invalid}
        guard credits>=quote.total else{throw V15RetailError.credits}
        guard ownedUnits+quote.units<=Self.maxUnits,
              soldUnits<=Self.maxCumulative-quote.units,
              spent<=Self.maxCumulative-quote.total else{throw V15RetailError.capacity}
        var next=self
        for line in quote.lines{
            guard let product=catalog.product(line.id),product.price==line.unitPrice else{
                throw V15RetailError.catalog
            }
            guard line.quantity<=available(line.id,context:quote.context,catalog:catalog) else{throw V15RetailError.stock}
            guard owned(line.id)+line.quantity<=product.maxOwned else{throw V15RetailError.capacity}
            if quote.context.isPavilion{next.stock=Self.setting(next.stock,id:line.id,count:available(line.id)-line.quantity)}
            next.inventory=Self.setting(next.inventory,id:line.id,count:owned(line.id)+line.quantity)
        }
        if !quote.context.isPavilion{
            var book=next.outletBook ?? .init()
            try book.deduct(quote.lines,context:quote.context,catalog:catalog)
            next.outletBook=book
        }
        next.revision+=1
        next.soldUnits+=quote.units
        next.spent+=quote.total
        let receipt=V15RetailReceipt(id:next.revision,lines:quote.lines,total:quote.total,outlet:quote.context.isPavilion ? nil:quote.context.outlet,period:quote.context.isPavilion ? nil:quote.context.period)
        next.receipts.append(receipt)
        if next.receipts.count>Self.maxReceipts{next.receipts.removeFirst()}
        guard next.valid(catalog:catalog) else{throw V15RetailError.invalid}
        self=next
        return receipt
    }
    /// Only an intact latest transaction is reversible. Any later purchase
    /// or item consumption invalidates its refund eligibility. This avoids
    /// pretending fungible inventory can be matched to a consumed receipt.
    func refundable(context:V15RetailStockContext,catalog:V15RetailCatalog)->V15RetailReceipt?{
        guard valid(catalog:catalog),context.valid,revision<1_000_000_000,
              let receipt=receipts.last,!receipt.returned,receipt.id==revision,
              receipt.outlet==(context.isPavilion ? nil:context.outlet),
              receipt.period==(context.isPavilion ? nil:context.period),
              receipt.lines.allSatisfy({owned($0.id)>=$0.quantity}) else{return nil}
        if !context.isPavilion{
            guard let outlet=outletBook?.outlet(context.outlet),outlet.period==context.period else{return nil}
        }
        return receipt
    }
    mutating func refund(id:UInt64,context:V15RetailStockContext,catalog:V15RetailCatalog)throws->V15RetailReceipt{
        guard var receipt=refundable(context:context,catalog:catalog),receipt.id==id else{
            throw V15RetailError.stale
        }
        var next=self
        for line in receipt.lines{
            guard let item=catalog.product(line.id) else{throw V15RetailError.catalog}
            next.inventory=Self.setting(next.inventory,id:line.id,count:owned(line.id)-line.quantity)
            if context.isPavilion{
                let restored=available(line.id)+line.quantity
                guard restored<=item.stock else{throw V15RetailError.invalid}
                next.stock=Self.setting(next.stock,id:line.id,count:restored)
            }
        }
        if !context.isPavilion{
            guard var book=outletBook else{throw V15RetailError.invalid}
            try book.restore(receipt.lines,context:context,catalog:catalog)
            next.outletBook=book
        }
        next.revision+=1
        next.soldUnits-=receipt.units
        next.spent-=receipt.total
        receipt.returnedAt=next.revision
        next.receipts[next.receipts.count-1]=receipt
        guard next.valid(catalog:catalog) else{throw V15RetailError.invalid}
        self=next
        return receipt
    }
    // Consuming a purchased refreshment is a fictional game-state action,
    // not a claim about nutrition or physical health.
    mutating func consume(_ id:String,catalog:V15RetailCatalog)throws{
        guard valid(catalog:catalog),revision<1_000_000_000,
              let product=catalog.product(id),product.department != .household,
              owned(id)>0 else{throw V15RetailError.unavailable}
        var next=self
        next.inventory=Self.setting(inventory,id:id,count:owned(id)-1)
        next.consumedUnits+=1
        next.revision+=1
        guard next.valid(catalog:catalog) else{throw V15RetailError.invalid}
        self=next
    }
}
struct V15RetailQuote:Equatable {
    let revision:UInt64
    let lines:[V15RetailLine]
    var context:V15RetailStockContext = .pavilion
    var total:Int{lines.reduce(0){$0+$1.total}}
    var units:Int{lines.reduce(0){$0+$1.quantity}}
    var valid:Bool{
        context.valid && revision<=1_000_000_000 && (1...16).contains(lines.count) &&
        lines.allSatisfy{$0.valid} && Set(lines.map{$0.id}).count==lines.count &&
        units<=30 && (1...3000).contains(total)
    }
}
struct V15RetailCart:Equatable {
    private(set) var entries:[V15RetailQuantity]=[]
    static let maxUnits=30
    var units:Int{entries.reduce(0){$0+$1.quantity}}
    var empty:Bool{entries.isEmpty}
    func quantity(_ id:String)->Int{entries.first{$0.id==id}?.quantity ?? 0}
    func price(catalog:V15RetailCatalog)->Int{
        entries.reduce(0){$0+(catalog.product($1.id)?.price ?? 0)*$1.quantity}
    }
    mutating func add(_ product:V15RetailProduct,account:V15RetailAccount,context:V15RetailStockContext = .pavilion,catalog:V15RetailCatalog?=nil)throws{
        let count=quantity(product.id)
        let stock=catalog.map{account.available(product.id,context:context,catalog:$0)} ?? account.available(product.id)
        guard context.valid,(context.isPavilion || catalog != nil),count<stock else{throw V15RetailError.stock}
        guard units<Self.maxUnits,account.ownedUnits+units<V15RetailAccount.maxUnits,
              account.owned(product.id)+count<product.maxOwned else{throw V15RetailError.capacity}
        var next=entries.filter{$0.id != product.id}
        next.append(.init(id:product.id,quantity:count+1))
        entries=next.sorted{$0.id<$1.id}
    }
    mutating func remove(_ id:String)throws{
        let count=quantity(id)
        guard count>0 else{throw V15RetailError.unavailable}
        entries.removeAll{$0.id==id}
        if count>1{entries.append(.init(id:id,quantity:count-1));entries.sort{$0.id<$1.id}}
    }
    mutating func clear(){entries=[]}
    func quote(catalog:V15RetailCatalog,account:V15RetailAccount,context:V15RetailStockContext = .pavilion)throws->V15RetailQuote{
        guard !empty,account.valid(catalog:catalog) else{throw V15RetailError.unavailable}
        var lines=[V15RetailLine]()
        for entry in entries{
            guard let product=catalog.product(entry.id) else{throw V15RetailError.catalog}
            guard entry.quantity<=account.available(entry.id,context:context,catalog:catalog) else{throw V15RetailError.stock}
            guard entry.quantity+account.owned(entry.id)<=product.maxOwned else{throw V15RetailError.capacity}
            lines.append(.init(id:entry.id,quantity:entry.quantity,unitPrice:product.price))
        }
        let value=V15RetailQuote(revision:account.revision,lines:lines,context:context)
        guard value.valid,account.ownedUnits+value.units<=V15RetailAccount.maxUnits else{
            throw V15RetailError.capacity
        }
        return value
    }
}
