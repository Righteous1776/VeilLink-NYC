import SwiftUI
import UIKit

enum V10CacheProfile:String,CaseIterable {
    case automatic,standard,expanded
    static let key="NYC.V10.cacheProfile"
    static var selected:Self{Self(rawValue:UserDefaults.standard.string(forKey:key) ?? "") ?? .automatic}
    var label:String {
        switch self {case .automatic:return "Auto · 136–208 MiB";case .standard:return "Standard · 136 MiB";case .expanded:return "Expanded allowed · 208 MiB"}
    }
}
// HUD-only animations; no implicit animation on physics, camera or map pose.
enum V10HUDMotion {
    static func selection(_ reduced:Bool)->Animation?{reduced ? nil:.spring(response:0.25,dampingFraction:0.82)}
    static func overlay(_ reduced:Bool)->Animation?{reduced ? nil:.easeInOut(duration:0.18)}
    static func feedback(_ style:UIImpactFeedbackGenerator.FeedbackStyle = .light){
        UIImpactFeedbackGenerator(style:style).impactOccurred()
    }
}
struct V10Glass<Content:View>:View{
    let content:Content
    init(@ViewBuilder content:()->Content){self.content=content()}
    var body:some View{
        content.padding(9)
            .background(.black.opacity(0.68),in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(.white.opacity(0.18),lineWidth:1).allowsHitTesting(false))
    }
}
struct V10HUDButtonStyle:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration)->some View{
        configuration.label
            .frame(minWidth:44,minHeight:44)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduced ? 0.94:1)
            .opacity(configuration.isPressed ? 0.74:1)
            .animation(V10HUDMotion.selection(reduced),value:configuration.isPressed)
    }
}
struct V10TouchStick:View{
    let driving:Bool
    var size:Double=112
    let action:(Double,Double)->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var tracking=false
    @State private var knob=CGSize.zero
    private var radius:Double{size*36/112}
    private func release(){
        action(0,0)
        withAnimation(V10HUDMotion.selection(reduced)){knob = .zero}
    }
    var body:some View {
        ZStack{
            Circle().fill(.black.opacity(0.48)).frame(width:size,height:size)
            Circle().strokeBorder(.white.opacity(tracking ? 0.65:0.24),lineWidth:1).frame(width:size,height:size)
            if driving{Image(systemName:"steeringwheel").font(.system(size:size*0.36)).rotationEffect(.degrees(Double(knob.width)*1.5))}
            else{Circle().fill(.white.opacity(0.72)).frame(width:size*0.36,height:size*0.36).offset(knob)}
        }.contentShape(Circle()).gesture(DragGesture(minimumDistance:0)
            .updating($tracking){_,state,_ in state=true}
            .onChanged{v in
                let factor=max(1,hypot(v.translation.width,v.translation.height)/radius)
                knob=CGSize(width:v.translation.width/factor,height:v.translation.height/factor)
                action(Double(knob.width/radius),driving ? 0:Double(knob.height/radius))
            }.onEnded{_ in release()})
        .onChange(of:tracking){if !$0{release()}}
        .onDisappear{release()}
        .accessibilityLabel(driving ? "Steering":"Move observer")
        .accessibilityIdentifier("nyc.control.stick")
    }
}
// Two independent, self-centering flight gestures. The label and directional
// glyphs are inside the pad footprint so compact layouts retain world view.
struct V15FlightTouchStick:View {
    let orientation:Bool
    let size:Double
    let chinese:Bool
    let action:(Double,Double,Bool)->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var tracking=false
    @State private var knob=CGSize.zero
    private var radius:Double{size*0.33}
    private var title:String{orientation ? (chinese ? "转向 / 升降":"TURN / LIFT"):(chinese ? "平面移动":"MOVE")}
    private var top:String{orientation ? (chinese ? "升":"UP"):(chinese ? "前":"FWD")}
    private var bottom:String{orientation ? (chinese ? "降":"DOWN"):(chinese ? "后":"BACK")}
    private var left:String{orientation ? "arrow.counterclockwise":"arrow.left"}
    private var right:String{orientation ? "arrow.clockwise":"arrow.right"}
    private func release(){
        action(0,0,false)
        withAnimation(V10HUDMotion.selection(reduced)){knob = .zero}
    }
    var body:some View{
        ZStack{
            Circle().fill(Color.black.opacity(0.56))
            Circle().strokeBorder(Color.white.opacity(tracking ? 0.72:0.32),lineWidth:1.2)
            Circle().strokeBorder(Color.white.opacity(0.12),lineWidth:1).padding(size*0.17)
            VStack(spacing:0){
                Text(top).font(.system(size:9,weight:.semibold)).lineLimit(1)
                Spacer(minLength:0)
                Text(bottom).font(.system(size:9,weight:.semibold)).lineLimit(1)
            }.padding(.vertical,5)
            HStack{
                Image(systemName:left).font(.system(size:12,weight:.semibold))
                Spacer(minLength:0)
                Image(systemName:right).font(.system(size:12,weight:.semibold))
            }.padding(.horizontal,7)
            Circle().fill(Color.white.opacity(tracking ? 0.90:0.66))
                .frame(width:size*0.32,height:size*0.32)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.20),lineWidth:1))
                .offset(knob)
            if !tracking{
                Text(title).font(.system(size:9,weight:.bold)).lineLimit(1)
                    .padding(.horizontal,4).padding(.vertical,2)
                    .background(Color.black.opacity(0.72),in:Capsule())
                    .offset(y:size*0.28)
            }
        }
        .foregroundColor(.white)
        .frame(width:size,height:size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance:0)
            .updating($tracking){_,state,_ in state=true}
            .onChanged{value in
                let scale=max(1,hypot(value.translation.width,value.translation.height)/radius)
                knob=CGSize(width:value.translation.width/scale,height:value.translation.height/scale)
                action(Double(knob.width/radius),Double(knob.height/radius),true)
            }
            .onEnded{_ in release()})
        .onChange(of:tracking){if !$0{release()}}
        .onDisappear{release()}
        .accessibilityLabel(title)
        .accessibilityHint(orientation ? (chinese ? "左右转向，上下升降":"Horizontal yaw, vertical lift"):(chinese ? "前后移动，左右平移":"Forward, backward and lateral movement"))
        .accessibilityIdentifier(orientation ? "nyc.control.flight.orientation":"nyc.control.flight.translation")
    }
}
struct V10TouchPedal:View {
    let title:String;let icon:String
    var width:Double=64
    var height:Double=94
    let action:(Bool)->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var tracking=false
    @State private var held=false
    private func release(){if held{held=false;action(false)}}
    var body:some View {
        VStack(spacing:4){Image(systemName:icon).font(.title2);Text(V14Language.selected.text(title)).font(.system(size:9,weight:.bold)).lineLimit(1).minimumScaleFactor(0.7)}
        .frame(width:width,height:height)
        .background(held ? Color.yellow.opacity(0.65):Color.black.opacity(0.62),in:RoundedRectangle(cornerRadius:18))
        .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.white.opacity(held ? 0.65:0.24),lineWidth:1).allowsHitTesting(false))
        .scaleEffect(held && !reduced ? 0.96:1)
        .animation(V10HUDMotion.selection(reduced),value:held)
        .contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0)
            .updating($tracking){_,state,_ in state=true}
            .onChanged{_ in if !held{held=true;action(true);V10HUDMotion.feedback()}}
            .onEnded{_ in release()})
        .onChange(of:tracking){if !$0{release()}}
        .onDisappear{release()}
        .accessibilityLabel(title)
        .accessibilityIdentifier("nyc.control."+title)
    }
}


