import Foundation

/// A read-only, ephemeral opportunity to speak with a visible civilian.
/// No actor positions, health, aggression or targeting state are retained.
struct V15StreetSocialCandidate: Equatable {
    let actor: UInt32
    let epoch: UInt64
    let frame: UInt64
    let observedAt: Double
    var valid: Bool {
        epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0
    }
}
struct V15StreetSocialObservation: Equatable {
    let epoch: UInt64
    let frame: UInt64
    let candidate: V15StreetSocialCandidate?
    let observedAt: Double
    var valid: Bool {
        epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        (candidate.map{$0.valid && $0.epoch==epoch && $0.frame==frame &&
            $0.observedAt==observedAt} ?? true)
    }
}
struct V15StreetSocialAdmission {
    private(set) var observation: V15StreetSocialObservation?
    private var epoch: UInt64=0
    private var frame: UInt64=0
    mutating func accept(_ value:V15StreetSocialObservation)->Bool {
        guard value.valid,value.epoch>=epoch else{return false}
        if value.epoch==epoch{
            guard value.frame>frame else{return false}
        }
        epoch=value.epoch
        frame=value.frame
        observation=value
        return true
    }
    func candidate(now:Double,eligible:Bool)->V15StreetSocialCandidate? {
        guard eligible,let observation,now.isFinite,now>=observation.observedAt,
              now-observation.observedAt<=1.5 else{return nil}
        return observation.candidate
    }
    mutating func clear(){
        observation=nil
    }
}
enum V15StreetTopic:String,CaseIterable,Codable,Identifiable {
    case greeting, directions, culture, transit, photography, courtesy
    var id:String{rawValue}
    var symbol:String{
        switch self{
        case .greeting:return "hand.wave"
        case .directions:return "map"
        case .culture:return "building.columns"
        case .transit:return "bus"
        case .photography:return "camera"
        case .courtesy:return "heart"
        }
    }
    var title:String{
        switch self{
        case .greeting:return "Say hello"
        case .directions:return "Ask for directions"
        case .culture:return "Talk about the city"
        case .transit:return "Ask about transit"
        case .photography:return "Ask about photography"
        case .courtesy:return "Thank them"
        }
    }
    var chinese:String{
        switch self{
        case .greeting:return "打招呼"
        case .directions:return "询问方向"
        case .culture:return "聊聊城市"
        case .transit:return "询问公共交通"
        case .photography:return "聊聊摄影"
        case .courtesy:return "表示感谢"
        }
    }
}
enum V15StreetVoice:String,CaseIterable,Codable{
    case local, visitor, commuter, enthusiast
    var title:String{
        switch self{
        case .local:return "City resident"
        case .visitor:return "Visitor"
        case .commuter:return "Commuter"
        case .enthusiast:return "City enthusiast"
        }
    }
    var chinese:String{
        switch self{
        case .local:return "当地居民"
        case .visitor:return "城市访客"
        case .commuter:return "通勤者"
        case .enthusiast:return "城市爱好者"
        }
    }
    static func forActor(_ id:UInt32)->Self{
        allCases[Int(id%UInt32(allCases.count))]
    }
}
struct V15StreetReply:Equatable{
    let english:String
    let chinese:String
    let mapHint:Bool
}
enum V15StreetDialogue {
    static func reply(topic:V15StreetTopic,voice:V15StreetVoice)->V15StreetReply{
        func say(_ en:String,_ zh:String,map:Bool=false)->V15StreetReply{
            .init(english:en,chinese:zh,mapHint:map)
        }
        switch topic{
        case .greeting:
            switch voice{
            case .local:return say("Hi there. Enjoy your walk through the city.","你好，祝你在城市里散步愉快。")
            case .visitor:return say("Hello! I'm exploring the city too.","你好！我也在探索这座城市。")
            case .commuter:return say("Good to see you. It's a busy day.","你好，今天街上挺忙的。")
            case .enthusiast:return say("Hello! There's always something new to discover.","你好！这里总有值得发现的新东西。")
            }
        case .directions:
            return say("The offline city map lists landmarks and streets. You can choose a destination there.",
                       "离线城市地图上有地标和街道，你可以在那里选择目的地。",map:true)
        case .culture:
            switch voice{
            case .local:return say("Every neighborhood has its own rhythm. I like the quiet parts as much as the famous streets.",
                                  "每个街区都有自己的节奏，安静的街道和著名街景一样值得欣赏。")
            case .visitor:return say("I enjoy noticing how the buildings change from street to street.",
                                    "我喜欢观察不同街道之间建筑风格的变化。")
            case .commuter:return say("On my days off, I take a different route and discover another corner of the city.",
                                      "休息日我会换一条路线，看看城市里不同的角落。")
            case .enthusiast:return say("Architecture, public art and parks make a wonderful city walk.",
                                        "建筑、公共艺术与公园都很适合纳入城市漫步路线。")
            }
        case .transit:
            return say("Use the city map's transit information to explore the available routes. Service may change in the simulation.",
                       "可以在城市地图的交通信息中查看路线，模拟中的服务状态可能变化。",map:true)
        case .photography:
            return say("The city looks different as the light changes. Find a comfortable public spot for a photograph.",
                       "光线变化时，城市会呈现不同的样子。可以在合适的公共空间拍张照片。")
        case .courtesy:
            return say("You're welcome. Have a good day in the city.","不客气，祝你在城市里度过愉快的一天。")
        }
    }
}
struct V15StreetDialogueLine:Equatable,Identifiable{
    let id:Int
    let topic:V15StreetTopic
    let reply:V15StreetReply
}
struct V15StreetConversation:Equatable{
    let voice:V15StreetVoice
    private(set) var lines:[V15StreetDialogueLine]=[]
    private(set) var finished=false
    var remaining:[V15StreetTopic]{
        V15StreetTopic.allCases.filter{topic in !lines.contains{$0.topic==topic}}
    }
    mutating func choose(_ topic:V15StreetTopic)->Bool{
        guard !finished,lines.count<V15StreetTopic.allCases.count,remaining.contains(topic) else{return false}
        lines.append(.init(id:lines.count,topic:topic,reply:V15StreetDialogue.reply(topic:topic,voice:voice)))
        if topic == .courtesy{finished=true}
        return true
    }
}
struct V15StreetSocialRecord: Codable,Equatable{
    var schema=1
    var conversations=0
    var topics:[V15StreetTopic:Int]=[:]
    var valid:Bool{
        schema==1 && (0...100000).contains(conversations) &&
        topics.count<=V15StreetTopic.allCases.count &&
        topics.values.allSatisfy{(0...100000).contains($0)}
    }
    mutating func finish(_ conversation:V15StreetConversation){
        guard !conversation.lines.isEmpty else{return}
        conversations=min(100000,conversations+1)
        for line in conversation.lines{
            topics[line.topic]=min(100000,(topics[line.topic] ?? 0)+1)
        }
    }
}
enum V15StreetSocialCodec{
    static func load(_ data:Data?)->V15StreetSocialRecord{
        guard let data,data.count<=8192,
              let record=try? JSONDecoder().decode(V15StreetSocialRecord.self,from:data),
              record.valid else{return .init()}
        return record
    }
    static func save(_ record:V15StreetSocialRecord)->Data?{
        guard record.valid,let bytes=try? JSONEncoder().encode(record),bytes.count<=8192 else{return nil}
        return bytes
    }
}
