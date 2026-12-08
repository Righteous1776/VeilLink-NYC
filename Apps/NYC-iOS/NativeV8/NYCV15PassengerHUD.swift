import SwiftUI

/// Passenger pilot HUD is present only when the simulator/owner explicitly
/// enables the experimental mode. Default gameplay retains the pavilion HUD.
struct V15PassengerHUD:View{
    let state:V15PassengerViewState
    let chinese:Bool
    let controller:Bool
    let key:String
    let action:()->Void

    private func local(_ en:String,_ zh:String)->String{chinese ? zh:en}

    private var title:String{
        switch state.phase{
        case .available:return local("BUS BOARDING","公交上车")
        case .riding:return local("BUS PASSENGER","公交乘客")
        case .exitReady:return local("STOP · DOORS OPEN","停靠 · 车门开启")
        case .waiting:return local("CABIN STREAMING","车厢数据准备")
        case .failed:return local("PASSENGER ERROR","乘客状态异常")
        case .disabled,.searching:return local("BUS SERVICE","公交服务")
        }
    }

    private var actionTitle:String{
        state.aboard ? local("Exit bus","下车"):local("Board bus","上车")
    }

    var body:some View{
        V10Glass{
            VStack(alignment:.trailing,spacing:4){
                HStack(spacing:5){
                    Image(systemName:"bus.fill").foregroundColor(.cyan)
                    Text(title).font(.caption2.bold()).foregroundColor(.cyan)
                }
                .accessibilityIdentifier("nyc.passenger.phase")
                if let bus=state.bus{
                    Text(local("Vehicle","车辆")+" #\(bus)").font(.caption2)
                        .accessibilityIdentifier("nyc.passenger.vehicle")
                }
                if let seat=state.seat{
                    HStack(spacing:6){
                        Text(local("Slot","站位")+" \(seat+1)/12")
                        Text("\(Int((state.speed*3.6).rounded())) km/h")
                    }.font(.caption.bold()).accessibilityIdentifier("nyc.passenger.slot")
                }
                if state.atDestination{
                    Text(local("Destination stop","已抵达目的站")).font(.caption2).foregroundColor(.green)
                }
                if let notice=state.notice{
                    Text(notice).font(.caption2).lineLimit(2).foregroundColor(.yellow)
                }
                if controller && state.canInteract{
                    Text("\(key) · \(actionTitle)").font(.caption.bold())
                        .accessibilityIdentifier("nyc.passenger.controller")
                }else if !controller && (state.canInteract || state.aboard){
                    Button(action:action){
                        Label(actionTitle,systemImage:state.aboard ? "arrow.right.square":"arrow.right.square.fill")
                            .font(.caption.bold()).frame(minWidth:86,minHeight:44)
                    }.buttonStyle(V10HUDButtonStyle()).disabled(!state.canInteract)
                        .accessibilityIdentifier("nyc.passenger.interact")
                }
            }
        }.accessibilityIdentifier("nyc.passenger.hud")
    }
}