// V14 console presentation: shared visual tokens; no runtime/physics dependency.
enum V14ConsoleTheme {
    static let accent=Color(red:0.96,green:0.81,blue:0.40)
    static let panel=Color(red:0.055,green:0.075,blue:0.10)
    static let muted=Color.white.opacity(0.64)
}
struct V14ConsolePanel<Content:View>:View{
    let content:Content
    init(@ViewBuilder content:()->Content){self.content=content()}
    var body:some View{
        content.padding(10)
            .background(V14ConsoleTheme.panel.opacity(0.88),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.white.opacity(0.14),lineWidth:1).allowsHitTesting(false))
    }
}
struct V14ConsoleHint:View{
    let key:String
    let label:String
    var body:some View{
        HStack(spacing:4){
            Text(key).font(.system(size:10,weight:.bold,design:.monospaced))
                .foregroundColor(V14ConsoleTheme.accent).padding(.horizontal,5).padding(.vertical,3)
                .background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:4))
                .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.white.opacity(0.20),lineWidth:1))
            Text(label).font(.system(size:10,weight:.medium)).foregroundColor(.white).lineLimit(1)
        }.accessibilityElement(children:.combine)
    }
}
struct V14ConsoleFocusRow:View{
    let title:String
    let focused:Bool
    let enabled:Bool
    var body:some View{
        HStack(spacing:9){
            RoundedRectangle(cornerRadius:2).fill(focused ? V14ConsoleTheme.accent:Color.clear).frame(width:3,height:23)
            Text(title).font(.system(size:13,weight:focused ? .semibold:.regular)).lineLimit(2)
                .foregroundColor(enabled ? .white:V14ConsoleTheme.muted)
            Spacer(minLength:4)
            if focused{Image(systemName:enabled ? "chevron.right":"lock.fill").font(.system(size:11,weight:.bold)).foregroundColor(V14ConsoleTheme.accent)}
        }.padding(.horizontal,9).frame(minHeight:36)
         .background(focused ? V14ConsoleTheme.accent.opacity(0.13):Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:7))
         .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(focused ? V14ConsoleTheme.accent.opacity(0.8):Color.clear,lineWidth:1))
         .accessibilityAddTraits(focused ? .isSelected:[])
    }
}


