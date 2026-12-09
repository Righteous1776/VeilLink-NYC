import SwiftUI

struct V15LumenContestView:View{
    let snapshot:V15LumenSnapshot
    let session:V15LumenSession
    let challenge:V15LumenChallenge
    let chinese:Bool
    let motion:Bool
    let cursor:Int
    let controller:Bool
    let commands:[V15LumenAction]
    let perform:(V15LumenAction)->Void
    let close:()->Void
    let finish:()->Void
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text(chinese ? challenge.chinese:challenge.title).font(.headline)
                Spacer()
                Text("\(session.index+1)/\(challenge.rounds.count)")
                    .font(.caption.monospacedDigit())
                Button(action:close){Image(systemName:"xmark.circle")}
                    .buttonStyle(.plain).accessibilityLabel(tr("Close contest","退出挑战"))
            }
            scoreboard
            V15LumenPartnerArt(partner:challenge.partner,tool:session.tool,motion:motion)
                .frame(height:130)
            if let round=snapshot.round{
                switch session.phase{
                case .preview:preview(round)
                case .arrange:arrange(round)
                case .reveal:reveal(round)
                case .complete:completed(round)
                }
            }
            if controller{
                Text(tr("D-pad: choose · A: confirm · B: close · X: undo",
                        "方向键选择 · A 确认 · B 退出 · X 撤销"))
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }
    private var scoreboard:some View{
        HStack(spacing:7){
            metric(tr("Your score","你的积分"),"\(session.score)",.mint)
            metric(chinese ? challenge.partner.chinese:challenge.partner.title,
                   "\(snapshot.partnerScore)",.cyan)
            metric(tr("Hint energy","提示能量"),"\(session.energy)/3",.yellow)
        }
    }
    private func metric(_ title:String,_ value:String,_ color:Color)->some View{
        VStack(alignment:.leading,spacing:4){
            Text(title).font(.caption2).foregroundColor(color)
            Text(value).font(.title2.monospacedDigit().bold())
        }
        .padding(8)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
    }
    private func preview(_ round:V15LumenRound)->some View{
        VStack(alignment:.leading,spacing:9){
            Text(tr("Study the pattern","观察图案")).font(.subheadline.bold())
            V15LumenStrip(glyphs:round.pattern,total:round.pattern.count,chinese:chinese)
            Text(tr("Arrange the same symbols in order. Review is always available.",
                    "按顺序排列相同符号，随时可以重新查看。"))
                .font(.caption).foregroundColor(.secondary)
            commandButtons
        }
    }
    private func arrange(_ round:V15LumenRound)->some View{
        VStack(alignment:.leading,spacing:9){
            HStack{
                Text(tr("Your arrangement","你的排列")).font(.subheadline.bold())
                Spacer()
                Text("\(session.answer.count)/\(round.pattern.count)").font(.caption.monospacedDigit())
            }
            V15LumenStrip(glyphs:session.answer,total:round.pattern.count,chinese:chinese)
            commandButtons
            if snapshot.profile.showHints{
                Text(tr("Hint energy reveals one symbol. It is optional and does not expire.",
                        "提示能量用于显示一个符号，可自由选择使用，没有时间限制。"))
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
    }
    private func reveal(_ round:V15LumenRound)->some View{
        VStack(alignment:.leading,spacing:9){
            roundResult(round)
            commandButtons
        }
    }
    private func completed(_ round:V15LumenRound)->some View{
        VStack(alignment:.leading,spacing:10){
            roundResult(round)
            let result=V15LumenOutcome.evaluate(player:session.score,partner:snapshot.partnerScore)
            HStack{
                Image(systemName:"checkmark.seal.fill").font(.title).foregroundColor(.mint)
                VStack(alignment:.leading,spacing:3){
                    Text(chinese ? result.chinese:result.title).font(.headline)
                    Text(tr("Record saved","记录已保存")).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Text("\(session.score)/\(challenge.maximum)").font(.title3.monospacedDigit().bold())
            }
            if let report=V15LumenReport.build(session:session,challenge:challenge){
                V15LumenReportView(report:report,chinese:chinese)
            }
            Button(tr("Return to lobby","返回大厅"),action:finish)
                .buttonStyle(.borderedProminent).tint(.mint)
        }
    }
    private func roundResult(_ round:V15LumenRound)->some View{
        VStack(alignment:.leading,spacing:7){
            Text(tr("Original pattern","原始图案")).font(.caption.bold())
            V15LumenStrip(glyphs:round.pattern,total:round.pattern.count,chinese:chinese)
            Text(tr("Your answer","你的答案")).font(.caption.bold())
            V15LumenStrip(glyphs:session.answer,total:round.pattern.count,chinese:chinese,
                          reference:round.pattern)
            Text(tr("Partner answer","机械角色答案")).font(.caption.bold())
            V15LumenStrip(glyphs:round.partnerPattern,total:round.pattern.count,chinese:chinese,
                          reference:round.pattern)
            HStack{
                Text(tr("Your round","本轮积分")+" +\(session.results.last?.score ?? 0)")
                    .foregroundColor(.mint)
                Spacer()
                Text(tr("Partner","对手")+" +\(round.partnerScore)").foregroundColor(.cyan)
            }
            .font(.caption.monospacedDigit())
        }
    }
    private var commandButtons:some View{
        LazyVGrid(columns:[GridItem(.adaptive(minimum:95),spacing:7)],spacing:7){
            ForEach(Array(commands.enumerated()),id:\.offset){pair in
                let selected=controller && cursor==pair.offset
                Button{perform(pair.element)}label:{
                    VStack(spacing:5){
                        Image(systemName:V15LumenCopy.symbol(pair.element)).font(.title3)
                        Text(V15LumenCopy.action(pair.element,chinese:chinese))
                            .font(.caption2).lineLimit(1)
                    }
                    .frame(maxWidth:.infinity,minHeight:53)
                    .foregroundColor(selected ? .mint:.white)
                    .background(selected ? Color.mint.opacity(0.18):Color.white.opacity(0.06),
                                in:RoundedRectangle(cornerRadius:8))
                    .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(
                        selected ? Color.mint:Color.clear,lineWidth:1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("nyc.v15.lumen.command.\(pair.offset)")
            }
        }
    }
}
struct V15LumenStrip:View{
    let glyphs:[V15LumenGlyph]
    let total:Int
    let chinese:Bool
    var reference:[V15LumenGlyph]?=nil
    var body:some View{
        HStack(spacing:5){
            ForEach(0..<max(0,min(total,6)),id:\.self){i in
                if glyphs.indices.contains(i){
                    let glyph=glyphs[i]
                    let match=reference?.indices.contains(i)==true ? reference?[i]==glyph:nil
                    VStack(spacing:4){
                        Image(systemName:glyph.icon)
                            .font(.title3).foregroundColor(V15LumenCopy.color(glyph))
                        if let match{
                            Image(systemName:match ? "checkmark.circle":"circle.dashed")
                                .font(.system(size:9)).foregroundColor(match ? .mint:.secondary)
                        }
                    }
                    .frame(maxWidth:.infinity,minHeight:48)
                    .background(V15LumenCopy.color(glyph).opacity(0.10),
                                in:RoundedRectangle(cornerRadius:8))
                    .accessibilityLabel(chinese ? glyph.chinese:glyph.rawValue)
                }else{
                    RoundedRectangle(cornerRadius:8).strokeBorder(Color.white.opacity(0.15),
                        style:StrokeStyle(lineWidth:1,dash:[4,3]))
                        .frame(minHeight:48)
                }
            }
        }
    }
}
struct V15LumenPartnerArt:View{
    let partner:V15LumenPartner
    let tool:V15LumenTool
    let motion:Bool
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:10).fill(Color(red:0.035,green:0.06,blue:0.10))
            if motion{
                TimelineView(.animation(minimumInterval:1.0/15.0)){time in
                    artwork(angle:time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:16)*22.5)
                }
            }else{
                artwork(angle:0)
            }
        }
        .accessibilityHidden(true)
    }
    private func artwork(angle:Double)->some View{
        ZStack{
            Circle().strokeBorder(Color.cyan.opacity(0.15),lineWidth:1).frame(width:102,height:102)
            Circle().strokeBorder(Color.mint.opacity(0.20),style:StrokeStyle(lineWidth:1,dash:[3,5]))
                .frame(width:79,height:79).rotationEffect(.degrees(angle))
            ForEach(0..<8,id:\.self){i in
                Circle().fill(V15LumenCopy.color(tool.glyph).opacity(i%2==0 ? 0.8:0.35))
                    .frame(width:4,height:4).offset(y:-47)
                    .rotationEffect(.degrees(Double(i)*45+angle))
            }
            Image(systemName:partner.symbol).font(.system(size:42,weight:.ultraLight))
                .foregroundColor(.cyan)
        }
    }
}
