import SwiftUI

enum V15IndoorGuideTarget:Equatable{
    case pavilion
    case shelf(V15RetailDepartment)
    case checkout
    case exit
    case reception
    case guestDoor(Int)
    case guestRest
    case guestReturn
    case careReturn
    case careEnter
    case careForward
    case careRestore
    case courtEnter
    case courtReturn
    var symbol:String{
        switch self{
        case .pavilion:return "mappin"
        case .shelf(let department):
            switch department{
            case .drinks:return "waterbottle"
            case .bakery:return "birthday.cake"
            case .groceries:return "basket"
            case .household:return "shippingbox"
            }
        case .checkout:return "creditcard"
        case .exit:return "door.left.hand.open"
        case .reception:return "person.crop.rectangle"
        case .guestDoor:return "door.left.hand.closed"
        case .guestRest:return "bed.double"
        case .guestReturn,.careReturn:return "arrow.uturn.backward"
        case .careEnter,.careForward:return "arrow.right.circle"
        case .careRestore:return "cross.case"
        case .courtEnter:return "sportscourt"
        case .courtReturn:return "arrow.uturn.backward"
        }
    }
    func title(chinese:Bool)->String{
        switch self{
        case .pavilion:return chinese ? "下一地点":"Next location"
        case .shelf(let department):return chinese ? department.chinese:department.title
        case .checkout:return chinese ? "收银柜台":"Checkout"
        case .exit:return chinese ? "出口":"Exit"
        case .reception:return chinese ? "访客接待":"Reception"
        case .guestDoor(let number):return (chinese ? "客房 ":"Room ")+String(number)
        case .guestRest:return chinese ? "休息区":"Rest area"
        case .guestReturn:return chinese ? "返回走廊":"Return to corridor"
        case .careReturn:return chinese ? "返回上一房间":"Return to previous room"
        case .careEnter:return chinese ? "医疗区入口":"Care wing entry"
        case .careForward:return chinese ? "前往下一房间":"Next room"
        case .careRestore:return chinese ? "游戏 HP 恢复点":"Game HP recovery"
        case .courtEnter:return chinese ? "公共球场入口":"Court entrance"
        case .courtReturn:return chinese ? "返回展馆":"Return to pavilion"
        }
    }
}
final class V15IndoorGuideModel:ObservableObject{
    private struct Key:Equatable{
        let room:V13InteriorRoom
        let layout:Int?
        let portal:String?
        let lodgingRoom:Bool
        let hospitalRoom:V15HospitalRoom?
        let court:Bool
    }
    @Published private(set) var route:V15IndoorPath?
    @Published private(set) var progress:V15IndoorRouteProgress?
    @Published private(set) var target:V15IndoorGuideTarget?
    @Published private(set) var choices:[V15IndoorGuideTarget]=[]
    @Published private(set) var unavailable=false
    private var grid:V15IndoorRouteGrid?
    private var key:Key?
    private var lastStart:V15IndoorPoint?
    private var lastGoal:V15IndoorPoint?
    private var manual:V15IndoorGuideTarget?
    private var lastBasket=0
    private var pad=V15IndoorPadGate()
    func select(_ value:V15IndoorGuideTarget){
        guard choices.contains(value) else{return}
        manual=value
        lastGoal=nil
    }
    func resetPad(){pad.reset()}
    func pollPad(left:Bool,right:Bool,other:Bool,neutral:Bool,eligible:Bool)->Bool{
        guard let delta=pad.poll(left:left,right:right,other:other,neutral:neutral,eligible:eligible && choices.count>1),
              let next=V15IndoorChoiceCycle.next(in:choices,current:target,delta:delta) else{return false}
        select(next)
        return true
    }
    private func setChoices(_ values:[V15IndoorGuideTarget]){
        if choices != values{choices=values;pad.reset()}
        if let manual,!values.contains(manual){self.manual=nil;lastGoal=nil}
    }
    func clear(){
        if route != nil{route=nil}
        if progress != nil{progress=nil}
        if target != nil{target=nil}
        if unavailable{unavailable=false}
        setChoices([]);pad.reset()
        grid=nil;key=nil;lastStart=nil;lastGoal=nil;manual=nil;lastBasket=0
    }
    func update(state:V13InteriorState?,completed:UInt32,basket:Int){
        guard let state,state.valid else{clear();return}
        let nextKey=Key(room:state.room,layout:state.sourceLayout,portal:state.retailPortalID,lodgingRoom:state.lodgingRoom,hospitalRoom:state.hospitalRoom,court:state.courtActive)
        if nextKey != key{
            key=nextKey
            pad.reset()
            grid=try? V15IndoorRouteGrid(bounds:state.floorPlan().bounds,resolution:state.courtActive ? 0.5:state.hospitalRoom == nil ? 0.25:0.125,clear:state.clear)
            lastStart=nil;lastGoal=nil;manual=nil
            if route != nil{route=nil}
            if progress != nil{progress=nil}
        }
        let retail=state.room == .cafe && state.sourceLayout==15
        if retail && basket>lastBasket{manual=nil;lastGoal=nil}
        lastBasket=basket
        let automatic:V15IndoorGuideTarget
        let available:[V15IndoorGuideTarget]
        if state.courtActive{
            automatic = .courtReturn
            available = [.courtReturn]
        }else if let room=state.hospitalRoom{
            automatic = room == .ward ? .careRestore:.careForward
            available = [.careReturn,automatic]
        }else if state.lodgingRoom{
            automatic = state.lodging?.rested==true ? .guestReturn:.guestRest
            available = state.lodging?.rested==true ? [.guestReturn]:[.guestRest,.guestReturn]
        }else if state.room == .lobby,let stay=state.lodging{
            automatic = stay.rested ? .reception:.guestDoor(stay.room ?? 202)
            available = stay.rested ? [.reception]:[.reception,automatic]
        }else if retail{
            automatic = basket>0 ? .checkout:state.directRetail ? .exit:.pavilion
            available = (state.directRetail ? []:[V15IndoorGuideTarget.pavilion]) +
                V15RetailDepartment.allCases.map{.shelf($0)} + [.checkout,.exit]
        }else if state.room == .lobby && state.sourceLayout==15{
            automatic = .pavilion
            var entries:[V15IndoorGuideTarget]=[.pavilion]
            if V15HospitalAccess.available{entries.append(.careEnter)}
            if V15CivicCourt.installed != nil{entries.append(.courtEnter)}
            available=entries
        }else{
            automatic = .pavilion
            available = [.pavilion]
        }
        setChoices(available)
        let chosen=manual ?? automatic
        if target != chosen{target=chosen}
        let goal:V15IndoorPoint?
        switch chosen{
        case .pavilion:
            let point=V15PavilionTour(completed:completed,room:state.room).mapTarget(in:state)
            goal=point.map{.init(x:$0.x,z:$0.y)}
        case .checkout:
            goal = .init(x:V15RetailLayout.checkout.x,z:V15RetailLayout.checkout.z)
        case .shelf(let department):
            goal=V15RetailLayout.position(.shelf(department)).map{.init(x:$0.x,z:$0.z)}
        case .exit:
            goal=state.navigation.map{.init(x:$0.entry.x,z:$0.entry.y)}
        case .reception:
            goal = .init(x:V15LodgingLayout.reception.x,z:V15LodgingLayout.reception.y)
        case .guestDoor(let n):
            goal=V15LodgingLayout.door(n).map{.init(x:$0.approach.x,z:$0.approach.y)}
        case .guestRest:
            goal = .init(x:V15LodgingLayout.rest.x,z:V15LodgingLayout.rest.y)
        case .courtEnter:
            goal = .init(x:V15CivicCourt.lobby.x,z:V15CivicCourt.lobby.y)
        case .courtReturn:
            goal=state.courtGrid.map{.init(x:$0.entry.x,z:$0.entry.y)}
        case .careReturn:
            goal=state.hospitalGrid?.entry.map{.init(x:$0.x,z:$0.y)}
        case .careEnter:
            goal = .init(x:V15HospitalAccess.lobby.x,z:V15HospitalAccess.lobby.y)
        case .careForward,.careRestore:
            goal=state.hospitalGrid?.exit.map{.init(x:$0.x,z:$0.y)}
        case .guestReturn:
            goal = .init(x:V15LodgingLayout.roomEntry.x,z:V15LodgingLayout.roomEntry.y)
        }
        guard let goal,let grid else{
            if route != nil{route=nil}
            if progress != nil{progress=nil}
            lastStart=nil;lastGoal=nil
            unavailable=goal != nil
            return
        }
        let start=V15IndoorPoint(x:state.x,z:state.z)
        if lastGoal==goal,let lastStart,lastStart.distance(start)<0.16{
            updateProgress(at:start)
            return
        }
        lastStart=start;lastGoal=goal
        do{
            let next=try V15IndoorRouteSolver.route(grid:grid,from:start,to:goal,clear:state.clear)
            if route != next{route=next}
            updateProgress(at:start)
            if unavailable{unavailable=false}
        }catch{
            if route != nil{route=nil}
            if progress != nil{progress=nil}
            if !unavailable{unavailable=true}
        }
    }
    private func updateProgress(at position:V15IndoorPoint){
        let next=route.flatMap{V15IndoorRouteProgress(path:$0,position:position)}
        if progress != next{progress=next}
    }
}
struct V15IndoorGuideView:View{
    @ObservedObject var guide:V15IndoorGuideModel
    let controller:Bool
    let chinese:Bool
    let select:(V15IndoorGuideTarget)->Void
    var body:some View{
        if let target=guide.target{
            VStack(alignment:.leading,spacing:4){
                HStack(spacing:4){
                    Image(systemName:target.symbol).foregroundColor(.yellow)
                    Text(target.title(chinese:chinese)).font(.caption2.bold())
                    if let progress=guide.progress{
                        Text(progress.reached ? (chinese ? "已到达":"Here"):"~\(Int(ceil(progress.remaining))) m")
                            .font(.caption2.monospacedDigit())
                    }else if guide.unavailable{
                        Text(chinese ? "无可达路线":"No route").font(.caption2)
                            .foregroundColor(.orange)
                    }
                }
                if let progress=guide.progress, !progress.reached {
                    HStack(spacing:4){
                        Image(systemName:bendSymbol(progress.upcomingBend))
                            .foregroundColor(.yellow)
                        Text(bendText(progress))
                            .font(.system(size:10,weight:.medium))
                            .lineLimit(2)
                    }
                    .foregroundColor(.white)
                    .accessibilityIdentifier("nyc.v15.interior.next")
                }
                if guide.choices.count>1{
                    if controller{
                        Text(chinese ? "← → 切换导航目标":"← → Change destination")
                            .font(.caption2.bold()).foregroundColor(.yellow)
                            .accessibilityIdentifier("nyc.v15.interior.pad")
                    }else{
                        HStack(spacing:3){
                            ForEach(Array(guide.choices.enumerated()),id:\.offset){_,target in
                                choice(target)
                            }
                        }
                    }
                }
            }
            .padding(6)
            .background(Color.black.opacity(0.72),in:RoundedRectangle(cornerRadius:8))
            .accessibilityIdentifier("nyc.v15.interior.guide")
        }
    }
    private func bendSymbol(_ bend:V15IndoorRouteProgress.Bend?)->String{
        switch bend{
        case .left:return "arrow.turn.up.left"
        case .right:return "arrow.turn.up.right"
        case .reverse:return "arrow.uturn.down"
        case .straight:return "arrow.up"
        case nil:return "location.circle"
        }
    }
    private func bendText(_ progress:V15IndoorRouteProgress)->String{
        let distance="~"+String(Int(ceil(progress.nextDistance)))+" m"
        switch progress.upcomingBend{
        case .left:return chinese ? distance+" 后沿路线左转":distance+" then turn left along path"
        case .right:return chinese ? distance+" 后沿路线右转":distance+" then turn right along path"
        case .reverse:return chinese ? distance+" 后沿路线折返":distance+" then reverse along path"
        case .straight:return chinese ? distance+" 后继续沿路线":distance+" then continue along path"
        case nil:return chinese ? "沿黄线前往目标 · "+distance:"Follow yellow path · "+distance
        }
    }
    private func choice(_ target:V15IndoorGuideTarget)->some View{
        Button{select(target)}label:{
            Image(systemName:target.symbol)
                .font(.system(size:11,weight:.medium))
                .frame(width:27,height:30)
                .background(guide.target==target ? Color.yellow.opacity(0.22):Color.white.opacity(0.06),
                            in:RoundedRectangle(cornerRadius:5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(target.title(chinese:chinese))
    }
}
