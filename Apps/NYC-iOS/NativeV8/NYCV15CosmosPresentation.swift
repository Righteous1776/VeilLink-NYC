import SwiftUI

struct V15CosmosChart: View {
    let snapshot: V15CosmosSnapshot
    let catalog: V15CosmosCatalog
    let chinese: Bool
    let select: (String?) -> Void
    private func position(_ node:V15CosmosNode,size:CGSize)->CGPoint {
        CGPoint(x:24 + node.point.x * Double(max(1,size.width-48)),
                y:16 + node.point.y * Double(max(1,size.height-32)))
    }
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                RoundedRectangle(cornerRadius:14)
                    .fill(LinearGradient(colors:[Color(red:0.035,green:0.055,blue:0.11),
                                                 Color(red:0.085,green:0.055,blue:0.15)],
                                         startPoint:.topLeading,endPoint:.bottomTrailing))
                Canvas { context, bounds in
                    for index in 0..<64 {
                        let x = Double((index*193+31)%997)/997*Double(bounds.width)
                        let y = Double((index*139+71)%983)/983*Double(bounds.height)
                        let diameter: CGFloat = index%7 == 0 ? 2:1
                        let star = CGRect(x:x,y:y,width:diameter,height:diameter)
                        context.fill(Path(ellipseIn:star),with:.color(.white.opacity(0.14)))
                    }
                    for link in catalog.links {
                        guard let a = catalog.node(link.a), let b = catalog.node(link.b) else { continue }
                        let route = snapshot.route?.nodes ?? []
                        let highlighted = zip(route,route.dropFirst()).contains {
                            [$0.0,$0.1].sorted() == [link.a,link.b].sorted()
                        }
                        var path = Path()
                        path.move(to:position(a,size:bounds))
                        path.addLine(to:position(b,size:bounds))
                        context.stroke(path,with:.color(highlighted ? .mint:.white.opacity(0.22)),
                                       style:StrokeStyle(lineWidth:highlighted ? 2:1,
                                                         dash:highlighted ? []:[3,4]))
                    }
                }
                ForEach(catalog.nodes) { node in
                    let active = snapshot.current.id == node.id
                    let visited = snapshot.profile.visited.contains(node.id)
                    let selected = snapshot.route?.nodes.last == node.id
                    Button {
                        select(node.id)
                    } label: {
                        ZStack {
                            Circle().fill(V15CosmosCopy.regionColor(node.region).opacity(visited ? 0.30:0.12))
                                .frame(width:active ? 27:20,height:active ? 27:20)
                            Circle().strokeBorder(active ? Color.mint:
                                selected ? Color.white:V15CosmosCopy.regionColor(node.region),
                                lineWidth:active || selected ? 2:1)
                                .frame(width:active ? 27:20,height:active ? 27:20)
                            Image(systemName:active ? "location.fill":node.rest ? "leaf.fill":"sparkle")
                                .font(.system(size:active ? 12:9))
                                .foregroundColor(active ? .mint:.white)
                        }
                        .frame(width:36,height:36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(position(node,size:size))
                    .accessibilityLabel(V15CosmosCopy.title(node,chinese:chinese))
                    .accessibilityIdentifier("nyc.v15.cosmos.node." + node.id)
                }
            }
        }
        .frame(height:210)
        .accessibilityIdentifier("nyc.v15.cosmos.chart")
        HStack(spacing:8) {
            ForEach(V15CosmosRegion.allCases,id:\.self) { region in
                HStack(spacing:3) {
                    Circle().fill(V15CosmosCopy.regionColor(region)).frame(width:6,height:6)
                    Text(chinese ? region.chinese:region.title).font(.system(size:9))
                }
            }
        }
        .foregroundColor(.secondary)
    }
}
struct V15CosmosToolPreview: View {
    let tool: V15CosmosTool
    let color: Color
    var body: some View {
        ZStack {
            Circle().strokeBorder(color.opacity(0.25),lineWidth:1)
                .frame(width:64,height:64)
            Circle().strokeBorder(color.opacity(0.14),lineWidth:1)
                .frame(width:79,height:79)
            ForEach(0..<6,id:\.self) { index in
                let theta = Double(index)*Double.pi/3
                Circle().fill(color.opacity(0.7))
                    .frame(width:3,height:3)
                    .offset(x:CGFloat(cos(theta)*34),y:CGFloat(sin(theta)*34))
            }
            Image(systemName:tool.symbol)
                .font(.system(size:32,weight:.light))
                .foregroundColor(color)
                .shadow(color:color.opacity(0.5),radius:8)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .accessibilityHidden(true)
    }
}
struct V15CosmosArrangement: View {
    let exhibit: V15CosmosExhibit
    let session: V15CosmosSession
    let chinese: Bool
    let begin: ()->Void
    let place: (V15CosmosGlyph)->Void
    let review: ()->Void
    let close: ()->Void
    private func tr(_ en:String,_ zh:String)->String { chinese ? zh:en }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            switch session.phase {
            case .preview:
                Text(tr("Review the exhibit's arrangement","查看展品的图案排列")).font(.subheadline)
                symbols(exhibit.glyphs)
                Button(tr("Arrange","开始排列"),action:begin)
                    .buttonStyle(.borderedProminent).tint(.mint)
                    .accessibilityIdentifier("nyc.v15.cosmos.exhibit.begin")
            case .arranging:
                ProgressView(value:Double(session.placed.count),total:Double(exhibit.glyphs.count))
                    .tint(.mint)
                Text("\(session.placed.count)/\(exhibit.glyphs.count) · " +
                     tr("Corrections","修正") + " \(session.corrections)")
                    .font(.caption.monospacedDigit())
                symbols(session.placed)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:50),spacing:6)],spacing:6) {
                    ForEach(V15CosmosGlyph.allCases) { glyph in
                        Button { place(glyph) } label: { tile(glyph) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(chinese ? glyph.chinese:glyph.rawValue)
                            .accessibilityIdentifier("nyc.v15.cosmos.glyph." + glyph.rawValue)
                    }
                }
                Button(tr("Review","重新查看"),action:review).buttonStyle(.bordered)
            case .complete:
                HStack(spacing:10) {
                    Image(systemName:"checkmark.seal.fill").font(.title).foregroundColor(.mint)
                    VStack(alignment:.leading) {
                        Text(tr("Exhibit complete","展品已完成")).font(.headline)
                        Text(tr("First discovery is saved automatically.","首次发现已自动写入存档。"))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                symbols(exhibit.glyphs)
            }
            Button(tr("Close exhibit","关闭展品"),action:close)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("nyc.v15.cosmos.exhibit.close")
        }
    }
    private func symbols(_ glyphs:[V15CosmosGlyph])->some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:44),spacing:5)],spacing:5) {
            ForEach(Array(glyphs.enumerated()),id:\.offset) { pair in
                tile(pair.element)
                    .accessibilityLabel(chinese ? pair.element.chinese:pair.element.rawValue)
            }
        }
    }
    private func tile(_ glyph:V15CosmosGlyph)->some View {
        Image(systemName:glyph.icon)
            .font(.system(size:23,weight:.medium))
            .foregroundColor(V15PlayCopy.color(exhibit.tool.colorCode))
            .frame(maxWidth:.infinity,minHeight:44)
            .background(Color.white.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
    }
}
