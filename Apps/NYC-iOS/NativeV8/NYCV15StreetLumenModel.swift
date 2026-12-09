import SwiftUI

final class V15StreetLumenModel:ObservableObject {
    @Published private(set) var site:V15StreetLumenSite?
    @Published private(set) var round:V15StreetLumenRound?
    @Published private(set) var records:[V15StreetLumenRecord]=[]
    @Published private(set) var cursor=V15LumenCursor()
    @Published private(set) var error=false
    private var runtime:V15StreetLumenRuntime?
    private var gate=V15LumenControllerGate()
    var active:Bool{round != nil}
    func configure(landmarks:[V13Landmark]){
        guard runtime==nil,!landmarks.isEmpty else{return}
        do{
            let catalog=V15StreetLumenCatalog(landmarks:landmarks)
            guard !catalog.sites.isEmpty,
                  let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else{return}
            let url=root.appendingPathComponent("NYC-Player",isDirectory:true)
                .appendingPathComponent("StreetLumen-v1.json")
            let runtime=try V15StreetLumenRuntime(catalog:catalog,store:.init(url:url))
            self.runtime=runtime
            records=runtime.profile.records
        }catch{error=true}
    }
    func observe(_ sample:V13VisitSample,eligible:Bool){
        guard let runtime else{return}
        let now=ProcessInfo.processInfo.systemUptime
        runtime.observe(sample,now:now,eligible:eligible)
        publish(now:now)
    }
    func refresh(eligible:Bool){
        guard let runtime else{return}
        if !eligible{invalidate();return}
        let now=ProcessInfo.processInfo.systemUptime
        runtime.validate(now:now)
        publish(now:now)
    }
    private func publish(now:Double){
        guard let runtime else{return}
        let next=runtime.available(now:now)
        if site != next{site=next}
        if round != runtime.round{
            round=runtime.round
            cursor.normalize(count:round?.actions.count ?? 0)
            if round==nil{gate.reset();cursor.reset()}
        }
        if records != runtime.profile.records{records=runtime.profile.records}
    }
    func begin()->Bool{
        let now=ProcessInfo.processInfo.systemUptime
        guard runtime?.begin(now:now)==true else{return false}
        gate.reset();cursor.reset()
        publish(now:now)
        return true
    }
    func perform(_ action:V15StreetLumenAction){
        guard let runtime else{return}
        let now=ProcessInfo.processInfo.systemUptime
        do{try runtime.apply(action,now:now);error=false}catch{error=true}
        publish(now:now)
    }
    func close(){
        runtime?.close();gate.reset();cursor.reset()
        publish(now:ProcessInfo.processInfo.systemUptime)
    }
    func invalidate(){
        runtime?.invalidate();gate.reset();cursor.reset()
        if site != nil{site=nil}
        if round != nil{round=nil}
    }
    func poll(_ buttons:Set<V15LumenButton>,eligible:Bool){
        guard let round,let action=gate.poll(buttons,eligible:eligible) else{return}
        switch action{
        case .move(let delta):cursor.move(delta,count:round.actions.count)
        case .confirm:
            if round.actions.indices.contains(cursor.index){perform(round.actions[cursor.index])}
            else if round.phase == .result{close()}
        case .back:close()
        case .option:if round.phase == .arrange && !round.answer.isEmpty{perform(.undo)}
        }
    }
}
enum V15StreetLumenCopy {
    static func label(_ action:V15StreetLumenAction,chinese:Bool)->String{
        switch action{
        case .begin:return chinese ? "开始排列":"Arrange"
        case .glyph(let glyph):return chinese ? glyph.chinese:glyph.rawValue.capitalized
        case .undo:return chinese ? "撤销":"Undo"
        case .review:return chinese ? "重看":"Review"
        case .hint:return chinese ? "提示":"Hint"
        case .submit:return chinese ? "确认":"Submit"
        }
    }
    static func icon(_ action:V15StreetLumenAction)->String{
        switch action{
        case .begin:return "play.circle"
        case .glyph(let glyph):return glyph.icon
        case .undo:return "arrow.uturn.backward"
        case .review:return "eye"
        case .hint:return "lightbulb"
        case .submit:return "checkmark.circle"
        }
    }
}
