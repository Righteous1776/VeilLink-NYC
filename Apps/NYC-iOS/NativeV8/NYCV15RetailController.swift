import Foundation

enum V15RetailButton:Hashable {
    case left,right,up,down,confirm,back,remove
}
enum V15RetailCommand:Equatable {
    case move(Int),confirm,back,remove
}
struct V15RetailController {
    private var armed=false
    private var held=Set<V15RetailButton>()
    private(set) var index=0
    private(set) var focusedID:String?
    mutating func reset(){
        armed=false
        held=[]
        index=0
        focusedID=nil
    }
    /// Suspend held input without moving the focus. A disconnected or
    /// touch-owned controller must produce a neutral sample before acting.
    mutating func suspend(){armed=false;held=[]}
    mutating func normalize(_ count:Int){
        index=count>0 ? max(0,min(count-1,index)):0
    }
    /// Reconcile by semantic row identity, not a transient list index. The
    /// basket, receipt and supplies lists can shrink during a transaction.
    mutating func reconcile(_ rows:[V15RetailControlRow]){
        guard !rows.isEmpty else{index=0;focusedID=nil;return}
        if let focusedID,let next=rows.firstIndex(where:{$0.id==focusedID}){
            index=next
        }else{normalize(rows.count)}
        focusedID=rows[index].id
    }
    mutating func poll(_ buttons:Set<V15RetailButton>,eligible:Bool,rows:[V15RetailControlRow])->V15RetailCommand?{
        reconcile(rows)
        guard eligible else{suspend();return nil}
        let command=poll(buttons,eligible:true,count:rows.count)
        focusedID=rows.indices.contains(index) ? rows[index].id:nil
        return command
    }
    mutating func poll(_ buttons:Set<V15RetailButton>,eligible:Bool,count:Int)->V15RetailCommand?{
        guard eligible else{reset();return nil}
        normalize(count)
        if buttons.isEmpty{armed=true;held=[];return nil}
        guard armed else{return nil}
        let edges=buttons.subtracting(held)
        held=buttons
        if edges.contains(.back){return .back}
        if edges.contains(.remove){return .remove}
        if edges.contains(.confirm){return .confirm}
        let delta:Int
        if edges.contains(.up){delta = -1}
        else if edges.contains(.down){delta = 1}
        else if edges.contains(.left){delta = -1}
        else if edges.contains(.right){delta = 1}
        else{return nil}
        if count>0{index=(index+delta+count)%count}
        return .move(delta)
    }
}
struct V15RetailControlRow:Equatable,Identifiable{
    let id:String
    let action:V15RetailInteraction
    let removal:V15RetailInteraction?
    var enabled:Bool
}
enum V15RetailControls{
    static func rows(station:V15RetailStation,catalog:V15RetailCatalog,
                     account:V15RetailAccount,cart:V15RetailCart,credits:Int,context:V15RetailStockContext = .pavilion,hp:Int=100)->[V15RetailControlRow]{
        switch station{
        case .shelf(let department):
            return catalog.products(in:department).map{product in
                let quantity=cart.quantity(product.id)
                let enabled=quantity<account.available(product.id,context:context,catalog:catalog) &&
                    account.owned(product.id)+quantity<product.maxOwned &&
                    cart.units<V15RetailCart.maxUnits &&
                    account.ownedUnits+cart.units<V15RetailAccount.maxUnits
                return .init(id:product.id,action:.add(product.id),
                             removal:quantity>0 ? .remove(product.id):nil,enabled:enabled)
            }
        case .checkout:
            var rows=cart.entries.map{entry in
                V15RetailControlRow(id:"cart-"+entry.id,action:.remove(entry.id),
                                   removal:.remove(entry.id),enabled:true)
            }
            if !cart.empty{
                rows.append(.init(id:"checkout",action:.checkout,removal:nil,
                                  enabled:cart.price(catalog:catalog)<=credits))
                rows.append(.init(id:"clear",action:.clear,removal:nil,enabled:true))
            }else if let receipt=account.refundable(context:context,catalog:catalog){
                rows.append(.init(id:"refund",action:.refund(receipt.id),removal:nil,enabled:true))
            }
            for row in account.inventory{
                guard let product=catalog.product(row.id),product.department != .household else{continue}
                rows.append(.init(id:"use-"+row.id,action:.consume(row.id),removal:nil,
                                  enabled:hp>0 && hp<100))
            }
            return rows
        }
    }
}
