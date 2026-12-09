import Foundation

enum V15ArchiveFamily: String, Codable, CaseIterable, Identifiable {
    case concept, alien, crystal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .concept: return "Fictional weapon concept art"
        case .alien: return "Alien technology"
        case .crystal: return "Energy crystal artwork"
        }
    }
    var chinese: String {
        switch self {
        case .concept: return "虚构武器概念艺术"
        case .alien: return "外星科技展品"
        case .crystal: return "能量晶体艺术"
        }
    }
    var symbol: String {
        switch self {
        case .concept: return "rectangle.stack"
        case .alien: return "sparkles"
        case .crystal: return "diamond"
        }
    }
}
enum V15ArchiveColor: String, Codable, CaseIterable {
    case cyan, amber, violet, jade, silver, rose
    var rgb: SIMD3<Double> {
        switch self {
        case .cyan: return .init(0.32, 0.76, 0.95)
        case .amber: return .init(0.98, 0.73, 0.32)
        case .violet: return .init(0.73, 0.51, 0.98)
        case .jade: return .init(0.32, 0.88, 0.66)
        case .silver: return .init(0.76, 0.82, 0.92)
        case .rose: return .init(0.96, 0.49, 0.69)
        }
    }
    var chinese: String {
        switch self {
        case .cyan: return "青蓝"
        case .amber: return "琥珀"
        case .violet: return "紫罗兰"
        case .jade: return "翡翠"
        case .silver: return "银白"
        case .rose: return "玫瑰"
        }
    }
}
enum V15ArchiveForm: String, Codable, CaseIterable {
    case crest, monolith, halo, prism, constellation, bloom
    var title: String {
        switch self {
        case .crest: return "Crest"
        case .monolith: return "Monolith"
        case .halo: return "Halo"
        case .prism: return "Prism"
        case .constellation: return "Constellation"
        case .bloom: return "Bloom"
        }
    }
    var chinese: String {
        switch self {
        case .crest: return "纹章"
        case .monolith: return "方碑"
        case .halo: return "光环"
        case .prism: return "棱镜"
        case .constellation: return "星群"
        case .bloom: return "花冠"
        }
    }
}
enum V15ArchiveFinish: String, Codable, CaseIterable, Identifiable {
    case original, pearl, dusk, monochrome
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .pearl: return "Pearl"
        case .dusk: return "Dusk"
        case .monochrome: return "Monochrome"
        }
    }
    var chinese: String {
        switch self {
        case .original: return "原始配色"
        case .pearl: return "珍珠质感"
        case .dusk: return "暮色"
        case .monochrome: return "单色"
        }
    }
    func transform(_ input: SIMD3<Double>) -> SIMD3<Double> {
        switch self {
        case .original: return input
        case .pearl: return input * 0.55 + SIMD3<Double>(repeating: 0.42)
        case .dusk: return input * 0.55 + SIMD3<Double>(0.10,0.04,0.16)
        case .monochrome:
            let gray = input.x * 0.2126 + input.y * 0.7152 + input.z * 0.0722
            return SIMD3<Double>(repeating: gray)
        }
    }
}
struct V15ArchiveEntry: Equatable, Identifiable {
    let id: String
    let family: V15ArchiveFamily
    let form: V15ArchiveForm
    let color: V15ArchiveColor
    let title: String
    let chinese: String
    let story: String
    let chineseStory: String
    let requiredDiscoveries: Int
    var valid: Bool {
        V15ActivityRules.token(id) &&
        !title.isEmpty && title.utf8.count <= 80 &&
        !chinese.isEmpty && chinese.utf8.count <= 100 &&
        !story.isEmpty && story.utf8.count <= 320 &&
        !chineseStory.isEmpty && chineseStory.utf8.count <= 500 &&
        (0...8).contains(requiredDiscoveries)
    }
    func matches(_ query: String) -> Bool {
        if query.isEmpty { return true }
        return [title, chinese, story, chineseStory, id, family.title, family.chinese,
                form.title, form.chinese].contains {
            $0.localizedCaseInsensitiveContains(query)
        }
    }
}
enum V15ArchiveFault: Error, Equatable {
    case catalog, unavailable, locked, invalidProfile, protectedSave, capacity
}
struct V15ArchiveCatalog {
    let entries: [V15ArchiveEntry]
    private let lookup: [String: V15ArchiveEntry]
    init(entries: [V15ArchiveEntry]) throws {
        guard (1...32).contains(entries.count),
              entries.allSatisfy({ $0.valid }),
              Set(entries.map { $0.id }).count == entries.count,
              entries.contains(where: { $0.requiredDiscoveries == 0 }) else {
            throw V15ArchiveFault.catalog
        }
        self.entries = entries
        lookup = Dictionary(uniqueKeysWithValues: entries.map { ($0.id,$0) })
    }
    func entry(_ id: String) -> V15ArchiveEntry? { lookup[id] }
    func available(_ discoveries: Int) -> [V15ArchiveEntry] {
        entries.filter { $0.requiredDiscoveries <= max(0,min(8,discoveries)) }
    }
    func entries(family: V15ArchiveFamily?) -> [V15ArchiveEntry] {
        entries.filter { family == nil || $0.family == family }
    }
    static func standard() throws -> Self {
        func art(_ id: String, _ family: V15ArchiveFamily, _ form: V15ArchiveForm,
                 _ color: V15ArchiveColor, _ title: String, _ zh: String, _ unlock: Int,
                 _ story: String, _ zhStory: String) -> V15ArchiveEntry {
            .init(id:id,family:family,form:form,color:color,title:title,chinese:zh,
                  story:story,chineseStory:zhStory,requiredDiscoveries:unlock)
        }
        let rows: [V15ArchiveEntry] = [
            art("aegis-emblem",.concept,.crest,.cyan,"Aegis / Concept emblem","Aegis / 科幻概念纹章",0,
                "An abstract insignia from an imaginary science-fiction prop collection. The layered facets explore symmetry.",
                "来自虚构科幻道具系列的抽象徽记，叠层切面探索对称构图。"),
            art("nova-emblem",.concept,.monolith,.silver,"Nova / Concept emblem","Nova / 科幻概念纹章",1,
                "A monochrome exhibition card built around a tall geometric form and a luminous inset.",
                "以纵向几何造型与发光嵌片构成的单色概念展卡。"),
            art("hammer-emblem",.concept,.crest,.amber,"Hammer / Concept emblem","Hammer / 科幻概念纹章",2,
                "Bold angular forms recall the visual language of fictional retro-future illustrations.",
                "鲜明的折线造型呼应复古未来主义的虚构插画语言。"),
            art("plasma-art",.alien,.halo,.rose,"Plasma / Light study","Plasma / 光影研究",0,
                "A purely decorative artwork interpreting a luminous plasma-like color field.",
                "以类似等离子色彩的光场为灵感创作的纯装饰作品。"),
            art("arc-art",.alien,.constellation,.violet,"Arc / Constellation study","Arc / 星群研究",1,
                "An arrangement of disconnected luminous points and concentric curves.",
                "由独立发光点与同心曲线组合形成的星群作品。"),
            art("singularity-art",.alien,.halo,.jade,"Singularity / Halo study","Singularity / 光环研究",3,
                "An imagined museum object whose circular composition emphasizes negative space.",
                "以圆形构图与留白表现的虚构博物馆展品。"),
            art("void-art",.alien,.prism,.violet,"Void / Prism study","Void / 棱镜研究",4,
                "A geometric meditation on dark space and reflected violet light.",
                "以深色空间和紫色反光为主题的几何艺术作品。"),
            art("aurora-art",.alien,.bloom,.cyan,"Aurora / Bloom study","Aurora / 花冠研究",5,
                "An original floral silhouette of imaginary technology, arranged as a symmetric ornament.",
                "将虚构科技美术与花冠轮廓结合的原创对称装饰。"),
            art("celadon-crystal",.crystal,.prism,.jade,"Celadon crystal","青瓷晶体",0,
                "A translucent-inspired geometric collectible with jade-colored facets.",
                "以翡翠色切面和通透质感为主题的几何藏品。"),
            art("solar-crystal",.crystal,.prism,.amber,"Solar crystal","日曜晶体",2,
                "Warm golden color suggests sunlight caught inside an abstract crystal.",
                "暖金色仿佛将日光收藏在抽象晶体之中。"),
            art("lunar-crystal",.crystal,.monolith,.silver,"Lunar crystal","月曜晶体",3,
                "Cool silver facets evoke the quiet lighting of a fictional lunar museum.",
                "冷银色切面表现虚构月面博物馆的安静光线。"),
            art("cosmic-crystal",.crystal,.constellation,.rose,"Cosmic crystal","星际晶体",6,
                "A final collectible composed as a small, luminous star arrangement.",
                "由微型发光星群组成的最终系列藏品。")
        ]
        return try .init(entries: rows)
    }
}
