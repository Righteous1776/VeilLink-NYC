import SwiftUI

/// Review the exact proposed atomic game transaction. No payment is
/// performed when this screen appears, changes focus or scrolls.
struct V15RetailReviewPanel:View{
    let review:V15RetailReview
    let catalog:V15RetailCatalog
    let chinese:Bool
    let controller:Bool
    let confirm:()->Void
    let cancel:()->Void

    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    private var heading:String{
        switch review.kind{
        case .purchase:return tr("Review purchase","核对购买")
        case .refund:return tr("Review return","核对退货")
        case .use:return tr("Review supply use","核对用品使用")
        }
    }
    private var symbol:String{
        switch review.kind{
        case .purchase:return "basket"
        case .refund:return "arrow.uturn.backward.circle"
        case .use:return "heart"
        }
    }
    private var confirmation:String{
        switch review.kind{
        case .purchase:return tr("Confirm purchase","确认购买")
        case .refund:return tr("Confirm return","确认退货")
        case .use:return tr("Confirm use","确认使用")
        }
    }
    private var explanation:String{
        switch review.kind{
        case .purchase:return tr("Credits and stock change only after the saved transaction succeeds.",
                                 "仅在交易成功保存后扣除积分并更新库存。")
        case .refund:return tr("Only the exact intact latest purchase is returned.",
                               "仅退回最近一笔完整且尚未使用的购买。")
        case .use:return tr("This changes fictional game HP only.",
                            "此操作仅改变虚构游戏 HP。")
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack(spacing:8){
                Image(systemName:symbol).font(.title2).foregroundColor(.mint)
                VStack(alignment:.leading,spacing:3){
                    Text(heading).font(.headline)
                    Text(tr("Offline game transaction","离线游戏交易")).font(.caption2).foregroundColor(.secondary)
                }
                Spacer()
                Button(action:cancel){Image(systemName:"xmark.circle.fill").font(.title2)}
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Cancel review","取消核对"))
            }
            HStack(spacing:6){
                V15RetailReviewMetric(label:tr("Game credits","游戏积分"),before:review.balance,after:review.projectedBalance)
                V15RetailReviewMetric(label:tr("Supplies","持有用品"),before:review.ownedUnits,after:review.projectedUnits)
                V15RetailReviewMetric(label:"HP",before:review.hp,after:review.projectedHP)
            }
            ScrollView{
                VStack(alignment:.leading,spacing:8){
                    HStack{
                        Text(tr("Store","商店")).foregroundColor(.secondary)
                        Spacer()
                        Text(review.context.isPavilion ? tr("City pavilion","城市展馆") : review.context.outlet)
                            .monospacedDigit().lineLimit(1)
                    }.font(.caption)
                    if case .use(let id)=review.kind,let product=catalog.product(id){
                        HStack{
                            V15RetailPackageIcon(product:product)
                            Text(chinese ? product.chinese:product.title)
                            Spacer()
                            Text("×1").monospacedDigit()
                        }.font(.subheadline)
                    }else{
                        ForEach(review.lines){line in
                            if let product=catalog.product(line.id){
                                HStack(spacing:8){
                                    V15RetailPackageIcon(product:product)
                                    VStack(alignment:.leading,spacing:3){
                                        Text(chinese ? product.chinese:product.title).font(.subheadline)
                                        Text("\(line.unitPrice) × \(line.quantity)").font(.caption.monospacedDigit())
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Text(String(line.total)).font(.headline.monospacedDigit())
                                }
                            }
                        }
                    }
                    Divider()
                    Text(explanation).font(.caption).foregroundColor(.secondary)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack{
                Button(tr("Cancel","取消"),action:cancel)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("nyc.v15.retail.review.cancel")
                Spacer()
                Button(confirmation,action:confirm)
                    .buttonStyle(.borderedProminent).tint(.mint)
                    .accessibilityIdentifier("nyc.v15.retail.review.confirm")
            }
            if controller{
                Text(tr("A: confirm · B: cancel","A 确认 · B 取消"))
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth:570,maxHeight:360)
        .background(Color(red:0.055,green:0.075,blue:0.09),in:RoundedRectangle(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(Color.mint.opacity(0.4)))
        .padding(8).foregroundColor(.white)
        .environment(\.colorScheme,.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nyc.v15.retail.review")
    }
}
private struct V15RetailReviewMetric:View{
    let label:String
    let before,after:Int
    var body:some View{
        VStack(alignment:.leading,spacing:4){
            Text(label).font(.caption2).foregroundColor(.secondary)
            HStack(spacing:4){
                Text(String(before)).font(.caption.monospacedDigit())
                    .foregroundColor(before==after ? .white:.secondary)
                if before != after{
                    Image(systemName:"arrow.right").font(.caption2)
                        .foregroundColor(.secondary)
                    Text(String(after)).font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(.mint)
                }
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(8)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
        .accessibilityElement(children:.combine)
    }
}
