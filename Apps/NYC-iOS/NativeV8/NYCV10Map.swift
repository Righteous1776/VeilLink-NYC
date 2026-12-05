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
    @Published var waypoint:SIMD2<Double>?
    private var started=false
    var ready:Bool{atlas != nil}
    func load(){
        guard !started else{return};started=true
        let directory=Bundle.main.bundleURL.appendingPathComponent("NativeWorld",isDirectory:true)
        DispatchQueue.global(qos:.utility).async{[weak self] in
            let result=Result{try V10MapAtlas(directory:directory)}
            DispatchQueue.main.async {
                switch result{case .success(let atlas):self?.atlas=atlas;case .failure(let error):self?.error=error.localizedDescription}
            }
        }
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
                var route=Path();route.move(to:player);route.addLine(to:p)
                context.stroke(route,with:.color(.yellow.opacity(0.8)),style:StrokeStyle(lineWidth:1.5,dash:[4,4]))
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
                            map.waypoint=center+SIMD2((Double(v.location.x)-Double(g.size.width)/2)/scale,(Double(v.location.y)-Double(g.size.height)/2)/scale)
                        }
                        panStart=nil
                    })
                HStack{
                    VStack(alignment:.leading,spacing:3){Text("NEW YORK / ATLAS").font(.headline);Text("Offline · tap waypoint · drag map").font(.caption2)}
                    Spacer()
                    Button{scale=max(0.015,scale/1.5)}label:{Image(systemName:"minus.magnifyingglass")}
                    Button{scale=min(2,scale*1.5)}label:{Image(systemName:"plus.magnifyingglass")}
                    Button{center=SIMD2(pose.x,pose.z)}label:{Image(systemName:"location.fill")}
                    Button{map.waypoint=nil}label:{Image(systemName:"flag.slash")}
                    Button(action:close){Image(systemName:"xmark.circle.fill")}
                }.padding(12).background(.black.opacity(0.8)).buttonStyle(.bordered).padding()
                VStack{Spacer();HStack{Text("NYC Open Data · © OpenStreetMap contributors");Spacer();if let target=map.waypoint{Text("\(Int(simd_length(target-SIMD2(pose.x,pose.z)))) m straight-line")}}.font(.caption2).padding(8).background(.black.opacity(0.7))}.allowsHitTesting(false)
            }
        }.foregroundColor(.white).preferredColorScheme(.dark)
    }
}
