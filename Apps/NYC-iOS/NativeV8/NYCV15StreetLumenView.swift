import SwiftUI

struct V15StreetLumenPrompt:View{
    let site:V15StreetLumenSite
    let chinese:Bool
    let controller:Bool
    let key:String
    let open:()->Void
    var body:some View{
        Button(action:open){
            VStack(alignment:.leading,spacing:3){
                Label(chinese ? "光谱街机":"Lumen street arcade",systemImage:"sparkles")
                    .font(.caption2.bold()).foregroundColor(.mint)
                Text(site.landmark.title).font(.caption2).lineLimit(1)
                if controller{Text(key).font(.caption2.monospacedDigit()).foregroundColor(.mint)}
            }
            .padding(7)
            .frame(minHeight:44)
            .background(Color.black.opacity(0.76),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.mint.opacity(0.5)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nyc.v15.streetLumen.prompt")
    }
}
struct V15StreetLumenView:View{
    @ObservedObject var model:V15StreetLumenModel
    let chinese:Bool
    let controller:Bool
    let close:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        if let round=model.round{
            VStack(alignment:.leading,spacing:7){
                HStack(spacing:8){
                    Image(systemName:round.site.partner.symbol)
                        .font(.title2).foregroundColor(.cyan)
                    VStack(alignment:.leading,spacing:2){
                        Text(tr("STREET LUMEN","街头光谱竞技")).font(.caption.bold())
                        Text(round.site.landmark.title).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text("\(round.energy)/2").font(.caption.monospacedDigit()).foregroundColor(.yellow)
                    Button(action:close){Image(systemName:"xmark.circle.fill").font(.title3)}
                        .buttonStyle(.plain).accessibilityLabel(tr("Close","退出"))
                }
                switch round.phase{
                case .preview:
                    Text(tr("Remember the art pattern","观察图案")).font(.caption2)
                    V15LumenStrip(glyphs:round.site.pattern,total:round.site.pattern.count,chinese:chinese)
                    buttons(round)
                case .arrange:
                    Text(tr("Arrange symbols","排列符号")).font(.caption2)
                    V15LumenStrip(glyphs:round.answer,total:round.site.pattern.count,chinese:chinese)
                    buttons(round)
                case .result:
                    V15StreetLumenResult(round:round,chinese:chinese,record:model.records.first{$0.id==round.site.id})
                    Button(tr("Continue exploring","继续探索"),action:close)
                        .buttonStyle(.borderedProminent).tint(.mint)
                }
                if controller{
                    Text(tr("D-pad: choose · A: confirm · B: exit","方向键选择 · A 确认 · B 退出"))
                        .font(.system(size:9)).foregroundColor(.secondary)
                }
                if model.error{
                    Text(tr("Action or save unavailable","当前操作或存档不可用"))
                        .font(.caption2).foregroundColor(.orange)
                }
            }
            .padding(10)
            .frame(maxWidth:300)
            .background(Color(red:0.045,green:0.075,blue:0.11).opacity(0.95),
                        in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Color.mint.opacity(0.22)))
            .foregroundColor(.white)
            .accessibilityIdentifier("nyc.v15.streetLumen.hud")
            .animation(reduced ? nil:.easeInOut(duration:0.12),value:round.phase)
        }
    }
    private func buttons(_ round:V15StreetLumenRound)->some View{
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:3),spacing:4){
            ForEach(Array(round.actions.enumerated()),id:\.offset){pair in
                let selected=controller && pair.offset==model.cursor.index
                Button{model.perform(pair.element)}label:{
                    VStack(spacing:2){
                        Image(systemName:V15StreetLumenCopy.icon(pair.element)).font(.system(size:15))
                        Text(V15StreetLumenCopy.label(pair.element,chinese:chinese))
                            .font(.system(size:9)).lineLimit(1)
                    }
                    .foregroundColor(selected ? .mint:.white)
                    .frame(maxWidth:.infinity,minHeight:34)
                    .background(selected ? Color.mint.opacity(0.20):Color.white.opacity(0.07),
                                in:RoundedRectangle(cornerRadius:6))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("nyc.v15.streetLumen.action.\(pair.offset)")
            }
        }
    }
}
private struct V15StreetLumenResult:View{
    let round:V15StreetLumenRound
    let chinese:Bool
    let record:V15StreetLumenRecord?
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            V15LumenStrip(glyphs:round.answer,total:round.site.pattern.count,chinese:chinese,
                          reference:round.site.pattern)
            HStack{
                Text(chinese ? "你的积分":"Your score")
                Spacer()
                Text("\(round.score)").foregroundColor(.mint)
            }
            HStack{
                Text(chinese ? "机械角色积分":"Partner score")
                Spacer()
                Text("\(round.site.referenceScore)").foregroundColor(.cyan)
            }
            if let record{
                HStack{
                    Text(chinese ? "历史最佳":"Personal best")
                    Spacer()
                    Text("\(record.best)").foregroundColor(.yellow)
                }
            }
        }
        .font(.caption.monospacedDigit())
    }
}
