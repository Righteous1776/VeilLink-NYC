import Foundation

/// A turn-based abstract tile contest. No weapons, targeting or spatial combat.
enum V15LumenGlyph: String, Codable, CaseIterable, Identifiable {
    case sun, moon, wave, leaf, star, diamond
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .sun: return "sun.max"
        case .moon: return "moon"
        case .wave: return "water.waves"
        case .leaf: return "leaf"
        case .star: return "star"
        case .diamond: return "diamond"
        }
    }
    var chinese: String {
        switch self {
        case .sun: return "日曜"
        case .moon: return "月曜"
        case .wave: return "波纹"
        case .leaf: return "叶片"
        case .star: return "星辰"
        case .diamond: return "晶体"
        }
    }
    var color: SIMD3<Double> {
        switch self {
        case .sun: return .init(0.94,0.73,0.34)
        case .moon: return .init(0.72,0.81,0.94)
        case .wave: return .init(0.35,0.64,0.94)
        case .leaf: return .init(0.32,0.85,0.60)
        case .star: return .init(0.77,0.57,0.96)
        case .diamond: return .init(0.97,0.49,0.72)
        }
    }
}
enum V15LumenTool: String, Codable, CaseIterable, Identifiable {
    case prism, aurora, harmony, mosaic, bloom, nebula
    var id: String { rawValue }
    var title: String {
        switch self {
        case .prism: return "Prism"
        case .aurora: return "Aurora"
        case .harmony: return "Harmony"
        case .mosaic: return "Mosaic"
        case .bloom: return "Bloom"
        case .nebula: return "Nebula"
        }
    }
    var chinese: String {
        switch self {
        case .prism: return "棱镜"
        case .aurora: return "极光"
        case .harmony: return "谐律"
        case .mosaic: return "拼图"
        case .bloom: return "花冠"
        case .nebula: return "星云"
        }
    }
    var glyph: V15LumenGlyph {
        switch self {
        case .prism: return .diamond
        case .aurora: return .sun
        case .harmony: return .wave
        case .mosaic: return .moon
        case .bloom: return .leaf
        case .nebula: return .star
        }
    }
    var requiredCompletions: Int {
        switch self {
        case .prism: return 0
        case .aurora: return 0
        case .harmony: return 1
        case .mosaic: return 2
        case .bloom: return 3
        case .nebula: return 4
        }
    }
    var symbol: String {
        switch self {
        case .prism: return "triangle"
        case .aurora: return "sun.horizon"
        case .harmony: return "waveform"
        case .mosaic: return "square.grid.2x2"
        case .bloom: return "camera.macro"
        case .nebula: return "sparkles"
        }
    }
}
enum V15LumenPartner: String, Codable, CaseIterable {
    case orb, cube, flower, constellation
    var title: String {
        switch self {
        case .orb: return "Orb"
        case .cube: return "Cube"
        case .flower: return "Flower"
        case .constellation: return "Constellation"
        }
    }
    var chinese: String {
        switch self {
        case .orb: return "圆球"
        case .cube: return "方盒"
        case .flower: return "花冠"
        case .constellation: return "星群"
        }
    }
    var symbol: String {
        switch self {
        case .orb: return "circle.hexagongrid"
        case .cube: return "cube"
        case .flower: return "camera.macro"
        case .constellation: return "sparkles"
        }
    }
}
struct V15LumenRound: Equatable, Codable {
    let pattern: [V15LumenGlyph]
    let partnerPattern: [V15LumenGlyph]
    var valid: Bool {
        (2...6).contains(pattern.count) && partnerPattern.count == pattern.count
    }
    var partnerScore: Int {
        zip(pattern,partnerPattern).filter { $0.0 == $0.1 }.count * 10
    }
}
struct V15LumenChallenge: Equatable, Identifiable {
    let id: String
    let title: String
    let chinese: String
    let partner: V15LumenPartner
    let rounds: [V15LumenRound]
    let required: Int
    var valid: Bool {
        V15ActivityRules.token(id) && !title.isEmpty && title.utf8.count <= 80 &&
        !chinese.isEmpty && chinese.utf8.count <= 100 &&
        (2...8).contains(rounds.count) && rounds.allSatisfy{$0.valid} &&
        (0...5).contains(required)
    }
    var maximum: Int { rounds.reduce(0){$0+$1.pattern.count*10} }
    var partnerTotal: Int { rounds.reduce(0){$0+$1.partnerScore} }
}
enum V15LumenFault: Error, Equatable {
    case catalogue, unavailable, locked, phase, resource, profile, protectedSave, capacity
}
struct V15LumenCatalog {
    let challenges: [V15LumenChallenge]
    init(challenges: [V15LumenChallenge]) throws {
        guard (1...12).contains(challenges.count),
              challenges.allSatisfy({$0.valid}),
              Set(challenges.map{$0.id}).count == challenges.count,
              challenges.contains(where:{$0.required==0}) else { throw V15LumenFault.catalogue }
        self.challenges = challenges
    }
    func challenge(_ id: String) -> V15LumenChallenge? {
        challenges.first{$0.id==id}
    }
    static func standard() throws -> Self {
        func round(_ a:[V15LumenGlyph],_ b:[V15LumenGlyph])->V15LumenRound {
            .init(pattern:a,partnerPattern:b)
        }
        return try .init(challenges:[
            .init(id:"first-light",title:"First light",chinese:"初光",partner:.orb,rounds:[
                round([.sun,.moon],[.sun,.star]),
                round([.leaf,.wave,.leaf],[.leaf,.wave,.sun]),
                round([.diamond,.star,.sun],[.diamond,.wave,.sun])
            ],required:0),
            .init(id:"color-field",title:"Color field",chinese:"色彩场",partner:.cube,rounds:[
                round([.moon,.star,.diamond],[.moon,.leaf,.diamond]),
                round([.wave,.sun,.leaf],[.wave,.sun,.leaf]),
                round([.leaf,.star,.moon,.diamond],[.leaf,.star,.sun,.diamond])
            ],required:1),
            .init(id:"garden-echo",title:"Garden echo",chinese:"花园回声",partner:.flower,rounds:[
                round([.leaf,.wave,.sun,.leaf],[.leaf,.wave,.star,.leaf]),
                round([.diamond,.moon,.wave,.star],[.diamond,.sun,.wave,.star]),
                round([.sun,.leaf,.star,.moon,.wave],[.sun,.leaf,.star,.diamond,.wave])
            ],required:2),
            .init(id:"stellar-grid",title:"Stellar grid",chinese:"星际网格",partner:.constellation,rounds:[
                round([.star,.moon,.diamond,.star],[.star,.moon,.diamond,.star]),
                round([.wave,.leaf,.sun,.diamond,.moon],[.wave,.leaf,.star,.diamond,.moon]),
                round([.moon,.diamond,.star,.sun,.wave,.leaf],[.moon,.diamond,.star,.sun,.moon,.leaf])
            ],required:3),
            .init(id:"chromatic-finale",title:"Chromatic finale",chinese:"终章光谱",partner:.constellation,rounds:[
                round([.diamond,.sun,.moon,.wave,.leaf],[.diamond,.sun,.moon,.wave,.leaf]),
                round([.star,.leaf,.star,.diamond,.moon,.sun],[.star,.leaf,.star,.diamond,.moon,.wave]),
                round([.wave,.moon,.sun,.leaf,.diamond,.star],[.wave,.moon,.sun,.leaf,.diamond,.star])
            ],required:4)
        ])
    }
}
