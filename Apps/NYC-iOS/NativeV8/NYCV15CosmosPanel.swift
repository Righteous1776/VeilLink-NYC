import SwiftUI

enum V15CosmosSection: String, CaseIterable {
    case chart, exhibit, equipment, archive, gallery, concepts, lumen
    func title(_ chinese: Bool) -> String {
        switch self {
        case .chart: return chinese ? "星图" : "Chart"
        case .exhibit: return chinese ? "展品" : "Exhibit"
        case .equipment: return chinese ? "装备" : "Tools"
        case .archive: return chinese ? "档案" : "Archive"
        case .gallery: return chinese ? "3D 展馆" : "3D Gallery"
        case .concepts: return chinese ? "概念档案" : "Concepts"
        case .lumen: return chinese ? "光谱竞技" : "Lumen"
        }
    }
    var symbol: String {
        switch self {
        case .chart: return "sparkles"
        case .exhibit: return "rectangle.on.rectangle"
        case .equipment: return "shippingbox"
        case .archive: return "books.vertical"
        case .gallery: return "cube"
        case .concepts: return "square.stack.3d.up"
        case .lumen: return "square.grid.3x3"
        }
    }
}

struct V15CosmosPanel: View {
    @StateObject private var model = V15CosmosModel()
    let chinese: Bool
    @State private var section: V15CosmosSection = .chart
    @State private var confirmHome = false
    private func tr(_ en:String,_ zh:String)->String { chinese ? zh : en }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            heading
            if let snapshot = model.snapshot, let catalog = model.catalog {
                metrics(snapshot,catalog:catalog)
                sectionBar
                switch section {
                case .chart: chart(snapshot,catalog:catalog)
                case .exhibit: exhibit(snapshot)
                case .equipment: equipment(snapshot)
                case .archive: archive(snapshot,catalog:catalog)
                case .gallery: V15GalleryPanel(chinese:chinese)
                case .concepts: V15ArchivePanel(discoveries:snapshot.profile.discoveries.count,chinese:chinese)
                case .lumen: V15LumenPanel(chinese:chinese)
                }
                if let fault = model.fault {
                    Label(V15CosmosCopy.fault(fault,chinese:chinese),systemImage:"exclamationmark.circle")
                        .font(.caption)
                        .foregroundColor(.orange)
                        .accessibilityIdentifier("nyc.v15.cosmos.fault")
                } else if let event = model.event {
                    Text(V15CosmosCopy.event(event,catalog:catalog,chinese:chinese))
                        .font(.caption)
                        .foregroundColor(.mint)
                        .accessibilityIdentifier("nyc.v15.cosmos.event")
                }
            } else if let fault = model.fault {
                Label(V15CosmosCopy.fault(fault,chinese:chinese),systemImage:"exclamationmark.triangle")
                    .font(.caption)
                    .foregroundColor(.orange)
            } else {
                ProgressView(tr("Opening offline chart","打开离线星图"))
            }
        }
        .onAppear { model.load() }
        .accessibilityIdentifier("nyc.v15.cosmos.panel")
        .confirmationDialog(tr("Return to the fictional campus?","返回虚构探索园区？"),
                            isPresented:$confirmHome,titleVisibility:.visible) {
            Button(tr("Return","返回")) { model.home() }
            Button(tr("Cancel","取消"),role:.cancel) {}
        }
    }

    private var heading: some View {
        HStack(spacing:12) {
            Image(systemName:"sparkles")
                .font(.system(size:30,weight:.light))
                .foregroundColor(.mint)
                .frame(width:48,height:48)
                .background(Color.mint.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
            VStack(alignment:.leading,spacing:4) {
                Text(tr("COSMOS / DISCOVERY LAB","COSMOS / 星空探索馆"))
                    .font(.headline)
                Text(tr("Original fictional chart · offline · independent save",
                        "原创虚构星图 · 完全离线 · 独立存档"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
    }

    private func metrics(_ snapshot:V15CosmosSnapshot,catalog:V15CosmosCatalog)->some View {
        HStack(spacing:8) {
            V15CosmosMetric(symbol:"bolt.circle",title:tr("Game energy","游戏能量"),
                             value:"\(snapshot.profile.energy)/100",color:.mint)
            V15CosmosMetric(symbol:"mappin.circle",title:tr("Visited","已访问"),
                             value:"\(snapshot.profile.visited.count)/\(catalog.nodes.count)",color:.blue)
            V15CosmosMetric(symbol:"star.circle",title:tr("Collection","收藏分"),
                             value:"\(snapshot.profile.collectionScore)",color:.yellow)
        }
    }

    private var sectionBar: some View {
        HStack(spacing:5) {
            ForEach(V15CosmosSection.allCases,id:\.self) { item in
                Button {
                    section = item
                } label: {
                    Label(item.title(chinese),systemImage:item.symbol)
                        .font(.caption.bold())
                        .frame(maxWidth:.infinity,minHeight:38)
                        .background(section == item ? Color.mint.opacity(0.18):Color.white.opacity(0.04),
                                    in:RoundedRectangle(cornerRadius:8))
                        .foregroundColor(section == item ? .mint:.white)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("nyc.v15.cosmos.tab." + item.rawValue)
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
        }
    }

    private func chart(_ snapshot:V15CosmosSnapshot,catalog:V15CosmosCatalog)->some View {
        VStack(alignment:.leading,spacing:12) {
            V15CosmosChart(snapshot:snapshot,catalog:catalog,chinese:chinese,select:model.select)
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text(tr("Current destination","当前位置")).font(.caption2).foregroundColor(.secondary)
                    Text(V15CosmosCopy.title(snapshot.current,chinese:chinese)).font(.headline)
                }
                Spacer()
                if snapshot.current.rest {
                    Button {
                        model.recharge()
                    } label: {
                        Label(tr("Recharge","恢复"),systemImage:"bolt.fill")
                    }
                    .buttonStyle(.bordered)
                    .disabled(snapshot.isBusy || snapshot.profile.energy == 100)
                }
                Button(tr("Return","返回园区")) { confirmHome = true }
                    .buttonStyle(.bordered)
                    .disabled(snapshot.isBusy)
            }
            if let route = snapshot.route, let last = route.nodes.last, let target = catalog.node(last) {
                routeCard(route,snapshot:snapshot,target:target,catalog:catalog)
            }
            if let rest = snapshot.restRoute, let id = rest.nodes.last,
               let target = catalog.node(id), rest.cost > 0 {
                HStack {
                    Label(tr("Nearest rest stop","最近休息点"),systemImage:"leaf")
                        .font(.caption)
                    Spacer()
                    Text(V15CosmosCopy.title(target,chinese:chinese) + " · \(rest.cost)")
                        .font(.caption.monospacedDigit())
                }
                .foregroundColor(rest.cost > snapshot.profile.energy ? .orange:.secondary)
            }
            Text(tr("Adjacent chart destinations","相邻星图节点")).font(.subheadline.bold())
            ForEach(catalog.neighbors(snapshot.current.id).map { V15CosmosNeighbor(node:$0.node,cost:$0.cost) }) { row in
                neighborRow(row,snapshot:snapshot)
            }
            if snapshot.current.exhibit != nil {
                Button {
                    section = .exhibit
                } label: {
                    Label(tr("View local exhibit","查看当地展品"),systemImage:"rectangle.on.rectangle")
                        .frame(maxWidth:.infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.mint)
            }
        }
    }

    private func routeCard(_ route:V15CosmosRoute,snapshot:V15CosmosSnapshot,
                           target:V15CosmosNode,catalog:V15CosmosCatalog)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(tr("Selected route","选中路线")).font(.caption).foregroundColor(.secondary)
            Text(V15CosmosCopy.title(target,chinese:chinese)).font(.headline)
            Text("\(route.hops) " + tr("links","段") + " · \(route.cost) " + tr("game energy","游戏能量"))
                .font(.caption.monospacedDigit())
                .foregroundColor(route.cost > snapshot.profile.energy ? .orange:.mint)
            ForEach(route.nodes,id:\.self) { id in
                if let node = catalog.node(id) {
                    HStack(spacing:6) {
                        Image(systemName:id == snapshot.current.id ? "location.fill":"circle")
                            .foregroundColor(.mint)
                        Text(V15CosmosCopy.title(node,chinese:chinese))
                            .font(.caption)
                    }
                }
            }
            HStack {
                Button(tr("Next link","下一段")) { model.follow() }
                    .buttonStyle(.borderedProminent)
                    .tint(.mint)
                    .disabled(snapshot.isBusy || route.hops == 0 ||
                              (catalog.neighbors(snapshot.current.id)
                                .first { $0.node.id == route.nodes.dropFirst().first }?.cost ?? 101) > snapshot.profile.energy)
                Button(tr("Clear","清除")) { model.select(nil) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.mint.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
    }

    private func neighborRow(_ row:V15CosmosNeighbor,snapshot:V15CosmosSnapshot)->some View {
        HStack(spacing:9) {
            Image(systemName:row.node.rest ? "leaf.circle":"sparkle")
                .foregroundColor(V15CosmosCopy.regionColor(row.node.region))
                .font(.title3)
            VStack(alignment:.leading,spacing:3) {
                Text(V15CosmosCopy.title(row.node,chinese:chinese)).font(.subheadline.bold())
                Text(chinese ? row.node.region.chinese:row.node.region.title)
                    .font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            Text("−\(row.cost)").font(.caption.monospacedDigit()).foregroundColor(.mint)
            Button(tr("Visit","访问")) { model.move(row.node.id) }
                .buttonStyle(.bordered)
                .disabled(snapshot.isBusy || snapshot.profile.energy < row.cost)
                .accessibilityIdentifier("nyc.v15.cosmos.move." + row.node.id)
        }
        .padding(9)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    }

    @ViewBuilder private func exhibit(_ snapshot:V15CosmosSnapshot)->some View {
        if let exhibit = snapshot.current.exhibit {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Image(systemName:exhibit.tool.symbol)
                        .font(.title)
                        .foregroundColor(V15PlayCopy.color(exhibit.tool.colorCode))
                    VStack(alignment:.leading) {
                        Text(chinese ? exhibit.chinese:exhibit.title).font(.headline)
                        Text(V15CosmosCopy.tool(exhibit.tool,chinese:chinese))
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    if snapshot.profile.discoveries.contains(where:{$0.id == exhibit.id}) {
                        Image(systemName:"checkmark.seal.fill").foregroundColor(.green)
                    }
                }
                if let session = snapshot.profile.session {
                    V15CosmosArrangement(exhibit:exhibit,session:session,chinese:chinese,
                                          begin:model.begin,place:model.place,review:model.review,close:model.close)
                } else {
                    Text(tr("Use the matching fictional display instrument to reproduce the exhibit's symbols.",
                            "选择与展品匹配的虚构展示道具，复现展品图案。"))
                        .font(.caption).foregroundColor(.secondary)
                    if !snapshot.profile.tools.contains(exhibit.tool) {
                        Label(tr("Discover more exhibits to unlock this instrument.",
                                 "探索更多展品即可解锁此道具。"),systemImage:"lock")
                            .font(.caption).foregroundColor(.orange)
                    } else if snapshot.profile.equipped != exhibit.tool {
                        Button(tr("Equip instrument","装备道具")) { model.equip(exhibit.tool) }
                            .buttonStyle(.borderedProminent).tint(.mint)
                    } else {
                        Button(tr("Open exhibit","打开展品")) { model.open() }
                            .buttonStyle(.borderedProminent).tint(.mint)
                            .accessibilityIdentifier("nyc.v15.cosmos.exhibit.open")
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
        } else {
            VStack(alignment:.leading,spacing:8) {
                Label(tr("No exhibit at this location","当前位置没有展品"),systemImage:"rectangle.dashed")
                Button(tr("Open chart","打开星图")) { section = .chart }
                    .buttonStyle(.bordered)
            }
            .padding(12)
        }
    }

    private func equipment(_ snapshot:V15CosmosSnapshot)->some View {
        VStack(alignment:.leading,spacing:10) {
            Text(tr("Fictional optical and display props. Effects are limited to artwork and puzzles.",
                    "虚构光效与展示道具，效果仅用于艺术展品和谜题。"))
                .font(.caption).foregroundColor(.secondary)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:200),spacing:9)],spacing:9) {
                ForEach(V15CosmosTool.allCases) { tool in
                    toolCard(tool,snapshot:snapshot)
                }
            }
        }
    }

    private func toolCard(_ tool:V15CosmosTool,snapshot:V15CosmosSnapshot)->some View {
        let owned = snapshot.profile.tools.contains(tool)
        let equipped = snapshot.profile.equipped == tool
        let color = V15PlayCopy.color(tool.colorCode)
        return VStack(alignment:.leading,spacing:8) {
            ZStack {
                RoundedRectangle(cornerRadius:10).fill(color.opacity(0.12))
                V15CosmosToolPreview(tool:tool,color:color)
                if !owned {
                    Image(systemName:"lock.fill").font(.caption).foregroundColor(.white)
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing)
                        .padding(8)
                }
            }
            .frame(height:85)
            Text(V15CosmosCopy.tool(tool,chinese:chinese)).font(.subheadline.bold())
            Text(chinese ? tool.chineseDescription:tool.description)
                .font(.caption2).foregroundColor(.secondary)
                .frame(minHeight:28,alignment:.topLeading)
            if !owned {
                Text(tr("Discoveries","发现数") + " \(snapshot.profile.discoveries.count)/\(tool.requiredDiscoveries)")
                    .font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Button(equipped ? tr("Equipped","已装备"):owned ? tr("Equip","装备"):tr("Locked","未解锁")) {
                model.equip(tool)
            }
            .buttonStyle(.bordered)
            .disabled(!owned || equipped || snapshot.isBusy)
            .accessibilityIdentifier("nyc.v15.cosmos.equip." + tool.rawValue)
        }
        .padding(10)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }

    private func archive(_ snapshot:V15CosmosSnapshot,catalog:V15CosmosCatalog)->some View {
        VStack(alignment:.leading,spacing:9) {
            Text(tr("Exhibit collection","展品收藏")).font(.headline)
            ForEach(catalog.exhibits) { exhibit in
                let record = snapshot.profile.discoveries.first { $0.id == exhibit.id }
                HStack {
                    Image(systemName:record == nil ? "rectangle.dashed":"checkmark.seal.fill")
                        .foregroundColor(record == nil ? .secondary:.mint)
                    VStack(alignment:.leading,spacing:3) {
                        Text(chinese ? exhibit.chinese:exhibit.title).font(.subheadline)
                        if let record {
                            Text(tr("Best corrections","最少修正") + ": \(record.bestCorrections) · " +
                                 tr("Visits","完成") + ": \(record.completions)")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Text("+\(exhibit.reward)").font(.caption.monospacedDigit()).foregroundColor(.yellow)
                }
                .padding(8)
                .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
            }
            Divider()
            Text(tr("Recent activity journal","近期活动记录")).font(.headline)
            if snapshot.profile.journal.isEmpty {
                Text(tr("No records yet","暂无记录")).font(.caption).foregroundColor(.secondary)
            }
            ForEach(Array(snapshot.profile.journal.reversed())) { row in
                HStack {
                    Text("#\(row.id)").font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                    Text(V15CosmosCopy.journal(row,catalog:catalog,chinese:chinese)).font(.caption)
                    Spacer()
                }
                .padding(.vertical,4)
            }
        }
    }
}
private struct V15CosmosNeighbor: Identifiable {
    let node: V15CosmosNode
    let cost: Int
    var id: String { node.id }
}
private struct V15CosmosMetric: View {
    let symbol: String
    let title: String
    let value: String
    let color: Color
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            Label(title,systemImage:symbol).font(.caption2).foregroundColor(color)
            Text(value).font(.title3.monospacedDigit().bold())
        }
        .padding(9)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:9))
    }
}
