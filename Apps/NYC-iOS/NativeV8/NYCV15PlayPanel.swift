import SwiftUI

enum V15PlayTab: String, CaseIterable {
    case explore, patterns, exchange, collection, cosmos
    var symbol: String {
        switch self {
        case .explore: return "map"
        case .patterns: return "square.grid.2x2"
        case .exchange: return "bag"
        case .collection: return "rectangle.stack"
        case .cosmos: return "sparkles"
        }
    }
    func title(chinese: Bool) -> String {
        switch self {
        case .explore: return chinese ? "探索" : "Explore"
        case .patterns: return chinese ? "图案" : "Patterns"
        case .exchange: return chinese ? "兑换" : "Exchange"
        case .collection: return chinese ? "收藏" : "Collection"
        case .cosmos: return chinese ? "星空" : "Cosmos"
        }
    }
}

struct V15PlayPanel: View {
    @ObservedObject var model: V15PlayModel
    let chinese: Bool
    let close: () -> Void
    let navigate: (V15PlayLandmark) -> Void
    @State private var tab: V15PlayTab = .explore
    @State private var multiStopOnly = false
    @State private var itemKind: V15PlayItemKind?
    @State private var showCancel = false
    @State private var showRailDistrict = false

    private var accent: Color {
        guard let id = model.snapshot?.profile.equippedTheme,
              let item = model.catalog?.item(id) else { return .yellow }
        return V15PlayCopy.color(item.colorCode)
    }
    private func tr(_ english: String, _ zh: String) -> String {
        chinese ? zh : english
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let snapshot = model.snapshot, let catalog = model.catalog {
                tabs
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch tab {
                        case .explore: explore(snapshot, catalog: catalog)
                        case .patterns: patterns(snapshot)
                        case .exchange: exchange(snapshot, catalog: catalog)
                        case .collection: collection(snapshot, catalog: catalog)
                        case .cosmos: V15CosmosPanel(chinese: chinese)
                        }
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
                Text(tr("Offline · virtual credits only", "完全离线 · 仅游戏积分"))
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

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(V15PlayTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                    model.clearNotice()
                } label: {
                    Label(item.title(chinese: chinese), systemImage: item.symbol)
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(tab == item ? accent.opacity(0.20) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .foregroundColor(tab == item ? accent : .white)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
                .accessibilityIdentifier("nyc.v15.play.tab." + item.rawValue)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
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
                Text(next.title).font(.subheadline.bold())
                Text(tr("Walk to the marked landmark and stop nearby. This is an outdoor discovery zone, not a building entrance.",
                        "步行前往标记地标并在附近停下。这里是室外探索区域，并非建筑入口。"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    Button {
                        navigate(next)
                    } label: {
                        Label(tr("Navigate", "导航"), systemImage: "location.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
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

    @ViewBuilder private func patterns(_ snapshot: V15PlaySnapshot) -> some View {
        if let puzzle = snapshot.profile.puzzle, let level = puzzle.level {
            V15PatternCard(puzzle: puzzle, level: level, chinese: chinese,
                           accent: accent, begin: model.beginAnswer,
                           answer: model.answer, review: model.review,
                           close: model.closePattern)
        } else {
            Text(tr("Recreate the displayed pattern. No timer or real-money purchases.",
                    "复现显示的图案。不限时，不涉及真实金钱。"))
                .font(.caption)
                .foregroundColor(.secondary)
            ForEach(V15PatternLevel.levels) { level in
                let record = snapshot.profile.patterns.first { $0.id == level.id }
                HStack {
                    Image(systemName: record == nil ? "square.grid.2x2" : "checkmark.seal.fill")
                        .foregroundColor(record == nil ? accent : .green)
                    VStack(alignment: .leading) {
                        Text(tr(level.title, "图案 " + String(level.id.suffix(2)))).font(.subheadline.bold())
                        Text("\(level.length) " + tr("symbols", "个图形"))
                            .font(.caption).foregroundColor(.secondary)
                        if let record {
                            Text(tr("Best mistakes", "最佳错误数") + ": \(record.bestMistakes)")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    if record == nil { Text("+\(level.reward)").font(.caption).foregroundColor(accent) }
                    Button(record == nil ? tr("Play", "开始") : tr("Replay", "重玩")) {
                        model.startPattern(level.id)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!snapshot.profile.patternUnlocked(level))
                    .accessibilityIdentifier("nyc.v15.play.pattern." + level.id)
                }
                .padding(10)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder private func exchange(_ snapshot: V15PlaySnapshot,
                                       catalog: V15PlayCatalog) -> some View {
        Text(tr("Redeem earned game credits for original interface collectibles. No physical shops or payment.",
                "用游戏内获得的积分兑换原创界面收藏品；不涉及实体商店和付费。"))
            .font(.caption).foregroundColor(.secondary)
        Picker(tr("Category", "类别"), selection: $itemKind) {
            Text(tr("All", "全部")).tag(nil as V15PlayItemKind?)
            ForEach(V15PlayItemKind.allCases, id: \.self) { kind in
                Text(chinese ? kind.chinese : kind.title).tag(Optional(kind))
            }
        }
        .pickerStyle(.segmented)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], spacing: 10) {
            ForEach(catalog.items.filter { itemKind == nil || $0.kind == itemKind }) { item in
                itemCard(item, profile: snapshot.profile, exchange: true)
            }
        }
    }

    @ViewBuilder private func collection(_ snapshot: V15PlaySnapshot,
                                         catalog: V15PlayCatalog) -> some View {
        let profile = snapshot.profile
        HStack {
            V15PlayMetric(title: tr("Owned", "拥有"), value: "\(profile.items.count)/\(catalog.items.count)")
            V15PlayMetric(title: tr("Redeemed", "已兑换积分"), value: "\(profile.lifetimeSpent)")
            V15PlayMetric(title: tr("Patterns", "图案"), value: "\(profile.solvedPatterns)")
        }
        let owned = catalog.items.filter { profile.owns($0.id) }
        if owned.isEmpty {
            Text(tr("Your collection is empty.", "收藏夹暂无内容。"))
                .foregroundColor(.secondary)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 10)], spacing: 10) {
                ForEach(owned) { item in
                    itemCard(item, profile: profile, exchange: false)
                }
            }
        }
    }

    private func itemCard(_ item: V15PlayItem, profile: V15PlayProfile, exchange: Bool) -> some View {
        let owned = profile.owns(item.id)
        let equipped = profile.equippedTheme == item.id || profile.equippedBadge == item.id
        return VStack(alignment: .leading, spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(V15PlayCopy.color(item.colorCode).opacity(0.18))
                Image(systemName: item.symbol)
                    .font(.system(size: 36, weight: .light))
                    .foregroundColor(V15PlayCopy.color(item.colorCode))
            }
            .frame(height: 70)
            Text(chinese ? item.chinese : item.title).font(.subheadline.bold())
            Text(chinese ? item.kind.chinese : item.kind.title).font(.caption).foregroundColor(.secondary)
            if exchange && !owned {
                Text("\(item.cost) " + tr("credits", "积分")).font(.caption.monospacedDigit())
                if !profile.unlocked(item) {
                    Text(tr("Requires", "需要") + " \(item.minimumTours) " + tr("tours", "次探索") +
                         " · \(item.minimumPuzzles) " + tr("patterns", "个图案"))
                        .font(.caption2).foregroundColor(.secondary)
                }
                Button(tr("Redeem", "兑换")) { model.buy(item.id) }
                    .buttonStyle(.bordered)
                    .disabled(!profile.canBuy(item))
                    .accessibilityIdentifier("nyc.v15.play.buy." + item.id)
            } else if owned && item.kind != .postcard {
                Button(equipped ? tr("Remove", "取消展示") : tr("Display", "展示")) {
                    model.equip(item.id)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("nyc.v15.play.equip." + item.id)
            } else {
                Label(tr("Owned", "已拥有"), systemImage: "checkmark.circle")
                    .font(.caption).foregroundColor(.green)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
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

struct V15PatternCard: View {
    let puzzle: V15PatternSession
    let level: V15PatternLevel
    let chinese: Bool
    let accent: Color
    let begin: () -> Void
    let answer: (V15PatternSymbol) -> Void
    let review: () -> Void
    let close: () -> Void

    private func tr(_ english: String, _ zh: String) -> String { chinese ? zh : english }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr(level.title, "图案 " + String(level.id.suffix(2)))).font(.headline)
                Spacer()
                Button(tr("Close challenge", "关闭挑战"), action: close).buttonStyle(.bordered)
            }
            switch puzzle.phase {
            case .preview:
                Text(tr("Remember this sequence", "记住以下顺序")).font(.subheadline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 42))]) {
                    ForEach(Array(level.pattern.enumerated()), id: \.offset) { pair in
                        tile(pair.element).accessibilityLabel(chinese ? pair.element.chinese : pair.element.label)
                    }
                }
                Button(tr("Start answering", "开始作答"), action: begin)
                    .buttonStyle(.borderedProminent).tint(accent)
                    .accessibilityIdentifier("nyc.v15.play.pattern.begin")
            case .answering:
                ProgressView(value: puzzle.progress).tint(accent)
                Text("\(puzzle.answers.count)/\(level.length) · " +
                     tr("Mistakes", "错误") + " \(puzzle.mistakes)")
                    .font(.caption.monospacedDigit())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 50))]) {
                    ForEach(level.palette, id: \.self) { symbol in
                        Button { answer(symbol) } label: { tile(symbol) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(chinese ? symbol.chinese : symbol.label)
                            .accessibilityIdentifier("nyc.v15.play.answer.\(symbol.rawValue)")
                    }
                }
                Button(tr("Review pattern", "重新查看"), action: review).buttonStyle(.bordered)
            case .complete:
                Label(tr("Pattern completed", "图案已完成"), systemImage: "checkmark.seal.fill")
                    .font(.title3).foregroundColor(.green)
                Text(tr("First completion rewards are saved automatically.",
                        "首次完成的奖励已自动写入存档。"))
                    .font(.caption)
                Button(tr("Back to levels", "返回关卡"), action: close).buttonStyle(.borderedProminent).tint(accent)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func tile(_ symbol: V15PatternSymbol) -> some View {
        Image(systemName: symbol.icon)
            .font(.system(size: 25, weight: .medium))
            .foregroundColor(accent)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 48)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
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
                if let id = snapshot.profile.equippedBadge, let badge = catalog?.item(id) {
                    Image(systemName: badge.symbol).foregroundColor(V15PlayCopy.color(badge.colorCode))
                }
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
