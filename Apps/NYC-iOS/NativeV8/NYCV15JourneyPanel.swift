import SwiftUI

/// A compact landscape atlas panel. Previewing a trip does not modify its
/// original destination or claim to move the player on a bus.
struct V15JourneyPanel: View {
    let guide: V15TransitGuide
    let pose: V10MapPose
    let destination: SIMD2<Double>
    let language: V14Language
    let street: (SIMD2<Double>) -> String
    let observation: V15TransitObservation?
    let transitHistory: [V15TransitHistory.Sample]
    let progress: V15JourneyProgress?
    let error: String?
    let start: (V15JourneyPlan) -> Void
    let confirm: () -> Void
    let cancel: () -> Void
    let preview: (V15JourneyPlan?) -> Void
    let walkingPreview: (V15WalkItinerary?) -> Void
    let navigate: (SIMD2<Double>) -> Void
    let close: () -> Void

    @State private var order: V15JourneyOrder = .leastAccess
    @State private var rides = 3
    @State private var choices: [V15JourneyPlan] = []
    @State private var selected = 0
    @State private var plannedOrigin: SIMD2<Double>?

    private var chinese:Bool{language == .simplifiedChinese}
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}

    private func distance(_ meters:Double)->String{
        guard meters.isFinite,meters>=0,meters<100_000_000 else{return "—"}
        return meters>=1000 ? String(format:"%.1f km",meters/1000):"\(Int(meters.rounded())) m"
    }

    private func name(_ order:V15JourneyOrder)->String{
        switch order{
        case .leastAccess:return tr("Less access","少接驳")
        case .fewestTransfers:return tr("Fewer changes","少换乘")
        case .shortestRide:return tr("Shorter line","短车程")
        }
    }

    private func replan(){
        let start=SIMD2(pose.x,pose.z)
        var limits=V15JourneyLimits()
        limits.rides=rides
        choices=V15JourneyNetwork(guide).plan(from:start,to:destination,limits:limits,order:order)
        selected=0
        plannedOrigin=start
        preview(choices.first)
    }

    var body:some View{
        V14ConsolePanel{
            VStack(alignment:.leading,spacing:8){
                HStack{
                    Label(tr("Transit journeys","公交行程"),systemImage:"bus.fill")
                        .font(.subheadline.bold()).foregroundColor(.cyan)
                    Spacer()
                    Button(action:close){Image(systemName:"xmark")}
                        .buttonStyle(V10HUDButtonStyle())
                        .accessibilityLabel(tr("Close journey planner","关闭行程规划"))
                }
                ScrollView{
                    VStack(alignment:.leading,spacing:8){
                        if let error{
                            Text(error).font(.caption2).foregroundColor(.orange)
                            Button(tr("Reset saved guide","重置保存的导览"),action:cancel).buttonStyle(V10HUDButtonStyle())
                        }
                        if let progress{
                            active(progress)
                        }else{
                        Text(street(destination)).font(.caption.bold()).lineLimit(2)
                        Picker(tr("Order","排序"),selection:$order){
                            ForEach(V15JourneyOrder.allCases,id:\.self){item in Text(name(item)).tag(item)}
                        }.pickerStyle(.segmented)
                        HStack{
                            Text(tr("Maximum rides","最多线路段数")).font(.caption2)
                            Spacer()
                            Picker(tr("Maximum rides","最多线路段数"),selection:$rides){
                                ForEach(1...3,id:\.self){value in Text("\(value)").tag(value)}
                            }.pickerStyle(.segmented).frame(width:102)
                        }
                        if let plannedOrigin,V15TransitGuide.distance(plannedOrigin,SIMD2(pose.x,pose.z))>35{
                            Button(action:replan){
                                Label(tr("Replan from player","从当前位置重新规划"),systemImage:"arrow.clockwise")
                            }.buttonStyle(V10HUDButtonStyle()).font(.caption)
                        }
                        if choices.isEmpty{
                            Text(tr("No suitable combination in the installed network.","现有离线线路中没有合适的组合。"))
                                .font(.caption).foregroundColor(V14ConsoleTheme.muted)
                        }
                        ForEach(choices.indices,id:\.self){i in
                            Button{
                                selected=i
                                preview(choices[i])
                            }label:{
                                summary(choices[i],active:i==selected)
                            }.buttonStyle(.plain).accessibilityIdentifier("nyc.map.journey.option.\(i)")
                        }
                        if choices.indices.contains(selected){
                            itinerary(choices[selected])
                            V15WalkAccessPanel(plan:choices[selected],chinese:chinese,preview:walkingPreview)
                            Button{start(choices[selected])}label:{
                                Label(tr("Start station guide","开始站点导览"),systemImage:"location.fill")
                                    .frame(maxWidth:.infinity,minHeight:44)
                            }.buttonStyle(V10HUDButtonStyle()).accessibilityIdentifier("nyc.map.journey.start")
                        }
                        }
                        Text(tr("Fictional lines. Default access distances are straight-line estimates; checked sidewalk routes are shown separately. Pilot rides advance only with native exit evidence. No live timetable.",
                                "虚构游戏线路。默认接驳距离为直线估算；经核算的人行道路线单独显示。乘车试验仅凭原生下车证据推进，不提供实时班次。"))
                            .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                    }
                }.frame(maxHeight:280)
            }.frame(width:278)
        }
        .accessibilityIdentifier("nyc.map.journey.panel")
        .onAppear{if let progress{preview(progress.plan)}else{replan()}}
        .onChange(of:progress?.plan){plan in if let plan{preview(plan)}else{replan()}}
        .onChange(of:order){_ in replan()}
        .onChange(of:rides){_ in replan()}
        .onChange(of:destination){_ in replan()}
    }

    private func summary(_ plan:V15JourneyPlan,active:Bool)->some View{
        HStack(spacing:7){
            Image(systemName:active ? "largecircle.fill.circle":"circle").foregroundColor(.cyan)
            VStack(alignment:.leading,spacing:3){
                Text(plan.legs.map{String(format:"%02d",$0.lineNumber)}.joined(separator:" → ")).font(.caption.bold())
                Text(tr("Access","接驳")+" "+distance(plan.accessMeters)+" · "+tr("Line","线路")+" "+distance(plan.roadMeters))
                    .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
            }
            Spacer(minLength:2)
            Text(tr("\(plan.transferCount) changes","\(plan.transferCount) 次换乘")).font(.caption2)
        }
        .padding(6).background(.white.opacity(active ? 0.12:0.05),in:RoundedRectangle(cornerRadius:7))
    }

    private func itinerary(_ plan:V15JourneyPlan)->some View{
        VStack(alignment:.leading,spacing:7){
            Text(tr("First access","起点接驳")+" · "+distance(plan.access)).font(.caption2)
            ForEach(plan.legs.indices,id:\.self){i in
                leg(plan.legs[i])
                if plan.transfers.indices.contains(i){
                    Label(tr("Transfer","换乘接驳")+" · "+distance(plan.transfers[i]),systemImage:"arrow.down")
                        .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                }
            }
            Text(tr("Final access","终点接驳")+" · "+distance(plan.exit)).font(.caption2)
            Button{
                navigate(plan.to)
            }label:{
                Label(tr("Navigate to final destination","导航至最终目的地"),systemImage:"flag")
                    .frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(V10HUDButtonStyle())
        }
    }

    private func liveStatus(_ row:V15JourneyLeg)->String{
        switch observation?.status(for:row) ?? .unobserved{
        case .unobserved:return tr("No current observation","暂无当前车辆观测")
        case .noVisibleService:return tr("No matching local bus","附近无已确认同线路公交")
        case .localService(let count):return tr("\(count) local buses on line","\(count) 辆本地线路公交")
        case .atStop(let count):return tr("\(count) stopped at origin","\(count) 辆停靠起站")
        case .openDoors(let count):return tr("\(count) at origin with open doors","\(count) 辆在起站开门")
        }
    }

    private func phaseTitle(_ phase:V15JourneyPhase)->String{
        switch phase{
        case .access:return tr("Go to first stop","前往首站")
        case .waiting:return tr("Station guide","站点导览")
        case .transfer:return tr("Go to transfer stop","前往换乘站")
        case .exit:return tr("Go to final destination","前往最终目的地")
        case .completed:return tr("Guide completed","导览结束")
        }
    }

    private func active(_ value:V15JourneyProgress)->some View{
        VStack(alignment:.leading,spacing:7){
            Text(value.riding ? tr("On planned bus","正在乘坐规划线路"):phaseTitle(value.phase)).font(.caption.bold()).foregroundColor(.cyan)
            Text(tr("Segment \(value.index+1)/\(value.plan.legs.count)","第 \(value.index+1)/\(value.plan.legs.count) 段"))
                .font(.caption2)
            if value.phase != .completed{
                if let row=value.leg{leg(row)}
                if let target=value.target{
                    Button{navigate(target)}label:{
                        Label(tr("Navigate to guide target","导航至导览目标"),systemImage:"location")
                            .frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(V10HUDButtonStyle())
                }
                if value.riding{
                    Text(tr("Exit at the planned arrival stop when doors open. The guide advances after native exit confirmation.","请在规划到达站开门时下车，导览在原生下车确认后推进。"))
                        .font(.caption2).foregroundColor(.cyan)
                }else if value.phase == .waiting,let row=value.leg{
                    if let observation,observation.boardingCandidate(for:row,player:SIMD2(pose.x,pose.z)) != nil{
                        Text(tr("At an open door; use the passenger HUD when the pilot is enabled","已接近开门公交；启用乘车试验后可使用乘客操作栏"))
                            .font(.caption2).foregroundColor(.cyan)
                    }
                    Button{navigate(row.destination.position)}label:{
                        Label(tr("Navigate to arrival stop","导航至到达站"),systemImage:"flag")
                            .frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(V10HUDButtonStyle())
                    Button(action:confirm){
                        Text(tr("Confirm arrival on foot","确认已步行抵达"))
                            .frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(V10HUDButtonStyle()).accessibilityIdentifier("nyc.map.journey.confirm")
                }
            }
            if !value.ledger.receipts.isEmpty{
                V15JourneyReceiptCard(ledger:value.ledger,plan:value.plan,chinese:chinese,street:street)
            }
            Button(action:cancel){
                Text(value.phase == .completed ? tr("Close completed guide","关闭已完成导览"):tr("Cancel guide","取消导览"))
                    .frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(V10HUDButtonStyle())
        }
    }

    private func leg(_ row:V15JourneyLeg)->some View{
        VStack(alignment:.leading,spacing:3){
            HStack{
                Text(tr("Line","线路")+" "+String(format:"%02d",row.lineNumber)).font(.caption.bold()).foregroundColor(.cyan)
                Spacer()
                Text(distance(row.meters)).font(.caption2)
            }
            station(row.origin.position,marker:"A",title:tr("Departure","出发站"))
            station(row.destination.position,marker:"B",title:tr("Arrival","到达站"))
            Text(liveStatus(row)).font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                .accessibilityIdentifier("nyc.map.journey.live")
            V15TransitObservationCard(leg:row,observation:observation,history:transitHistory,
                player:SIMD2(pose.x,pose.z),chinese:chinese)
            if let vehicle=observation?.vehicles(for:row).first(where:{$0.surveyedGround != nil}),
               let ground=vehicle.surveyedGround{
                Text(tr("Bus contact height","公交接触面高程")+" · "+String(format:"%.2f m",ground.center))
                    .font(.caption2).foregroundColor(.mint)
                if let grade=ground.forwardGrade{
                    Text(tr("Local sampled grade","局部接触面采样坡度")+" · "+String(format:"%+.1f%%",grade*100))
                        .font(.caption2)
                }
            }
        }.padding(7).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:7))
    }

    private func station(_ position:SIMD2<Double>,marker:String,title:String)->some View{
        Button{
            navigate(position)
        }label:{
            HStack(spacing:6){
                Text(marker).font(.caption2.bold()).foregroundColor(.black)
                    .frame(width:18,height:18).background(.cyan,in:Circle())
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:1){
                    Text(title).font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                    Text(street(position)).font(.caption.bold()).lineLimit(1)
                }
                Spacer()
                Image(systemName:"location.fill").font(.caption2).foregroundColor(.cyan)
            }.frame(minHeight:44)
        }.buttonStyle(.plain)
    }
}


/// Local service report displayed inside the existing offline journey card.
/// It never enables the pilot, moves the player or advances the guide.
private struct V15TransitObservationCard: View {
    let leg: V15JourneyLeg
    let observation: V15TransitObservation?
    let history: [V15TransitHistory.Sample]
    let player: SIMD2<Double>
    let chinese: Bool

    @State private var expanded=false

    private func tr(_ en:String,_ zh:String)->String { chinese ? zh:en }

    private var report: V15TransitLineReport {
        .report(leg:leg,observation:observation,player:player,limit:expanded ? 8:3)
    }

    private func meters(_ value:Double)->String {
        guard value.isFinite,value>=0,value<=2_000_000 else { return "—" }
        return value>=1000 ? String(format:"%.1f km",value/1000):"\(Int(value.rounded())) m"
    }

    private func stage(_ value:V15TransitLineReport.Stage)->String {
        switch value {
        case .departureOpen: return tr("Boarding stop · doors open","出发站 · 已开门")
        case .departureClosed: return tr("Boarding stop · doors closed","出发站 · 未开门")
        case .travelling: return tr("On directed route","线路行驶中")
        case .arrivalOpen: return tr("Arrival stop · doors open","终点站 · 已开门")
        case .arrivalClosed: return tr("Arrival stop · doors closed","终点站 · 未开门")
        case .stoppedEnRoute: return tr("Stopped in local service","线路内停车")
        }
    }

    private func reason(_ value:V15TransitRouteGeometry.Rejection?)->String {
        switch value {
        case .ambiguous: return tr("Overlapping route segments","线路重叠，位置不唯一")
        case .offRoute: return tr("Outside route geometry","超出线路几何范围")
        case .opposedHeading: return tr("Direction not confirmed","行驶方向未确认")
        case .invalidTerminal: return tr("Terminal position not confirmed","站点位置未确认")
        case .invalidVehicle,.wrongDirection: return tr("Service observation rejected","车辆观测不匹配")
        case nil: return tr("Route position unavailable","线路位置不可用")
        }
    }

    var body: some View {
        let sample=report
        let movement=V15TransitMovementReport.make(leg:leg,observation:observation,
            history:history,player:player,limit:expanded ? 8:3)
        if sample.observed && sample.totalVehicles>0 {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:8) {
                    counter(tr("Open","开门"),sample.openAtDeparture,icon:"door.left.hand.open")
                    counter(tr("Moving","行驶"),sample.travelling,icon:"bus")
                    counter(tr("Arrival","到站"),sample.openAtArrival,icon:"flag.checkered")
                }
                if let bus=sample.boardingApproach {
                    Label(tr("Nearby open door · bus","附近已开门 · 车辆")+" #\(bus.id)",
                          systemImage:"location.circle")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.mint)
                }
                ForEach(sample.vehicles) { bus in
                    vehicle(bus,movement:movement?.row(for:bus.id))
                }
                if sample.omitted>0 || expanded {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack {
                            Text(expanded ? tr("Show fewer","收起车辆"):tr("Show more local buses","显示更多附近车辆"))
                            Spacer()
                            Image(systemName:expanded ? "chevron.up":"chevron.down")
                        }.frame(minHeight:34)
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .accessibilityIdentifier("nyc.map.journey.live.expand")
                }
                Text(tr("Observed position on game route · no timetable or ETA",
                        "游戏线路上的局部位置观测 · 非班次或到达时间预测"))
                    .font(.caption2)
                    .foregroundColor(V14ConsoleTheme.muted)
            }
            .padding(6)
            .background(.black.opacity(0.12),in:RoundedRectangle(cornerRadius:5))
            .accessibilityIdentifier("nyc.map.journey.live.report")
        }
    }

    private func counter(_ title:String,_ count:Int,icon:String)->some View {
        VStack(alignment:.leading,spacing:2) {
            Image(systemName:icon)
                .foregroundColor(.cyan)
                .font(.caption2)
            Text(String(count))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            Text(title).font(.caption2).foregroundColor(V14ConsoleTheme.muted)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func vehicle(_ bus:V15TransitLineReport.Vehicle,
                         movement:V15TransitMovementReport.Row?)->some View {
        VStack(alignment:.leading,spacing:3) {
            HStack(spacing:4) {
                Text("#\(bus.id)").font(.caption2.monospacedDigit().bold())
                Spacer(minLength:2)
                Text(stage(bus.stage)).font(.caption2)
            }
            if let progress=bus.progress,let remaining=bus.distanceRemaining {
                ProgressView(value:progress,total:1)
                    .tint(.cyan)
                    .accessibilityLabel(tr("Observed route progress","观测线路进度"))
                HStack {
                    Text(tr("Remaining route","剩余线路")+" "+meters(remaining))
                    Spacer(minLength:3)
                    Text("\(Int((progress*100).rounded()))%").monospacedDigit()
                }.font(.caption2)
            } else {
                Text(reason(bus.rejection))
                    .font(.caption2)
                    .foregroundColor(V14ConsoleTheme.muted)
            }
            if let movement {
                movementRow(movement)
            }
            if let door=bus.playerToDoor {
                Text(tr("Direct to door","至车门直线")+" "+meters(door))
                    .font(.caption2)
            }
        }
        .padding(5)
        .background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:4))
        .accessibilityIdentifier("nyc.map.journey.live.bus.\(bus.id)")
    }

    private func movementRow(_ movement:V15TransitMovementReport.Row)->some View {
        VStack(alignment:.leading,spacing:2) {
            HStack(spacing:4) {
                Image(systemName:movement.trend == .advancing ? "arrow.forward.circle":"minus.circle")
                    .foregroundColor(movement.trend == .advancing ? .mint:V14ConsoleTheme.muted)
                Text(movement.trend == .advancing ?
                     tr("Observed advance","观测到线路前进"):tr("Little observed change","观测位置变化较小"))
                Spacer(minLength:2)
                Text("+"+meters(movement.advanceMeters)).monospacedDigit()
            }
            Text(tr("Local observations","局部观测") + " · " +
                 String(movement.sampleCount) + " · " + String(format:"%.1f s",movement.windowSeconds))
                .foregroundColor(V14ConsoleTheme.muted)
        }.font(.caption2)
        .accessibilityIdentifier("nyc.map.journey.live.movement.\(movement.id)")
    }
}


