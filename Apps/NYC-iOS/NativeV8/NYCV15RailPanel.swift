import SwiftUI
import UIKit
import GameController
import Combine

@MainActor final class V15RailPanelModel:ObservableObject {
    @Published private(set) var frame:V15RailGameFrame?
    @Published private(set) var error:String?
    @Published private(set) var connected=false
    @Published private(set) var saveStatus=false
    private(set) var district:V15RailDistrict?
    private(set) var renderer:V15RailScene?
    private var game:V15RailGame?
    private let store:V15RailGameStore
    private var lastTime:Double?
    private var lastSaveTick:UInt64=0
    private var touchGas=false
    private var touchBrake=false
    private var previousA=false
    private var previousY=false
    private var armed=false
    private var active=false
    private var protectedSave=false
    init() {
        let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        store=V15RailGameStore(url:root.appendingPathComponent("NYC-FictionalRail/session-v1.json"))
    }
    func open() {
        guard game==nil else { return }
        do {
            let value=try V15RailDistrict.original()
            let scene=V15RailScene(district:value)
            var next=try V15RailGame(district:value)
            do {
                if let save=try store.load() {
                    try next.restore(save,visibleSections:scene.readySections)
                    lastSaveTick=save.route.tick
                }
            } catch {
                protectedSave=true
                self.error="Saved district session protected"
            }
            district=value
            renderer=scene
            game=next
            publish()
        } catch {
            self.error="District unavailable"
        }
    }
    func setActive(_ value:Bool) {
        active=value
        lastTime=nil
        resetInputs()
        game?.setPaused(!value)
        if !value { persist() }
        publish()
    }
    func setPause(_ value:Bool) {
        lastTime=nil
        resetInputs()
        game?.setPaused(value)
        publish()
    }
    private func resetInputs() {
        touchGas=false
        touchBrake=false
        previousA=false
        previousY=false
        armed=false
        game?.release()
    }
    func setAutomatic(_ value:Bool) {
        resetInputs()
        game?.setAutomatic(value)
        publish()
    }
    func camera(_ mode:V15RailCameraMode) {
        game?.selectCamera(mode)
        publish()
    }
    func cycleCamera() {
        guard let old=frame?.camera,
              let index=V15RailCameraMode.allCases.firstIndex(of:old) else { return }
        let options=V15RailCameraMode.allCases
        camera(options[(index+1)%options.count])
    }
    func destination(_ index:Int) {
        game?.destination(index)
        publish()
    }
    func interact() {
        if game?.interact()==true {
            persist()
            publish()
        }
    }
    func touch(accelerator:Bool,held:Bool) {
        if accelerator { touchGas=held }
        else { touchBrake=held }
        if held { armed=false }
    }
    func tick(_ now:Double) {
        guard active,now.isFinite,let renderer,game != nil else { lastTime=nil;return }
        let elapsed=lastTime.map{max(0,min(0.10,now-$0))} ?? 0
        lastTime=now
        samplePad()
        game?.advance(elapsed,visibleSections:renderer.readySections)
        publish()
        if let tick=frame?.rail.tick,tick>=lastSaveTick,tick-lastSaveTick>=300 {
            persist()
        }
    }
    private func samplePad() {
        guard let pad=GCController.controllers().first?.extendedGamepad else {
            connected=false
            armed=false
            previousA=false
            previousY=false
            game?.setInput(throttle:touchGas ? 1:0,brake:touchBrake ? 1:0)
            return
        }
        connected=true
        let gas=Double(pad.rightTrigger.value)
        let brake=Double(pad.leftTrigger.value)
        let a=pad.buttonA.isPressed,y=pad.buttonY.isPressed
        if touchGas || touchBrake {
            armed=false
            game?.setInput(throttle:touchGas ? 1:0,brake:touchBrake ? 1:0)
            return
        }
        if !armed {
            if gas<0.05 && brake<0.05 && !a && !y { armed=true }
            game?.release()
            return
        }
        game?.setInput(throttle:gas,brake:brake)
        if a && !previousA { interact() }
        if y && !previousY { cycleCamera() }
        previousA=a
        previousY=y
    }
    func persist() {
        guard !protectedSave,let save=game?.save else { return }
        do {
            try store.write(save)
            lastSaveTick=save.route.tick
            saveStatus=true
        } catch {
            protectedSave=true
            self.error="District save protected"
        }
    }
    func restart() {
        guard let district else { return }
        do {
            try store.clear()
            protectedSave=false
            game=try V15RailGame(district:district)
            lastSaveTick=0
            error=nil
            saveStatus=false
            resetInputs()
            publish()
            persist()
        } catch {
            self.error="Unable to reset district session"
        }
    }
    private func publish() {
        let next=game?.frame
        if frame != next { frame=next }
    }
}
struct V15RailPanel:View {
    let chinese:Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model=V15RailPanelModel()
    @State private var reset=false
    @State private var showRoute=true
    private let timer=Timer.publish(every:1.0/30,on:.main,in:.common).autoconnect()
    private func tr(_ en:String,_ zh:String)->String { chinese ? zh:en }
    private var accent:Color { Color(red:0.24,green:0.82,blue:0.78) }
    var body:some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let renderer=model.renderer,let frame=model.frame,let district=model.district {
                    V15RailSceneView(renderer:renderer,frame:frame).ignoresSafeArea()
                    VStack(spacing:6) {
                        header(frame)
                        HStack(alignment:.top) {
                            if showRoute { routeCard(frame,district:district,width:geometry.size.width) }
                            Spacer(minLength:8)
                            metrics(frame,district:district)
                        }
                        Spacer(minLength:2)
                        bottom(frame,district:district,compact:geometry.size.width<680)
                    }
                    .padding(.horizontal,12)
                    .padding(.vertical,6)
                } else {
                    VStack(spacing:12) {
                        Image(systemName:"tram.fill").font(.largeTitle)
                        Text(tr("Rail district unavailable","铁路试验区不可用"))
                        if let error=model.error { Text(error).font(.caption) }
                        Button(tr("Close","关闭")) { dismiss() }
                            .buttonStyle(.bordered)
                    }
                    .foregroundColor(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.open();model.setActive(scenePhase == .active) }
        .onDisappear { model.setActive(false) }
        .onChange(of:scenePhase) { model.setActive($0 == .active) }
        .onReceive(timer) { _ in model.tick(ProcessInfo.processInfo.systemUptime) }
        .confirmationDialog(tr("Reset fictional district save?","重置虚构铁路试验区存档？"),
                            isPresented:$reset,titleVisibility:.visible) {
            Button(tr("Reset","重置"),role:.destructive) { model.restart() }
            Button(tr("Cancel","取消"),role:.cancel) {}
        }
        .accessibilityIdentifier("nyc.v15.rail.panel")
    }
    private func header(_ frame:V15RailGameFrame)->some View {
        HStack(spacing:8) {
            VStack(alignment:.leading,spacing:2) {
                Label(tr("NYC / RAIL LAB","NYC / 铁路试验区"),systemImage:"tram.fill")
                    .font(.system(size:13,weight:.bold))
                    .foregroundColor(accent)
                Text(model.renderer?.usesImportedModels == true ? tr("Tevy models · offline","Tevy 模型 · 完全离线"):tr("Procedural preview · offline","程序化预览 · 完全离线"))
                    .font(.system(size:9,weight:.medium))
                    .foregroundColor(.white.opacity(0.70))
            }
            Spacer()
            if model.connected {
                Image(systemName:"gamecontroller.fill").foregroundColor(accent)
                    .accessibilityLabel(tr("Controller connected","手柄已连接"))
            }
            smallButton(showRoute ? "map.fill":"map",label:tr("Toggle route","切换线路图")) { showRoute.toggle() }
            smallButton(frame.paused ? "play.fill":"pause.fill",label:tr("Pause or resume","暂停或继续")) { model.setPause(!frame.paused) }
            smallButton("arrow.counterclockwise",label:tr("Reset session","重置试验区")) { reset=true }
            smallButton("xmark",label:tr("Close rail district","退出铁路试验区")) { model.setActive(false);dismiss() }
        }
        .padding(8)
        .background(.black.opacity(0.68),in:RoundedRectangle(cornerRadius:12))
        .foregroundColor(.white)
    }
    private func smallButton(_ icon:String,label:String,action:@escaping()->Void)->some View {
        Button(action:action) {
            Image(systemName:icon)
                .font(.system(size:15,weight:.semibold))
                .frame(width:40,height:40)
                .background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
    private func routeCard(_ frame:V15RailGameFrame,district:V15RailDistrict,width:Double)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(tr("SERVICE 01","试验线路 01"))
                .font(.system(size:10,weight:.bold,design:.monospaced))
                .foregroundColor(accent)
            ForEach(district.platforms.indices,id:\.self) { i in
                let platform=district.platforms[i]
                HStack(spacing:6) {
                    Circle().fill(i==frame.rail.nextStop ? accent:Color.white.opacity(0.45))
                        .frame(width:8,height:8)
                    Text(chinese ? platform.info.chinese:platform.info.title)
                        .font(.caption2.bold()).lineLimit(1)
                    Spacer(minLength:0)
                    if frame.passenger.destination==i {
                        Image(systemName:"flag.fill").font(.caption2).foregroundColor(accent)
                    }
                }
            }
            ProgressView(value:min(1,frame.rail.offset/district.route.length))
                .tint(accent)
            if let distance=frame.rail.distanceToStop {
                Text(tr("Next","距下一站")+" \(Int(distance.rounded())) m")
                    .font(.caption2.monospacedDigit())
            }
        }
        .foregroundColor(.white)
        .padding(8)
        .frame(width:min(180,max(124,width*0.23)))
        .background(.black.opacity(0.70),in:RoundedRectangle(cornerRadius:12))
    }
    private func metrics(_ frame:V15RailGameFrame,district:V15RailDistrict)->some View {
        VStack(alignment:.trailing,spacing:4) {
            HStack(alignment:.firstTextBaseline,spacing:3) {
                Text("\(Int((frame.rail.speed*3.6).rounded()))")
                    .font(.system(size:30,weight:.bold,design:.rounded).monospacedDigit())
                Text("km/h").font(.caption2)
            }
            if let car=frame.rail.cars.first {
                Text(String(format:"%+.1f m",car.center.position.y))
                    .font(.caption.monospacedDigit())
                Text(layerName(car.center.layer)).font(.caption2).foregroundColor(accent)
            }
            Text(status(frame)).font(.caption2.bold()).foregroundColor(frame.rail.doorsOpen ? accent:.white)
            if frame.rail.doorsOpen {
                Text(tr("Doors open","车门已开启")).font(.caption2)
            }
        }
        .foregroundColor(.white)
        .padding(9)
        .background(.black.opacity(0.70),in:RoundedRectangle(cornerRadius:12))
    }
    private func layerName(_ layer:V15RailLayer)->String {
        switch layer {
        case .surface:return tr("Surface","地面")
        case .elevated:return tr("Elevated","高架")
        case .tunnel:return tr("Tunnel","地下")
        }
    }
    private func status(_ frame:V15RailGameFrame)->String {
        if frame.paused { return tr("PAUSED","已暂停") }
        switch frame.rail.phase {
        case .dwelling:return tr("AT PLATFORM","站台停靠")
        case .moving:return tr("IN SERVICE","运行中")
        case .held:return tr("WAITING FOR SCENE","等待场景")
        case .finished:return tr("SERVICE COMPLETE","行程结束")
        }
    }
    private func cameraName(_ value:V15RailCameraMode)->String {
        switch value {
        case .chase:return tr("Chase","跟随")
        case .cabin:return tr("Cabin","车厢")
        case .platform:return tr("Platform","站台")
        case .overview:return tr("Wide","远景")
        }
    }
    private func bottom(_ frame:V15RailGameFrame,district:V15RailDistrict,compact:Bool)->some View {
        VStack(spacing:5) {
            if let error=model.error {
                Text(error).font(.caption2).foregroundColor(.orange)
            }
            HStack(spacing:5) {
                ForEach(V15RailCameraMode.allCases,id:\.self) { value in
                    Button { model.camera(value) } label: {
                        Text(cameraName(value)).font(.caption2.bold())
                            .frame(maxWidth:.infinity,minHeight:32)
                            .background(frame.camera==value ? accent.opacity(0.30):.black.opacity(0.6),
                                        in:RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(.plain)
                }
            }
            HStack(alignment:.bottom,spacing:7) {
                if !frame.automatic {
                    V15RailHoldButton(title:tr("Brake","减速"),icon:"arrow.down",accent:.orange) {
                        model.touch(accelerator:false,held:$0)
                    }
                    .disabled(frame.paused)
                }
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:8) {
                        Text(frame.automatic ? tr("Automatic ride","自动游览"):tr("Manual game control","手动游戏控制"))
                            .font(.caption.bold())
                        Spacer(minLength:0)
                        Toggle("",isOn:Binding(get:{frame.automatic},set:{model.setAutomatic($0)}))
                            .labelsHidden().tint(accent)
                            .accessibilityLabel(tr("Automatic ride","自动游览"))
                    }
                    if frame.passenger.phase == .platform {
                        HStack(spacing:5) {
                            Text(tr("Destination","目的站")).font(.caption2)
                            ForEach(district.platforms.indices.filter{$0>frame.passenger.station},id:\.self) { index in
                                Button {
                                    model.destination(index)
                                } label: {
                                    Text(chinese ? district.platforms[index].info.chinese:district.platforms[index].info.title)
                                        .font(.caption2.bold()).lineLimit(1)
                                        .padding(5)
                                        .background(frame.passenger.destination==index ? accent.opacity(0.30):.white.opacity(0.07),
                                                    in:RoundedRectangle(cornerRadius:5))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if frame.action != .none {
                        Button {
                            model.interact()
                        } label: {
                            Label(frame.action == .board ? tr("Board train","登车"):tr("Leave train","下车"),
                                  systemImage:frame.action == .board ? "arrow.right.to.line":"arrow.left.to.line")
                                .font(.caption.bold())
                                .frame(maxWidth:.infinity,minHeight:38)
                                .background(accent,in:RoundedRectangle(cornerRadius:8))
                                .foregroundColor(.black)
                        }.buttonStyle(.plain).disabled(frame.paused)
                    } else {
                        Text(frame.passenger.phase == .complete ? tr("Journey completed","乘车行程完成"):
                             tr("Enjoy the fictional district","游览原创铁路试验区"))
                            .font(.caption2).foregroundColor(.white.opacity(0.72))
                    }
                    if model.connected {
                        Text(tr("A Interact · Y Camera · RT/LT Game motion","A 交互 · Y 视角 · RT/LT 游戏移动"))
                            .font(.system(size:9,weight:.medium)).foregroundColor(accent)
                    }
                }
                .padding(8)
                .background(.black.opacity(0.72),in:RoundedRectangle(cornerRadius:12))
                if !frame.automatic {
                    V15RailHoldButton(title:tr("Move","前进"),icon:"arrow.up",accent:accent) {
                        model.touch(accelerator:true,held:$0)
                    }
                    .disabled(frame.paused)
                }
            }
        }
        .foregroundColor(.white)
        .frame(maxWidth:compact ? 560:720)
    }
}
private struct V15RailHoldButton:View {
    let title,icon:String
    let accent:Color
    let action:(Bool)->Void
    @GestureState private var tracking=false
    @State private var held=false
    private func release() {
        if held { held=false;action(false) }
    }
    var body:some View {
        VStack(spacing:4) {
            Image(systemName:icon).font(.title3.bold())
            Text(title).font(.caption2.bold())
        }
        .frame(width:62,height:70)
        .background(held ? accent.opacity(0.8):.black.opacity(0.72),in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(accent.opacity(0.6),lineWidth:1))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0)
            .updating($tracking){_,value,_ in value=true}
            .onChanged{_ in if !held { held=true;action(true) }}
            .onEnded{_ in release()})
        .onChange(of:tracking){if !$0 { release() }}
        .onDisappear{release()}
        .accessibilityLabel(title)
    }
}
