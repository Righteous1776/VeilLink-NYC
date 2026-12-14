import SwiftUI

private func shuttleName(_ number: Int, language: V14Language) -> String {
    let code = String(format: "%02d", number)
    return language == .simplifiedChinese ? "游戏巴士 \(code) 线" : "Shuttle \(code)"
}

struct V15TransitMenu: View {
    let guide: V15TransitGuide?
    let pose: V10MapPose
    let language: V14Language
    let selectedID: Int?
    let waypoint: SIMD2<Double>?
    let select: (V15TransitGuide.Service, Bool) -> Void
    let clear: () -> Void

    private var chinese: Bool { language == .simplifiedChinese }

    var body: some View {
        Menu {
            if let guide, !guide.services.isEmpty {
                if let waypoint {
                    if let journey = guide.directJourney(from: SIMD2(pose.x, pose.z), to: waypoint) {
                        Button {
                            select(journey.service, journey.reversed)
                        } label: {
                            Label(chinese ? "目的地方向 · 参考线路" : "Waypoint · suggested line",
                                  systemImage: "arrow.triangle.turn.up.right.diamond")
                        }
                        .accessibilityIdentifier("nyc.map.shuttle.suggestion")
                        Text(chinese
                             ? "两端直线距离 \(Int((journey.accessMeters + journey.exitMeters).rounded())) 米"
                             : "Combined endpoint access: \(Int((journey.accessMeters + journey.exitMeters).rounded())) m direct")
                    } else {
                        Text(chinese ? "无合适的直达参考线路" : "No suitable direct line")
                    }
                    Divider()
                }
                if let nearest = guide.nearest(to: SIMD2(pose.x, pose.z)),
                   let service = guide.services.first(where: { $0.id == nearest.serviceID }) {
                    Button {
                        select(service, nearest.reversed)
                    } label: {
                        let meters = Int(nearest.meters.rounded())
                        Label(chinese ? "最近停靠站 · 直线 \(meters) 米" : "Nearest stop · \(meters) m direct",
                              systemImage: "location")
                    }
                    Divider()
                }
                ForEach(guide.services.indices, id: \.self) { index in
                    let service = guide.services[index]
                    Button {
                        select(service, false)
                    } label: {
                        Label(shuttleName(index + 1, language: language),
                              systemImage: selectedID == service.id ? "checkmark" : "bus")
                    }
                }
                if selectedID != nil {
                    Divider()
                    Button(chinese ? "隐藏线路" : "Hide route", action: clear)
                }
            } else {
                Text(chinese ? "离线线路暂无数据" : "Offline lines unavailable")
            }
        } label: {
            Image(systemName: "bus.fill")
                .foregroundColor(selectedID == nil ? .white : .cyan)
        }
        .accessibilityLabel(chinese ? "游戏公交线路" : "Game shuttle lines")
        .accessibilityIdentifier("nyc.map.shuttles")
    }
}

struct V15TransitCard: View {
    let number: Int
    let direction: V15TransitGuide.Direction
    let player: SIMD2<Double>
    let language: V14Language
    let streetName: (SIMD2<Double>) -> String
    let select: (V15TransitGuide.Station) -> Void
    let reverse: () -> Void
    let close: () -> Void

    private var chinese: Bool { language == .simplifiedChinese }

    var body: some View {
        V14ConsolePanel {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Label(shuttleName(number, language: language), systemImage: "bus.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(.cyan)
                        .accessibilityIdentifier("nyc.map.shuttle.title")
                    Spacer(minLength: 4)
                    Button(action: reverse) { Image(systemName: "arrow.left.arrow.right") }
                        .buttonStyle(V10HUDButtonStyle())
                        .accessibilityLabel(chinese ? "切换行驶方向" : "Reverse direction")
                        .accessibilityIdentifier("nyc.map.shuttle.reverse")
                    Button(action: close) { Image(systemName: "xmark") }
                        .buttonStyle(V10HUDButtonStyle())
                        .accessibilityLabel(chinese ? "收起线路" : "Hide route")
                }
                Text(chinese ? "线路长度 · \(Int(direction.meters.rounded())) 米" : "Line length · \(Int(direction.meters.rounded())) m")
                    .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                    .accessibilityIdentifier("nyc.map.shuttle.length")
                stopRow(direction.origin, letter: "A", title: chinese ? "起站" : "Departure")
                stopRow(direction.destination, letter: "B", title: chinese ? "终站" : "Arrival")
                Text(chinese ? "虚构游戏线路 · 非实时班次" : "Fictional service · no live timetable")
                    .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
            }
            .frame(width: 220)
        }
    }

    private func stopRow(_ station: V15TransitGuide.Station, letter: String, title: String) -> some View {
        Button {
            select(station)
        } label: {
            HStack(spacing: 8) {
                Text(letter)
                    .font(.caption.bold())
                    .foregroundColor(.black)
                    .frame(width: 20, height: 20)
                    .background(.cyan, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                    Text(streetName(station.position)).font(.caption.bold()).lineLimit(1)
                    let meters = V15TransitGuide.distance(player, station.position)
                    if meters.isFinite && meters <= 3_000_000 {
                        Text(chinese ? "直线 \(Int(meters.rounded())) 米" : "\(Int(meters.rounded())) m direct")
                            .font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                    }
                }
                Spacer()
                Image(systemName: "location.fill").font(.caption).foregroundColor(.cyan)
            }
            .padding(.horizontal, 7)
            .frame(minHeight: 44)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityHint(chinese ? "设为导航目的地" : "Set as navigation destination")
        .accessibilityIdentifier("nyc.map.shuttle.stop." + letter)
    }
}


