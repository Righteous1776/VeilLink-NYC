import SwiftUI

struct V15PlayPanel: View {
    @ObservedObject var model: V15PlayModel
    let chinese: Bool
    let close: () -> Void
    let canPreviewWalk: Bool
    let showWalk: () -> Void
    let navigate: (V15PlayLandmark) -> Void
    @State private var multiStopOnly = false
    @State private var showCancel = false
    @State private var showRailDistrict = false

    private var accent: Color { .yellow }
    private func tr(_ english: String, _ zh: String) -> String {
        chinese ? zh : english
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let snapshot = model.snapshot, let catalog = model.catalog {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        explore(snapshot, catalog: catalog)
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "map").font(.largeTitle)
                    Text(tr("Offline activity catalog unavailable", "离线活动目录不可用"))
                    Text(tr("Wait for the city atlas to load. Protected saves are not overwritten.",
                            "城市地图加载完成后可进入。受保护存档不会被覆盖。"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding()
                .frame(maxHeight: .infinity)
            }
            footer
        }
        .background(Color(white: 0.09).ignoresSafeArea())
        .foregroundColor(.white)
        .accessibilityIdentifier("nyc.v15.play.panel")
        .fullScreenCover(isPresented:$showRailDistrict){V15RailPanel(chinese:chinese)}
        .confirmationDialog(tr("Cancel current exploration?", "取消当前探索？"),
                            isPresented: $showCancel, titleVisibility: .visible) {
            Button(tr("Cancel exploration", "取消探索"), role: .destructive) {
                model.cancelTour()
            }
            Button(tr("Keep exploring", "继续探索"), role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "location.north.circle.fill")
                .font(.title2)
                .foregroundColor(accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("NYC / CITY ACTIVITIES", "NYC / 城市活动"))
                    .font(.headline)
                Text(tr("Offline city exploration", "离线城市探索"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            if let profile = model.snapshot?.profile {
                Label("\(profile.balance)", systemImage: "star.circle")
                    .font(.headline.monospacedDigit())
                    .foregroundColor(accent)
                    .accessibilityIdentifier("nyc.v15.play.balance")
            }
            Button{showRailDistrict=true}label:{
                Label(tr("Rail lab","铁路试验区"),systemImage:"tram.fill")
                    .font(.caption.bold()).padding(8)
            }.buttonStyle(.bordered).accessibilityIdentifier("nyc.v15.rail.open")
            Button(action: close) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Close activities", "关闭活动"))
            .accessibilityIdentifier("nyc.v15.play.close")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var footer: some View {
        HStack {
            if let error = model.error {
                Label(V15PlayCopy.error(error, chinese: chinese),
                      systemImage: "exclamationmark.circle")
                    .foregroundColor(.orange)
                    .accessibilityIdentifier("nyc.v15.play.error")
            } else if let notice = model.notice {
                Text(V15PlayCopy.event(notice, chinese: chinese))
                    .foregroundColor(accent)
                    .accessibilityIdentifier("nyc.v15.play.notice")
            } else {
                Text(tr("City simulation paused in this panel.", "此面板内城市模拟暂停。"))
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04))
    }

    @ViewBuilder private func explore(_ snapshot: V15PlaySnapshot,
                                      catalog: V15PlayCatalog) -> some View {
        let profile = snapshot.profile
        HStack {
            V15PlayMetric(title: tr("Completed", "完成"), value: "\(profile.completedTours)")
            V15PlayMetric(title: tr("Sites reached", "到达地点"), value: "\(profile.visits)")
            V15PlayMetric(title: tr("Earned", "累计积分"), value: "\(profile.lifetimeEarned)")
        }
        if let tour = snapshot.tour, let next = snapshot.nextLandmark {
            VStack(alignment: .leading, spacing: 10) {
                Text(tour.title).font(.headline)
                Text(tr("Stop", "地点") + " \(snapshot.currentStep)/\(tour.landmarks.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(accent)
                ProgressView(value: Double(snapshot.currentStep - 1),
                             total: Double(tour.landmarks.count))
                    .tint(accent)
                ForEach(snapshot.stops) { stop in
                    let status = stop.state == .visited ? tr("Visited", "已到访") :
                        stop.state == .current ? tr("Current stop", "当前站") : tr("Upcoming", "待到访")
                    HStack(spacing: 8) {
                        Image(systemName: stop.symbol)
                            .foregroundColor(stop.state == .current ? accent : .secondary)
                        Text("\(stop.number). \(stop.landmark.title)").lineLimit(1)
                        Spacer()
                        Text(status).font(.caption).foregroundColor(.secondary)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
                Text(tr("Walk to the marked landmark and stop nearby. This is an outdoor discovery zone, not a building entrance.",
                        "步行前往标记地标并在附近停下。这里是室外探索区域，并非建筑入口。"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    Button(action: showWalk) {
                        Label(tr("Preview walk", "预览步行路线"), systemImage: "figure.walk")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(!canPreviewWalk)
                    .accessibilityIdentifier("nyc.v15.play.walk")
                    Button(tr("Set road waypoint", "设置车行路点")) { navigate(next) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("nyc.v15.play.navigate")
                    Button(tr("Cancel", "取消")) { showCancel = true }
                        .buttonStyle(.bordered)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        }
        Toggle(tr("Multi-stop tours only", "仅多站探索"), isOn: $multiStopOnly)
            .font(.caption)
            .tint(accent)
        ForEach(catalog.tours.filter { !multiStopOnly || $0.landmarks.count > 1 }) { tour in
            tourRow(tour, profile: profile)
        }
        if catalog.tours.isEmpty {
            Text(tr("No verified atlas landmarks available.", "当前没有可用的已载入地图地标。"))
                .foregroundColor(.secondary)
        }
    }

    private func tourRow(_ tour: V15PlayTour, profile: V15PlayProfile) -> some View {
        let completed = profile.activity.completed.contains(tour.id)
        return HStack(spacing: 10) {
            Image(systemName: completed ? "checkmark.circle.fill" : "mappin.circle")
                .font(.title2)
                .foregroundColor(completed ? .green : accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(tour.title).font(.subheadline.bold()).lineLimit(2)
                Text("\(tour.landmarks.count) " + tr("sites", "地点") +
                     (tour.distance > 0 ? " · ~\(Int(tour.distance)) m" : ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text("+\(tour.reward)").font(.caption.monospacedDigit()).foregroundColor(accent)
            Button(completed ? tr("Done", "已完成") : tr("Start", "开始")) {
                model.beginTour(tour.id)
            }
            .buttonStyle(.bordered)
            .disabled(completed || profile.activity.active != nil || profile.activity.wellbeing.requiresRestart)
            .accessibilityIdentifier("nyc.v15.play.tour." + tour.id)
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

}

private struct V15PlayMetric: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.title3.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct V15PlayReadout: View {
    let snapshot: V15PlaySnapshot
    let catalog: V15PlayCatalog?
    let chinese: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "heart.fill").foregroundColor(.pink)
                Text("HP \(snapshot.profile.activity.wellbeing.hp)/100")
                    .font(.caption2.monospacedDigit())
            }
            if let next = snapshot.nextLandmark {
                Text(next.title).font(.caption2.bold()).lineLimit(1)
                Text((chinese ? "步行探索" : "Walk to discover") + " · \(snapshot.currentStep)/\(snapshot.tour?.landmarks.count ?? 1)")
                    .font(.system(size: 9)).foregroundColor(.secondary)
            }
        }
        .padding(6)
        .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityIdentifier("nyc.v15.play.readout")
        .allowsHitTesting(false)
    }
}
