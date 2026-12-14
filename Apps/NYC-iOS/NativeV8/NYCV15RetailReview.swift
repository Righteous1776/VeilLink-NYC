import Foundation

/// An unpaid proposal is a view of a single admitted store session, not a
/// transaction. The runtime must still validate and atomically commit it.
enum V15RetailReviewKind:Equatable{
    case purchase(V15RetailQuote)
    case refund(V15RetailReceipt)
    case use(String)
}
struct V15RetailReview:Equatable{
    let confirmationID:UInt64
    let kind:V15RetailReviewKind
    let lease:V15RetailLease
    let profileRevision:UInt64
    let accountRevision:UInt64
    let balance:Int
    let hp:Int
    let ownedUnits:Int
    let projectedBalance:Int
    let projectedHP:Int
    let projectedUnits:Int
    var context:V15RetailStockContext{lease.context}
    var transactionAmount:Int{
        switch kind{
        case .purchase(let quote):return quote.total
        case .refund(let receipt):return receipt.total
        case .use:return 0
        }
    }
    var action:V15RetailInteraction{
        switch kind{
        case .purchase:return .checkout
        case .refund(let receipt):return .refund(receipt.id)
        case .use(let id):return .consume(id)
        }
    }
    var lines:[V15RetailLine]{
        switch kind{
        case .purchase(let quote):return quote.lines
        case .refund(let receipt):return receipt.lines
        case .use:return []
        }
    }
    /// Recompute the exact transaction on a copy. Never mutate the wallet,
    /// inventory or stock while the confirmation screen is visible.
    static func prepare(action:V15RetailInteraction,session:V15RetailSession,
                        profileRevision:UInt64,confirmationID:UInt64,account:V15RetailAccount,
                        catalog:V15RetailCatalog,credits:Int,hp:Int,
                        eligible:Bool)throws->Self{
        guard eligible,let lease=session.lease,lease.station == .checkout,
              lease.context==session.context,profileRevision<=1_000_000_000,confirmationID>0,
              account.valid(catalog:catalog),(0...100000).contains(credits),
              (0...100).contains(hp) else{throw V15RetailError.unavailable}
        var copy=account
        let kind:V15RetailReviewKind
        var balance=credits,nextHP=hp
        switch action{
        case .checkout:
            let quote=try session.checkout(catalog:catalog,account:account,eligible:eligible)
            let receipt=try copy.buy(quote,catalog:catalog,credits:credits)
            balance-=receipt.total
            kind = .purchase(quote)
        case .refund(let id):
            guard session.canRefund(eligible:eligible),
                  let receipt=account.refundable(context:session.context,catalog:catalog),
                  receipt.id==id else{throw V15RetailError.stale}
            let returned=try copy.refund(id:id,context:session.context,catalog:catalog)
            guard balance<=100000-returned.total else{throw V15RetailError.capacity}
            balance+=returned.total
            kind = .refund(receipt)
        case .consume(let id):
            guard session.canConsume(eligible:eligible),hp>0,hp<100
            else{throw V15RetailError.unavailable}
            try copy.consume(id,catalog:catalog)
            nextHP=min(100,hp+10)
            kind = .use(id)
        default:throw V15RetailError.unavailable
        }
        return .init(confirmationID:confirmationID,kind:kind,lease:lease,profileRevision:profileRevision,
            accountRevision:account.revision,balance:credits,hp:hp,ownedUnits:account.ownedUnits,
            projectedBalance:balance,projectedHP:nextHP,projectedUnits:copy.ownedUnits)
    }
}
/// Main/UI-owner confirmation gate. Invalidating a proposal does not change
/// the paid ledger. Repeated button events cannot consume one approval twice.
struct V15RetailReviewGate{
    private(set) var pending:V15RetailReview?
    private var lastID:UInt64=0
    var nextID:UInt64?{lastID<UInt64.max ? lastID+1:nil}
    mutating func begin(_ value:V15RetailReview)throws{
        guard pending==nil,value.confirmationID==nextID else{throw V15RetailError.stale}
        lastID=value.confirmationID
        pending=value
    }
    mutating func cancel(){pending=nil}
    mutating func reconcile(lease:V15RetailLease?,revision:UInt64,accountRevision:UInt64,
                            balance:Int,hp:Int,eligible:Bool){
        guard let value=pending else{return}
        if !eligible || lease != value.lease || revision != value.profileRevision ||
            accountRevision != value.accountRevision || balance != value.balance || hp != value.hp{
            pending=nil
        }
    }
    mutating func consume(_ value:V15RetailReview)throws->V15RetailReview{
        guard let pending,pending==value else{self.pending=nil;throw V15RetailError.stale}
        self.pending=nil
        return pending
    }
}
