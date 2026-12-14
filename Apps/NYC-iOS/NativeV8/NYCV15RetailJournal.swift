import Foundation

/// Read-only city economy view. It distinguishes lifetime net spending from
/// retained receipt detail; old evicted detail must never be reconstructed.
enum V15RetailJournalFilter:String,CaseIterable{
    case all,paid,returned
}
enum V15RetailJournalOrder:String,CaseIterable{
    case newest,oldest,highestTotal
}
struct V15RetailJournalQuery:Equatable{
    var filter:V15RetailJournalFilter = .all
    var order:V15RetailJournalOrder = .newest
    var outlet:String?
    var productID:String?
    func matches(_ receipt:V15RetailReceipt)->Bool{
        switch filter{
        case .all:break
        case .paid:if receipt.returned{return false}
        case .returned:if !receipt.returned{return false}
        }
        if let outlet,(receipt.outlet ?? "pavilion") != outlet{return false}
        if let productID,!receipt.lines.contains(where:{$0.id==productID}){return false}
        return true
    }
}
struct V15RetailJournalOutlet:Identifiable,Equatable{
    let id:String
    let receiptCount:Int
    let retainedPaid:Int
    let retainedReturned:Int
    let currentPeriod:UInt64?
    let replenishments:Int?
}
struct V15RetailJournalProduct:Identifiable,Equatable{
    let id:String
    let title,chinese:String
    let department:V15RetailDepartment
    let owned:Int
    let retainedPaidUnits:Int
    let retainedReturnedUnits:Int
    let retainedPaidCredits:Int
}
struct V15RetailJournalSnapshot:Equatable{
    let accountRevision:UInt64
    let balance:Int
    let spent:Int
    let sold,consumed,owned:Int
    let retainedPaid,retainedReturned,unattributedSpent:Int
    let receipts:[V15RetailReceipt]
    let outlets:[V15RetailJournalOutlet]
    let products:[V15RetailJournalProduct]
    var filteredCount:Int{receipts.count}
    var retainedCount:Int{outlets.reduce(0){$0+$1.receiptCount}}
    static func make(account:V15RetailAccount,catalog:V15RetailCatalog,
                     balance:Int,query:V15RetailJournalQuery)throws->Self{
        guard account.valid(catalog:catalog),(0...100000).contains(balance) else{throw V15RetailError.invalid}
        if let outlet=query.outlet{
            guard V15RetailStockContext(outlet:outlet,period:0).valid else{throw V15RetailError.invalid}
        }
        if let productID=query.productID{
            guard catalog.product(productID) != nil else{throw V15RetailError.catalog}
        }
        let retainedPaid=account.receipts.filter{!$0.returned}.reduce(0){$0+$1.total}
        let retainedReturned=account.receipts.filter{$0.returned}.reduce(0){$0+$1.total}
        guard retainedPaid<=account.spent else{throw V15RetailError.invalid}
        let grouped=Dictionary(grouping:account.receipts){$0.outlet ?? "pavilion"}
        let knownOutlets=Set(grouped.keys).union(account.outletBook?.outlets.map(\.id) ?? [])
        let outlets=knownOutlets.sorted().map{id in
            let receipts=grouped[id] ?? []
            let stock=account.outletBook?.outlet(id)
            return V15RetailJournalOutlet(id:id,receiptCount:receipts.count,
                retainedPaid:receipts.filter{!$0.returned}.reduce(0){$0+$1.total},
                retainedReturned:receipts.filter{$0.returned}.reduce(0){$0+$1.total},
                currentPeriod:stock?.period,replenishments:stock?.replenishments)
        }
        let products=catalog.products.map{product in
            let retained=account.receipts.flatMap{receipt in
                receipt.lines.filter{$0.id==product.id}.map{(line:$0,returned:receipt.returned)}
            }
            return V15RetailJournalProduct(id:product.id,title:product.title,chinese:product.chinese,
                department:product.department,owned:account.owned(product.id),
                retainedPaidUnits:retained.filter{!$0.returned}.reduce(0){$0+$1.line.quantity},
                retainedReturnedUnits:retained.filter{$0.returned}.reduce(0){$0+$1.line.quantity},
                retainedPaidCredits:retained.filter{!$0.returned}.reduce(0){$0+$1.line.total})
        }.filter{$0.owned>0 || $0.retainedPaidUnits>0 || $0.retainedReturnedUnits>0}
        let receipts=account.receipts.filter(query.matches).sorted{a,b in
            switch query.order{
            case .newest:return a.id>b.id
            case .oldest:return a.id<b.id
            case .highestTotal:return a.total==b.total ? a.id>b.id:a.total>b.total
            }
        }
        return .init(accountRevision:account.revision,balance:balance,spent:account.spent,
            sold:account.soldUnits,consumed:account.consumedUnits,owned:account.ownedUnits,
            retainedPaid:retainedPaid,retainedReturned:retainedReturned,unattributedSpent:account.spent-retainedPaid,
            receipts:receipts,outlets:outlets,products:products)
    }
}

/// A cursor holds a semantic receipt identity. Changes to filters, retained
/// history or order can never accidentally open a different receipt by index.
struct V15RetailJournalCursor:Equatable{
    private(set) var receiptID:UInt64?
    mutating func reconcile(_ receipts:[V15RetailReceipt]){
        if let receiptID,receipts.contains(where:{$0.id==receiptID}){return}
        receiptID=receipts.first?.id
    }
    mutating func move(_ delta:Int,receipts:[V15RetailReceipt]){
        reconcile(receipts)
        guard delta == -1 || delta == 1,let receiptID,
              let i=receipts.firstIndex(where:{$0.id==receiptID}),!receipts.isEmpty else{return}
        self.receiptID=receipts[(i+delta+receipts.count)%receipts.count].id
    }
    mutating func select(_ id:UInt64,receipts:[V15RetailReceipt]){
        guard receipts.contains(where:{$0.id==id}) else{return}
        receiptID=id
    }
    func selected(_ receipts:[V15RetailReceipt])->V15RetailReceipt?{
        receipts.first{$0.id==receiptID}
    }
}
