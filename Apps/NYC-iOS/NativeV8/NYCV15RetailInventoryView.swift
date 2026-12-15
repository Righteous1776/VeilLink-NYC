import SwiftUI

/// A functional inventory, not collectibles. Purchased supplies remain in the
/// existing player save; refreshment use affects only the game's HP state.
struct V15RetailInventoryView:View{
    let account:V15RetailAccount
    let catalog:V15RetailCatalog
    let chinese:Bool
    let hp:Int
    var selected:String?=nil
    let use:(String)->Void
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Label(tr("Purchased supplies","已购用品"),systemImage:"bag")
                    .font(.subheadline.bold())
                Spacer()
                Text("\(account.ownedUnits)/\(V15RetailAccount.maxUnits)")
                    .font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            ProgressView(value:Double(account.ownedUnits),total:Double(V15RetailAccount.maxUnits))
                .tint(.mint)
            if account.inventory.isEmpty{
                Text(tr("No purchased goods","尚未购买商品"))
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(account.inventory){row in
                if let product=catalog.product(row.id){
                    HStack(spacing:7){
                        V15RetailPackageIcon(product:product)
                        VStack(alignment:.leading,spacing:3){
                            Text(chinese ? product.chinese:product.title).font(.caption.bold())
                            Text("\(row.quantity) "+tr("owned","件")).font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer()
                        if product.department != .household{
                            Button(tr("Use","使用")){use(row.id)}
                                .buttonStyle(.bordered)
                                .disabled(hp==0 || hp>=100)
                                .accessibilityIdentifier("nyc.v15.retail.use."+row.id)
                        }
                    }
                    .padding(6)
                    .background(Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:7))
                    .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(
                        selected=="use-"+row.id ? Color.mint:Color.clear))
                    .id("use-"+row.id)
                }
            }
            Text(tr("Refreshments affect fictional game HP only. Full HP needs no item.",
                    "饮品及食品仅用于游戏 HP 恢复，满 HP 时无需使用。"))
                .font(.caption2).foregroundColor(.secondary)
            if !account.receipts.isEmpty{
                V15RetailHistoryView(receipts:account.receipts,catalog:catalog,chinese:chinese)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nyc.v15.retail.inventory")
    }
}
private struct V15RetailHistoryView:View{
    let receipts:[V15RetailReceipt]
    let catalog:V15RetailCatalog
    let chinese:Bool
    @State private var expanded=false
    var body:some View{
        DisclosureGroup(isExpanded:$expanded){
            VStack(alignment:.leading,spacing:5){
                ForEach(receipts.reversed()){receipt in
                    HStack{
                        Text("#\(receipt.id)").monospacedDigit()
                        if receipt.returned{
                            Text(chinese ? "已退货":"Returned").foregroundColor(.mint)
                        }
                        Text("\(receipt.units) "+(chinese ? "件":"items"))
                        Spacer()
                        Text("\(receipt.total)").monospacedDigit()
                    }
                    .font(.caption2)
                    .padding(5)
                    .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:5))
                }
            }
        }label:{
            Text(chinese ? "购买记录":"Purchase history").font(.caption.bold())
        }
        .tint(.mint)
    }
}
