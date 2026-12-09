import SwiftUI

enum V15ArchiveTab:String,CaseIterable {
    case browse, compare, shelf
    func title(_ chinese:Bool)->String {
        switch self {
        case .browse:return chinese ? "目录":"Catalogue"
        case .compare:return chinese ? "对照":"Compare"
        case .shelf:return chinese ? "收藏墙":"Collection"
        }
    }
    var symbol:String {
        switch self {
        case .browse:return "rectangle.grid.2x2"
        case .compare:return "rectangle.split.2x1"
        case .shelf:return "books.vertical"
        }
    }
}
struct V15ArchivePanel:View {
    @StateObject private var model=V15ArchiveModel()
    @State private var tab:V15ArchiveTab = .browse
    let discoveries:Int
    let chinese:Bool
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            heading
            if let profile=model.profile,let summary=model.summary,let catalog=model.catalog{
                metrics(summary)
                tabs
                switch tab {
                case .browse:
                    browse(profile:profile)
                case .compare:
                    compare(profile:profile)
                case .shelf:
                    V15ArchiveCurationView(plan:V15ArchiveCuration.build(catalog:catalog,profile:profile),chinese:chinese,select:{model.select($0)})
                    shelf(profile:profile,catalog:catalog,summary:summary)
                }
                if let item=model.selected{
                    detail(item,profile:profile)
                }
            }else if model.fault==nil{
                ProgressView(tr("Loading offline archive","加载离线档案"))
            }
            if let fault=model.fault{
                Label(V15ArchiveCopy.fault(fault,chinese:chinese),systemImage:"exclamationmark.circle")
                    .font(.caption).foregroundColor(.orange)
            }
        }
        .onAppear{model.load(discoveries:discoveries)}
        .onChange(of:discoveries){value in model.acknowledge(value)}
        .accessibilityIdentifier("nyc.v15.propArchive")
    }
    private var heading:some View {
        HStack(spacing:10){
            Image(systemName:"square.stack.3d.up")
                .font(.title2).foregroundColor(.cyan)
                .frame(width:46,height:46)
                .background(Color.cyan.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:4){
                Text(tr("COSMOS / CONCEPT ARCHIVE","COSMOS / 科幻概念档案"))
                    .font(.headline)
                Text(tr("Fictional art objects · no operational mechanics",
                        "虚构艺术展品 · 非功能性展示"))
                    .font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
        }
    }
    private func metrics(_ summary:V15ArchiveSummary)->some View {
        VStack(alignment:.leading,spacing:7){
            HStack(spacing:7){
                metric(tr("Collected","已收藏"),"\(summary.owned)/\(summary.total)","rectangle.stack")
                metric(tr("Available","可解锁"),"\(summary.available)","lock.open")
                metric(tr("Bookmarks","书签"),"\(summary.favorites)","bookmark")
            }
            ProgressView(value:summary.progress).tint(.cyan)
        }
    }
    private func metric(_ title:String,_ value:String,_ symbol:String)->some View {
        VStack(alignment:.leading,spacing:4){
            Label(title,systemImage:symbol).font(.caption2).foregroundColor(.cyan)
            Text(value).font(.title3.monospacedDigit().bold())
        }
        .padding(9)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
    }
    private var tabs:some View {
        HStack(spacing:6){
            ForEach(V15ArchiveTab.allCases,id:\.self){item in
                Button{tab=item;model.select(nil)}label:{
                    Label(item.title(chinese),systemImage:item.symbol)
                        .font(.caption.bold()).frame(maxWidth:.infinity,minHeight:40)
                        .background(tab==item ? Color.cyan.opacity(0.18):Color.white.opacity(0.04),
                                    in:RoundedRectangle(cornerRadius:8))
                        .foregroundColor(tab==item ? .cyan:.white)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab==item ? .isSelected:[])
                .accessibilityIdentifier("nyc.v15.propArchive.tab."+item.rawValue)
            }
        }
    }
    private func browse(profile:V15ArchiveProfile)->some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Image(systemName:"magnifyingglass").foregroundColor(.secondary)
                TextField(tr("Search catalogue","搜索目录"),text:$model.query.text)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("nyc.v15.propArchive.search")
                if !model.query.text.isEmpty{
                    Button{model.query.text=""}label:{Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
            Picker(tr("Family","系列"),selection:$model.query.family){
                Text(tr("All families","全部系列")).tag(nil as V15ArchiveFamily?)
                ForEach(V15ArchiveFamily.allCases){family in
                    Text(chinese ? family.chinese:family.title).tag(Optional(family))
                }
            }
            .pickerStyle(.menu)
            Picker(tr("Filter","筛选"),selection:$model.query.filter){
                ForEach(V15ArchiveFilter.allCases,id:\.self){value in
                    Text(V15ArchiveCopy.filter(value,chinese:chinese)).tag(value)
                }
            }
            .pickerStyle(.segmented)
            HStack{
                Text("\(model.results.count) "+tr("exhibits","件展品")).font(.caption).foregroundColor(.secondary)
                Spacer()
                Menu{
                    ForEach(V15ArchiveSort.allCases,id:\.self){value in
                        Button{model.sort(value)}label:{
                            if profile.sort==value{
                                Label(V15ArchiveCopy.sort(value,chinese:chinese),systemImage:"checkmark")
                            }else{
                                Text(V15ArchiveCopy.sort(value,chinese:chinese))
                            }
                        }
                    }
                }label:{
                    Label(tr("Sort","排序"),systemImage:"arrow.up.arrow.down").font(.caption)
                }
                Button(tr("Reset","重置")){model.resetQuery()}.font(.caption)
            }
            if model.results.isEmpty{
                VStack(spacing:6){
                    Image(systemName:"rectangle.dashed").font(.title2)
                    Text(tr("No matching exhibits","未找到匹配展品")).font(.caption)
                }
                .frame(maxWidth:.infinity).padding(18).foregroundColor(.secondary)
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:170),spacing:9)],spacing:9){
                ForEach(model.results){item in
                    tile(item,profile:profile)
                }
            }
        }
    }
    private func tile(_ item:V15ArchiveEntry,profile:V15ArchiveProfile)->some View {
        let owned=profile.collected.contains(item.id)
        let available=item.requiredDiscoveries<=profile.discoveredThreshold
        return VStack(alignment:.leading,spacing:7){
            Button{model.select(item.id)}label:{
                V15ArchiveThumbnail(item:item,finish:profile.display(item.id).finish,chinese:chinese)
                    .frame(height:90)
                    .overlay(alignment:.topTrailing){
                        if owned{
                            Image(systemName:"checkmark.seal.fill").foregroundColor(.cyan).padding(6)
                        }else if !available{
                            Image(systemName:"lock.fill").foregroundColor(.white).padding(6)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("nyc.v15.propArchive.item."+item.id)
            Text(V15ArchiveCopy.title(item,chinese:chinese))
                .font(.caption.bold()).lineLimit(2)
            Text(chinese ? item.family.chinese:item.family.title)
                .font(.caption2).foregroundColor(.secondary).lineLimit(1)
            HStack(spacing:10){
                Button{model.favorite(item.id)}label:{
                    Image(systemName:profile.favorites.contains(item.id) ? "bookmark.fill":"bookmark")
                }
                .buttonStyle(.plain).foregroundColor(.cyan)
                .accessibilityLabel(tr("Toggle bookmark","切换书签"))
                Button{model.compare(item.id)}label:{
                    Image(systemName:profile.comparison.contains(item.id) ? "checkmark.square":"square.on.square")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Compare exhibit","对照展品"))
                Spacer()
                if !available{
                    Text("\(profile.discoveredThreshold)/\(item.requiredDiscoveries)")
                        .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                }else if !owned{
                    Button(tr("Collect","收藏")){model.claim(item.id)}
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .padding(9)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    }
    private func detail(_ item:V15ArchiveEntry,profile:V15ArchiveProfile)->some View {
        let owned=profile.collected.contains(item.id)
        let available=item.requiredDiscoveries<=profile.discoveredThreshold
        return VStack(alignment:.leading,spacing:10){
            HStack{
                Text(V15ArchiveCopy.title(item,chinese:chinese)).font(.headline)
                Spacer()
                Button{model.select(nil)}label:{Image(systemName:"xmark.circle.fill")}
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Close detail","关闭详情"))
            }
            V15ArchiveArtView(entry:item,display:profile.display(item.id),chinese:chinese)
                .frame(height:190)
            Text(chinese ? item.chineseStory:item.story).font(.caption).foregroundColor(.secondary)
            HStack{
                Label(chinese ? item.form.chinese:item.form.title,systemImage:"square.on.circle")
                Spacer()
                Label(chinese ? item.color.chinese:item.color.rawValue.capitalized,systemImage:"paintpalette")
            }
            .font(.caption)
            if owned{
                V15ArchiveDisplayEditor(display:profile.display(item.id),chinese:chinese,
                                        save:{model.display(item.id,value:$0)})
            }else{
                Text(available ? tr("Available to collect","当前可收藏"):
                     tr("Requires discoveries","需要探索发现")+" \(profile.discoveredThreshold)/\(item.requiredDiscoveries)")
                    .font(.caption).foregroundColor(.secondary)
                Button(tr("Add to collection","加入收藏")){model.claim(item.id)}
                    .buttonStyle(.borderedProminent).tint(.cyan).disabled(!available)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
        .accessibilityIdentifier("nyc.v15.propArchive.detail")
    }
    private func compare(profile:V15ArchiveProfile)->some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text(tr("Visual comparison","外观对照")).font(.headline)
                Spacer()
                Button(tr("Clear","清除")){model.clearComparison()}
                    .buttonStyle(.bordered).disabled(model.comparison.isEmpty)
            }
            Text(tr("Compare artistic form, palette and display finish only.",
                    "仅比较艺术造型、色彩与展示材质。"))
                .font(.caption).foregroundColor(.secondary)
            HStack(alignment:.top,spacing:8){
                ForEach(model.comparison){item in
                    VStack(alignment:.leading,spacing:7){
                        V15ArchiveArtView(entry:item,display:profile.display(item.id),chinese:chinese)
                            .frame(height:140)
                        Text(V15ArchiveCopy.title(item,chinese:chinese)).font(.caption.bold())
                        Text(chinese ? item.form.chinese:item.form.title).font(.caption2)
                        Text(chinese ? item.color.chinese:item.color.rawValue.capitalized)
                            .font(.caption2).foregroundColor(.secondary)
                        Button(tr("Remove","移除")){model.compare(item.id)}.buttonStyle(.bordered)
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
                if model.comparison.count<2{
                    VStack(spacing:6){
                        Image(systemName:"plus.square.dashed").font(.title)
                        Text(tr("Choose an exhibit","选择展品")).font(.caption)
                        Button(tr("Catalogue","目录")){tab = .browse}.buttonStyle(.bordered)
                    }
                    .frame(maxWidth:.infinity,minHeight:140)
                    .foregroundColor(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
    }
    private func shelf(profile:V15ArchiveProfile,catalog:V15ArchiveCatalog,summary:V15ArchiveSummary)->some View {
        VStack(alignment:.leading,spacing:12){
            ForEach(V15ArchiveFamily.allCases){family in
                let entries=catalog.entries(family:family)
                let owned=entries.filter{profile.collected.contains($0.id)}
                VStack(alignment:.leading,spacing:7){
                    HStack{
                        Label(chinese ? family.chinese:family.title,systemImage:family.symbol).font(.subheadline.bold())
                        Spacer()
                        Text("\(summary.byFamily[family] ?? 0)/\(entries.count)")
                            .font(.caption.monospacedDigit())
                    }
                    ProgressView(value:Double(owned.count),total:Double(max(1,entries.count))).tint(.cyan)
                    if owned.isEmpty{
                        Text(tr("No collected items","暂无收藏")).font(.caption).foregroundColor(.secondary)
                    }else{
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:160),spacing:8)],spacing:8){
                            ForEach(owned){item in tile(item,profile:profile)}
                        }
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
            }
        }
    }
}

private struct V15ArchiveDisplayEditor:View {
    let display:V15ArchiveDisplay
    let chinese:Bool
    let save:(V15ArchiveDisplay)->Void
    private func tr(_ en:String,_ zh:String)->String{chinese ? zh:en}
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            Label(tr("Display appearance","展示外观"),systemImage:"paintpalette").font(.subheadline.bold())
            Picker(tr("Finish","材质"),selection:Binding(get:{display.finish},set:{value in
                var next=display;next.finish=value;save(next)
            })){
                ForEach(V15ArchiveFinish.allCases){finish in
                    Text(chinese ? finish.chinese:finish.title).tag(finish)
                }
            }
            .pickerStyle(.segmented)
            Picker(tr("Backdrop","背景"),selection:Binding(get:{display.backdrop},set:{value in
                var next=display;next.backdrop=value;save(next)
            })){
                ForEach(V15ArchiveBackdrop.allCases){backdrop in
                    Text(chinese ? backdrop.chinese:backdrop.title).tag(backdrop)
                }
            }
            .pickerStyle(.segmented)
            Toggle(tr("Decorative light","装饰光效"),isOn:Binding(get:{display.ornament},set:{value in
                var next=display;next.ornament=value;save(next)
            }))
            .font(.caption).tint(.cyan)
            Toggle(tr("Artwork labels","展品标签"),isOn:Binding(get:{display.labels},set:{value in
                var next=display;next.labels=value;save(next)
            }))
            .font(.caption).tint(.cyan)
            Button(tr("Restore default","恢复默认")){save(.init())}.buttonStyle(.bordered)
        }
    }
}
