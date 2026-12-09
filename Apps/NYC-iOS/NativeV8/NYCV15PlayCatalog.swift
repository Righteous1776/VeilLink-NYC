import Foundation

enum V15PlayError: Error, Equatable {
    case invalidCatalog
    case invalidProfile
    case incompatibleActivity
    case unavailable
    case alreadyOwned
    case insufficientCredits
    case protectedSave
    case oversizedSave
    case revisionLimit
}

struct V15PlayLandmark: Equatable {
    let sourceID: String
    let title: String
    let x: Double
    let z: Double
    var valid: Bool {
        V13PlayerProfile.validID(sourceID) &&
        !title.isEmpty && title.utf8.count <= 256 &&
        x.isFinite && z.isFinite &&
        abs(x) <= 1e6 && abs(z) <= 1e6
    }
    init(_ landmark: V13Landmark) {
        sourceID = landmark.id
        title = landmark.title
        x = landmark.x
        z = landmark.z
    }
    var stableKey: String {
        // Stable across processes; not Swift's randomized hashValue.
        var hash: UInt64 = 14695981039346656037
        for byte in sourceID.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return String(hash, radix: 16)
    }
    func distance(to other: V15PlayLandmark) -> Double {
        hypot(x - other.x, z - other.z)
    }
}

struct V15PlayTour: Identifiable, Equatable {
    let id: String
    let title: String
    let landmarks: [V15PlayLandmark]
    let reward: Int
    var definition: V15ActivityDefinition {
        .init(id: id, kind: .sightseeing,
              points: landmarks.map {
                  .init(id: "site-" + $0.stableKey, domain: "city",
                        x: $0.x, z: $0.z, radius: 35)
              }, reward: reward)
    }
    var distance: Double {
        zip(landmarks, landmarks.dropFirst()).reduce(0) {
            $0 + $1.0.distance(to: $1.1)
        }
    }
}

enum V15PlayItemKind: String, Codable, CaseIterable {
    case postcard
    case badge
    case theme
    var title: String {
        switch self {
        case .postcard: return "Postcard"
        case .badge: return "Badge"
        case .theme: return "Theme"
        }
    }
    var chinese: String {
        switch self {
        case .postcard: return "明信片"
        case .badge: return "徽章"
        case .theme: return "主题"
        }
    }
}

struct V15PlayItem: Identifiable, Equatable {
    let id: String
    let title: String
    let chinese: String
    let kind: V15PlayItemKind
    let cost: Int
    let symbol: String
    let colorCode: String
    let minimumTours: Int
    let minimumPuzzles: Int
    var valid: Bool {
        V15ActivityRules.token(id) &&
        !title.isEmpty && title.utf8.count <= 96 &&
        !chinese.isEmpty && chinese.utf8.count <= 96 &&
        (0...500).contains(cost) &&
        (0...64).contains(minimumTours) &&
        (0...16).contains(minimumPuzzles) &&
        ["blue", "mint", "gold", "violet", "rose", "gray"].contains(colorCode)
    }
}

struct V15PlayCatalog {
    let tours: [V15PlayTour]
    let items: [V15PlayItem]
    let activities: V15ActivityCatalog
    let signature: String

