import SwiftUI
import Foundation
import simd

struct V10MapPose:Equatable {
    var x:Double=0
    var z:Double=0
    var heading:Double=0
}
private struct V10MapSource:Decodable {let id:Int;let kind,name:String}
private struct V10MapIndex:Decodable {let sources:[V10MapSource]}
private struct V10MapSegment {
    let a,b:SIMD2<Double>;let kind:Int;let name:String
    func distance(to p:SIMD2<Double>)->Double{
        let v=b-a,w=p-a
        let u=max(0,min(1,simd_dot(w,v)/max(simd_dot(v,v),0.0001)))
        return simd_length(w-v*u)
    }
}
private final class V10MapAtlas {
    let cells:[V8CellID:[V10MapSegment]]
    init(directory:URL)throws {
        let pack=try V8LinePack(directory:directory,kind:.lines)
        let data=try Data(contentsOf:directory.appendingPathComponent("world-lines.index.json"))
        let index=try JSONDecoder().decode(V10MapIndex.self,from:data)
        let names=Dictionary(uniqueKeysWithValues:index.sources.map{($0.id,$0.name)})
        var result=[V8CellID:[V10MapSegment]]()
        for id in pack.indexedCells {
            let chunk=try pack.read(id),origin=SIMD2(Double(id.x)*64,Double(id.z)*64)
            var segments=[V10MapSegment]()
            for i in stride(from:0,to:chunk.vertices.count,by:2){
                let a=chunk.vertices[i],b=chunk.vertices[i+1]
                let raw=names[Int(a.w)] ?? ""
                let name=Int(a.z)==1 ? String(raw.split(separator:":",maxSplits:1).last ?? ""):raw
                segments.append(.init(a:origin+SIMD2(Double(a.x),Double(a.y)),b:origin+SIMD2(Double(b.x),Double(b.y)),kind:Int(a.z),name:name))
            }
            result[id]=segments
        }
        cells=result
    }
    func visible(center:SIMD2<Double>,half:SIMD2<Double>)->[V10MapSegment] {
        let left=Int32(floor((center.x-half.x)/64)),right=Int32(floor((center.x+half.x)/64))
        let top=Int32(floor((center.y-half.y)/64)),bottom=Int32(floor((center.y+half.y)/64))
        if Int64(right-left+1)*Int64(bottom-top+1)>Int64(cells.count)*2 {
            return cells.filter{$0.key.x>=left && $0.key.x<=right && $0.key.z>=top && $0.key.z<=bottom}.values.flatMap{$0}
        }
        var output=[V10MapSegment]()
        for x in left...right{for z in top...bottom{if let c=cells[.init(x:x,z:z)]{output.append(contentsOf:c)}}}
        return output
    }
    func street(at p:SIMD2<Double>)->String{
        let roads=visible(center:p,half:SIMD2(repeating:96)).filter{$0.kind==1 && !$0.name.isEmpty}
        return roads.min{$0.distance(to:p)<$1.distance(to:p)}?.name ?? "New York"
    }
}
final class V10OfflineMap:ObservableObject {
    @Published private var atlas:V10MapAtlas?
    @Published private(set) var error:String?
    @Published private(set) var waypoint:SIMD2<Double>?
    @Published private(set) var route:V10Route?
    @Published private(set) var navigationText="Choose destination"
    @Published private(set) var remainingMeters:Int?
    private var router:V10RoadRouter?
    private var generation=0
    private var planning=false
    private var lastRequest=Date.distantPast
    private var lastPlanOrigin=SIMD2<Double>(repeating:0)
    private var routeSegment=0
    private var lastPose=V10MapPose()
    private var routeLoadError:String?
    private var started=false
    var ready:Bool{atlas != nil}
    func load(){
        guard !started else{return};started=true
        let directory=Bundle.main.bundleURL.appendingPathComponent("NativeWorld",isDirectory:true)
        DispatchQueue.global(qos:.utility).async{[weak self] in
            let result=Result{try V10MapAtlas(directory:directory)}
            let routing=Result{try V10RoadRouter(directory:directory)}
            DispatchQueue.main.async {
                switch result{case .success(let atlas):self?.atlas=atlas;case .failure(let error):self?.error=error.localizedDescription}
                switch routing{case .success(let router):self?.router=router;case .failure(let error):self?.routeLoadError=error.localizedDescription}
                if let self,self.waypoint != nil {self.plan()}
            }
        }
    }
    func choose(_ target:SIMD2<Double>,pose:V10MapPose){
        generation+=1;planning=false;route=nil;remainingMeters=nil;routeSegment=0;waypoint=target;lastPose=pose;plan()
    }
    func clear(){generation+=1;planning=false;waypoint=nil;route=nil;remainingMeters=nil;routeSegment=0;navigationText="Choose destination"}
    private func plan(){
        guard let target=waypoint else{return}
        guard let router else{navigationText=routeLoadError == nil ? "Loading road network…":"Road network unavailable";return}
        guard !planning else{return}
        planning=true;lastRequest=Date();generation+=1;let ticket=generation
        let start=SIMD2(lastPose.x,lastPose.z);lastPlanOrigin=start;navigationText="Calculating road route…"
        DispatchQueue.global(qos:.userInitiated).async{[weak self] in
            let result=router.route(from:start,to:target)
            DispatchQueue.main.async{[weak self] in
                guard let self,self.generation==ticket else{return}
                self.planning=false;self.route=result;self.routeSegment=0
                if result==nil{self.remainingMeters=nil;self.navigationText="No connected road route"}
                else{self.update(self.lastPose)}
            }
        }
    }
    func update(_ pose:V10MapPose){
        lastPose=pose
        guard let target=waypoint,!planning else{return}
        let p=SIMD2(pose.x,pose.z)
        guard let route else{
            if simd_distance(p,lastPlanOrigin)>35 && Date().timeIntervalSince(lastRequest)>3{plan()}
            return
        }
        if route.length<0.01 || (simd_distance(p,route.points.last ?? target)<15 && simd_distance(p,target)<85){remainingMeters=0;navigationText="Destination reached (road access)";return}
        guard let projection=route.project(p,from:max(0,routeSegment-2)) else{return}
        routeSegment=projection.segment
        remainingMeters=Int(max(0,route.length-projection.along).rounded())
        if projection.distance>35 && Date().timeIntervalSince(lastRequest)>3 {plan();return}
        navigationText=route.cue(at:projection)
    }
    func street(_ pose:V10MapPose)->String{atlas?.street(at:SIMD2(pose.x,pose.z)) ?? "New York"}
    fileprivate func segments(center:SIMD2<Double>,half:SIMD2<Double>)->[V10MapSegment]{atlas?.visible(center:center,half:half) ?? []}
}
struct V10MapCanvas:View {
    @ObservedObject var map:V10OfflineMap
    let pose:V10MapPose
    let center:SIMD2<Double>
    let scale:Double
    var detailed=false
    var body:some View {
        Canvas {context,size in
            let w=Double(size.width),h=Double(size.height),s=max(0.015,scale)
            func point(_ p:SIMD2<Double>)->CGPoint {CGPoint(x:w/2+(p.x-center.x)*s,y:h/2+(p.y-center.y)*s)}
            let segments=map.segments(center:center,half:SIMD2(w/(2*s)+64,h/(2*s)+64))
            let colors:[Color]=[.clear,Color(red:0.42,green:0.47,blue:0.53),Color(red:0.22,green:0.27,blue:0.32),Color(red:0.68,green:0.60,blue:0.41),Color(red:0.33,green:0.53,blue:0.62)]
            for kind in [4,2,1,3] {
                var path=Path()
                for e in segments where e.kind==kind {path.move(to:point(e.a));path.addLine(to:point(e.b))}
                context.stroke(path,with:.color(colors[kind]),lineWidth:kind==1 ? (detailed ? 2:1.5):1)
            }
            if detailed && s>0.19{
                var seen=Set<String>(),labelCount=0
                for e in segments where e.kind==1 && !e.name.isEmpty{
                    if seen.contains(e.name)||labelCount>=30{continue}
                    let p=point((e.a+e.b)/2)
                    if p.x<15||p.y<12||p.x>size.width-15||p.y>size.height-12{continue}
                    seen.insert(e.name);labelCount+=1
                    context.draw(Text(e.name).font(.system(size:9,weight:.medium)).foregroundColor(.white.opacity(0.72)),at:p)
                }
            }
            let player=point(SIMD2(pose.x,pose.z))
            if let target=map.waypoint{
                let p=point(target)
                if let route=map.route,let first=route.points.first{
                    var path=Path();path.move(to:point(first))
                    for q in route.points.dropFirst(){path.addLine(to:point(q))}
                    context.stroke(path,with:.color(.black.opacity(0.8)),style:StrokeStyle(lineWidth:5,lineCap:.round,lineJoin:.round))
                    context.stroke(path,with:.color(.yellow),style:StrokeStyle(lineWidth:3,lineCap:.round,lineJoin:.round))
                }
                context.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.yellow))
            }
            var arrow=Path()
            let direction=SIMD2(sin(pose.heading),-cos(pose.heading)),right=SIMD2(-direction.y,direction.x)
            func a(_ forward:Double,_ side:Double)->CGPoint{CGPoint(x:Double(player.x)+direction.x*forward+right.x*side,y:Double(player.y)+direction.y*forward+right.y*side)}
            arrow.move(to:a(10,0));arrow.addLine(to:a(-6,5));arrow.addLine(to:a(-3,0));arrow.addLine(to:a(-6,-5));arrow.closeSubpath()
            context.fill(arrow,with:.color(.white));context.stroke(arrow,with:.color(.black),lineWidth:1)
        }.background(Color(red:0.09,green:0.12,blue:0.15))
        .overlay(alignment:.topLeading){Text("N ↖").font(.system(size:10,weight:.bold)).padding(6).foregroundColor(.white.opacity(0.8))}
        .overlay{if !map.ready{Text(map.error == nil ? "Loading offline map…":"Map unavailable").font(.caption2).padding(8).background(.black.opacity(0.7))}}
        .clipped()
    }
}
struct V10FullMap:View{
    @ObservedObject var map:V10OfflineMap
    let pose:V10MapPose
    let close:()->Void
    @State private var center:SIMD2<Double>
    @State private var scale=0.35
    @State private var panStart:SIMD2<Double>?
    init(map:V10OfflineMap,pose:V10MapPose,close:@escaping()->Void){self.map=map;self.pose=pose;self.close=close;_center=State(initialValue:SIMD2(pose.x,pose.z))}
    var body:some View{
        GeometryReader{g in
            ZStack(alignment:.top){
                V10MapCanvas(map:map,pose:pose,center:center,scale:scale,detailed:true)
                    .gesture(DragGesture(minimumDistance:0).onChanged{v in
                        if panStart==nil{panStart=center}
                        if let start=panStart,hypot(v.translation.width,v.translation.height)>8{
                            let next=start-SIMD2(Double(v.translation.width)/scale,Double(v.translation.height)/scale)
                            center=SIMD2(max(-100_000,min(100_000,next.x)),max(-100_000,min(100_000,next.y)))
                        }
                    }.onEnded{v in
                        if hypot(v.translation.width,v.translation.height)<=8 {
                            map.choose(center+SIMD2((Double(v.location.x)-Double(g.size.width)/2)/scale,(Double(v.location.y)-Double(g.size.height)/2)/scale),pose:pose)
                        }
                        panStart=nil
                    })
                HStack{
                    VStack(alignment:.leading,spacing:3){Text("NEW YORK / ATLAS").font(.headline).accessibilityIdentifier("nyc.map.title");Text("Offline · tap waypoint · drag map").font(.caption2)}
                    Spacer()
                    Button{scale=max(0.015,scale/1.5)}label:{Image(systemName:"minus.magnifyingglass")}.accessibilityLabel("Zoom out").accessibilityIdentifier("nyc.map.zoomOut")
                    Button{scale=min(2,scale*1.5)}label:{Image(systemName:"plus.magnifyingglass")}.accessibilityLabel("Zoom in").accessibilityIdentifier("nyc.map.zoomIn")
                    Button{center=SIMD2(pose.x,pose.z)}label:{Image(systemName:"location.fill")}.accessibilityLabel("Center on player").accessibilityIdentifier("nyc.map.center")
                    Button{map.clear()}label:{Image(systemName:"flag.slash")}.accessibilityLabel("Clear route").accessibilityIdentifier("nyc.map.clear")
                    Button(action:close){Image(systemName:"xmark.circle.fill")}.accessibilityLabel("Close map").accessibilityIdentifier("nyc.map.close")
                }.padding(8).background(.black.opacity(0.8)).buttonStyle(V10HUDButtonStyle()).padding()
                VStack{Spacer();HStack{Text("NYC Open Data · © OpenStreetMap contributors");Spacer();if map.waypoint != nil{Text(map.navigationText);if let meters=map.remainingMeters{Text("\(meters) m")}}}.font(.caption2).padding(8).background(.black.opacity(0.7))}.allowsHitTesting(false)
            }
        }.foregroundColor(.white).preferredColorScheme(.dark)
    }
}
