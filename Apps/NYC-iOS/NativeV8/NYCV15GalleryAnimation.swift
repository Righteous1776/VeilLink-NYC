import Foundation

struct V15GalleryArtPose: Equatable {
    let translation: V15GalleryVector
    let angle: Double
    let intensity: Double
    var valid: Bool {
        translation.valid && angle.isFinite && intensity.isFinite &&
        (0...1).contains(intensity)
    }
}

enum V15GalleryAnimation {
    static func pose(for exhibit: V15GalleryExhibit, tick: UInt64,
                     motion: V15GalleryMotionMode, collected: Bool) -> V15GalleryArtPose {
        // Wrap before converting to Double to keep a stable phase for long sessions.
        let time = Double(tick % 216000) / 60
        let phase = Double(exhibit.id.utf8.reduce(0) { ($0 + Int($1)) % 360 }) * Double.pi / 180
        let wave = sin(time * 0.9 + phase)
        let offset = 0.12 * wave * motion.amplitude
        let angle = motion == .still ? 0 : (time * 0.35 * motion.amplitude + phase)
            .truncatingRemainder(dividingBy: 2 * Double.pi)
        let pulse = (0.78 + 0.14 * wave * motion.amplitude) * (collected ? 0.65 : 1)
        return .init(translation: exhibit.center + .init(x: 0, y: offset, z: 0),
                     angle: angle, intensity: pulse)
    }

    static func halo(for palette: V15GalleryPalette) -> V15GalleryMesh {
        var mesh = V15GalleryMesh()
        let color = palette.rgb * 0.7
        // Separate decorative geometry. It has no collision or physical effects.
        for index in 0..<12 {
            let a = Float(index) * 2 * Float.pi / 12
            let p = SIMD3<Float>(cos(a) * 1.45, 0, sin(a) * 1.45)
            mesh.crystal(center: p, radius: 0.065, height: 0.24, color: color)
        }
        return mesh
    }
}

enum V15GalleryAward: String, CaseIterable, Identifiable {
    case firstArt, threeArts, fiveArts, curator, fullPalette, variedShapes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .firstArt: return "First discovery"
        case .threeArts: return "Gallery visitor"
        case .fiveArts: return "Art enthusiast"
        case .curator: return "Gallery curator"
        case .fullPalette: return "Full spectrum"
        case .variedShapes: return "Forms and shapes"
        }
    }
    var chinese: String {
        switch self {
        case .firstArt: return "初次发现"
        case .threeArts: return "展馆访客"
        case .fiveArts: return "艺术爱好者"
        case .curator: return "展馆策展人"
        case .fullPalette: return "完整光谱"
        case .variedShapes: return "造型艺术"
        }
    }
    var symbol: String {
        switch self {
        case .firstArt: return "sparkles"
        case .threeArts: return "rectangle.stack"
        case .fiveArts: return "heart"
        case .curator: return "checkmark.seal"
        case .fullPalette: return "paintpalette"
        case .variedShapes: return "square.on.circle"
        }
    }
}

struct V15GalleryAwardProgress: Equatable, Identifiable {
    let award: V15GalleryAward
    let count: Int
    let total: Int
    var id: String { award.id }
    var unlocked: Bool { count >= total }
    var fraction: Double { total > 0 ? min(1, Double(count) / Double(total)) : 0 }
}

enum V15GalleryAchievements {
    static func progress(collected: [String], layout: V15GalleryLayout) -> [V15GalleryAwardProgress] {
        let owned = layout.exhibits.filter { collected.contains($0.id) }
        let palettes = Set(owned.map { $0.palette })
        let shapes = Set(owned.map { $0.shape })
        let allPalettes = Set(layout.exhibits.map { $0.palette })
        let allShapes = Set(layout.exhibits.map { $0.shape })
        return [
            .init(award: .firstArt, count: owned.count, total: 1),
            .init(award: .threeArts, count: owned.count, total: min(3, layout.exhibits.count)),
            .init(award: .fiveArts, count: owned.count, total: min(5, layout.exhibits.count)),
            .init(award: .curator, count: owned.count, total: layout.exhibits.count),
            .init(award: .fullPalette, count: palettes.count, total: allPalettes.count),
            .init(award: .variedShapes, count: shapes.count, total: allShapes.count)
        ]
    }
}
