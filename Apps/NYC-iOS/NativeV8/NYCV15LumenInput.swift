import Foundation

enum V15LumenButton: String, CaseIterable, Hashable {
    case left, right, up, down, confirm, back, option
}
enum V15LumenCommand: Equatable {
    case move(Int), confirm, back, option
}
struct V15LumenControllerGate {
    private var armed=false
    private var previous=Set<V15LumenButton>()
    mutating func reset(){
        armed=false
        previous=[]
    }
    mutating func poll(_ buttons:Set<V15LumenButton>,eligible:Bool)->V15LumenCommand?{
        guard eligible else{reset();return nil}
        if buttons.isEmpty{
            armed=true
            previous=[]
            return nil
        }
        guard armed else{return nil}
        let edges=buttons.subtracting(previous)
        previous=buttons
        if edges.contains(.back){return .back}
        if edges.contains(.option){return .option}
        if edges.contains(.confirm){return .confirm}
        if edges.contains(.left){return .move(-1)}
        if edges.contains(.right){return .move(1)}
        if edges.contains(.up){return .move(-3)}
        if edges.contains(.down){return .move(3)}
        return nil
    }
}
struct V15LumenCursor: Equatable {
    private(set) var index=0
    mutating func move(_ delta:Int,count:Int){
        guard count>0,count<=64 else{index=0;return}
        let bounded=max(-64,min(64,delta))
        index=(index+bounded%count+count)%count
    }
    mutating func normalize(count:Int){
        if count<=0 || index>=count{index=0}
    }
    mutating func reset(){index=0}
}
enum V15LumenControls {
    static func commands(snapshot:V15LumenSnapshot)->[V15LumenAction]{
        guard let session=snapshot.profile.session else{return []}
        switch session.phase{
        case .preview:return [.begin]
        case .arrange:
            guard let round=snapshot.round else{return []}
            var result:[V15LumenAction]=[]
            if session.answer.count<round.pattern.count{
                result+=V15LumenGlyph.allCases.map{.glyph($0)}
                if session.energy>0{result.append(.hint)}
            }
            if !session.answer.isEmpty{result.append(.undo)}
            result.append(.review)
            if snapshot.canReveal{result.append(.reveal)}
            return result
        case .reveal:return [.next]
        case .complete:return []
        }
    }
}
