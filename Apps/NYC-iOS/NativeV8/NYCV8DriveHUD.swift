import SwiftUI

struct V8DriveHUD: View {
    let speed:Int
    let steer:(Double)->Void
    let throttle:(Double)->Void
    @State private var offset:CGFloat=0
    var body:some View {
        HStack(alignment:.bottom,spacing:16) {
            ZStack {
                Circle().strokeBorder(.white.opacity(0.45),lineWidth:3).frame(width:112,height:112)
                Capsule().fill(.white.opacity(0.7)).frame(width:64,height:12).rotationEffect(.degrees(Double(offset)*1.7))
                Circle().fill(.black.opacity(0.35)).frame(width:30,height:30)
            }
            .contentShape(Circle()).gesture(DragGesture(minimumDistance:0)
                .onChanged{v in offset=max(-45,min(45,v.translation.width));steer(Double(offset/45))}
                .onEnded{_ in offset=0;steer(0)})
            .accessibilityLabel("Steering")
            Spacer()
            VStack(spacing:0) {
                Text("\(speed)").font(.system(size:42,weight:.semibold,design:.monospaced))
                Text("km/h").font(.caption)
            }.padding(12).background(.black.opacity(0.5),in:RoundedRectangle(cornerRadius:16))
            Spacer()
            V8Pedal(label:"REV",value:-1,action:throttle)
            V8Pedal(label:"GAS",value:1,action:throttle)
        }
    }
}
private struct V8Pedal: View {
    let label:String
    let value:Double
    let action:(Double)->Void
    @State private var pressed=false
    var body:some View {
        RoundedRectangle(cornerRadius:18)
            .fill(pressed ? Color.white.opacity(0.4):Color.black.opacity(0.55))
            .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.white.opacity(0.35),lineWidth:1))
            .overlay(Text(label).font(.headline.monospaced()))
            .frame(width:64,height:96)
            .gesture(DragGesture(minimumDistance:0).onChanged{_ in pressed=true;action(value)}.onEnded{_ in pressed=false;action(0)})
            .accessibilityLabel(label=="GAS" ? "Accelerator" : "Reverse")
    }
}
