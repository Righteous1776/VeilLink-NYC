import SwiftUI
import Combine

struct V15LumenPanel:View {
    @StateObject private var model=V15LumenModel()
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showRecords=false
    @State private var showSettings=false
    let chinese:Bool
    private let timer=Timer.publish(every:1.0/30,on:.main,in:.common).autoconnect()
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            heading
            if let snapshot=model.snapshot,let catalog=model.catalog{
                if let session=snapshot.profile.session,let challenge=snapshot.challenge{
                    V15LumenContestView(snapshot:snapshot,session:session,challenge:challenge,
                        chinese:chinese,motion:!reduceMotion && !snapshot.profile.reducedMotion,
                        cursor:model.cursor.index,controller:model.connected,commands:model.commands,
                        perform:model.perform,close:{model.showCloseConfirmation=true},
                        finish:model.close)
                }else{
                    lobby(snapshot.profile,catalog:catalog)
                }
                if showRecords{records(snapshot.profile,catalog:catalog)}
                if showSettings{settings(snapshot.profile)}
            }else if model.fault==nil{
                ProgressView(tr("Opening local contest","加载离线竞技场"))
            }
            if let fault=model.fault{
                Label(V15LumenCopy.fault(fault,chinese:chinese),systemImage:"exclamationmark.circle")
                    .font(.caption).foregroundColor(.orange)
            }
        }
        .onAppear{model.load();model.activate(phase == .active)}
        .onDisappear{model.activate(false)}
        .onChange(of:phase){value in model.activate(value == .active)}
        .onReceive(timer){_ in model.poll()}
        .confirmationDialog(tr("Close this contest?","退出当前挑战？"),
                            isPresented:$model.showCloseConfirmation,titleVisibility:.visible){
            Button(tr("Close contest","退出挑战"),role:.destructive){model.close()}
            Button(tr("Continue","继续"),role:.cancel){}
        }
        .accessibilityIdentifier("nyc.v15.lumen.panel")
    }
    private var heading:some View{
        HStack(spacing:10){
            Image(systemName:"square.grid.3x3")
                .font(.title2).foregroundColor(.mint)
                .frame(width:46,height:46)
                .background(Color.mint.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:4){
                Text(tr("LUMEN / PATTERN ARENA","LUMEN / 光谱竞技场")).font(.headline)
                Text(tr("Turn-based abstract art contest","回合制抽象图案竞赛"))
                    .font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            Button{showRecords.toggle()}label:{Image(systemName:"chart.bar")}
                .buttonStyle(.bordered).accessibilityLabel(tr("Records","记录"))
            Button{showSettings.toggle()}label:{Image(systemName:"slider.horizontal.3")}
                .buttonStyle(.bordered).accessibilityLabel(tr("Settings","设置"))
        }
    }
    private func lobby(_ profile:V15LumenProfile,catalog:V15LumenCatalog)->some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label(tr("Completed challenges","已完成挑战"),systemImage:"checkmark.seal")
                    .font(.caption).foregroundColor(.mint)
                Spacer()
                Text("\(profile.distinctCompletions)/\(catalog.challenges.count)")
                    .font(.headline.monospacedDigit())
            }
            ProgressView(value:Double(profile.distinctCompletions),total:Double(catalog.challenges.count)).tint(.mint)
            Text(tr("Choose a display instrument","选择光效道具")).font(.subheadline.bold())
            LazyVGrid(columns:[GridItem(.adaptive(minimum:135),spacing:7)],spacing:7){
                ForEach(V15LumenTool.allCases){tool in
                    toolCard(tool,profile:profile)
                }
            }
            Text(tr("Choose a contest","选择竞技挑战")).font(.subheadline.bold())
            ForEach(catalog.challenges){challenge in
                challengeCard(challenge,profile:profile)
            }
        }
    }
    private func toolCard(_ tool:V15LumenTool,profile:V15LumenProfile)->some View{
        let owned=profile.tools.contains(tool)
        let selected=profile.equipped==tool
        let color=V15LumenCopy.color(tool.glyph)
        return Button{model.equip(tool)}label:{
            VStack(alignment:.leading,spacing:7){
                ZStack{
                    RoundedRectangle(cornerRadius:8).fill(color.opacity(0.12))
                    Image(systemName:tool.symbol).font(.system(size:30,weight:.light)).foregroundColor(color)
                    if !owned{
                        Image(systemName:"lock.fill").font(.caption)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing).padding(6)
                    }
                }
                .frame(height:65)
                Text(chinese ? tool.chinese:tool.title).font(.caption.bold())
                Text(selected ? tr("Selected","已装备"):owned ? tr("Available","可装备"):
                     "\(profile.distinctCompletions)/\(tool.requiredCompletions)")
                    .font(.caption2).foregroundColor(selected ? .mint:.secondary)
            }
            .padding(8)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(selected ? Color.mint.opacity(0.13):Color.white.opacity(0.04),
                        in:RoundedRectangle(cornerRadius:10))
        }
        .buttonStyle(.plain)
        .disabled(!owned)
        .accessibilityIdentifier("nyc.v15.lumen.tool."+tool.id)
    }
    private func challengeCard(_ challenge:V15LumenChallenge,profile:V15LumenProfile)->some View{
        let available=challenge.required<=profile.distinctCompletions
        return HStack(spacing:9){
            Image(systemName:challenge.partner.symbol)
                .font(.title2).foregroundColor(.cyan)
                .frame(width:45,height:45)
                .background(Color.cyan.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
            VStack(alignment:.leading,spacing:4){
                Text(chinese ? challenge.chinese:challenge.title).font(.subheadline.bold())
                Text("\(challenge.rounds.count) "+tr("rounds","回合") + " · " +
                     (chinese ? challenge.partner.chinese:challenge.partner.title))
                    .font(.caption2).foregroundColor(.secondary)
                if let record=profile.records.first(where:{$0.id==challenge.id}){
                    Text(tr("Best","最佳")+" \(record.score)/\(challenge.maximum)")
                        .font(.caption2.monospacedDigit()).foregroundColor(.mint)
                }
            }
            Spacer()
            Button(available ? tr("Play","挑战"):"\(profile.distinctCompletions)/\(challenge.required)"){
                model.start(challenge.id)
            }
            .buttonStyle(.bordered).disabled(!available)
            .accessibilityIdentifier("nyc.v15.lumen.start."+challenge.id)
        }
        .padding(9)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
    }
    private func records(_ profile:V15LumenProfile,catalog:V15LumenCatalog)->some View{
        VStack(alignment:.leading,spacing:8){
            Text(tr("Personal records","个人记录")).font(.headline)
            if profile.records.isEmpty{
                Text(tr("No completed contests yet","尚无挑战记录")).font(.caption).foregroundColor(.secondary)
            }
            ForEach(profile.records){record in
                if let challenge=catalog.challenge(record.id){
                    VStack(alignment:.leading,spacing:5){
                        Text(chinese ? challenge.chinese:challenge.title).font(.subheadline.bold())
                        ProgressView(value:Double(record.score),total:Double(challenge.maximum)).tint(.mint)
                        HStack{
                            Text("\(record.score)/\(challenge.maximum)")
                            Spacer()
                            Text(tr("Completions","完成")+" \(record.completions)")
                            Text(tr("Ahead","领先")+" \(record.wins)")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                    }
                    .padding(8)
                    .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    }
    private func settings(_ profile:V15LumenProfile)->some View{
        VStack(alignment:.leading,spacing:8){
            Text(tr("Contest preferences","竞技场设置")).font(.headline)
            Toggle(tr("Reduce decorative motion","减少装饰动画"),isOn:Binding(
                get:{profile.reducedMotion},
                set:{model.settings(motion:$0,hints:profile.showHints)}))
            Toggle(tr("Show hint guidance","显示提示说明"),isOn:Binding(
                get:{profile.showHints},
                set:{model.settings(motion:profile.reducedMotion,hints:$0)}))
        }
        .font(.caption)
        .tint(.mint)
        .padding(10)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    }
}
