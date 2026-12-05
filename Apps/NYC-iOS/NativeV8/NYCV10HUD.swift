import SwiftUI

enum V10CacheProfile:String,CaseIterable {
    case automatic,standard,expanded
    static let key="NYC.V10.cacheProfile"
    static var selected:Self{Self(rawValue:UserDefaults.standard.string(forKey:key) ?? "") ?? .automatic}
    var label:String {
        switch self {case .automatic:return "Auto · 136–208 MiB";case .standard:return "Standard · 136 MiB";case .expanded:return "Expanded allowed · 208 MiB"}
    }
}
struct V10Glass<Content:View>:View{
    let content:Content
    init(@ViewBuilder content:()->Content){self.content=content()}
    var body:some View{content.padding(9).background(.black.opacity(0.62),in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).strokeBorder(.white.opacity(0.15),lineWidth:1))}
}
struct V10TouchStick:View{
    let driving:Bool
    let action:(Double,Double)->Void
    @State private var knob=CGSize.zero
    var body:some View {
        ZStack{
            Circle().fill(.black.opacity(0.48)).frame(width:112,height:112)
            Circle().strokeBorder(.white.opacity(0.24),lineWidth:1).frame(width:112,height:112)
            if driving{Image(systemName:"steeringwheel").font(.system(size:40)).rotationEffect(.degrees(Double(knob.width)*1.5))}
            else{Circle().fill(.white.opacity(0.65)).frame(width:40,height:40).offset(knob)}
        }.contentShape(Circle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
            let factor=max(1,hypot(v.translation.width,v.translation.height)/36)
            knob=CGSize(width:v.translation.width/factor,height:v.translation.height/factor)
            action(Double(knob.width/36),driving ? 0:Double(knob.height/36))
        }.onEnded{_ in knob = .zero;action(0,0)})
        .onDisappear{knob = .zero;action(0,0)}
        .accessibilityLabel(driving ? "Steering":"Move observer")
    }
}
struct V10TouchPedal:View {
    let title:String;let icon:String;let action:(Bool)->Void
    @State private var held=false
    var body:some View {
        VStack(spacing:6){Image(systemName:icon).font(.title2);Text(title).font(.system(size:10,weight:.bold))}
        .frame(width:64,height:94)
        .background(held ? Color.yellow.opacity(0.65):Color.black.opacity(0.62),in:RoundedRectangle(cornerRadius:18))
        .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.white.opacity(0.24),lineWidth:1))
        .contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{_ in if !held{held=true;action(true)}}.onEnded{_ in held=false;action(false)})
        .onDisappear{held=false;action(false)}
        .accessibilityLabel(title)
    }
}
