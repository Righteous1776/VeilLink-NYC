import SwiftUI

private func shuttleName(_ number: Int, language: V14Language) -> String {
    let code = String(format: "%02d", number)
    return language == .simplifiedChinese ? "游戏巴士 \(code) 线" : "Shuttle \(code)"
}

struct V15TransitMenu: View {
    let guide: V15TransitGuide?
    let pose: V10MapPose
    let language: V14Language
    let selectedID: Int?
    let select: (V15TransitGuide.Service, Bool) -> Void
    let clear: () -> Void

    private var chinese: Bool { language == .simplifiedChinese }

    var body: some View {
        Menu {
            if let guide, !guide.services.isEmpty {
                if let nearest = guide.nearest(to: SIMD2(pose.x, pose.z)),
                   let service = guide.services.first(where: { $0.id == nearest.serviceID }) {
                    Button {
                        select(service, nearest.reversed)
                    } label: {
                        let meters = Int(nearest.meters.rounded())
                        Label(chinese ? "最近停靠站 · 直线 \(meters) 米" : "Nearest stop · \(meters) m direct",
                              systemImage: "location")
                    }
                    Divider()
                }
                ForEach(guide.services.indices, id: \.self) { index in
                    let service = guide.services[index]
                    Button {
                        select(service, false)
                    } label: {
                        Label(shuttleName(index + 1, language: language),
                              systemImage: selectedID == service.id ? "checkmark" : "bus")
                    }
                }
                if selectedID != nil {
                    Divider()
                    Button(chinese ? "隐藏线路" : "Hide route", action: clear)
                }
            } else {
                Text(chinese ? "离线线路暂无数据" : "Offline lines unavailable")
            }
        } label: {
            Image(systemName: "bus.fill")
                .foregroundColor(selectedID == nil ? .white : .cyan)
        }
        .accessibilityLabel(chinese ? "游戏公交线路" : "Game shuttle lines")
        .accessibilityIdentifier("nyc.map.shuttles")
    }
}

struct V15TransitCard: View {
    let number: Int
    let direction: V15TransitGuide.Direction
    let language: V14Language
    let streetName: (SIMD2<Double>) -> String
    let select: (V15TransitGuide.Station) -> Void
    let reverse: () -> Void
    let close: () -> Void

    private var chinese: Bool { language == .simplifiedChinese }

    var body: some View {
        V14ConsolePanel {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Label(shuttleName(number, language: language), systemImage: "bus.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(.cyan)
                        .accessibilityIdentifier("nyc.map.shuttle.title")
                    Spacer(minLength: 4)
                    Button(action: reverse) { Image(systemName: "arrow.left.arrow.right") }
                        .buttonStyle(V10HUDButtonStyle())
                        .accessibilityLabel(chinese ? "切换行驶方向" : "Reverse direction")
                        .accessibilityIdentifier("nyc.map.shuttle.reverse")
                    Button(action: close) { Image(systemName: "xmark") }
                        .buttonStyle(V10HUDButtonStyle())
                        .accessibilityLabel(chinese ? "收起线路" : "Hide route")
                }
                stopRow(direction.origin, letter: "A", title: chinese ? "起站" : "Departure")
                stopRow(direction.destination, letter: "B", title: chinese ? "终站" : "Arrival")
            }
            .frame(width: 220)
        }
    }

    private func stopRow(_ station: V15TransitGuide.Station, letter: String, title: String) -> some View {
        Button {
            select(station)
        } label: {
            HStack(spacing: 8) {
                Text(letter)
                    .font(.caption.bold())
                    .foregroundColor(.black)
                    .frame(width: 20, height: 20)
                    .background(.cyan, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption2).foregroundColor(V14ConsoleTheme.muted)
                    Text(streetName(station.position)).font(.caption.bold()).lineLimit(1)
                }
                Spacer()
                Image(systemName: "location.fill").font(.caption).foregroundColor(.cyan)
            }
            .padding(.horizontal, 7)
            .frame(minHeight: 44)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityHint(chinese ? "设为导航目的地" : "Set as navigation destination")
        .accessibilityIdentifier("nyc.map.shuttle.stop." + letter)
    }
}
