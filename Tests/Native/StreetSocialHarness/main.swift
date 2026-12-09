import Foundation
func check(_ value:@autoclosure ()->Bool,_ label:String){precondition(value(),label)}
var gate=V15StreetSocialAdmission()
let candidate=V15StreetSocialCandidate(actor:3,epoch:1,frame:4,observedAt:10)
check(gate.accept(.init(epoch:1,frame:4,candidate:candidate,observedAt:10)),"qualified")
check(gate.candidate(now:11,eligible:true)==candidate,"fresh")
check(gate.candidate(now:12,eligible:true)==nil,"expired")
check(gate.candidate(now:11,eligible:false)==nil,"blocked")
check(!gate.accept(.init(epoch:1,frame:4,candidate:candidate,observedAt:10)),"duplicate")
check(!gate.accept(.init(epoch:1,frame:5,candidate:candidate,observedAt:10)),"mismatched receipt")
check(gate.accept(.init(epoch:1,frame:5,candidate:nil,observedAt:11)),"empty scene")
check(gate.candidate(now:11,eligible:true)==nil,"empty scene blocked")
gate.clear()
check(!gate.accept(.init(epoch:1,frame:4,candidate:candidate,observedAt:10)),"clear keeps watermark")
var conversation=V15StreetConversation(voice:.local)
check(conversation.choose(.greeting),"greet")
check(!conversation.choose(.greeting),"one topic")
check(conversation.choose(.directions),"directions")
check(conversation.lines.last?.reply.mapHint==true,"map link")
check(conversation.choose(.courtesy),"courtesy")
check(!conversation.choose(.culture),"closed")
var record=V15StreetSocialRecord()
record.finish(conversation)
check(record.conversations==1 && record.topics[.greeting]==1,"aggregate record")
let data=V15StreetSocialCodec.save(record)!
check(V15StreetSocialCodec.load(data)==record,"roundtrip")
check(V15StreetSocialCodec.load(Data([0,1])) == .init(),"malformed")
for voice in V15StreetVoice.allCases{
    for topic in V15StreetTopic.allCases{
        let reply=V15StreetDialogue.reply(topic:topic,voice:voice)
        check(!reply.english.isEmpty && !reply.chinese.isEmpty,"localized reply")
    }
}
print("V15 street social regression passed")
