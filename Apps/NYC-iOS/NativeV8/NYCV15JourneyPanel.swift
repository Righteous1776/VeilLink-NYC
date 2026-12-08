import SwiftUI

/// A compact landscape atlas panel. Previewing a trip does not modify its
/// original destination or claim to move the player on a bus.
struct V15JourneyPanel: View {
    let guide: V15TransitGuide
    let pose: V10MapPose
    let destination: SIMD2<Double>
    let language: V14Language
    let street: (SIMD2<Double>) -> String
    let preview: (V15JourneyPlan?) -> Void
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
                        }
                        Text(tr("Fictional lines. Access and transfers are straight-line estimates, not walking routes. Boarding and live timetables are not part of this planner.",
                                "虚构游戏线路。接驳与换乘距离为直线估算，不代表步行路线。本规划器不执行乘车或提供实时班次。"))
                            .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                    }
                }.frame(maxHeight:280)
            }.frame(width:278)
        }
        .accessibilityIdentifier("nyc.map.journey.panel")
        .onAppear{replan()}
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

    private func leg(_ row:V15JourneyLeg)->some View{
        VStack(alignment:.leading,spacing:3){
            HStack{
                Text(tr("Line","线路")+" "+String(format:"%02d",row.lineNumber)).font(.caption.bold()).foregroundColor(.cyan)
                Spacer()
                Text(distance(row.meters)).font(.caption2)
            }
            station(row.origin.position,marker:"A",title:tr("Departure","出发站"))
            station(row.destination.position,marker:"B",title:tr("Arrival","到达站"))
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
