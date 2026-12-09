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
    private var collectHeld=false
    private var renderFailed=false
    private var frameLedger=V15GalleryFrameLedger()
    @Published private(set) var hasCompletedFrame=false
    func load() {
        guard !attempted else{return}
        attempted=true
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
        frameLedger.reset()
        hasCompletedFrame=false
        input.reset()
        collectHeld=false
        lastTime=nil
        runtime?.pause(!active)
        snapshot=runtime?.snapshot
        if !active {checkpoint()}
    }
    func acceptFrame(_ receipt:V15GalleryFrameReceipt) {
        guard active else{return}
        if frameLedger.consume(receipt) && !hasCompletedFrame {
            hasCompletedFrame=true
        }
    }
    func failRenderer() {
        renderFailed=true
        activate(false)
        error = .renderer
    }
    func setTouch(_ value:V15GalleryInput,active:Bool) {
        guard self.active else{return}
        input.setTouch(value,active:active)
    }
    func pulse(_ now:Double) {
        guard active,let runtime,now.isFinite else{return}
        let previous=lastTime ?? now
        lastTime=now
        sampleController()
        runtime.advance(max(0,now-previous),input:input.value)
        snapshot=runtime.snapshot
    }
    private func sampleController() {
        let device=GCController.controllers().first{ $0.extendedGamepad != nil }
        guard let device,let pad=device.extendedGamepad else {
            if controller {controller=false}
            identity=nil
            collectHeld=false
            input.setController(.neutral,connected:false)
            return
        }
        let next=ObjectIdentifier(device)
        if identity != next {
            identity=next
            input.reset()
            collectHeld=true
        }
        if !controller {controller=true}
        let sample=V15GalleryInput(horizontal:Double(pad.leftThumbstick.xAxis.value),
                                  vertical:Double(pad.rightThumbstick.yAxis.value),
                                  depth:Double(pad.leftThumbstick.yAxis.value),
                                  yaw:Double(pad.rightThumbstick.xAxis.value))
        input.setController(sample,connected:true)
        let pressed=pad.buttonA.isPressed
        if pressed && !collectHeld && input.owner != .touch && sample.idle {
            collectNearby()
        }
        collectHeld=pressed
    }
    func collectNearby() {
        guard active,let runtime,let exhibit=runtime.snapshot.nearby else{return}
        do {
            try runtime.collect(exhibit.id)
            snapshot=runtime.snapshot
            notice=exhibit.id
            error=nil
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
