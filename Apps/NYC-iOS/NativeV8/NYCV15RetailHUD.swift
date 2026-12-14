import SwiftUI

struct V15RetailPrompt:View{
    let station:V15RetailStation
    let units:Int
    let chinese:Bool
    let controller:Bool
    let key:String
    let open:()->Void
    private var symbol:String{
        switch station{
        case .shelf:return "basket"
        case .checkout:return "creditcard"
        }
    }
    var body:some View{
        Button(action:open){
            HStack(spacing:6){
                Image(systemName:symbol).foregroundColor(.mint)
                VStack(alignment:.leading,spacing:2){
                    Text(V15RetailCopy.station(station,chinese:chinese))
                        .font(.caption2.bold()).lineLimit(1)
                    Text(chinese ? "购物篮 \(units) 件":"Basket · \(units)")
                        .font(.system(size:9)).foregroundColor(.secondary)
                }
                if controller{Text(key).font(.caption2.monospacedDigit()).foregroundColor(.mint)}
            }
            .padding(8)
            .frame(minHeight:44)
            .background(Color.black.opacity(0.78),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.mint.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nyc.v15.retail.prompt."+station.id)
    }
}
struct V15RetailBasketHUD:View {
    let units:Int
    let total:Int
    let chinese:Bool
    var body:some View{
        if units>0{
            VStack(alignment:.leading,spacing:3){
                Label(chinese ? "购物篮":"Basket",systemImage:"basket")
                    .font(.caption2.bold()).foregroundColor(.mint)
                Text("\(units) "+(chinese ? "件":"items")+" · \(total)")
                    .font(.system(size:9,weight:.medium,design:.monospaced))
                Text(chinese ? "前往黄色柜台标记":"Go to yellow checkout marker")
                    .font(.system(size:9)).foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .padding(7)
            .background(Color.black.opacity(0.72),in:RoundedRectangle(cornerRadius:8))
            .allowsHitTesting(false)
            .accessibilityIdentifier("nyc.v15.retail.basketHUD")
        }
    }
}
struct V15RetailPackageIcon:View{
    let product:V15RetailProduct
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:8).fill(V15RetailCopy.color(product.color).opacity(0.13))
            Image(systemName:product.icon)
                .font(.system(size:24,weight:.light))
                .foregroundColor(V15RetailCopy.color(product.color))
            RoundedRectangle(cornerRadius:2)
                .fill(V15RetailCopy.color(product.label))
                .frame(width:12,height:4)
                .offset(y:5)
        }
        .frame(width:42,height:44)
        .accessibilityHidden(true)
    }
}
struct V15RetailQuantityControl:View{
    let productID:String
    let quantity:Int
    let canAdd:Bool
    let canRemove:Bool
    let chinese:Bool
    let add:()->Void
    let remove:()->Void
    var body:some View{
        HStack(spacing:4){
            Button(action:remove){
                Image(systemName:"minus.circle.fill").font(.system(size:20))
                    .frame(width:36,height:40)
            }
            .disabled(!canRemove)
            .accessibilityLabel(chinese ? "减少数量":"Remove one")
            .accessibilityIdentifier("nyc.v15.retail.remove."+productID)
            Text("\(quantity)").font(.subheadline.monospacedDigit())
                .frame(minWidth:18)
            Button(action:add){
                Image(systemName:"plus.circle.fill").font(.system(size:20))
                    .frame(width:36,height:40)
            }
            .disabled(!canAdd)
            .accessibilityLabel(chinese ? "增加数量":"Add one")
            .accessibilityIdentifier("nyc.v15.retail.add."+productID)
        }
        .buttonStyle(.plain)
        .foregroundColor(.mint)
    }
}
struct V15RetailWalletView:View{
    let credits:Int
    let total:Int
    let units:Int
    let chinese:Bool
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        HStack(spacing:6){
            metric(tr("Balance","余额"),"\(credits)",.white)
            metric(tr("Basket","购物篮"),"\(units)",.mint)
            metric(tr("Total","合计"),"\(total)",total>credits ? .orange:.mint)
        }
    }
    private func metric(_ title:String,_ value:String,_ color:Color)->some View{
        VStack(alignment:.leading,spacing:3){
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundColor(color)
        }
        .padding(8)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
    }
}

struct V15RetailNearbyHUD:View{
    let portal:V15RetailPortal
    let pose:V10MapPose
    let chinese:Bool
    var body:some View{
        if let direction=V15RetailBearing(portal:portal,x:pose.x,z:pose.z,heading:pose.heading){
            HStack(spacing:5){
                Image(systemName:"arrow.up")
                    .font(.system(size:17,weight:.semibold))
                    .rotationEffect(.radians(direction.radians))
                    .foregroundColor(.mint)
                    .frame(width:24,height:28)
                VStack(alignment:.leading,spacing:2){
                    Text(chinese ? "附近商店":"Nearby market")
                        .font(.caption2.bold())
                    Text(String(Int(direction.meters.rounded()))+" m")
                        .font(.caption.monospacedDigit()).foregroundColor(.mint)
                    Text(chinese ? "直线距离":"Direct distance")
                        .font(.system(size:8)).foregroundColor(.secondary)
                }
            }
            .padding(6)
            .background(Color.black.opacity(0.72),in:RoundedRectangle(cornerRadius:8))
            .allowsHitTesting(false)
            .accessibilityIdentifier("nyc.v15.retail.nearby")
        }
    }
}
