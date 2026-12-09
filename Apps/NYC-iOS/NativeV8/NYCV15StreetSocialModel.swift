import SwiftUI

final class V15StreetSocialModel:ObservableObject{
    @Published private(set) var available=false
    @Published private(set) var conversation:V15StreetConversation?
    @Published private(set) var record=V15StreetSocialRecord()
    private var admission=V15StreetSocialAdmission()
    private let key="NYC.V15.streetSocial.v1"
    init(){
        record=V15StreetSocialCodec.load(UserDefaults.standard.data(forKey:key))
    }
    func observe(_ value:V15StreetSocialObservation,now:Double,eligible:Bool){
        guard admission.accept(value) else{return}
        refresh(now:now,eligible:eligible)
    }
    func refresh(now:Double,eligible:Bool){
        let next=conversation==nil && admission.candidate(now:now,eligible:eligible) != nil
        if next != available{available=next}
    }
    func invalidate(){
        admission.clear()
        if available{available=false}
    }
    func begin(now:Double,eligible:Bool)->Bool{
        guard conversation==nil,let candidate=admission.candidate(now:now,eligible:eligible) else{return false}
        conversation = .init(voice:V15StreetVoice.forActor(candidate.actor))
        invalidate()
        return true
    }
    func choose(_ topic:V15StreetTopic){
        guard var next=conversation,next.choose(topic) else{return}
        conversation=next
    }
    func close(){
        guard let conversation else{return}
        var next=record
        next.finish(conversation)
        if let bytes=V15StreetSocialCodec.save(next){
            UserDefaults.standard.set(bytes,forKey:key)
            record=next
        }
        self.conversation=nil
        invalidate()
    }
}
