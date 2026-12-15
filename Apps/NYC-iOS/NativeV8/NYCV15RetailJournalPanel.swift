import SwiftUI

/// Pure read-only city wallet panel. No store lease or transaction action is
/// exposed here: a player must visit an admitted shop counter to buy/use/return.
struct V15RetailJournalPanel:View{
    let account:V15RetailAccount
    let balance:Int
    let catalog:V15RetailCatalog
    let chinese:Bool
    let controller:Bool
    let pulse:V15TourPadPulse
    let close:()->Void
    @State private var query=V15RetailJournalQuery()
    @State private var cursor=V15RetailJournalCursor()
    @State private var detail:UInt64?
    @State private var showSupplies=false
    @State private var showStores=false
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    private var report:V15RetailJournalSnapshot?{
        try? V15RetailJournalSnapshot.make(account:account,catalog:catalog,balance:balance,query:query)
    }
    private func outletName(_ id:String)->String{
        id=="pavilion" ? tr("City pavilion","城市展馆"):id
    }
    private func filterName(_ filter:V15RetailJournalFilter)->String{
        switch filter{
        case .all:return tr("All","全部")
        case .paid:return tr("Retained purchases","未退货")
        case .returned:return tr("Returned","已退货")
        }
    }
    private func orderName(_ order:V15RetailJournalOrder)->String{
        switch order{
        case .newest:return tr("Newest","最新")
        case .oldest:return tr("Oldest","最早")
        case .highestTotal:return tr("Largest total","金额排序")
        }
    }
    private func cycle<T:Equatable>(_ values:[T],_ current:T,_ delta:Int)->T{
        guard let i=values.firstIndex(of:current),!values.isEmpty else{return current}
        return values[(i+delta+values.count)%values.count]
    }
    private func reconcile(){
        let receipts=report?.receipts ?? []
        cursor.reconcile(receipts)
        if let detail,!receipts.contains(where:{$0.id==detail}){self.detail=nil}
    }
    private func handle(_ key:V15TourPadKey){
        guard controller else{return}
        let rows=report?.receipts ?? []
        switch key{
        case .up:cursor.move(-1,receipts:rows)
        case .down:cursor.move(1,receipts:rows)
        case .left:query.filter=cycle(V15RetailJournalFilter.allCases,query.filter,-1)
        case .right:query.filter=cycle(V15RetailJournalFilter.allCases,query.filter,1)
        case .lb:query.order=cycle(V15RetailJournalOrder.allCases,query.order,-1)
        case .rb:query.order=cycle(V15RetailJournalOrder.allCases,query.order,1)
        case .confirm:if let id=cursor.receiptID{detail=detail==id ? nil:id}
        case .details:showSupplies.toggle()
        case .walk:showStores.toggle()
        case .back:close()
        case .rail,.aerospace:break
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                Image(systemName:"wallet.pass").foregroundColor(.mint).font(.title2)
                VStack(alignment:.leading,spacing:3){
                    Text(tr("CITY / WALLET","NYC / 城市账本")).font(.headline)
                    Text(tr("Saved game credits only","离线游戏积分与用品")).font(.caption2).foregroundColor(.secondary)
                }
                Spacer()
                Button(action:close){Image(systemName:"xmark.circle.fill").font(.title2).frame(width:44,height:44)}
                    .buttonStyle(.plain).accessibilityLabel(tr("Close wallet","关闭账本"))
                    .accessibilityIdentifier("nyc.v15.journal.close")
            }.padding(.horizontal,16)
            Divider()
            if let report{
                ScrollViewReader{reader in
                    ScrollView{
                        VStack(alignment:.leading,spacing:12){
                            overview(report)
                            inventory(report)
                            stores(report)
                            controls(report)
                            receipts(report)
                        }.padding(16).frame(maxWidth:760).frame(maxWidth:.infinity)
                    }
                    .onChange(of:cursor.receiptID){id in
                        if controller,let id{reader.scrollTo(id,anchor:.center)}
                    }
                }
            }else{
                Text(tr("The saved ledger could not be verified.","无法验证已保存的账本。"))
                    .font(.caption).foregroundColor(.orange).frame(maxHeight:.infinity)
            }
            Divider()
            Text(controller ? tr("↑↓ receipt · ←→ filter · LB/RB sort · A details · X supplies · Y stores · B back",
                                 "↑↓ 选择 · ←→ 筛选 · LB/RB 排序 · A 明细 · X 用品 · Y 商店 · B 返回"):
                              tr("Purchases and supply use are only available at a verified shop counter.",
                                 "购买、退货及使用用品须前往已验证的商店柜台。"))
                .font(.caption2).foregroundColor(.secondary).padding(8)
        }
        .background(Color(white:0.09).ignoresSafeArea()).foregroundColor(.white)
        .onAppear{reconcile()}
        .onChange(of:query){_ in reconcile()}
        .onChange(of:account){_ in reconcile()}
        .onChange(of:pulse){if let key=$0.key{handle(key)}}
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nyc.v15.journal.panel")
    }
    private func overview(_ value:V15RetailJournalSnapshot)->some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                metric(tr("Balance","余额"),value.balance)
                metric(tr("Net spent","累计净支出"),value.spent)
                metric(tr("Owned","持有"),value.owned)
            }
            HStack{
                metric(tr("Net acquired","净购买数量"),value.sold)
                metric(tr("Used","已使用"),value.consumed)
                metric(tr("Retained receipts","保留收据"),value.retainedCount)
            }
            if value.unattributedSpent>0{
                Text(tr("Earlier receipts not retained: ","早期未保留明细的净支出：")+String(value.unattributedSpent))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }
    private func metric(_ title:String,_ value:Int)->some View{
        VStack(alignment:.leading,spacing:4){
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(String(value)).font(.title3.bold().monospacedDigit())
        }.padding(8).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
    }
    private func inventory(_ value:V15RetailJournalSnapshot)->some View{
        DisclosureGroup(isExpanded:$showSupplies){
            if value.products.isEmpty{
                Text(tr("No saved supplies or purchase detail.","暂无已购用品或购买明细。"))
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(value.products){row in
                HStack{
                    if let product=catalog.product(row.id){V15RetailPackageIcon(product:product)}
                    VStack(alignment:.leading,spacing:3){
                        Text(chinese ? row.chinese:row.title).font(.subheadline)
                        Text(tr("Retained purchased / returned: ","保留记录购买 / 退回：")+String(row.retainedPaidUnits)+" / "+String(row.retainedReturnedUnits))
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(String(row.owned)).monospacedDigit()
                }.padding(5)
            }
        }label:{Label(tr("Supplies","用品清单"),systemImage:"bag").font(.subheadline.bold())}
        .tint(.mint)
    }
    private func stores(_ value:V15RetailJournalSnapshot)->some View{
        DisclosureGroup(isExpanded:$showStores){
            ForEach(value.outlets){row in
                HStack{
                    VStack(alignment:.leading,spacing:3){
                        Text(outletName(row.id)).font(.subheadline)
                        Text(tr("Retained receipts: ","保留收据：")+String(row.receiptCount)).font(.caption2).foregroundColor(.secondary)
                        if let period=row.currentPeriod{
                            Text(tr("Stock period: ","库存周期：")+String(period)).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Text(String(row.retainedPaid)).monospacedDigit()
                    Button(tr("Filter","筛选")){query.outlet=row.id}.buttonStyle(.bordered)
                }.padding(5)
            }
        }label:{Label(tr("Visited stores with ledger records","有交易记录的商店"),systemImage:"storefront").font(.subheadline.bold())}
        .tint(.mint)
    }
    private func controls(_ value:V15RetailJournalSnapshot)->some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Text(tr("Purchase history","购买记录")).font(.headline)
                Spacer()
                Text(String(value.filteredCount)+"/"+String(value.retainedCount)).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            HStack{
                Picker(tr("Status","状态"),selection:$query.filter){
                    ForEach(V15RetailJournalFilter.allCases,id:\.self){Text(filterName($0)).tag($0)}
                }.pickerStyle(.menu)
                Picker(tr("Order","排序"),selection:$query.order){
                    ForEach(V15RetailJournalOrder.allCases,id:\.self){Text(orderName($0)).tag($0)}
                }.pickerStyle(.menu)
                Spacer()
                if query.outlet != nil || query.productID != nil{
                    Button(tr("Reset filters","清除筛选")){query=V15RetailJournalQuery()}.buttonStyle(.bordered)
                }
            }
            if let outlet=query.outlet{Text(outletName(outlet)).font(.caption2).foregroundColor(.secondary)}
        }
    }
    private func receipts(_ value:V15RetailJournalSnapshot)->some View{
        VStack(alignment:.leading,spacing:6){
            if value.receipts.isEmpty{Text(tr("No matching receipts.","没有符合条件的收据。")).font(.caption).foregroundColor(.secondary)}
            ForEach(value.receipts){receipt in
                VStack(alignment:.leading,spacing:6){
                    Button{
                        cursor.select(receipt.id,receipts:value.receipts)
                        detail=detail==receipt.id ? nil:receipt.id
                    }label:{
                        HStack{
                            Image(systemName:receipt.returned ? "arrow.uturn.backward.circle":"checkmark.seal")
                                .foregroundColor(.mint)
                            VStack(alignment:.leading,spacing:3){
                                Text("#"+String(receipt.id)+" · "+outletName(receipt.outlet ?? "pavilion"))
                                    .font(.subheadline.bold()).lineLimit(1)
                                Text(receipt.returned ? tr("Returned","已退货"):tr("Purchase","购买")).font(.caption2).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(String(receipt.total)).monospacedDigit()
                            Image(systemName:detail==receipt.id ? "chevron.up":"chevron.down").font(.caption)
                        }
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("nyc.v15.journal.receipt."+String(receipt.id))
                    if detail==receipt.id{
                        V15RetailReceiptView(receipt:receipt,catalog:catalog,chinese:chinese)
                    }
                }.padding(8)
                    .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
                    .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(controller && cursor.receiptID==receipt.id ? Color.mint:Color.clear))
                    .id(receipt.id)
            }
        }
    }
}
