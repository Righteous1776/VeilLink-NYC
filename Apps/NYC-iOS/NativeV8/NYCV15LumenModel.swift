import SwiftUI
import GameController

final class V15LumenModel:ObservableObject {
    @Published private(set) var snapshot:V15LumenSnapshot?
    @Published private(set) var fault:V15LumenFault?
    @Published private(set) var connected=false
    @Published private(set) var cursor=V15LumenCursor()
    @Published var showCloseConfirmation=false
    private var runtime:V15LumenRuntime?
    private var attempted=false
    private var gate=V15LumenControllerGate()
    private var identity:ObjectIdentifier?
    private var active=false
    var catalog:V15LumenCatalog?{runtime?.catalog}
    var commands:[V15LumenAction]{snapshot.map{V15LumenControls.commands(snapshot:$0)} ?? []}

    func load(){
        guard !attempted else{return}
        attempted=true
        do{
            let catalog=try V15LumenCatalog.standard()
            guard let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else{
                throw V15LumenFault.unavailable
            }
            let url=root.appendingPathComponent("NYC-Player",isDirectory:true)
                .appendingPathComponent("LumenContest-v1.json")
            let runtime=try V15LumenRuntime(catalog:catalog,store:.init(url:url))
            self.runtime=runtime
            snapshot=runtime.snapshot
        }catch{
            fault=error as? V15LumenFault ?? .protectedSave
        }
    }
    func activate(_ value:Bool){
        active=value
        gate.reset()
        cursor.reset()
        if !value{connected=false;identity=nil}
    }
    private func change(_ operation:(V15LumenRuntime)throws->Void){
        guard let runtime else{return}
        do{
            try operation(runtime)
            snapshot=runtime.snapshot
            cursor.normalize(count:commands.count)
            fault=nil
        }catch{
            fault=error as? V15LumenFault ?? .protectedSave
        }
    }
    func equip(_ tool:V15LumenTool){change{try $0.equip(tool)}}
    func start(_ id:String){gate.reset();cursor.reset();change{try $0.start(id)}}
    func close(){gate.reset();cursor.reset();change{try $0.close()}}
    func perform(_ action:V15LumenAction){change{try $0.apply(action)}}
    func settings(motion:Bool,hints:Bool){change{try $0.preferences(reducedMotion:motion,showHints:hints)}}
    func poll(){
        guard active,!showCloseConfirmation else{gate.reset();return}
        guard let device=GCController.controllers().first(where:{$0.extendedGamepad != nil}),
              let pad=device.extendedGamepad else{
            connected=false
            identity=nil
            gate.reset()
            return
        }
        let next=ObjectIdentifier(device)
        if identity != next{identity=next;gate.reset()}
        if !connected{connected=true}
        var buttons=Set<V15LumenButton>()
        if pad.dpad.left.isPressed{buttons.insert(.left)}
        if pad.dpad.right.isPressed{buttons.insert(.right)}
        if pad.dpad.up.isPressed{buttons.insert(.up)}
        if pad.dpad.down.isPressed{buttons.insert(.down)}
        if pad.buttonA.isPressed{buttons.insert(.confirm)}
        if pad.buttonB.isPressed{buttons.insert(.back)}
        if pad.buttonX.isPressed{buttons.insert(.option)}
        guard let session=snapshot?.profile.session,
              let command=gate.poll(buttons,eligible:true) else{return}
        switch command{
        case .move(let delta):cursor.move(delta,count:commands.count)
        case .confirm:
            if commands.indices.contains(cursor.index){perform(commands[cursor.index])}
            else if session.phase == .complete{close()}
        case .back:
            if session.phase == .complete{close()}
            else{showCloseConfirmation=true;gate.reset()}
        case .option:
            if session.phase == .arrange && !session.answer.isEmpty{perform(.undo)}
        }
    }
}
enum V15LumenCopy {
    static func color(_ glyph:V15LumenGlyph)->Color{
        let rgb=glyph.color
        return Color(red:rgb.x,green:rgb.y,blue:rgb.z)
    }
    static func fault(_ value:V15LumenFault,chinese:Bool)->String{
        switch value{
        case .catalogue:return chinese ? "挑战目录无效":"Invalid challenge catalogue"
        case .unavailable:return chinese ? "挑战不可用":"Challenge unavailable"
        case .locked:return chinese ? "尚未解锁":"Locked"
        case .phase:return chinese ? "当前阶段不可执行":"Action unavailable in this phase"
        case .resource:return chinese ? "提示能量已用完":"No hint energy remaining"
        case .profile:return chinese ? "存档无效":"Invalid save"
        case .protectedSave:return chinese ? "存档保护或写入失败":"Save protected or write failed"
        case .capacity:return chinese ? "存档容量限制":"Save capacity limit"
        }
    }
    static func action(_ action:V15LumenAction,chinese:Bool)->String{
        switch action{
        case .begin:return chinese ? "开始排列":"Arrange"
        case .glyph(let glyph):return chinese ? glyph.chinese:glyph.rawValue.capitalized
        case .undo:return chinese ? "撤销":"Undo"
        case .clear:return chinese ? "清空":"Clear"
        case .review:return chinese ? "重新查看":"Review"
        case .hint:return chinese ? "使用提示":"Hint"
        case .reveal:return chinese ? "确认图案":"Reveal"
        case .next:return chinese ? "下一回合":"Next round"
        }
    }
    static func symbol(_ action:V15LumenAction)->String{
        switch action{
        case .begin:return "play.circle"
        case .glyph(let glyph):return glyph.icon
        case .undo:return "arrow.uturn.backward"
        case .clear:return "xmark.circle"
        case .review:return "eye"
        case .hint:return "lightbulb"
        case .reveal:return "checkmark.circle"
        case .next:return "arrow.right.circle"
        }
    }
}
