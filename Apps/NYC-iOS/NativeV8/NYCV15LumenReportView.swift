import SwiftUI

struct V15LumenReportView: View {
    let report: V15LumenReport
    let chinese: Bool
    @State private var expanded=false
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label(tr("Contest review","挑战复盘"),systemImage:"chart.bar.xaxis")
                    .font(.subheadline.bold())
                Spacer()
                Button{expanded.toggle()}label:{
                    Image(systemName:expanded ? "chevron.up":"chevron.down")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? tr("Collapse","收起"):tr("Expand","展开"))
            }
            HStack(spacing:6){
                metric(tr("Matches","正确"),"\(report.correct)/\(report.total)")
                metric(tr("Perfect rounds","完整回合"),"\(report.perfectRounds)/\(report.rounds.count)")
                metric(tr("Hints used","提示"),"\(report.hintsUsed)")
            }
            ProgressView(value:report.fraction).tint(.mint)
            if expanded{
                Text(tr("Round comparison","逐轮对照")).font(.caption.bold())
                ForEach(report.rounds){round in
                    VStack(alignment:.leading,spacing:5){
                        HStack{
                            Text(tr("Round","第")+" \(round.id)")
                            Spacer()
                            Text("\(round.correct)/\(round.total)").monospacedDigit()
                            if round.perfect{Image(systemName:"checkmark.seal").foregroundColor(.mint)}
                        }
                        .font(.caption)
                        HStack{
                            Text(tr("You","你")).font(.caption2).frame(width:35,alignment:.leading)
                            ProgressView(value:Double(round.correct),total:Double(round.total)).tint(.mint)
                        }
                        HStack{
                            Text(tr("Partner","伙伴")).font(.caption2).frame(width:35,alignment:.leading)
                            ProgressView(value:Double(round.partnerCorrect),total:Double(round.total)).tint(.cyan)
                        }
                        V15LumenStrip(glyphs:round.answer,total:round.total,chinese:chinese,reference:round.pattern)
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
                }
                Divider()
                Text(tr("Symbol accuracy","符号正确率")).font(.caption.bold())
                ForEach(report.glyphs){row in
                    HStack(spacing:8){
                        Image(systemName:row.glyph.icon)
                            .foregroundColor(V15LumenCopy.color(row.glyph)).frame(width:24)
                        Text(chinese ? row.glyph.chinese:row.glyph.rawValue.capitalized)
                            .font(.caption).frame(width:68,alignment:.leading)
                        ProgressView(value:row.fraction).tint(V15LumenCopy.color(row.glyph))
                        Text("\(row.matches)/\(row.appearances)").font(.caption.monospacedDigit())
                    }
                }
                Text(tr("Reviews","重新查看")+" · \(report.reviews)")
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
        .accessibilityIdentifier("nyc.v15.lumen.report")
    }
    private func metric(_ title:String,_ value:String)->some View{
        VStack(alignment:.leading,spacing:4){
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.subheadline.monospacedDigit().bold())
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(8)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
    }
}
