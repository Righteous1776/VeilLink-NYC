import SwiftUI

struct V15PlayPanel: View {
    @ObservedObject var model: V15PlayModel
    let chinese: Bool
    let controller: Bool
    let padPulse: V15TourPadPulse
    @Binding var showRailDistrict: Bool
    let close: () -> Void
    let canPreviewWalk: Bool
    let showWalk: () -> Void
    let navigate: (V15PlayLandmark) -> Void
    @State private var tourFilter: V15TourFilter = .all
    @State private var tourOrder: V15TourOrder = .catalog
    @State private var search = ""
    @State private var expandedTour: String?
    @State private var historyExpanded=false
    @State private var walletOpen=false
    private let walletCatalog=try? V15RetailCatalog.standard()
    @State private var showCancel = false
    @State private var showRecovery=false
    @State private var padRecoveryArmed=false
    @State private var pendingRestart:V15PlayRestartProposal?
    @State private var aerospaceLab = false
    // Retain the prior scene solely as an explicit developer diagnostic.
    // Normal gameplay must use world-owned parked vehicle instances.
    private var aerospaceDiagnostic: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--nyc-v15-aerospace-diagnostic")
        #else
        false
        #endif
    }
    @State private var focus = V15TourPadFocus()
    @State private var padCancelArmed = false

    private var accent: Color { .yellow }
    private func tr(_ english: String, _ zh: String) -> String {
        chinese ? zh : english
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let snapshot = model.snapshot, let catalog = model.catalog {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            explore(snapshot, catalog: catalog)
                        }
                        .padding(16)
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: focus.id) { id in
                        if controller, let id { reader.scrollTo(id, anchor: .center) }
                    }
                }
            } else if let proposal=model.recoveryProposal {
                recoveryPanel(proposal)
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
            if controller { padHelp }
            footer
        }
        .background(Color(white: 0.09).ignoresSafeArea())
        .foregroundColor(.white)
        .accessibilityIdentifier("nyc.v15.play.panel")
        .onChange(of: padPulse) { pulse in
            guard controller, !showRailDistrict,!walletOpen, let key = pulse.key else { return }
            handlePad(key)
        }
        .onChange(of: controller) { active in
            padCancelArmed = false
            padRecoveryArmed=false
            pendingRestart=nil
            if active { reconcileFocus() }
        }
        .onChange(of: tourFilter) { _ in reconcileFocus() }
        .onChange(of: tourOrder) { _ in reconcileFocus() }
        .onChange(of: search) { _ in reconcileFocus() }
        .onChange(of: model.snapshot) { _ in
            pendingRestart=nil
            padCancelArmed = false
            reconcileFocus()
        }
        .onAppear { reconcileFocus() }
        .overlay{
            if walletOpen,let profile=model.snapshot?.profile,let catalog=walletCatalog{
                V15RetailJournalPanel(account:profile.retail ?? .fresh(catalog:catalog),balance:profile.balance,
                    catalog:catalog,chinese:chinese,controller:controller,pulse:padPulse,close:{walletOpen=false})
            }
        }
        .fullScreenCover(isPresented:$showRailDistrict){
            if aerospaceLab && aerospaceDiagnostic { V15AerospacePanel(chinese:chinese) }
            else { V15RailPanel(chinese:chinese) }
        }
        .confirmationDialog(tr("Recover city progress?","恢复城市探索存档？"),isPresented:$showRecovery,titleVisibility:.visible){
            Button(tr("Back up and cancel old route","备份并取消旧路线"),role:.destructive){model.confirmRecovery()}
            Button(tr("Keep original save","保留原存档"),role:.cancel){}
        } message:{
            Text(tr("Only the incompatible active route will be cancelled. All completed tours, credits, HP and shop records are retained. The original file is backed up first.","只取消不兼容的当前路线，保留已完成探索、积分、HP 和商店记录；先备份原文件。"))
        }
        .confirmationDialog(tr("Cancel current exploration?", "取消当前探索？"),
                            isPresented: $showCancel, titleVisibility: .visible) {
            Button(tr("Cancel exploration", "取消探索"), role: .destructive) {
                model.cancelTour()
            }
            Button(tr("Keep exploring", "继续探索"), role: .cancel) {}
        }
    }

    private func recoveryPanel(_ proposal:V15PlayRecoveryProposal)->some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                Label(tr("Old route unavailable","旧路线已不兼容"),systemImage:"map.circle")
                    .font(.headline).foregroundColor(.orange)
                Text(tr("Your original save is protected. The current map cannot verify the old active route. You can keep it unchanged or back it up and cancel only that route.",
                        "原存档已受保护。当前地图无法验证旧路线。可以保留原文件，或先备份再仅取消该路线。"))
                    .font(.subheadline)
                HStack{
                    V15PlayMetric(title:tr("Credits","积分"),value:String(proposal.balance))
                    V15PlayMetric(title:tr("Completed","已完成"),value:String(proposal.completedTours))
                    V15PlayMetric(title:tr("HP","游戏 HP"),value:String(proposal.hp))
                }
                Text(tr("Old route visited stops: ","旧路线已到访站点：")+String(proposal.visitedStops))
                    .font(.caption).foregroundColor(.secondary)
                Text(tr("The wallet, health, site count and retail ledger will not be reset.","钱包、游戏状态、到访计数与商店账本不会被重置。"))
                    .font(.caption).foregroundColor(.secondary)
                Button{showRecovery=true}label:{
                    Label(tr("Review recovery","查看恢复方案"),systemImage:"archivebox")
                        .frame(maxWidth:.infinity)
                }.buttonStyle(.borderedProminent).tint(accent)
                    .accessibilityIdentifier("nyc.v15.play.recovery")
                Button(action:close){Text(tr("Keep original file","保留原文件"))}
                    .buttonStyle(.bordered)
            }.padding(16).frame(maxWidth:760).frame(maxWidth:.infinity)
        }
    }

    private func browsedRows() -> [V15PlayTour] {
        guard let catalog = model.catalog, let snapshot = model.snapshot else { return [] }
        return V15TourBrowse(filter: tourFilter, order: tourOrder, search: search)
            .results(in: catalog, completed: Set(snapshot.profile.activity.completed))
    }

    private func reconcileFocus() {
        focus.reconcile(browsedRows())
    }

    private func cycle<T: Equatable>(_ values: [T], _ value: T, delta: Int) -> T {
        guard !values.isEmpty, let index = values.firstIndex(of: value) else { return value }
        return values[(index + delta + values.count) % values.count]
    }

    private func handlePad(_ key: V15TourPadKey) {
        if model.recoveryProposal != nil {
            guard !showRecovery else{return}
            if key == .back {
                if padRecoveryArmed{padRecoveryArmed=false}else{close()}
            }else if key == .confirm {
                if padRecoveryArmed{padRecoveryArmed=false;model.confirmRecovery()}
                else{padRecoveryArmed=true}
            }else{padRecoveryArmed=false}
            return
        }
        if let proposal=model.snapshot?.restartProposal{
            if key == .back{
                if pendingRestart != nil{pendingRestart=nil}else{close()}
            }else if key == .confirm{
                confirmRestart(proposal)
            }else{pendingRestart=nil}
            return
        }
        if key == .back {
            if padCancelArmed { padCancelArmed = false }
            else { close() }
            return
        }
        if key == .aerospace && !aerospaceDiagnostic {
            if model.snapshot != nil{walletOpen=true}
            return
        }
        if key == .rail || key == .aerospace {
            padCancelArmed = false
            aerospaceLab = key == .aerospace
            showRailDistrict = true
            return
        }
        guard let snapshot = model.snapshot else { return }
        if padCancelArmed,key == .walk,!snapshot.isSuspended {
            padCancelArmed=false
            model.setTourSuspended(true)
            return
        }
        if key != .details { padCancelArmed = false }
        let rows = browsedRows()
        focus.reconcile(rows)
        switch key {
        case .up: focus.move(-1, rows: rows)
        case .down: focus.move(1, rows: rows)
        case .left: tourFilter = cycle(V15TourFilter.allCases, tourFilter, delta: -1)
        case .right: tourFilter = cycle(V15TourFilter.allCases, tourFilter, delta: 1)
        case .lb: tourOrder = cycle(V15TourOrder.allCases, tourOrder, delta: -1)
        case .rb: tourOrder = cycle(V15TourOrder.allCases, tourOrder, delta: 1)
        case .confirm:
            if snapshot.isSuspended {model.setTourSuspended(false)}
            else if let next = snapshot.nextLandmark { navigate(next) }
            else if let tour = focus.selected(rows),
                    snapshot.profile.currentTour == nil,
                    !snapshot.profile.activity.wellbeing.requiresRestart {
                if snapshot.profile.activity.completed.contains(tour.id){model.beginReplay(tour.id)}
                else{model.beginTour(tour.id)}
            }
        case .details:
            if snapshot.profile.currentTour != nil {
                if padCancelArmed {
                    padCancelArmed = false
                    model.cancelTour()
                } else { padCancelArmed = true }
            } else if let tour = focus.selected(rows) {
                expandedTour = expandedTour == tour.id ? nil : tour.id
            }
        case .walk:
            if !snapshot.isSuspended && snapshot.nextLandmark != nil && canPreviewWalk { showWalk() }
        case .back, .rail, .aerospace: break
        }
    }

    private var padHelp: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("↑ ↓ Select · ← → Filter · LB/RB Sort · Options Wallet", "↑ ↓ 选择 · ← → 筛选 · LB/RB 排序 · Options 账本"))
            if model.recoveryProposal != nil {
                Text(padRecoveryArmed ? tr("Press A again to back up and cancel only the old route; B to keep the file.","再按 A 备份并仅取消旧路线；B 保留原文件。") : tr("A Review recovery · B Back","A 确认恢复方案 · B 返回"))
                    .foregroundColor(.orange)
            }else if model.snapshot?.requiresRestart==true{
                Text(pendingRestart==nil ? tr("A Review activity restart · B Back","A 查看重启方案 · B 返回") : tr("A Confirm restart · B Keep current state","A 确认重启 · B 保留当前状态"))
                    .foregroundColor(.orange)
            }else if padCancelArmed {
                Text(model.snapshot?.isSuspended==true ? tr("Press X again to cancel; B to keep it.","再按 X 取消；B 保留路线。") : tr("Y Pause · X Cancel · B Keep exploring","Y 暂停 · X 取消 · B 继续探索"))
                    .foregroundColor(.orange)
            } else if model.snapshot?.isSuspended==true {
                Text(tr("A Resume · X Cancel · B Back","A 恢复探索 · X 取消 · B 返回"))
            } else if model.snapshot?.nextLandmark != nil {
                Text(tr("A Road waypoint · Y Walk · X Tour options · B Back", "A 车行路点 · Y 步行 · X 探索选项 · B 返回"))
            } else {
                Text(tr("A Start/Revisit · X Details · B Back", "A 开始/复游 · X 详情 · B 返回"))
            }
        }
        .font(.caption2.bold())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.06))
        .accessibilityIdentifier("nyc.v15.play.padHelp")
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
            if model.snapshot != nil{
                Button{walletOpen=true}label:{Image(systemName:"wallet.pass").padding(8)}
                    .buttonStyle(.bordered).accessibilityLabel(tr("City wallet","城市账本"))
                    .accessibilityIdentifier("nyc.v15.play.wallet")
            }
            if aerospaceDiagnostic {
                Button{aerospaceLab=true;showRailDistrict=true}label:{
                    Image(systemName:"airplane").padding(8)
                }.buttonStyle(.bordered).accessibilityLabel(tr("Aerospace diagnostic","航空航天诊断"))
                    .accessibilityIdentifier("nyc.v15.aerospace.open")
            }
            Button{aerospaceLab=false;showRailDistrict=true}label:{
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
        V15PlayHealthBar(hp:profile.activity.wellbeing.hp,chinese:chinese)
        if let proposal=snapshot.restartProposal{
            restartPanel(proposal)
        }else if let tour = snapshot.tour, let next = snapshot.nextLandmark {
            VStack(alignment: .leading, spacing: 10) {
                HStack{
                    Text(tour.title).font(.headline)
                    Spacer()
                    if snapshot.isReplay{Label(tr("Revisit","复游"),systemImage:"arrow.clockwise").font(.caption.bold()).foregroundColor(accent)}
                    if snapshot.isSuspended{
                        Label(tr("Paused","已暂停"),systemImage:"pause.circle.fill").font(.caption.bold()).foregroundColor(.orange)
                    }
                }
                if snapshot.isReplay{Text(tr("No additional credits for repeat visits.","复游不会重复发放积分。")).font(.caption).foregroundColor(.secondary)}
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
                Text(snapshot.isSuspended ? tr("Progress is saved. Resume when you want to continue; walking past stops while paused does not advance the tour.","进度已保存。随时可以恢复探索；暂停期间经过地标不会推进任务。") : tr("Walk to the marked landmark and stop nearby. This is an outdoor discovery zone, not a building entrance.",
                        "步行前往标记地标并在附近停下。这里是室外探索区域，并非建筑入口。"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                if !snapshot.isSuspended {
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
                }
                }
                HStack{
                    Button{model.setTourSuspended(!snapshot.isSuspended)}label:{
                        Label(snapshot.isSuspended ? tr("Resume","恢复探索"):tr("Pause","暂停探索"),systemImage:snapshot.isSuspended ? "play.fill":"pause.fill")
                    }.buttonStyle(.borderedProminent).tint(accent)
                    .accessibilityIdentifier("nyc.v15.play.suspend")
                    Button(tr("Cancel", "取消")) { showCancel = true }.buttonStyle(.bordered)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        }
        completionHistory(profile)
        let rows = V15TourBrowse(filter: tourFilter, order: tourOrder, search: search)
            .results(in: catalog, completed: Set(profile.activity.completed))
        browseControls(count: rows.count, total: catalog.tours.count)
        ForEach(rows) { tour in
            VStack(alignment: .leading, spacing: 4) {
                tourRow(tour, profile: profile)
                if expandedTour == tour.id {
                    itinerary(tour)
                }
            }
            .id(tour.id)
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(controller && focus.id == tour.id ? accent : Color.clear, lineWidth: 2))
        }
        if rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(catalog.tours.isEmpty
                     ? tr("No loaded atlas landmarks available.", "暂无已载入地图地标。")
                     : tr("No matching activities.", "没有匹配的活动。"))
                    .foregroundColor(.secondary)
                if !catalog.tours.isEmpty {
                    Button(tr("Clear filters", "清除筛选")) {
                        tourFilter = .all
                        search = ""
                        tourOrder = .catalog
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func confirmRestart(_ proposal:V15PlayRestartProposal){
        if pendingRestart==proposal{
            pendingRestart=nil
            model.restartActivity(proposal)
        }else{pendingRestart=proposal}
    }

    private func restartPanel(_ proposal:V15PlayRestartProposal)->some View{
        VStack(alignment:.leading,spacing:10){
            Label(tr("Activity restart required","需要重启当前活动"),systemImage:"arrow.clockwise.circle")
                .font(.headline).foregroundColor(.orange)
            Text(tr("Game HP is empty. Restart only the current activity to continue; the city, completed history and wallet are not reset.",
                    "游戏 HP 已耗尽。仅重启当前活动即可继续；城市、已完成历史和钱包不会重置。"))
                .font(.caption)
            HStack{
                V15PlayMetric(title:tr("Credits kept","保留积分"),value:String(proposal.balance))
                V15PlayMetric(title:tr("Completed kept","保留完成数"),value:String(proposal.completedTours))
            }
            if proposal.currentTourID != nil{
                Text(tr("Current unfinished route will end; visited stops recorded before restart remain in the lifetime statistics.",
                        "当前未完成路线将结束；已计入的到访统计仍然保留。"))
                    .font(.caption).foregroundColor(.secondary)
            }
            if pendingRestart==proposal{
                Text(tr("Confirm the activity restart?","确认重启活动？")).font(.subheadline.bold())
            }
            HStack{
                Button{confirmRestart(proposal)}label:{
                    Label(pendingRestart==proposal ? tr("Confirm restart","确认重启"):tr("Review restart","查看重启方案"),systemImage:"arrow.clockwise")
                }.buttonStyle(.borderedProminent).tint(accent)
                    .accessibilityIdentifier("nyc.v15.play.restart")
                if pendingRestart != nil{
                    Button(tr("Keep state","保留状态")){pendingRestart=nil}
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("nyc.v15.play.restart.cancel")
                }
            }
        }.padding(12).background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
    }

    private func completionHistory(_ profile:V15PlayProfile)->some View{
        VStack(alignment:.leading,spacing:9){
            Button{historyExpanded.toggle()}label:{
                HStack{
                    Image(systemName:"clock.arrow.circlepath").foregroundColor(accent)
                    Text(tr("Exploration history","探索历史")).font(.subheadline.bold())
                    Spacer()
                    Text(String(profile.completedTours)).font(.caption.monospacedDigit()).foregroundColor(.secondary)
                    Image(systemName:historyExpanded ? "chevron.up":"chevron.down").font(.caption)
                }
            }.buttonStyle(.plain).accessibilityIdentifier("nyc.v15.play.history")
            if historyExpanded{
                HStack{
                    V15PlayMetric(title:tr("Detailed records","详细记录"),value:String(profile.recordedTours.count))
                    V15PlayMetric(title:tr("Recorded credits","记录积分"),value:String(profile.recordedTourCredits))
                }
                if profile.recordedTours.isEmpty{
                    Text(tr("Newly completed tours will appear here.","新完成的探索将显示在这里。")).font(.caption).foregroundColor(.secondary)
                }
                ForEach(profile.recordedTours){row in
                    historyRow(row)
                }
                if profile.unrecordedCompletedCount>0{
                    Text(String(profile.unrecordedCompletedCount)+" "+tr("older completions have no retained detail. Completion status is preserved.","项较早探索未保留明细，完成状态仍然保留。"))
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
        }.padding(12).background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
    }

    private func historyRow(_ row:V15TourCompletion)->some View{
        let stops=String(row.stopCount)+" "+tr("stops","站")
        let revision=tr("Save revision","存档版本")+" "+String(row.revision)
        let metadata=stops+" · "+revision
        return HStack(alignment:.top,spacing:10){
            Image(systemName:"checkmark.circle.fill").foregroundColor(.green)
            VStack(alignment:.leading,spacing:3){
                Text(row.title).font(.subheadline).lineLimit(2)
                Text(metadata).font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            Text("+\(row.awarded)").font(.caption.monospacedDigit().bold()).foregroundColor(accent)
        }.accessibilityElement(children:.combine)
    }

    private func filterTitle(_ filter: V15TourFilter) -> String {
        switch filter {
        case .all: return tr("All", "全部")
        case .available: return tr("Available", "未完成")
        case .completed: return tr("Completed", "已完成")
        case .multiStop: return tr("Multi-stop", "多站")
        }
    }

    private func orderTitle(_ order: V15TourOrder) -> String {
        switch order {
        case .catalog: return tr("Catalog", "默认")
        case .shortest: return tr("Shortest estimate", "估算距离最短")
        case .mostStops: return tr("Most stops", "地点最多")
        case .reward: return tr("Reward", "积分最多")
        }
    }

    private func browseControls(count: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(tr("Search places or tours", "搜索地标或路线"), text: $search)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("nyc.v15.play.search")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .accessibilityLabel(tr("Clear search", "清空搜索"))
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            Picker(tr("Activities", "活动筛选"), selection: $tourFilter) {
                ForEach(V15TourFilter.allCases, id: \.self) { filter in
                    Text(filterTitle(filter)).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("nyc.v15.play.filter")
            HStack {
                Text("\(count)/\(total) " + tr("activities", "项活动"))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                Spacer()
                Menu {
                    ForEach(V15TourOrder.allCases, id: \.self) { order in
                        Button {
                            tourOrder = order
                        } label: {
                            if tourOrder == order {
                                Label(orderTitle(order), systemImage: "checkmark")
                            } else {
                                Text(orderTitle(order))
                            }
                        }
                    }
                } label: {
                    Label(orderTitle(tourOrder), systemImage: "arrow.up.arrow.down")
                        .font(.caption.bold())
                }
                .accessibilityIdentifier("nyc.v15.play.sort")
            }
        }
    }

    private func itinerary(_ tour: V15PlayTour) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(tour.landmarks.enumerated()), id: \.element.sourceID) { index, landmark in
                HStack {
                    Text("\(index + 1)")
                        .font(.caption.monospacedDigit().bold())
                        .foregroundColor(accent)
                    Text(landmark.title).font(.caption)
                    Spacer()
                    if index > 0 {
                        let distance = tour.landmarks[index - 1].distance(to: landmark)
                        Text("~\(Int(distance.rounded())) m")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
            }
            Text(tr("Straight-line distances between stops; excludes travel to the first stop. Check the walking preview after starting.",
                    "地点间直线距离，不包含前往首站的距离。开始后可核算步行路线。"))
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("nyc.v15.play.itinerary." + tour.id)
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
            Button {
                expandedTour = expandedTour == tour.id ? nil : tour.id
            } label: {
                Image(systemName: expandedTour == tour.id ? "chevron.up" : "chevron.down")
                    .frame(minWidth: 36, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Tour details", "路线详情"))
            .accessibilityIdentifier("nyc.v15.play.details." + tour.id)
            Text(completed ? tr("No reward","无奖励"):"+\(tour.reward)").font(.caption.monospacedDigit()).foregroundColor(accent)
            Button(completed ? tr("Revisit", "复游") : tr("Start", "开始")) {
                if completed{model.beginReplay(tour.id)}else{model.beginTour(tour.id)}
            }
            .buttonStyle(.bordered)
            .disabled(profile.currentTour != nil || profile.activity.wellbeing.requiresRestart)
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
            V15PlayHealthBar(hp:snapshot.profile.activity.wellbeing.hp,chinese:chinese,compact:true)
            if let next = snapshot.nextLandmark {
                Text(next.title).font(.caption2.bold()).lineLimit(1)
                Text((snapshot.isSuspended ? (chinese ? "探索暂停":"Tour paused"):(chinese ? "步行探索" : "Walk to discover")) + " · \(snapshot.currentStep)/\(snapshot.tour?.landmarks.count ?? 1)")
                    .font(.system(size: 9)).foregroundColor(.secondary)
            }
        }
        .padding(6)
        .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityIdentifier("nyc.v15.play.readout")
        .allowsHitTesting(false)
    }
}


/// Compact passive feedback; a timeline owns only the visual fade.
struct V15PlayFeedbackHUD:View{
    let feedback:V15PlayFeedback
    let now:Double
    let chinese:Bool
    private var isStatusChange:Bool{
        if case .gameStatusChanged=feedback.event{return true}
        return false
    }
    var body:some View{
        HStack(spacing:7){
            Image(systemName:isStatusChange ? "exclamationmark.circle.fill":"checkmark.circle.fill")
                .foregroundColor(isStatusChange ? .yellow:.mint)
            Text(V15PlayCopy.event(feedback.event,chinese:chinese))
                .font(.caption2.bold()).lineLimit(2)
        }
        .padding(.horizontal,10).padding(.vertical,6)
        .foregroundColor(.white)
        .background(.black.opacity(0.72),in:Capsule())
        .opacity(feedback.opacity(now:now))
        .allowsHitTesting(false)
        .accessibilityElement(children:.combine)
        .accessibilityIdentifier("nyc.v15.play.feedback")
    }
}


/// Normalized game status only, separate from device power or stamina.
struct V15PlayHealthBar:View{
    let hp:Int
    let chinese:Bool
    var compact=false
    private var value:Int{max(0,min(100,hp))}
    private var tint:Color{value==0 ? .orange:value<=25 ? .yellow:.mint}
    var body:some View{
        VStack(alignment:.leading,spacing:4){
            HStack(spacing:5){
                Image(systemName:"heart.fill").foregroundColor(tint)
                Text("HP \(value)/100").monospacedDigit()
                if !compact{Spacer()}
                if value==0{Text(chinese ? "待重启":"Restart").foregroundColor(.orange)}
            }.font(compact ? .caption2:.caption.bold())
            ProgressView(value:Double(value),total:100).tint(tint)
                .frame(maxWidth:compact ? 88:.infinity)
        }.accessibilityElement(children:.combine)
            .accessibilityIdentifier("nyc.v15.play.hp")
            .accessibilityLabel(chinese ? "游戏 HP":"Game HP")
            .accessibilityValue("\(value)/100")
    }
}
