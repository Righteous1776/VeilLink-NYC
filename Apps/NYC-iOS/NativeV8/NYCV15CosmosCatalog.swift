import Foundation

/// Fictional chart coordinates, not physical orbital or flight parameters.
struct V15CosmosPoint: Codable, Equatable {
    let x: Double
    let y: Double
    var valid: Bool {
        x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y)
    }
}
enum V15CosmosRegion: String, Codable, CaseIterable {
    case campus, nebula, archive, garden
    var title: String {
        switch self {
        case .campus: return "Discovery campus"
        case .nebula: return "Aurora nebula"
        case .archive: return "Luminous archive"
        case .garden: return "Starlight garden"
        }
    }
    var chinese: String {
        switch self {
        case .campus: return "探索园区"
        case .nebula: return "极光星云"
        case .archive: return "光之档案馆"
        case .garden: return "星光花园"
        }
    }
}
enum V15CosmosTool: String, Codable, CaseIterable, Identifiable {
    case lantern, prism, resonator, spectrum, beacon, projector
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lantern: return "Aurora lantern"
        case .prism: return "Spectrum prism"
        case .resonator: return "Harmonic resonator"
        case .spectrum: return "Color sampler"
        case .beacon: return "Constellation beacon"
        case .projector: return "Hologram projector"
        }
    }
    var chinese: String {
        switch self {
        case .lantern: return "极光灯"
        case .prism: return "光谱棱镜"
        case .resonator: return "谐波共鸣器"
        case .spectrum: return "色彩采集器"
        case .beacon: return "星座信标"
        case .projector: return "全息投影器"
        }
    }
    var symbol: String {
        switch self {
        case .lantern: return "lightbulb.fill"
        case .prism: return "triangle"
        case .resonator: return "waveform"
        case .spectrum: return "circle.lefthalf.filled"
        case .beacon: return "sparkles"
        case .projector: return "cube.transparent"
        }
    }
    var colorCode: String {
        switch self {
        case .lantern: return "gold"
        case .prism: return "violet"
        case .resonator: return "mint"
        case .spectrum: return "rose"
        case .beacon: return "blue"
        case .projector: return "gray"
        }
    }
    var requiredDiscoveries: Int {
        switch self {
        case .lantern: return 0
        case .prism: return 1
        case .resonator: return 2
        case .spectrum: return 3
        case .beacon: return 4
        case .projector: return 6
        }
    }
    var description: String {
        switch self {
        case .lantern: return "Reveals the campus display."
        case .prism: return "Recreates a color sequence."
        case .resonator: return "Completes an abstract sound pattern."
        case .spectrum: return "Records a fictional color exhibit."
        case .beacon: return "Completes a constellation display."
        case .projector: return "Displays collected holographic art."
        }
    }
    var chineseDescription: String {
        switch self {
        case .lantern: return "点亮园区的展示装置。"
        case .prism: return "复现色彩序列。"
        case .resonator: return "完成抽象声音图案。"
        case .spectrum: return "记录虚构展品的色彩。"
        case .beacon: return "完成星座展示。"
        case .projector: return "展出已收藏的全息艺术。"
        }
    }
}
enum V15CosmosGlyph: String, Codable, CaseIterable, Identifiable {
    case sun, moon, star, leaf, wave, diamond
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .sun: return "sun.max.fill"
        case .moon: return "moon.fill"
        case .star: return "star.fill"
        case .leaf: return "leaf.fill"
        case .wave: return "waveform.path"
        case .diamond: return "diamond.fill"
        }
    }
    var chinese: String {
        switch self {
        case .sun: return "太阳"
        case .moon: return "月亮"
        case .star: return "星星"
        case .leaf: return "叶片"
        case .wave: return "波纹"
        case .diamond: return "菱形"
        }
    }
}
struct V15CosmosExhibit: Equatable, Identifiable {
    let id: String
    let title: String
    let chinese: String
    let tool: V15CosmosTool
    let glyphs: [V15CosmosGlyph]
    let reward: Int
    var valid: Bool {
        V15ActivityRules.token(id) && !title.isEmpty && !chinese.isEmpty &&
        title.utf8.count <= 96 && chinese.utf8.count <= 96 &&
        (2...8).contains(glyphs.count) && (1...25).contains(reward)
    }
}
struct V15CosmosNode: Equatable, Identifiable {
    let id: String
    let title: String
    let chinese: String
    let region: V15CosmosRegion
    let point: V15CosmosPoint
    let rest: Bool
    let exhibit: V15CosmosExhibit?
    var valid: Bool {
        V15ActivityRules.token(id) && !title.isEmpty && !chinese.isEmpty &&
        title.utf8.count <= 96 && chinese.utf8.count <= 96 &&
        point.valid && (exhibit?.valid ?? true)
    }
}
struct V15CosmosLink: Equatable {
    let a: String
    let b: String
    let cost: Int
    var key: String {
        [a,b].sorted().joined(separator: ":")
    }
    func neighbor(_ id: String) -> String? {
        if id == a { return b }
        if id == b { return a }
        return nil
    }
}
struct V15CosmosRoute: Equatable {
    let nodes: [String]
    let cost: Int
    var hops: Int { max(0,nodes.count - 1) }
}
enum V15CosmosFault: Error, Equatable {
    case catalog
    case profile
    case protectedSave
    case incompatible
    case unavailable
    case insufficientEnergy
    case wrongTool
    case busy
    case noRoute
    case revisionLimit
}
struct V15CosmosCatalog {
    let nodes: [V15CosmosNode]
    let links: [V15CosmosLink]
    let start: String
    let revision: String
    private let index: [String: V15CosmosNode]
    init(nodes: [V15CosmosNode], links: [V15CosmosLink], start: String,
         revision: String) throws {
        guard (1...64).contains(nodes.count), links.count <= 256,
              nodes.allSatisfy({ $0.valid }),
              Set(nodes.map { $0.id }).count == nodes.count,
              Set(links.map { $0.key }).count == links.count,
              V15ActivityRules.token(revision) else { throw V15CosmosFault.catalog }
        let map = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id,$0) })
        guard map[start]?.rest == true,
              links.allSatisfy({ $0.a != $0.b && map[$0.a] != nil &&
                  map[$0.b] != nil && (1...20).contains($0.cost) }),
              Set(nodes.compactMap { $0.exhibit?.id }).count ==
                nodes.compactMap({ $0.exhibit }).count else {
            throw V15CosmosFault.catalog
        }
        var reachable = Set([start])
        var queue = [start]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            for link in links {
                if let other = link.neighbor(next), reachable.insert(other).inserted {
                    queue.append(other)
                }
            }
        }
        guard reachable.count == nodes.count else { throw V15CosmosFault.catalog }
        self.nodes = nodes
        self.links = links
        self.start = start
        self.revision = revision
        index = map
    }
    func node(_ id: String) -> V15CosmosNode? { index[id] }
    func neighbors(_ id: String) -> [(node: V15CosmosNode, cost: Int)] {
        links.compactMap { link in
            guard let other = link.neighbor(id), let node = index[other] else { return nil }
            return (node,link.cost)
        }.sorted { $0.node.id < $1.node.id }
    }
    func route(from: String, to: String, avoiding: Set<String> = []) -> V15CosmosRoute? {
        guard index[from] != nil, index[to] != nil,
              !avoiding.contains(from), !avoiding.contains(to) else { return nil }
        var distances = [from:0]
        var parents = [String:String]()
        var open = Set(nodes.map { $0.id }).subtracting(avoiding)
        while let current = open.filter({ distances[$0] != nil }).min(by: {
            let a = distances[$0] ?? Int.max, b = distances[$1] ?? Int.max
            return a == b ? $0 < $1 : a < b
        }) {
            open.remove(current)
            if current == to { break }
            guard let currentCost = distances[current] else { break }
            for neighbor in neighbors(current) where open.contains(neighbor.node.id) {
                let nextCost = currentCost + neighbor.cost
                if nextCost < (distances[neighbor.node.id] ?? Int.max) {
                    distances[neighbor.node.id] = nextCost
                    parents[neighbor.node.id] = current
                }
            }
        }
        guard let cost = distances[to] else { return nil }
        var path = [to]
        while let last = path.last, last != from {
            guard let previous = parents[last], path.count < nodes.count else { return nil }
            path.append(previous)
        }
        return .init(nodes: Array(path.reversed()),cost:cost)
    }
    func nearestRest(from: String) -> V15CosmosRoute? {
        nodes.filter { $0.rest }.compactMap { route(from:from,to:$0.id) }.min {
            $0.cost == $1.cost ? ($0.nodes.last ?? "") < ($1.nodes.last ?? "") : $0.cost < $1.cost
        }
    }
    var exhibits: [V15CosmosExhibit] { nodes.compactMap { $0.exhibit } }
    static func standard() throws -> Self {
        func exhibit(_ id:String,_ en:String,_ zh:String,_ tool:V15CosmosTool,
                     _ glyphs:[V15CosmosGlyph],_ reward:Int)->V15CosmosExhibit {
            .init(id:id,title:en,chinese:zh,tool:tool,glyphs:glyphs,reward:reward)
        }
        func node(_ id:String,_ en:String,_ zh:String,_ region:V15CosmosRegion,
                  _ x:Double,_ y:Double,_ rest:Bool,_ e:V15CosmosExhibit?=nil)->V15CosmosNode {
            .init(id:id,title:en,chinese:zh,region:region,point:.init(x:x,y:y),rest:rest,exhibit:e)
        }
        let n:[V15CosmosNode] = [
            node("campus","Campus","园区",.campus,0.12,0.78,true),
            node("gallery","Aurora gallery","极光展厅",.campus,0.25,0.62,false,
                 exhibit("aurora","Aurora","极光",.lantern,[.sun,.moon,.star],5)),
            node("prism","Prism hall","棱镜大厅",.campus,0.33,0.86,false,
                 exhibit("prismatic","Prismatic art","棱镜艺术",.prism,[.diamond,.sun,.diamond,.star],7)),
            node("gate","Fictional transit gate","虚构传送门",.nebula,0.43,0.56,true),
            node("echo","Echo exhibition","回声展览",.nebula,0.48,0.27,false,
                 exhibit("echo-art","Echo art","回声艺术",.resonator,[.wave,.star,.wave,.moon],9)),
            node("colors","Color archive","色彩档案馆",.archive,0.62,0.43,false,
                 exhibit("color-art","Color artwork","色彩作品",.spectrum,[.sun,.leaf,.diamond,.moon],10)),
            node("library","Stellar library","星辰图书馆",.archive,0.72,0.19,true),
            node("constellation","Constellation dome","星座穹顶",.archive,0.86,0.35,false,
                 exhibit("star-art","Star mosaic","星空镶嵌画",.beacon,[.star,.moon,.star,.diamond,.sun],12)),
            node("garden","Moon garden","月光花园",.garden,0.76,0.70,true),
            node("pond","Mirror pond","镜面池",.garden,0.90,0.81,false,
                 exhibit("reflection","Reflection","倒影",.prism,[.moon,.diamond,.moon,.leaf],8)),
            node("holo","Hologram studio","全息工作室",.garden,0.54,0.83,false,
                 exhibit("holo-art","Holographic art","全息艺术",.projector,[.star,.wave,.sun,.leaf,.diamond,.moon],15)),
            node("terrace","Sunrise terrace","日出露台",.garden,0.91,0.57,false,
                 exhibit("sunrise","Sunrise","日出",.lantern,[.sun,.leaf,.star],5))
        ]
        let pairs:[(String,String,Int)] = [
            ("campus","gallery",4),("campus","prism",5),("gallery","prism",4),
            ("gallery","gate",6),("prism","holo",9),("gate","echo",7),
            ("gate","colors",6),("echo","library",7),("colors","library",6),
            ("colors","garden",6),("library","constellation",5),
            ("constellation","terrace",7),("garden","terrace",5),
            ("garden","pond",4),("garden","holo",5),("holo","gate",8),
            ("pond","terrace",5)
        ]
        return try .init(nodes:n,links:pairs.map{.init(a:$0.0,b:$0.1,cost:$0.2)},
                         start:"campus",revision:"cosmos-chart-v1")
    }
}
