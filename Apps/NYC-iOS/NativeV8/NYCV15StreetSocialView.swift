import SwiftUI

struct V15StreetSocialPrompt:View{
    let chinese:Bool
    let open:()->Void
    var body:some View{
        Button(action:open){
            Label(chinese ? "与路人交谈":"Talk to passerby",systemImage:"bubble.left.and.bubble.right")
                .font(.caption2.bold())
                .foregroundColor(.white)
                .padding(.horizontal,10)
                .frame(minHeight:44)
                .background(Color.black.opacity(0.76),in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.mint.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nyc.v15.streetSocial.prompt")
    }
}
struct V15StreetSocialView:View{
    @ObservedObject var model:V15StreetSocialModel
    let chinese:Bool
    let close:()->Void
    let openMap:()->Void
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        ZStack{
            Color.black.opacity(0.62).ignoresSafeArea().onTapGesture(perform:close)
            if let conversation=model.conversation{
                VStack(alignment:.leading,spacing:10){
                    header(conversation)
                    ScrollView{
                        VStack(alignment:.leading,spacing:10){
                            if conversation.lines.isEmpty{
                                Text(tr("Choose a topic to begin a short conversation.",
                                        "选择话题，开启一段简短的城市交流。"))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            ForEach(conversation.lines){line in
                                lineView(line)
                            }
                            if !conversation.finished{
                                topics(conversation)
                            }
                        }
                        .frame(maxWidth:.infinity,alignment:.leading)
                    }
                    HStack{
                        Label("\(model.record.conversations) "+tr("conversations","次交流"),systemImage:"book.closed")
                            .font(.caption2).foregroundColor(.secondary)
                        Spacer()
                        Button(tr("Finish","结束交流"),action:close)
                            .buttonStyle(.borderedProminent).tint(.mint)
                    }
                }
                .padding(16)
                .frame(maxWidth:520,maxHeight:380)
                .background(Color(red:0.07,green:0.10,blue:0.14),in:RoundedRectangle(cornerRadius:16))
                .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(Color.white.opacity(0.15)))
                .padding(12)
                .preferredColorScheme(.dark)
            }
        }
        .accessibilityIdentifier("nyc.v15.streetSocial.panel")
    }
    private func header(_ conversation:V15StreetConversation)->some View{
        HStack(spacing:10){
            Image(systemName:"person.crop.circle")
                .font(.system(size:34,weight:.light))
                .foregroundColor(.mint)
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4){
                Text(chinese ? conversation.voice.chinese:conversation.voice.title).font(.headline)
                Text(tr("Street conversation","街头交流")).font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            Button(action:close){Image(systemName:"xmark.circle.fill").font(.title3)}
                .buttonStyle(.plain).accessibilityLabel(tr("Close","关闭"))
        }
    }
    private func lineView(_ line:V15StreetDialogueLine)->some View{
        VStack(alignment:.leading,spacing:6){
            Text(chinese ? line.topic.chinese:line.topic.title)
                .font(.caption.bold()).foregroundColor(.mint)
            Text(chinese ? line.reply.chinese:line.reply.english)
                .font(.subheadline)
            if line.reply.mapHint{
                Button(action:openMap){
                    Label(tr("Open city map","打开城市地图"),systemImage:"map")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:9))
    }
    private func topics(_ conversation:V15StreetConversation)->some View{
        LazyVGrid(columns:[GridItem(.adaptive(minimum:145),spacing:7)],spacing:7){
            ForEach(conversation.remaining){topic in
                Button{model.choose(topic)}label:{
                    Label(chinese ? topic.chinese:topic.title,systemImage:topic.symbol)
                        .font(.caption).frame(maxWidth:.infinity,minHeight:40,alignment:.leading)
                        .padding(.horizontal,8)
                        .background(Color.mint.opacity(0.10),in:RoundedRectangle(cornerRadius:8))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("nyc.v15.streetSocial.topic."+topic.id)
            }
        }
    }
}
