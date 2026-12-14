import SwiftUI

/// The UI owner holds an unpaid basket. All paid goods and the credit ledger
/// remain in the existing CityPlay-v1 profile, in one atomic transaction.
final class V15RetailModel:ObservableObject {
    @Published private(set) var station:V15RetailStation?
    @Published private(set) var active:V15RetailStation?
    @Published private(set) var cart=V15RetailCart()
    @Published private(set) var account:V15RetailAccount?
    @Published private(set) var credits=0
    @Published private(set) var selection=0
    @Published private(set) var focusedRowID:String?
    @Published private(set) var error:V15RetailError?
    @Published private(set) var lastReceipt:V15RetailReceipt?
    @Published private(set) var wellbeing=100
    @Published private(set) var review:V15RetailReview?
    private var reviewGate=V15RetailReviewGate()
    @Published private(set) var context:V15RetailStockContext = .pavilion
    let catalog:V15RetailCatalog?=try? .standard()
    private var session=V15RetailSession()
    private var controller=V15RetailController()
    private weak var play:V15PlayModel?
    private var activeEligible=false
    var rows:[V15RetailControlRow]{
        guard let catalog,let account,let active else{return []}
        return V15RetailControls.rows(station:active,catalog:catalog,account:account,cart:cart,credits:credits,context:context,hp:wellbeing)
    }
    var basketTotal:Int{catalog.map{cart.price(catalog:$0)} ?? 0}
    var basketUnits:Int{cart.units}
    var ownedUnits:Int{account?.ownedUnits ?? 0}
    var visualStock:V15RetailDisplayStock?{
        guard let account,let catalog else{return nil}
        return .init(rows:catalog.products.map{($0.id,account.available($0.id,context:context,catalog:catalog))})
    }
    func connect(_ play:V15PlayModel){
        self.play=play
        sync()
    }
    func sync(){
        guard let profile=play?.snapshot?.profile,let catalog else{
            if account != nil{account=nil}
            cancelReview()
            return
        }
        let next=profile.retail ?? .fresh(catalog:catalog)
        if account != next{account=next}
        if credits != profile.balance{credits=profile.balance}
        if wellbeing != profile.activity.wellbeing.hp{wellbeing=profile.activity.wellbeing.hp}
        reviewGate.reconcile(lease:session.lease,revision:profile.revision,accountRevision:next.revision,
            balance:profile.balance,hp:wellbeing,eligible:activeEligible)
        if review != reviewGate.pending{review=reviewGate.pending}
        reconcileFocus()
    }
    func observe(_ observation:V15RetailObservation,eligible:Bool){
        session.observe(observation)
        sync()
        if active != nil && session.lease==nil{close()}
        publish(now:ProcessInfo.processInfo.systemUptime,eligible:eligible)
    }
    func refresh(eligible:Bool){
        sync()
        if active==nil{
            publish(now:ProcessInfo.processInfo.systemUptime,eligible:eligible)
        }
    }
    private func publish(now:Double,eligible:Bool){
        let next=session.available(now:now,eligible:eligible && account != nil)
        if station != next{station=next}
        if cart != session.cart{cart=session.cart}
        if active != session.station{active=session.station}
        if context != session.context{context=session.context}
        reconcileFocus()
    }
    func begin(eligible:Bool)->Bool{
        sync()
        guard account != nil,session.open(now:ProcessInfo.processInfo.systemUptime,eligible:eligible) else{return false}
        activeEligible=true
        cancelReview()
        lastReceipt=nil
        error=nil
        controller.reset()
        selection=0
        publish(now:ProcessInfo.processInfo.systemUptime,eligible:false)
        return true
    }
    func resetController(){controller.suspend();cancelReview();reconcileFocus()}
    private func reconcileFocus(){
        controller.reconcile(rows)
        if selection != controller.index{selection=controller.index}
        if focusedRowID != controller.focusedID{focusedRowID=controller.focusedID}
    }
    func close(){
        session.close()
        cancelReview()
        activeEligible=false
        controller.reset()
        selection=0
        error=nil
        publish(now:ProcessInfo.processInfo.systemUptime,eligible:false)
    }
    func invalidate(dropCart:Bool){
        session.invalidate(dropCart:dropCart)
        cancelReview()
        activeEligible=false
        controller.reset()
        selection=0
        lastReceipt=nil
        error=nil
        publish(now:ProcessInfo.processInfo.systemUptime,eligible:false)
    }
    func setModalEligible(_ value:Bool,epoch:UInt64){
        activeEligible=value && session.lease?.epoch==epoch
        if !activeEligible && active != nil{close()}
    }
    func cancelReview(){
        reviewGate.cancel()
        if review != nil{review=nil}
    }
    private func proposal(_ action:V15RetailInteraction,confirmationID:UInt64)throws->V15RetailReview{
        guard activeEligible,let catalog,let profile=play?.snapshot?.profile else{throw V15RetailError.unavailable}
        return try V15RetailReview.prepare(action:action,session:session,profileRevision:profile.revision,confirmationID:confirmationID,
            account:profile.retail ?? .fresh(catalog:catalog),catalog:catalog,credits:profile.balance,
            hp:profile.activity.wellbeing.hp,eligible:activeEligible)
    }
    func confirmReview(_ expected:V15RetailReview){
        guard let catalog,let play else{cancelReview();return}
        do{
            let current=try proposal(expected.action,confirmationID:expected.confirmationID)
            guard current==expected else{throw V15RetailError.stale}
            let approved=try reviewGate.consume(expected)
            review=nil
            switch approved.kind{
            case .purchase(let quote):
                lastReceipt=try play.checkoutRetail(quote,catalog:catalog)
                session.didCheckout()
            case .refund(let receipt):
                lastReceipt=try play.refundRetail(receipt.id,context:approved.context,catalog:catalog)
            case .use(let id):
                try play.useRetail(id,catalog:catalog)
            }
            error=nil
        }catch let failure as V15RetailError{cancelReview();error=failure}
        catch{cancelReview();self.error = .protectedSave}
        sync()
        publish(now:ProcessInfo.processInfo.systemUptime,eligible:false)
    }
    func perform(_ action:V15RetailInteraction){
        sync()
        guard activeEligible,let catalog,let account,play != nil else{return}
        if action == .close{close();return}
        guard review==nil else{return}
        do{
            switch action{
            case .add(let id):
                try session.add(id,catalog:catalog,account:account,eligible:activeEligible)
            case .remove(let id):
                try session.remove(id,catalog:catalog,eligible:activeEligible)
            case .clear:
                try session.clear(eligible:activeEligible)
            case .checkout,.consume,.refund:
                guard let id=reviewGate.nextID else{throw V15RetailError.capacity}
                let value=try proposal(action,confirmationID:id)
                try reviewGate.begin(value)
                review=value
            case .close:break
            }
            error=nil
        }catch let failure as V15RetailError{error=failure}
        catch{self.error = .protectedSave}
        sync()
        publish(now:ProcessInfo.processInfo.systemUptime,eligible:false)
    }
    func poll(_ buttons:Set<V15RetailButton>,eligible:Bool){
        let current=rows
        if buttons.count>1{controller.suspend();return}
        let command=controller.poll(buttons,eligible:eligible && activeEligible,rows:current)
        reconcileFocus()
        guard let command else{return}
        if let review{
            switch command{
            case .confirm:confirmReview(review)
            case .back:cancelReview()
            case .move,.remove:break
            }
            return
        }
        switch command{
        case .move:break
        case .back:close()
        case .confirm:
            if current.indices.contains(selection),current[selection].enabled{perform(current[selection].action)}
        case .remove:
            if current.indices.contains(selection),let removal=current[selection].removal{perform(removal)}
        }
    }
}
enum V15RetailCopy {
    static func station(_ station:V15RetailStation,chinese:Bool)->String{
        switch station{
        case .shelf(let department):return chinese ? department.chinese:department.title
        case .checkout:return chinese ? "收银柜台":"Checkout counter"
        }
    }
    static func color(_ value:UInt32)->Color{
        Color(red:Double((value>>16)&255)/255,
              green:Double((value>>8)&255)/255,
              blue:Double(value&255)/255)
    }
    static func error(_ error:V15RetailError,chinese:Bool)->String{
        switch error{
        case .catalog:return chinese ? "商品目录无效":"Invalid product catalogue"
        case .layout:return chinese ? "商店布局未通过校验":"Store layout invalid"
        case .unavailable:return chinese ? "当前位置或状态不可操作":"Unavailable in current location or state"
        case .stale:return chinese ? "库存报价已变化，请重新确认":"Stock quote changed; confirm again"
        case .capacity:return chinese ? "购物篮或随身库存已满":"Basket or inventory capacity reached"
        case .stock:return chinese ? "商品库存不足":"Insufficient stock"
        case .credits:return chinese ? "游戏积分不足":"Insufficient game credits"
        case .invalid:return chinese ? "交易数据校验失败":"Invalid transaction"
        case .protectedSave:return chinese ? "存档写入失败，未扣款":"Save failed; credits not deducted"
        }
    }
}