/// Optional compact local area browser. Selection uses the existing offline
/// map; it does not dispatch an NPC command or create an activity reward.
struct V15CivilianAreaHUD:View{
    let observation:V15CivilianAreaObservation
    let player:SIMD2<Double>
    let chinese:Bool
    let select:(Int)->Void
    @State private var expanded=false
    @State private var sort:V15CivilianAreaObservation.Sort = .nearest
    @State private var showEvents=false
    @State private var eventFilter:V15CivilianEventJournal.Reason?=nil

    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}

    private func label(_ purpose:V15CivilianPurpose)->String{
        switch purpose{
        case .commute:return tr("Commute","通勤")
        case .errands:return tr("Errands","采购")
        case .recreation:return tr("Recreation","休闲")
        case .neighborhood:return tr("Neighborhood","社区")
        case .returnHome:return tr("Return home","返家")
        case .eveningWalk:return tr("Evening walk","夜间散步")
        }
    }

    private func symbol(_ purpose:V15CivilianPurpose)->String{
        switch purpose{
        case .commute:return "briefcase"
        case .errands:return "basket"
        case .recreation:return "leaf"
        case .neighborhood:return "house"
        case .returnHome:return "door.left.hand.open"
        case .eveningWalk:return "moon.stars"
        }
    }

    private var rows:[V15CivilianAreaObservation.Row]{
        observation.rows(observer:player,sort:sort,limit:expanded ? 8:1)
    }

    var body:some View{
        V10Glass{
            VStack(alignment:.leading,spacing:5){
                Button{
                    expanded.toggle()
                }label:{
                    HStack(spacing:5){
                        Image(systemName:"person.2.fill").foregroundColor(.mint)
                        Text(tr("Local life","城市生活")).font(.caption2.bold())
                        Text(String(observation.visible.count)).monospacedDigit().font(.caption2)
                        Image(systemName:expanded ? "chevron.up":"chevron.down").font(.caption2)
                    }.frame(minHeight:28)
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("nyc.v15.civilian.open")
                if expanded{
                    Picker(tr("View","视图"),selection:$showEvents){
                        Text(tr("Areas","区域")).tag(false)
                        Text(tr("Events","事件")).tag(true)
                    }.pickerStyle(.segmented)
                    if !showEvents{
                        Picker(tr("Sort","排序"),selection:$sort){
                            Text(tr("Near","附近")).tag(V15CivilianAreaObservation.Sort.nearest)
                            Text(tr("Active","活动")).tag(V15CivilianAreaObservation.Sort.active)
                            Text(tr("Inbound","前往")).tag(V15CivilianAreaObservation.Sort.approaching)
                        }.pickerStyle(.segmented)
                    }
                    ScrollView{
                        VStack(alignment:.leading,spacing:5){
                            if showEvents{events}
                            else{
                                census
                                ForEach(rows){row in area(row)}
                            }
                            Text(tr("Observed sidewalk areas · fictional activity",
                                    "已观测人行道区域 · 虚构游戏活动"))
                                .font(.system(size:9)).foregroundColor(.white.opacity(0.65))
                        }
                    }.frame(maxHeight:160)
                }else if let row=rows.first{
                    Text(tr("Nearest area","最近活动区")+" \(Int(row.distance.rounded())) m")
                        .font(.caption2.monospacedDigit()).foregroundColor(.white.opacity(0.75))
                }else if let feed=observation.feed{
                    Text(tr("Recent events","近期事件")+" \(feed.groups.count)")
                        .font(.caption2.monospacedDigit())
                }
            }.frame(width:expanded ? 194:112)
        }.accessibilityIdentifier("nyc.v15.civilian.hud")
    }

    private var census:some View{
        let active=observation.visible.reduce(0){$0+$1.dwelling}
        let inbound=observation.visible.reduce(0){$0+$1.approaching}
        return VStack(alignment:.leading,spacing:4){
            HStack{
                Label(String(active),systemImage:"person.2")
                Spacer()
                Label(String(inbound),systemImage:"arrow.right")
            }.font(.caption.bold()).monospacedDigit()
            HStack{
                Text(tr("At areas","区域停留"))
                Spacer()
                Text(tr("Approaching","前往区域"))
            }.font(.system(size:9)).foregroundColor(.white.opacity(0.65))
            if let main=observation.purposes.sorted(by:{
                $0.value==$1.value ? $0.key<$1.key:$0.value>$1.value
            }).first,let purpose=V15CivilianPurpose(rawValue:main.key){
                Label(label(purpose),systemImage:symbol(purpose))
                    .font(.caption2).foregroundColor(.mint)
            }
        }.padding(6)
            .background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:6))
    }

    private func reason(_ value:V15CivilianEventJournal.Reason)->String{
        switch value{
        case .began:return tr("Activity began","活动开始")
        case .completed:return tr("Activity completed","活动完成")
        case .streamedOut:return tr("Left local simulation","离开模拟区域")
        case .boarded:return tr("Boarded bus","登上公交")
        }
    }

    private func reasonIcon(_ value:V15CivilianEventJournal.Reason)->String{
        switch value{
        case .began:return "play.circle"
        case .completed:return "checkmark.circle"
        case .streamedOut:return "arrow.up.right.circle"
        case .boarded:return "bus"
        }
    }

    @ViewBuilder private var events:some View{
        if let feed=observation.feed{
            HStack{
                Label(String(feed.count(reason:.began)),systemImage:"play.circle")
                Spacer()
                Label(String(feed.count(reason:.completed)),systemImage:"checkmark.circle")
                Spacer()
                Label(String(feed.count(reason:.boarded)),systemImage:"bus")
            }.font(.caption2.bold()).monospacedDigit()
            Menu{
                Button(tr("All events","全部事件")){eventFilter=nil}
                ForEach([V15CivilianEventJournal.Reason.began,.completed,.streamedOut,.boarded],id:\.self){value in
                    Button(reason(value)){eventFilter=value}
                }
            }label:{
                HStack{
                    Text(eventFilter.map(reason) ?? tr("All events","全部事件"))
                    Spacer()
                    Image(systemName:"line.3.horizontal.decrease.circle")
                }.font(.caption2)
            }.accessibilityIdentifier("nyc.v15.civilian.event.filter")
            let rows=feed.filtered(eventFilter)
            if rows.isEmpty{
                Text(tr("No recent qualified event","暂无符合条件的近期事件"))
                    .font(.caption2).foregroundColor(.white.opacity(0.65))
            }
            ForEach(rows){row in
                VStack(alignment:.leading,spacing:4){
                    HStack{
                        Label(reason(row.id.reason),systemImage:reasonIcon(row.id.reason))
                            .font(.caption2.bold())
                        Spacer()
                        Text("×\(row.count)").monospacedDigit().font(.caption2)
                    }
                    HStack{
                        Label(label(row.id.purpose),systemImage:symbol(row.id.purpose))
                        Spacer()
                        if let elapsed=feed.elapsed(row){
                            Text("\(Int(elapsed.rounded())) s")
                                .monospacedDigit()
                        }
                    }.font(.system(size:9)).foregroundColor(.white.opacity(0.75))
                }.padding(6)
                    .background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:6))
            }
        }else{
            Text(tr("No event observation","暂无事件观测")).font(.caption2)
        }
    }

    private func area(_ row:V15CivilianAreaObservation.Row)->some View{
        Button{select(row.id)}label:{
            VStack(alignment:.leading,spacing:4){
                HStack{
                    if let purpose=row.destination.dominant{
                        Label(label(purpose),systemImage:symbol(purpose)).font(.caption2.bold())
                    }
                    Spacer()
                    Text("\(Int(row.distance.rounded())) m").font(.caption2.monospacedDigit())
                }
                HStack{
                    Text(tr("At","停留")+" \(row.destination.dwelling)")
                    Text(tr("Inbound","前往")+" \(row.destination.approaching)")
                    Spacer()
                    Image(systemName:"location")
                }.font(.system(size:9)).foregroundColor(.white.opacity(0.75))
            }.padding(6)
                .background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:6))
        }.buttonStyle(.plain)
            .accessibilityLabel(tr("Navigate to observed sidewalk area","导航至已观测人行道区域"))
            .accessibilityIdentifier("nyc.v15.civilian.area.\(row.id)")
    }
}
