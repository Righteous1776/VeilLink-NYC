import SwiftUI
import GameController

final class V15GalleryModel:ObservableObject {
    @Published private(set) var snapshot:V15GallerySnapshot?
    @Published private(set) var error:V15GalleryError?
    @Published private(set) var controller=false
    @Published private(set) var notice:String?
    private(set) var layout:V15GalleryLayout?
    private var runtime:V15GalleryRuntime?
    private var input=V15GalleryInputArbiter()
    private var lastTime:Double?
    private var active=false
    private var attempted=false
    private var identity:ObjectIdentifier?
    private var buttonGate=V15GalleryButtonGate()
    private var touchMixer=V15GalleryTouchMixer()
    private var feedback=V15GalleryFeedback()
    private let audio=V15GalleryAudioPlayer()
    @Published var preferences=V15GalleryPreferences() {didSet {savePreferences()}}
    @Published private(set) var caption:V15GalleryCueEvent?
    @Published var selectedGuide:String?
    private let preferenceKey="nyc.v15.gallery.experience.v1"
    private func savePreferences(){
        guard let bytes=V15GalleryPreferenceCodec.encode(preferences) else{return}
        UserDefaults.standard.set(bytes,forKey:preferenceKey)
        audio.configure(preferences)
    }
    private var renderFailed=false
    private var renderLease=V15GalleryRenderLease()
    private var diagnostics=V15GalleryDiagnostics()
    @Published private(set) var timing:V15GalleryTimingReport?
    var renderGeneration:UInt64{renderLease.generation}
    @Published private(set) var hasCompletedFrame=false
    func load() {
        guard !attempted else{return}
        attempted=true
        preferences=V15GalleryPreferenceCodec.decode(UserDefaults.standard.data(forKey:preferenceKey))
        do {
            let layout=try V15GalleryLayout.standard()
            guard let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else {
                throw V15GalleryError.unavailable
            }
            let url=root.appendingPathComponent("NYC-Player",isDirectory:true)
                .appendingPathComponent("Gallery-v1.json")
            let runtime=try V15GalleryRuntime(layout:layout,store:.init(url:url))
            self.layout=layout
            self.runtime=runtime
            snapshot=runtime.snapshot
        } catch {
            self.error=error as? V15GalleryError ?? .protectedSave
        }
    }
    func activate(_ value:Bool) {
        active=value && !renderFailed
        renderLease.begin(active)
        if active{diagnostics.reset();timing=nil}else{timing=diagnostics.report()}
        hasCompletedFrame=false
        input.reset()
        buttonGate.reset()
        touchMixer.reset()
        lastTime=nil
        runtime?.pause(!active)
        snapshot=runtime?.snapshot
        audio.activate(active)
        if active,let snapshot {
            feedback.start(now:ProcessInfo.processInfo.systemUptime,snapshot:snapshot)
            flushFeedback()
        }else{
            feedback.reset();caption=nil;checkpoint()
        }
    }
    func acceptFrame(_ receipt:V15GalleryFrameReceipt,generation:UInt64) {
        guard active,generation==renderLease.generation else{return}
        let accepted=renderLease.accept(receipt,generation:generation)
        diagnostics.receipt(receipt,accepted:accepted)
        if accepted && !hasCompletedFrame {hasCompletedFrame=true}
    }
    func failRenderer() {
        renderFailed=true
        activate(false)
        error = .renderer
    }
    func setTouch(_ channel:V15GalleryTouchChannel,_ value:V15GalleryInput,active:Bool) {
        guard self.active else{return}
        touchMixer.set(channel,input:value,active:active)
        input.setTouch(touchMixer.value,active:touchMixer.active)
    }
    private func flushFeedback(){
        let events=feedback.drain()
        if caption != feedback.caption{caption=feedback.caption}
        audio.play(events)
    }
    func trimAudio(){audio.trim()}
    func pulse(_ now:Double) {
        guard active,let runtime,now.isFinite else{return}
        let previous=lastTime ?? now
        lastTime=now
        sampleController()
        runtime.advance(max(0,now-previous),input:preferences.conditioned(input.value))
        snapshot=runtime.snapshot
        diagnostics.pulse(now:now,tick:runtime.snapshot.tick,owner:input.owner)
        if let report=diagnostics.publish(now:now){timing=report}
        if let snapshot,let layout{feedback.sample(now:now,snapshot:snapshot,total:layout.exhibits.count);flushFeedback()}
    }
    private func sampleController() {
        let device=GCController.controllers().first{ $0.extendedGamepad != nil }
        guard let device,let pad=device.extendedGamepad else {
            if controller {controller=false}
            identity=nil
            buttonGate.reset()
            input.setController(.neutral,connected:false)
            return
        }
        let next=ObjectIdentifier(device)
        if identity != next {
            identity=next
            input.reset()
            buttonGate.reset()
        }
        if !controller {controller=true}
        let sample=V15GalleryInput(horizontal:Double(pad.leftThumbstick.xAxis.value),
                                  vertical:Double(pad.rightThumbstick.yAxis.value),
                                  depth:Double(pad.leftThumbstick.yAxis.value),
                                  yaw:Double(pad.rightThumbstick.xAxis.value))
        input.setController(sample,connected:true)
        let pressed=pad.buttonA.isPressed
        if buttonGate.sample(pressed:pressed,eligible:input.owner != .touch && sample.idle && hasCompletedFrame){collectNearby()}
    }
    func collectNearby() {
        guard active,hasCompletedFrame,let runtime,let exhibit=runtime.snapshot.nearby else{return}
        do {
            try runtime.collect(exhibit.id)
            snapshot=runtime.snapshot
            notice=exhibit.id
            error=nil
            if let snapshot,let layout{feedback.sample(now:ProcessInfo.processInfo.systemUptime,snapshot:snapshot,total:layout.exhibits.count);flushFeedback()}
        } catch {
            self.error=error as? V15GalleryError ?? .writeFailed
        }
    }
    func home() {
        guard active,let runtime else{return}
        input.reset()
        do {
            try runtime.home()
            snapshot=runtime.snapshot
            notice=nil
            error=nil
            feedback.mark(.returnHome,now:ProcessInfo.processInfo.systemUptime);flushFeedback()
        } catch {
            self.error=error as? V15GalleryError ?? .writeFailed
        }
    }
    func checkpoint() {
        guard let runtime else{return}
        do {
            try runtime.checkpoint()
            snapshot=runtime.snapshot
        } catch {
            self.error=error as? V15GalleryError ?? .writeFailed
        }
    }
}
enum V15GalleryCopy {
    static func error(_ fault:V15GalleryError,chinese:Bool)->String {
        switch fault {
        case .layout:return chinese ? "场景目录无效":"Invalid scene layout"
        case .profile:return chinese ? "存档不兼容":"Incompatible profile"
        case .unavailable:return chinese ? "当前无法收藏，请停稳并靠近展品":"Stop near an exhibit to collect"
        case .protectedSave:return chinese ? "存档受保护":"Save protected"
        case .writeFailed:return chinese ? "存档写入失败":"Save write failed"
        case .renderer:return chinese ? "Metal 场景初始化失败":"Metal scene unavailable"
        }
    }
    static func color(_ palette:V15GalleryPalette)->Color {
        let rgb=palette.rgb
        return Color(red:Double(rgb.x),green:Double(rgb.y),blue:Double(rgb.z))
    }
}
