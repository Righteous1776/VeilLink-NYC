import SwiftUI

/// Context panel for the physical shelf or counter currently admitted by
/// the native indoor renderer. No independent scene and no remote shopping.
struct V15RetailPanel:View{
    @ObservedObject var model:V15RetailModel
    let chinese:Bool
    let controller:Bool
    let close:()->Void
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        ZStack{
            Color.black.opacity(0.42).ignoresSafeArea()
            if let review=model.review,let catalog=model.catalog{
                V15RetailReviewPanel(review:review,catalog:catalog,chinese:chinese,controller:controller,
                    confirm:{model.confirmReview(review)},cancel:{model.cancelReview()})
            }else if let station=model.active,let account=model.account,let catalog=model.catalog{
                VStack(alignment:.leading,spacing:10){
                    header(station)
                    V15RetailWalletView(credits:model.credits,total:model.basketTotal,
                                       units:model.basketUnits,chinese:chinese)
                    ScrollViewReader{proxy in
                    ScrollView{
                        VStack(alignment:.leading,spacing:8){
                            switch station{
                            case .shelf(let department):
                                V15RetailShelfPanel(model:model,department:department,account:account,
                                                   catalog:catalog,chinese:chinese,controller:controller)
                            case .checkout:
                                V15RetailCheckoutPanel(model:model,account:account,catalog:catalog,
                                                      chinese:chinese,controller:controller)
                            }
                            if let error=model.error{
                                Label(V15RetailCopy.error(error,chinese:chinese),
                                      systemImage:"exclamationmark.circle")
                                    .font(.caption).foregroundColor(.orange)
                                    .accessibilityIdentifier("nyc.v15.retail.error")
                            }
                        }
                        .frame(maxWidth:.infinity,alignment:.leading)
                    }
                    .onAppear{if controller,let id=model.focusedRowID{proxy.scrollTo(id,anchor:.center)}}
                    .onChange(of:model.focusedRowID){id in
                        guard controller,let id else{return}
                        withAnimation(.easeOut(duration:0.15)){proxy.scrollTo(id,anchor:.center)}
                    }
                    .onChange(of:controller){enabled in
                        if enabled,let id=model.focusedRowID{proxy.scrollTo(id,anchor:.center)}
                    }
                    }
                    HStack{
                        if controller{
                            Text(tr("D-pad: select · A: confirm · X: remove · B: close",
                                    "方向键选择 · A 确认 · X 移除 · B 退出"))
                                .font(.caption2).foregroundColor(.secondary)
                        }else{
                            Text(tr("Offline game credits only","仅使用离线游戏积分"))
                                .font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(tr("Back to store","返回商店"),action:close)
                            .buttonStyle(.borderedProminent).tint(.mint)
                            .accessibilityIdentifier("nyc.v15.retail.close")
                    }
                }
                .padding(14)
                .frame(maxWidth:570,maxHeight:360)
                .background(Color(red:0.055,green:0.075,blue:0.09),in:RoundedRectangle(cornerRadius:16))
                .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(Color.white.opacity(0.14)))
                .padding(8)
                .foregroundColor(.white)
                .environment(\.colorScheme,.dark)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nyc.v15.retail.panel")
    }
    private func header(_ station:V15RetailStation)->some View{
        HStack(spacing:8){
            Image(systemName:"storefront")
                .font(.title2).foregroundColor(.mint)
            VStack(alignment:.leading,spacing:3){
                Text(V15RetailCopy.station(station,chinese:chinese)).font(.headline)
                Text(tr("CITY PAVILION / MARKET","城市展馆 / 实体商店"))
                    .font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            Button(action:close){Image(systemName:"xmark.circle.fill").font(.title2)}
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Close retail panel","关闭商店操作"))
        }
    }
}
struct V15RetailShelfPanel:View{
    @ObservedObject var model:V15RetailModel
    let department:V15RetailDepartment
    let account:V15RetailAccount
    let catalog:V15RetailCatalog
    let chinese:Bool
    let controller:Bool
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            Text(tr("Select products here, then walk to the counter to pay.",
                    "在此货架选购商品，再步行到收银柜台结算。"))
                .font(.caption).foregroundColor(.secondary)
            ForEach(Array(catalog.products(in:department).enumerated()),id:\.element.id){pair in
                let product=pair.element
                let count=model.cart.quantity(product.id)
                let enabled=model.rows.first{$0.id==product.id}?.enabled ?? false
                HStack(spacing:8){
                    V15RetailPackageIcon(product:product)
                    VStack(alignment:.leading,spacing:3){
                        Text(chinese ? product.chinese:product.title).font(.subheadline.bold())
                        Text((chinese ? product.chineseUnit:product.unit) + " · " +
                             tr("Stock","库存")+" \(account.available(product.id,context:model.context,catalog:catalog))")
                            .font(.caption2).foregroundColor(.secondary)
                        Text(tr("Owned","已持有")+" \(account.owned(product.id))/\(product.maxOwned)")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer(minLength:4)
                    Text("\(product.price)").font(.headline.monospacedDigit())
                        .foregroundColor(.mint)
                    V15RetailQuantityControl(productID:product.id,quantity:count,canAdd:enabled,canRemove:count>0,
                        chinese:chinese,add:{model.perform(.add(product.id))},
                        remove:{model.perform(.remove(product.id))})
                }
                .padding(7)
                .background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(
                    controller && model.focusedRowID==product.id ? Color.mint:Color.clear))
                .id(product.id)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("nyc.v15.retail.product."+product.id)
            }
        }
    }
}
struct V15RetailCheckoutPanel:View{
    @ObservedObject var model:V15RetailModel
    let account:V15RetailAccount
    let catalog:V15RetailCatalog
    let chinese:Bool
    let controller:Bool
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            if let receipt=model.lastReceipt{
                V15RetailReceiptView(receipt:receipt,catalog:catalog,chinese:chinese)
            }
            if model.cart.empty{
                Label(tr("Basket empty","购物篮为空"),systemImage:"basket")
                    .font(.caption).foregroundColor(.secondary)
            }else{
                ForEach(Array(model.cart.entries.enumerated()),id:\.element.id){pair in
                    if let product=catalog.product(pair.element.id){
                        HStack{
                            V15RetailPackageIcon(product:product)
                            VStack(alignment:.leading,spacing:3){
                                Text(chinese ? product.chinese:product.title).font(.subheadline.bold())
                                Text("\(product.price) × \(pair.element.quantity)").font(.caption.monospacedDigit())
                            }
                            Spacer()
                            Text("\(product.price*pair.element.quantity)")
                                .font(.headline.monospacedDigit())
                            Button{model.perform(.remove(product.id))}label:{
                                Image(systemName:"minus.circle.fill").font(.title3).frame(width:40,height:40)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr("Remove one","移除一件"))
                        }
                        .padding(7)
                        .background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(
                            controller && model.focusedRowID=="cart-"+product.id ? Color.mint:Color.clear))
                        .id("cart-"+product.id)
                    }
                }
                HStack{
                    Button(tr("Review payment","核对结算")+" · \(model.basketTotal)"){model.perform(.checkout)}
                        .buttonStyle(.borderedProminent).tint(.mint)
                        .disabled(model.basketTotal>model.credits)
                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(
                            controller && model.focusedRowID=="checkout" ? Color.white:Color.clear))
                        .id("checkout")
                        .accessibilityIdentifier("nyc.v15.retail.checkout")
                    Button(tr("Empty basket","清空购物篮")){model.perform(.clear)}
                        .buttonStyle(.bordered)
                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(
                            controller && model.focusedRowID=="clear" ? Color.mint:Color.clear))
                        .id("clear")
                }
                if model.basketTotal>model.credits{
                    Text(tr("Not enough game credits","游戏积分不足"))
                        .font(.caption).foregroundColor(.orange)
                }
            }
            if model.cart.empty,let receipt=account.refundable(context:model.context,catalog:catalog){
                Button(tr("Return last purchase","退回最近一笔购买")+" · "+String(receipt.total)){
                    model.perform(.refund(receipt.id))
                }
                .buttonStyle(.bordered)
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(
                    controller && model.focusedRowID=="refund" ? Color.mint:Color.clear))
                .id("refund")
                .accessibilityIdentifier("nyc.v15.retail.refund")
                Text(tr("Only the intact latest purchase at this store can be returned.",
                        "仅可退回本店最近一笔完整、未使用的购买。"))
                    .font(.caption2).foregroundColor(.secondary)
            }
            Divider()
            V15RetailInventoryView(account:account,catalog:catalog,chinese:chinese,
                hp:model.wellbeing,selected:controller ? model.focusedRowID:nil,use:{model.perform(.consume($0))})
        }
    }
}
struct V15RetailReceiptView:View{
    let receipt:V15RetailReceipt
    let catalog:V15RetailCatalog
    let chinese:Bool
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            HStack{
                Label(receipt.returned ? (chinese ? "已退货":"Purchase returned") :
                        (chinese ? "交易完成":"Purchase complete"),systemImage:"checkmark.seal.fill")
                    .font(.subheadline.bold()).foregroundColor(.mint)
                Spacer()
                Text("#\(receipt.id)").font(.caption.monospacedDigit())
            }
            ForEach(receipt.lines){line in
                HStack{
                    Text(catalog.product(line.id).map{chinese ? $0.chinese:$0.title} ?? line.id)
                    Spacer()
                    Text("×\(line.quantity) · \(line.total)").monospacedDigit()
                }
                .font(.caption)
            }
            Divider()
            HStack{
                Text(receipt.returned ? (chinese ? "已退回积分":"Credits refunded") :
                    (chinese ? "已支付积分":"Credits paid"))
                Spacer()
                Text("\(receipt.total)").font(.headline.monospacedDigit()).foregroundColor(.mint)
            }
            .font(.caption)
        }
        .padding(9)
        .background(Color.mint.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
        .accessibilityIdentifier("nyc.v15.retail.receipt")
    }
}
