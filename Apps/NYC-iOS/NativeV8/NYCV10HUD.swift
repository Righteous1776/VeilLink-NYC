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


// The recognizer lives on a stable, separate UIKit view, so inserting
// the center overlay does not interrupt the original finger's gesture.
struct V15RideHoldButton:UIViewRepresentable{
    enum Event{case began,moved(Double,Double),ended(Double,Double),cancelled}
    let chinese:Bool
    let enabled:Bool
    let action:(Event)->Void
    final class Coordinator:NSObject,UIGestureRecognizerDelegate{
        var action:(Event)->Void
        var origin=CGPoint.zero
        var active=false
        var enabled=false
        init(_ action:@escaping(Event)->Void){self.action=action}
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool{
            // Permit the outer touch-ownership observer, not a second vehicle action.
            gestureRecognizer is UILongPressGestureRecognizer
        }
        @objc func held(_ g:UILongPressGestureRecognizer){
            guard enabled,let view=g.view else{return}
            let p=g.location(in:view)
            switch g.state{
            case .began:
                active=true;origin=p;action(.began)
            case .changed:
                if active{action(.moved(Double(p.x-origin.x),Double(p.y-origin.y)))}
            case .ended:
                if active{active=false;action(.ended(Double(p.x-origin.x),Double(p.y-origin.y)))}
            case .cancelled,.failed:
                if active{active=false;action(.cancelled)}
            default:break
            }
        }
    }
    func makeCoordinator()->Coordinator{Coordinator(action)}
    func makeUIView(context:Context)->UIView{
        let view=UIView()
        view.backgroundColor = .clear
        view.accessibilityIdentifier="nyc.control.vehicleWheel"
        let gesture=UILongPressGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.held(_:)))
        gesture.minimumPressDuration=V15RideHold.delay
        gesture.allowableMovement=15
        gesture.numberOfTouchesRequired=1
        gesture.delegate=context.coordinator
        gesture.cancelsTouchesInView=true
        view.addGestureRecognizer(gesture)
        applyAvailability(to:view,coordinator:context.coordinator)
        return view
    }
    func updateUIView(_ view:UIView,context:Context){
        context.coordinator.action=action
        applyAvailability(to:view,coordinator:context.coordinator)
    }
    // A UIKit accessibility element does not necessarily inherit the
    // SwiftUI wrapper's accessibilityHidden modifier. Apply the very same
    // availability contract to the actual UIKit element and recognizer.
    // Keeping the view mounted preserves an eligible hold/slide gesture.
    private func applyAvailability(to view:UIView,coordinator:Coordinator){
        coordinator.enabled=enabled
        // The owning screen closes the wheel on loss of eligibility.
        // Clear recognizer state before disabling it so a synchronous
        // UIKit cancellation cannot publish a stale selection or reset
        // SwiftUI state from inside updateUIView.
        if !enabled{coordinator.active=false}
        for gesture in view.gestureRecognizers ?? [] where gesture.isEnabled != enabled{
            gesture.isEnabled=enabled
        }
        view.isHidden = !enabled
        view.isUserInteractionEnabled=enabled
        view.isAccessibilityElement=enabled
        view.accessibilityElementsHidden = !enabled
        view.accessibilityTraits=enabled ? .button:[.button,.notEnabled]
        view.accessibilityLabel=chinese ? "长按选择载具":"Hold to select vehicle"
        view.accessibilityHint=chinese ? "按住后移动手指，松开确认":"Hold, slide, release"
    }
    static func dismantleUIView(_ uiView:UIView,coordinator:Coordinator){
        // The owner closes the wheel on context/lifecycle changes.
        coordinator.enabled=false
        coordinator.active=false
    }
}
private struct V15WheelWedge:Shape{
    let index,count:Int
    func path(in rect:CGRect)->Path{
        let c=CGPoint(x:rect.midX,y:rect.midY)
        let outer=min(rect.width,rect.height)*0.5
        let inner=outer*0.43
        let step=360.0/Double(max(1,count))
        let a=Double(index)*step-90-step/2+1.25
        let b=a+step-2.5
        func p(_ r:CGFloat,_ angle:Double)->CGPoint{
            .init(x:c.x+r*CGFloat(cos(angle*Double.pi/180)),y:c.y+r*CGFloat(sin(angle*Double.pi/180)))
        }
        var path=Path()
        path.move(to:p(inner,a))
        path.addLine(to:p(outer,a))
        path.addArc(center:c,radius:outer,startAngle:.degrees(a),endAngle:.degrees(b),clockwise:false)
        path.addLine(to:p(inner,b))
        path.addArc(center:c,radius:inner,startAngle:.degrees(b),endAngle:.degrees(a),clockwise:true)
        path.closeSubpath()
        return path
    }
}
struct V15RideWheelOverlay:View{
    let state:V15RideWheel
    let chinese,controller:Bool
    let active:V10MobilityMode
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func isActive(_ item:V15RideWheelItem)->Bool{
        if let family=item.family{return active == .sedan && state.ownedFamily==family}
        return active==item.mode
    }
    private var hint:String{
        if let item=state.selected,!state.available(item){
            return chinese ? "请先停车下车，再更换车型":"Exit current vehicle before changing model"
        }
        if let item=state.selected,state.isParked(item){
            return chinese ? "已停放 · 松开确认取车":"PARKED · RELEASE TO RECALL"
        }
        if controller{return chinese ? "右摇杆选择 · 松开 ← 确认":"RIGHT STICK · RELEASE ← TO SELECT"}
        return chinese ? "手指方向映射 · 松手确认":"SLIDE · RELEASE TO SELECT"
    }
    var body:some View{
        GeometryReader{g in
            let diameter=max(140,min(310,min(g.size.width-24,g.size.height-66)))
            let center=diameter/2
            let radius=diameter*0.365
            let count=max(1,state.items.count)
            let pointerRadius=diameter*0.39
            ZStack{
                Color.black.opacity(0.46).ignoresSafeArea()
                ZStack{
                    Circle().fill(.ultraThinMaterial).environment(\.colorScheme,.dark)
                    ForEach(state.items.indices,id:\.self){index in
                        let item=state.items[index]
                        let selected=state.highlighted==index
                        let allowed=state.available(item)
                        let wedge=V15WheelWedge(index:index,count:count)
                        wedge.fill(selected ? (allowed ? Color.yellow:Color.orange.opacity(0.45)):Color.black.opacity(0.46))
                        wedge.stroke(isActive(item) ? Color.yellow:state.isParked(item) ? Color.green.opacity(0.8):Color.white.opacity(0.14),lineWidth:1)
                        let offset=V15RideWheel.center(index:index,count:count,radius:Double(radius))
                        VStack(spacing:2){
                            Image(systemName:allowed ? item.icon:"lock.fill")
                                .font(.system(size:diameter<235 ? 14:19,weight:.semibold))
                            Text(item.shortLabel(chinese:chinese))
                                .font(.system(size:diameter<235 ? 7:9,weight:.medium))
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .foregroundColor(selected && allowed ? .black:allowed ? .white:.white.opacity(0.42))
                        .position(x:center+CGFloat(offset.x),y:center+CGFloat(offset.y))
                    }
                    Circle().fill(Color.black.opacity(0.76)).frame(width:diameter*0.41,height:diameter*0.41)
                    VStack(spacing:3){
                        Image(systemName:state.selected?.icon ?? "steeringwheel")
                            .font(.system(size:diameter*0.085,weight:.semibold))
                        Text(state.selected?.label(chinese:chinese) ?? (chinese ? "载具选择":"VEHICLES"))
                            .font(.system(size:diameter*0.039,weight:.bold))
                            .lineLimit(1).minimumScaleFactor(0.65)
                        Text(state.selected==nil ? (chinese ? "中心取消":"CENTER CANCEL"):(chinese ? "松开确认":"RELEASE"))
                            .font(.system(size:diameter*0.028,weight:.medium)).opacity(0.75)
                    }.foregroundColor(.white).frame(width:diameter*0.38)
                    // Same virtual finger/stick pointer in both input modes.
                    if hypot(state.pointer.x,state.pointer.y)>0.03{
                        Circle().strokeBorder(Color.white,lineWidth:1.5)
                            .background(Color.white.opacity(0.24),in:Circle())
                            .frame(width:22,height:22)
                            .shadow(color:.black.opacity(0.8),radius:2)
                            .position(x:center+CGFloat(state.pointer.x)*pointerRadius,
                                      y:center+CGFloat(state.pointer.y)*pointerRadius)
                    }
                }.frame(width:diameter,height:diameter)
                VStack{
                    Spacer()
                    Text(hint).font(.system(size:10,weight:.semibold))
                        .foregroundColor(.white).padding(.bottom,5)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }.padding(.horizontal,8)
            }
        }
        .allowsHitTesting(false)
        .accessibilityIdentifier("nyc.vehicle.wheel")
        .animation(reduced ? nil:.easeOut(duration:0.10),value:state.open)
    }
}