    init(landmarks: [V13Landmark]) throws {
        let landmarks = landmarks.map(V15PlayLandmark.init)
        guard landmarks.count <= 4096,
              landmarks.allSatisfy({ $0.valid }),
              Set(landmarks.map { $0.sourceID }).count == landmarks.count,
              Set(landmarks.map { $0.stableKey }).count == landmarks.count else {
            throw V15PlayError.invalidCatalog
        }
        let ordered = landmarks.sorted { $0.sourceID < $1.sourceID }
        var candidates: [V15PlayTour] = []
        for landmark in ordered.prefix(48) {
            candidates.append(.init(id: "visit-" + landmark.stableKey,
                                    title: landmark.title, landmarks: [landmark], reward: 20))
        }
        // Walkable exploration targets, not a claim of door or sidewalk access.
        // Select separated authored centers; navigation remains the existing router's job.
        var seenPaths = Set<String>()
        for start in ordered.prefix(32) {
            guard candidates.count < 64 else { break }
            var path = [start]
            while path.count < 3 {
                guard let last = path.last else { break }
                let choices = ordered.filter { candidate in
                    !path.contains(candidate) &&
                    path.allSatisfy { candidate.distance(to: $0) >= 100 } &&
                    last.distance(to: candidate) <= 1800
                }.sorted {
                    let a = $0.distance(to: last)
                    let b = $1.distance(to: last)
                    return a == b ? $0.sourceID < $1.sourceID : a < b
                }
                guard let next = choices.first else { break }
                path.append(next)
            }
            guard path.count == 3 else { continue }
            let key = path.map { $0.stableKey }.joined(separator: "-")
            let canonical = path.map { $0.stableKey }.sorted().joined(separator: "-")
            guard seenPaths.insert(canonical).inserted else { continue }
            candidates.append(.init(id: "tour-" + key,
                                    title: start.title + " / " + path[2].title,
                                    landmarks: path, reward: 80))
        }
        let items = Self.standardItems
        guard items.allSatisfy({ $0.valid }),
              Set(items.map { $0.id }).count == items.count else {
            throw V15PlayError.invalidCatalog
        }
        tours = candidates
        self.items = items
        activities = try V15ActivityCatalog(candidates.map { $0.definition })
        // Compatibility witness includes exact centers, order and rewards.
        // It is not an authentication mechanism.
        var hash: UInt64 = 14695981039346656037
        for tour in candidates {
            let row = tour.id + ":" + String(tour.reward) + ":" +
                tour.landmarks.map {
                    $0.sourceID + ":" + String($0.x.bitPattern) + ":" + String($0.z.bitPattern)
                }.joined(separator: ";")
            for byte in row.utf8 {
                hash = (hash ^ UInt64(byte)) &* 1099511628211
            }
        }
        signature = String(hash, radix: 16)
    }

    func tour(_ id: String) -> V15PlayTour? {
        tours.first { $0.id == id }
    }
    func item(_ id: String) -> V15PlayItem? {
        items.first { $0.id == id }
    }

    static let standardItems: [V15PlayItem] = [
        .init(id: "postcard-skyline", title: "Skyline", chinese: "天际线",
              kind: .postcard, cost: 20, symbol: "building.2", colorCode: "blue",
              minimumTours: 0, minimumPuzzles: 0),
        .init(id: "postcard-night", title: "Night lights", chinese: "城市夜色",
              kind: .postcard, cost: 40, symbol: "moon.stars", colorCode: "violet",
              minimumTours: 1, minimumPuzzles: 0),
        .init(id: "postcard-garden", title: "Urban garden", chinese: "城市花园",
              kind: .postcard, cost: 40, symbol: "leaf", colorCode: "mint",
              minimumTours: 1, minimumPuzzles: 0),
        .init(id: "postcard-rail", title: "City transit", chinese: "城市交通",
              kind: .postcard, cost: 60, symbol: "tram", colorCode: "gray",
              minimumTours: 2, minimumPuzzles: 0),
        .init(id: "badge-explorer", title: "Explorer", chinese: "探索者",
              kind: .badge, cost: 60, symbol: "location.north.circle", colorCode: "gold",
              minimumTours: 2, minimumPuzzles: 0),
        .init(id: "badge-curator", title: "Curator", chinese: "收藏家",
              kind: .badge, cost: 80, symbol: "books.vertical", colorCode: "rose",
              minimumTours: 3, minimumPuzzles: 1),
        .init(id: "badge-puzzle", title: "Pattern maker", chinese: "图案大师",
              kind: .badge, cost: 60, symbol: "square.grid.2x2", colorCode: "mint",
              minimumTours: 0, minimumPuzzles: 2),
        .init(id: "theme-ocean", title: "Ocean blue", chinese: "海洋蓝",
              kind: .theme, cost: 40, symbol: "paintpalette", colorCode: "blue",
              minimumTours: 0, minimumPuzzles: 0),
        .init(id: "theme-sunset", title: "Sunset gold", chinese: "落日金",
              kind: .theme, cost: 80, symbol: "sunset", colorCode: "gold",
              minimumTours: 2, minimumPuzzles: 0),
        .init(id: "theme-violet", title: "Violet hour", chinese: "紫色时刻",
              kind: .theme, cost: 80, symbol: "sparkles", colorCode: "violet",
              minimumTours: 0, minimumPuzzles: 3)
    ]
}