/// Completion evidence is visibly separated from route guide progress.
private struct V15JourneyReceiptCard:View{
    let ledger:V15JourneyReceiptLedger
    let plan:V15JourneyPlan
    let chinese:Bool
    let street:(SIMD2<Double>)->String
    @State private var expanded=false

    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    private func method(_ value:V15JourneyLegReceipt.Method)->String{
        switch value{
        case .nativePassenger:return tr("Native ride confirmed","原生乘车确认")
        case .walkingConfirmation:return tr("Walk arrival confirmed","步行抵达确认")
        case .legacyUnknown:return tr("Legacy guide completion","旧版导览完成")
        }
    }
    private func icon(_ value:V15JourneyLegReceipt.Method)->String{
        switch value{
        case .nativePassenger:return "bus.fill"
        case .walkingConfirmation:return "figure.walk"
        case .legacyUnknown:return "archivebox"
        }
    }
    private func distance(_ value:Double)->String{
        guard value.isFinite,value>=0,value<=2_000_000 else{return "—"}
        return value>=1000 ? String(format:"%.1f km",value/1000):"\(Int(value.rounded())) m"
    }

    var body:some View{
        VStack(alignment:.leading,spacing:6){
            Button{expanded.toggle()}label:{
                HStack{
                    Label(tr("Journey receipts","行程凭证"),systemImage:"checkmark.seal")
                        .font(.caption.bold())
                    Spacer()
                    Text("\(ledger.receipts.count)/\(plan.legs.count)")
                        .font(.caption.monospacedDigit())
                    Image(systemName:expanded ? "chevron.up":"chevron.down").font(.caption2)
                }.frame(minHeight:28)
            }.buttonStyle(.plain)
                .accessibilityIdentifier("nyc.map.journey.receipts")
            HStack(spacing:5){
                counter(tr("Rides","乘车"),ledger.nativeCount,icon:"bus.fill")
                counter(tr("Walk","步行"),ledger.walkingCount,icon:"figure.walk")
                counter(tr("Legacy","旧版"),ledger.unknownCount,icon:"archivebox")
            }
            if ledger.nativeCount>0{
                Text(tr("Nominal completed bus line distance","已确认乘车线路名义距离")
                    + " · " + distance(ledger.nominalPassengerRouteMeters))
                    .font(.caption2).foregroundColor(.mint)
            }
            if expanded{
                ForEach(ledger.receipts){row in
                    VStack(alignment:.leading,spacing:3){
                        Label(method(row.method),systemImage:icon(row.method)).font(.caption2.bold())
                        if plan.legs.indices.contains(row.index){
                            let leg=plan.legs[row.index]
                            Text(street(leg.origin.position)+" → "+street(leg.destination.position))
                                .font(.caption2).lineLimit(2)
                        }
                        if let bus=row.bus{
                            Text(tr("Observed vehicle","观测车辆")+" #\(bus)")
                                .font(.caption2.monospacedDigit())
                        }
                    }.padding(5)
                        .background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:5))
                        .accessibilityIdentifier("nyc.map.journey.receipt.\(row.index)")
                }
                Text(tr("Line distance is nominal, not measured wheel travel. Walking and old records are not counted as rides.",
                        "线路距离为名义距离，并非实际车轮里程。步行与旧版记录不计作乘车。"))
                    .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
            }
        }
        .padding(7)
        .background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:7))
    }

    private func counter(_ title:String,_ count:Int,icon:String)->some View{
        VStack(alignment:.leading,spacing:2){
            Label(String(count),systemImage:icon).font(.caption.bold()).monospacedDigit()
            Text(title).font(.caption2).foregroundColor(V14ConsoleTheme.muted)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
