import SwiftUI

/// Compact read-only HUD, opt-in for ordinary gameplay; automatically
/// exposed only in the explicit simulator pickup trial. No controls hidden
/// or replaced and no data inferred from a selected but unowned vehicle.
struct V15RoadTelemetryHUD:View{
    let reading:V15RoadTelemetryReading
    let chinese:Bool
    let compact:Bool
    private var sample:V15RoadTelemetrySample{reading.sample}
    private var accent:Color{sample.fullContact && sample.blocked == .clear ? .green:.orange}
    private func t(_ english:String,_ chineseText:String)->String{chinese ? chineseText:english}
    private var contactText:String{
        switch sample.blocked{
        case .clear:return sample.fullContact ? t("Grounded","接地正常"):t("Partial contact","部分接地")
        case .streaming:return t("Loading surface","等待路面")
        case .collision:return t("Blocked","碰撞受阻")
        case .missingGround:return t("No support","缺少地面")
        }
    }
    private func bar(_ value:Double,color:Color,height:CGFloat=3)->some View{
        GeometryReader{geo in
            ZStack(alignment:.leading){
                Capsule().fill(Color.white.opacity(0.15))
                Capsule().fill(color).frame(width:geo.size.width*CGFloat(min(1,max(0,value))))
            }
        }.frame(height:height)
    }
    private func wheel(_ index:Int,label:String)->some View{
        let wheel=sample.wheels[index]
        return VStack(alignment:.leading,spacing:2){
            HStack(spacing:3){
                Circle().fill(sample.touching(index) ? Color.green:Color.orange)
                    .frame(width:5,height:5)
                Text(label).font(.system(size:9,weight:.medium,design:.monospaced))
                Spacer(minLength:0)
                Text(sample.loadShare(index).map{String(format:"%.0f%%",$0*100)} ?? "—")
                    .font(.system(size:9,design:.monospaced))
            }
            bar(wheel.forceUse,color:wheel.forceUse>=0.90 ? .orange:.white.opacity(0.8))
        }.frame(maxWidth:.infinity)
    }
    private func metric(_ label:String,_ value:String)->some View{
        VStack(alignment:.leading,spacing:1){
            Text(label).font(.system(size:8,weight:.medium)).foregroundColor(.white.opacity(0.65))
            Text(value).font(.system(size:10,weight:.semibold,design:.monospaced)).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:compact ? 4:6){
            HStack(spacing:5){
                Text(chinese ? sample.profile.chinese:sample.profile.label)
                    .font(.system(size:11,weight:.semibold))
                    .lineLimit(1)
                Spacer(minLength:2)
                Text(sample.reverse ? "R":"D").font(.system(size:12,weight:.bold,design:.monospaced))
                    .foregroundColor(accent)
            }
            bar(sample.speedFraction,color:.white,height:4)
            HStack(spacing:4){
                Text(contactText).foregroundColor(accent)
                Spacer(minLength:0)
                Text("\(sample.contactCount)/4")
            }.font(.system(size:9,weight:.medium))
            HStack(spacing:8){
                metric(t("STEER","转向"),String(format:"%+.0f°",sample.steeringDegrees))
                metric(t("SLIP","滑移"),String(format:"%.0f%%",sample.slip*100))
                metric(t("TRIP","里程"),String(format:"%.2f km",reading.trip.distance/1000))
            }
            if !compact{
                HStack(spacing:8){
                    wheel(1,label:"FL")
                    wheel(0,label:"FR")
                }
                HStack(spacing:8){
                    wheel(3,label:"RL")
                    wheel(2,label:"RR")
                }
                HStack(spacing:8){
                    metric(t("PITCH","俯仰"),String(format:"%+.1f°",sample.pitchDegrees))
                    metric(t("ROLL","横滚"),String(format:"%+.1f°",sample.rollDegrees))
                    metric(t("ACCEL","加速度"),reading.measuredAcceleration.map{String(format:"%+.1f",$0)} ?? "—")
                }
            }
        }
        .foregroundColor(.white)
        .frame(width:compact ? 136:170)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(chinese ? sample.profile.chinese:sample.profile.label)
        .accessibilityValue(String(format:"%@ | %.1f km/h | contacts %d/4 | slip %.0f%% | trip %.1f m",
            sample.reverse ? "R":"D",sample.speedKPH,sample.contactCount,sample.slip*100,reading.trip.distance))
        .accessibilityIdentifier("nyc.road.telemetry")
        .allowsHitTesting(false)
    }
}
