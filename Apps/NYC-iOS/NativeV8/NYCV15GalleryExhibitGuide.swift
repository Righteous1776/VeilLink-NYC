import SwiftUI

struct V15GalleryExhibitText {
    let title: String
    let chineseTitle: String
    let text: String
    let chineseText: String
    let technique: String
    let chineseTechnique: String
    static func entry(_ exhibit: V15GalleryExhibit) -> Self {
        switch exhibit.shape {
        case .crystal:
            return .init(title: exhibit.title, chineseTitle: exhibit.chinese,
                         text: "An original geometric study of facets and shifting color. The sculpture combines a symmetrical body with an open decorative ring.",
                         chineseText: "以切面与色彩变化为主题的原创几何作品。对称晶体与开放式装饰环构成主体。",
                         technique: "Faceted mesh", chineseTechnique: "切面网格")
        case .ring:
            return .init(title: exhibit.title, chineseTitle: exhibit.chinese,
                         text: "Nested geometric circles frame the center of the artwork. The surrounding ornaments emphasize balance and negative space.",
                         chineseText: "嵌套的几何圆环围绕作品中心，外围装饰强调视觉平衡与留白。",
                         technique: "Concentric geometry", chineseTechnique: "同心几何")
        case .sculpture:
            return .init(title: exhibit.title, chineseTitle: exhibit.chinese,
                         text: "A small architectural composition that explores repetition, spacing and variation in height.",
                         chineseText: "一组微型建筑式构图，通过重复、间距与高度变化形成视觉节奏。",
                         technique: "Modular forms", chineseTechnique: "模块化造型")
        case .mosaic:
            return .init(title: exhibit.title, chineseTitle: exhibit.chinese,
                         text: "A grid of colored tiles creates a rhythmic composition inspired by the structure of mosaic art.",
                         chineseText: "色块网格构成具有节奏感的原创拼图，灵感来自镶嵌艺术的结构。",
                         technique: "Color grid", chineseTechnique: "色彩网格")
        case .lantern:
            return .init(title: exhibit.title, chineseTitle: exhibit.chinese,
                         text: "An abstract lantern form pairs a geometric body with a small floating jewel. Its color is part of the gallery's visual identity.",
                         chineseText: "抽象灯具造型与悬浮宝石结合，其色彩是展馆视觉识别体系的一部分。",
                         technique: "Layered sculpture", chineseTechnique: "分层雕塑")
        }
    }
}

struct V15GalleryExhibitBrowser: View {
    let layout: V15GalleryLayout
    let snapshot: V15GallerySnapshot
    let chinese: Bool
    let select: (String?) -> Void
    let selected: String?
    @State private var filter: Filter = .all
    @State private var expanded: String?
    enum Filter: String, CaseIterable {
        case all, remaining, collected
    }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var exhibits: [V15GalleryExhibit] {
        layout.exhibits.filter { item in
            let owned = snapshot.collected.contains(item.id)
            switch filter {
            case .all: return true
            case .remaining: return !owned
            case .collected: return owned
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("Exhibit catalogue", "展品图鉴")).font(.headline)
            Picker(tr("Filter", "筛选"), selection: $filter) {
                Text(tr("All", "全部")).tag(Filter.all)
                Text(tr("Remaining", "未收藏")).tag(Filter.remaining)
                Text(tr("Collected", "已收藏")).tag(Filter.collected)
            }
            .pickerStyle(.segmented)
            if exhibits.isEmpty {
                Text(tr("No matching exhibits", "没有符合条件的展品"))
                    .font(.caption).foregroundColor(.secondary)
            }
            ForEach(exhibits) { item in
                row(item)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("nyc.v15.gallery.catalogue")
    }

    private func row(_ item: V15GalleryExhibit) -> some View {
        let owned = snapshot.collected.contains(item.id)
        let text = V15GalleryExhibitText.entry(item)
        let color = V15GalleryCopy.color(item.palette)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded = expanded == item.id ? nil : item.id
            } label: {
                HStack(spacing: 9) {
                    V15GalleryExhibitIcon(shape: item.shape, color: color)
                        .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(chinese ? text.chineseTitle : text.title).font(.subheadline.bold())
                        Text(chinese ? text.chineseTechnique : text.technique)
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer()
                    if owned { Image(systemName: "checkmark.seal.fill").foregroundColor(.mint) }
                    Image(systemName: expanded == item.id ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("nyc.v15.gallery.catalogue." + item.id)
            if expanded == item.id {
                Text(chinese ? text.chineseText : text.text)
                    .font(.caption).foregroundColor(.secondary)
                HStack {
                    Text("+\(item.points) " + tr("collection score", "收藏分"))
                        .font(.caption.monospacedDigit())
                    Spacer()
                    if !owned {
                        Button(selected == item.id ? tr("Clear guide", "清除指引") : tr("Set guide", "设置指引")) {
                            select(selected == item.id ? nil : item.id)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("nyc.v15.gallery.guide." + item.id)
                    }
                }
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct V15GalleryExhibitIcon: View {
    let shape: V15GalleryShape
    let color: Color
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.15))
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .light))
                .foregroundColor(color)
        }
        .accessibilityHidden(true)
    }
    private var symbol: String {
        switch shape {
        case .crystal: return "diamond"
        case .ring: return "circle.circle"
        case .sculpture: return "square.stack.3d.up"
        case .mosaic: return "square.grid.3x3.fill"
        case .lantern: return "lightbulb"
        }
    }
}
