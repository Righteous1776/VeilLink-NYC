import Foundation

/// Transaction boundary used by the original city profile owner.
/// A UI preview is not a paid transaction; re-evaluate the exact projected
/// state against the authoritative runtime immediately before its atomic save.
struct V15RetailCommittedReview:Equatable{
    let event:V15PlayEvent
    let receipt:V15RetailReceipt?
    let revision:UInt64
}
struct V15RetailCommitProjection:Equatable{
    let account:V15RetailAccount
    let balance,hp:Int
    let receipt:V15RetailReceipt?
    let event:V15PlayEvent

    static func evaluate(_ review:V15RetailReview,profile:V15PlayProfile,
                         catalog:V15RetailCatalog)throws->Self{
        guard profile.valid,profile.revision==review.profileRevision,
              profile.revision<1_000_000_000,review.confirmationID>0,
              review.lease.station == .checkout,review.lease.epoch>0,
              review.lease.frame>0,review.lease.generation>0,review.context.valid,
              profile.balance==review.balance,profile.activity.wellbeing.hp==review.hp
        else{throw V15RetailError.stale}
        let current=profile.retail ?? .fresh(catalog:catalog)
        guard current.valid(catalog:catalog),current.revision==review.accountRevision,
              current.ownedUnits==review.ownedUnits else{throw V15RetailError.stale}
        var account=current
        var balance=profile.balance,hp=profile.activity.wellbeing.hp
        let receipt:V15RetailReceipt?
        let event:V15PlayEvent
        switch review.kind{
        case .purchase(let quote):
            guard quote.context==review.context,quote.revision==current.revision
            else{throw V15RetailError.stale}
            let paid=try account.buy(quote,catalog:catalog,credits:balance)
            guard profile.lifetimeSpent<=1_000_000-paid.total else{throw V15RetailError.capacity}
            balance-=paid.total
            receipt=paid
            event = .retailPurchased(paid.total)
        case .refund(let original):
            guard current.refundable(context:review.context,catalog:catalog)==original
            else{throw V15RetailError.stale}
            let returned=try account.refund(id:original.id,context:review.context,catalog:catalog)
            guard profile.lifetimeSpent>=returned.total else{throw V15RetailError.invalid}
            balance+=returned.total
            receipt=returned
            event = .retailRefunded(returned.total)
        case .use(let id):
            guard hp>0,hp<100 else{throw V15RetailError.unavailable}
            try account.consume(id,catalog:catalog)
            hp=min(100,hp+10)
            receipt=nil
            event = .retailUsed
        }
        guard balance==review.projectedBalance,hp==review.projectedHP,
              account.ownedUnits==review.projectedUnits,(0...100000).contains(balance)
        else{throw V15RetailError.stale}
        return .init(account:account,balance:balance,hp:hp,receipt:receipt,event:event)
    }
}
extension V15PlayRuntime{
    /// Must be invoked only by the existing UI owner after consuming an
    /// admitted store review. No second save file or independent wallet.
    func commitRetailReview(_ review:V15RetailReview,catalog:V15RetailCatalog)throws->V15RetailCommittedReview{
        let projection=try V15RetailCommitProjection.evaluate(review,profile:profile,catalog:catalog)
        switch review.kind{
        case .purchase(let quote):
            _=try checkoutRetail(quote,catalog:catalog)
        case .refund(let original):
            _=try refundRetail(original.id,context:review.context,catalog:catalog)
        case .use(let id):
            try useRetail(id,catalog:catalog)
        }
        // The single original save transaction above is authoritative. Do
        // not throw a second post-commit error that could misreport payment.
        return .init(event:projection.event,receipt:projection.receipt,revision:profile.revision)
    }
}
