import SwiftUI

struct V15ArchiveCurationView: View {
    let plan: V15ArchiveCuration
    let chinese: Bool
    let select: (String)->Void
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Label(tr("Curator's guide","策展指引"),systemImage:"books.vertical")
                .font(.headline)
            ForEach(plan.series){series in
                VStack(alignment:.leading,spacing:5) {
                    HStack{
                        Label(chinese ? series.family.chinese:series.family.title,
                              systemImage:series.family.symbol)
                            .font(.caption.bold())
                        Spacer()
                        Text("\(series.collected)/\(series.total)")
                            .font(.caption.monospacedDigit())
                    }
                    ProgressView(value:series.fraction).tint(.cyan)
                    HStack{
                        if series.complete{
                            Label(tr("Complete","已集齐"),systemImage:"checkmark.seal")
                                .foregroundColor(.mint)
                        }else{
                            Text("\(series.availableUncollected) "+tr("available to collect","件可收藏"))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if let next=series.nextThreshold{
                            Text(tr("Next unlock","下次解锁")+" \(next)")
                                .foregroundColor(.secondary)
                        }
                    }
                    .font(.caption2)
                }
                .padding(8)
                .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
            }
            if !plan.suggested.isEmpty {
                Text(tr("Suggested exhibits","推荐展品"))
                    .font(.subheadline.bold())
                ForEach(plan.suggested){item in
                    Button{select(item.id)}label:{
                        HStack(spacing:8){
                            V15ArchiveThumbnail(item:item,finish:.original,chinese:chinese)
                                .frame(width:56,height:42)
                            Text(V15ArchiveCopy.title(item,chinese:chinese))
                                .font(.caption)
                            Spacer()
                            Image(systemName:"chevron.right").font(.caption)
                        }
                        .padding(6)
                        .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("nyc.v15.propArchive.suggestion."+item.id)
                }
            }else if let next=plan.nextThreshold{
                Label(tr("Continue Cosmos discoveries","继续星图探索")+" · \(plan.discoveryCount)/\(next)",
                      systemImage:"sparkles")
                    .font(.caption).foregroundColor(.secondary)
            }else{
                Label(tr("Collection complete","全部系列已集齐"),systemImage:"checkmark.seal.fill")
                    .font(.caption.bold()).foregroundColor(.mint)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
        .accessibilityIdentifier("nyc.v15.propArchive.curation")
    }
}
