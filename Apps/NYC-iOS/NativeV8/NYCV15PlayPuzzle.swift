import Foundation

/// A deterministic nonviolent pattern activity in the virtual activity panel.
enum V15PatternSymbol: Int, Codable, CaseIterable {
    case circle, square, triangle, diamond, star, hexagon
    var icon: String {
        switch self {
        case .circle: return "circle.fill"
        case .square: return "square.fill"
        case .triangle: return "triangle.fill"
        case .diamond: return "diamond.fill"
        case .star: return "star.fill"
        case .hexagon: return "hexagon.fill"
        }
    }
    var label: String {
        switch self {
        case .circle: return "Circle"
        case .square: return "Square"
        case .triangle: return "Triangle"
        case .diamond: return "Diamond"
        case .star: return "Star"
        case .hexagon: return "Hexagon"
        }
    }
    var chinese: String {
        switch self {
        case .circle: return "圆形"
        case .square: return "正方形"
        case .triangle: return "三角形"
        case .diamond: return "菱形"
        case .star: return "星形"
        case .hexagon: return "六边形"
        }
    }
}

struct V15PatternLevel: Identifiable, Equatable {
    let id: String
    let length: Int
    let paletteSize: Int
    let reward: Int
    let seed: UInt64

    var pattern: [V15PatternSymbol] {
        var generator = V15PatternRandom(state: seed)
        var result = [V15PatternSymbol]()
        for _ in 0..<length {
            let choices = Array(V15PatternSymbol.allCases.prefix(paletteSize))
                .filter { $0 != result.last }
            result.append(choices[Int(generator.next() % UInt64(choices.count))])
        }
        return result
    }
    var palette: [V15PatternSymbol] {
        Array(V15PatternSymbol.allCases.prefix(paletteSize))
    }
    var title: String {
        "Pattern " + String(id.suffix(2))
    }
    static let levels: [Self] = [
        .init(id: "pattern-01", length: 3, paletteSize: 3, reward: 15, seed: 11),
        .init(id: "pattern-02", length: 4, paletteSize: 4, reward: 20, seed: 25),
        .init(id: "pattern-03", length: 5, paletteSize: 4, reward: 25, seed: 91),
        .init(id: "pattern-04", length: 6, paletteSize: 5, reward: 30, seed: 153),
        .init(id: "pattern-05", length: 7, paletteSize: 5, reward: 35, seed: 219),
        .init(id: "pattern-06", length: 8, paletteSize: 6, reward: 40, seed: 271),
        .init(id: "pattern-07", length: 9, paletteSize: 6, reward: 45, seed: 401),
        .init(id: "pattern-08", length: 10, paletteSize: 6, reward: 50, seed: 523)
    ]
    static func find(_ id: String) -> Self? {
        levels.first { $0.id == id }
    }
}

private struct V15PatternRandom {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
}

enum V15PatternPhase: String, Codable {
    case preview
    case answering
    case complete
}

struct V15PatternSession: Codable, Equatable {
    let levelID: String
    private(set) var phase: V15PatternPhase = .preview
    private(set) var answers: [V15PatternSymbol] = []
    private(set) var mistakes: Int = 0

    var level: V15PatternLevel? {
        V15PatternLevel.find(levelID)
    }
    var valid: Bool {
        guard let level,
              (0...1000).contains(mistakes),
              answers.count <= level.length else { return false }
        guard answers == Array(level.pattern.prefix(answers.count)) else {
            return false
        }
        switch phase {
        case .preview: return answers.isEmpty
        case .answering: return answers.count < level.length
        case .complete: return answers.count == level.length
        }
    }
    var progress: Double {
        guard let level else { return 0 }
        return Double(answers.count) / Double(level.length)
    }
    mutating func start() -> Bool {
        guard valid, phase == .preview else { return false }
        phase = .answering
        return true
    }
    enum Answer: Equatable {
        case ignored
        case incorrect
        case correct
        case finished
    }
    mutating func answer(_ symbol: V15PatternSymbol) -> Answer {
        guard valid, phase == .answering, let level,
              level.palette.contains(symbol) else { return .ignored }
        if level.pattern[answers.count] != symbol {
            mistakes = min(1000, mistakes + 1)
            return .incorrect
        }
        answers.append(symbol)
        if answers.count == level.length {
            phase = .complete
            return .finished
        }
        return .correct
    }
    mutating func review() -> Bool {
        guard phase == .answering else { return false }
        answers.removeAll()
        phase = .preview
        return true
    }
}

struct V15PatternRecord: Codable, Equatable, Identifiable {
    let id: String
    let bestMistakes: Int
    let completions: Int
    var valid: Bool {
        V15PatternLevel.find(id) != nil &&
        (0...1000).contains(bestMistakes) &&
        (1...10000).contains(completions)
    }
    func recording(mistakes: Int) -> Self {
        .init(id: id, bestMistakes: min(bestMistakes, mistakes),
              completions: min(10000, completions + 1))
    }
}