// Compact landscape wheel: stable geometry shared with the controller
// selector; accessible buttons remain available without drag gestures.
struct V15RideWheelOverlay:View{
    let state:V15RideWheel
    let chinese,controller:Bool
    let active:V10MobilityMode
    let roadChoice:UInt32
    let ownedFamily:UInt32?
    let onPoint:(Double,Double,Double)->Void
    let onSelect:(Int)->Void
    let onConfirm:()->Void
    let onBack:()->Void
    let onCancel:()->Void
    @GestureState private var dragging=false
    @State private var moved=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var title:String{
        state.page == .road ? (chinese ? "汽车车型":"ROAD CARS"):(chinese ? "载具选择":"VEHICLE SELECT")
    }
    private var hint:String{
        if state.page == .road,let ownedFamily{
            let owned=V15RideWheelItem(mode:.sedan,family:ownedFamily).label(chinese:chinese)
            return chinese ? "自有车辆：\(owned) · 当前仅一个汽车位":"Owned: \(owned) · single road slot"
        }
        return controller ? (chinese ? "右摇杆选择 · A 确认 · B 返回":"RIGHT STICK · A SELECT · B BACK"):
            (chinese ? "滑向选项后松手，或直接点击":"DRAG & RELEASE OR TAP")
    }
    private func isActive(_ item:V15RideWheelItem)->Bool{
        if let family=item.family{return active == .sedan && family==(ownedFamily ?? roadChoice)}
        return active==item.mode
    }
    var body:some View{
        GeometryReader{g in
            let diameter=max(156,min(290,min(g.size.width-22,g.size.height-64)))
            let center=diameter/2
            let radius=diameter*0.35
            ZStack{
                Color.black.opacity(0.57).ignoresSafeArea()
                    .onTapGesture{onCancel()}
                VStack(spacing:5){
                    Text(title).font(.system(size:12,weight:.heavy,design:.monospaced))
                        .tracking(2).foregroundColor(.white.opacity(0.88))
                    ZStack{
                        Circle().fill(.ultraThinMaterial).environment(\.colorScheme,.dark)
                        Circle().strokeBorder(Color.white.opacity(0.22),lineWidth:1)
                        Circle().strokeBorder(Color.white.opacity(0.10),lineWidth:1)
                            .padding(diameter*0.19)
                        ForEach(state.items.indices,id:\.self){index in
                            let item=state.items[index]
                            let offset=V15RideWheel.center(index:index,count:state.items.count,radius:Double(radius))
                            let selected=state.highlighted==index
                            Button{onSelect(index)}label:{
                                VStack(spacing:2){
                                    Image(systemName:item.icon).font(.system(size:diameter<210 ? 18:24,weight:.semibold))
                                    Text(item.label(chinese:chinese)).font(.system(size:diameter<210 ? 8:10,weight:.semibold))
                                        .lineLimit(1).minimumScaleFactor(0.7)
                                }
                                .frame(width:diameter<210 ? 52:69,height:diameter<210 ? 44:56)
                                .foregroundColor(selected ? .black:isActive(item) ? .yellow:.white)
                                .background(selected ? Color.yellow:Color.black.opacity(0.34),in:RoundedRectangle(cornerRadius:12))
                                .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(isActive(item) ? Color.yellow.opacity(0.9):Color.white.opacity(0.15),lineWidth:1)}
                            }.buttonStyle(.plain)
                            .accessibilityIdentifier("nyc.wheel."+item.id)
                            .accessibilityAddTraits(selected ? .isSelected:[])
                            .position(x:center+CGFloat(offset.x),y:center+CGFloat(offset.y))
                        }
                        Button(action:onBack){
                            VStack(spacing:4){
                                Image(systemName:state.page == .road ? "chevron.left":"xmark").font(.system(size:16,weight:.semibold))
                                Text(state.page == .road ? (chinese ? "返回":"BACK"):(chinese ? "取消":"CANCEL"))
                                    .font(.system(size:9,weight:.bold))
                            }.foregroundColor(.white)
                            .frame(width:diameter*0.28,height:diameter*0.28)
                            .background(.black.opacity(0.62),in:Circle())
                        }.buttonStyle(.plain).accessibilityIdentifier("nyc.wheel.back")
                    }
                    .frame(width:diameter,height:diameter)
                    .contentShape(Circle())
                    .coordinateSpace(name:"v15RideWheel")
                    .simultaneousGesture(DragGesture(minimumDistance:12,coordinateSpace:.named("v15RideWheel"))
                        .updating($dragging){_,flag,_ in flag=true}
                        .onChanged{value in
                            moved=true
                            onPoint(Double(value.location.x-center),Double(value.location.y-center),Double(diameter*0.17))
                        }
                        .onEnded{value in
                            guard moved else{return};moved=false
                            let x=Double(value.location.x-center),y=Double(value.location.y-center)
                            if hypot(x,y)>Double(diameter*0.62){onCancel();return}
                            onPoint(x,y,Double(diameter*0.17))
                            if hypot(x,y)<Double(diameter*0.17){onBack()}else{onConfirm()}
                        })
                    Text(hint).font(.system(size:10,weight:.medium)).foregroundColor(.white.opacity(0.85))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if controller{
                        Text(state.selected?.label(chinese:chinese) ?? (chinese ? "选择一个方向":"Choose a direction"))
                            .font(.system(size:11,weight:.semibold)).foregroundColor(.yellow)
                    }
                }
                .padding(4)
            }
        }
        .accessibilityIdentifier("nyc.vehicle.wheel")
        .animation(reduced ? nil:.easeOut(duration:0.12),value:state.page)
    }
}
