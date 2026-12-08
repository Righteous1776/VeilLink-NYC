import Foundation
import simd

// Immutable directed road network. Uses the same lanes and Bezier connectors as traffic.
struct V10Route {
    let points:[SIMD2<Double>]
    let cumulative:[Double]
    var length:Double{cumulative.last ?? 0}
    init(_ raw:[SIMD2<Double>]){
        var p=[SIMD2<Double>](),c=[Double]()
        for q in raw {
            if let last=p.last {
                let distance=simd_distance(last,q)
                if distance<0.01{continue}
                c.append((c.last ?? 0)+distance)
            }else{c.append(0)}
            p.append(q)
        }
        points=p;cumulative=c
    }
    struct Projection {
        let along,distance:Double
        let segment:Int
    }
    func project(_ p:SIMD2<Double>,from:Int=0,through:Int?=nil)->Projection?{
        guard points.count>=2,p.x.isFinite,p.y.isFinite else{return nil}
        let lower=max(0,min(from,points.count-2))
        let upper=max(lower,min(through ?? (points.count-2),points.count-2))
        var best:Projection?
        for i in lower...upper {
            let a=points[i],b=points[i+1],v=b-a
            let fraction=max(0,min(1,simd_dot(p-a,v)/max(simd_dot(v,v),1e-12)))
            let distance=simd_distance(p,a+v*fraction)
            if best == nil || distance<best!.distance{
                best=Projection(along:cumulative[i]+fraction*(cumulative[i+1]-cumulative[i]),distance:distance,segment:i)
            }
        }
        return best
    }
    func point(at distance:Double)->SIMD2<Double>{
        guard let first=points.first else{return .zero}
        guard points.count>1 else{return first}
        let d=max(0,min(length,distance))
        var lo=0,hi=points.count-1
        while hi-lo>1{let mid=(hi+lo)/2;if cumulative[mid]<=d{lo=mid}else{hi=mid}}
        let t=(d-cumulative[lo])/max(0.0001,cumulative[hi]-cumulative[lo])
        return points[lo]+(points[hi]-points[lo])*t
    }
    // Sample route tangents over a 24m window, so small successive
    // changes along the original Bezier curve still produce a turn cue.
    func cue(at projection:Projection)->String{
        let remaining=max(0,length-projection.along)
        if remaining<15{return "Destination ahead"}
        var distance=projection.along
        let limit=min(length-5,distance+160)
        while distance<=limit{
            let center=point(at:distance)
            let a=center-point(at:distance-12),b=point(at:distance+12)-center
            if simd_length(a)>2 && simd_length(b)>2{
                let angle=atan2(a.x*b.y-a.y*b.x,simd_dot(a,b))
                if abs(angle) > Double.pi/5{
                    return (angle>0 ? "Bear right":"Bear left")+" in "+String(max(0,Int((distance-projection.along).rounded())))+" m"
                }
            }
            distance+=4
        }
        return "Continue straight"
    }
}
final class V10RoadRouter {
    struct Lane:Decodable{let id:Int;let x,z,dx,dz,length:Double;let links:[Int]
        var start:SIMD2<Double>{SIMD2(x,z)}
        var direction:SIMD2<Double>{SIMD2(dx,dz)}
        func point(_ t:Double)->SIMD2<Double>{start+direction*t}
    }
    struct Curve:Decodable{
        let from,to:Int;let x0,z0,x1,z1,x2,z2,x3,z3:Double
        func point(_ t:Double)->SIMD2<Double>{
            let a=1-t
            return SIMD2(x0,z0)*(a*a*a)+SIMD2(x1,z1)*(3*a*a*t)+SIMD2(x2,z2)*(3*a*t*t)+SIMD2(x3,z3)*(t*t*t)
        }
    }
    struct Index:Decodable{let schema:String;let lanes:[Lane];let curves:[Curve]}
    private struct Edge{let to:Int;let points:[SIMD2<Double>];let length:Double}
    private struct Snap{let lane:Int;let along,distance:Double}
    private struct Entry{let id:Int;let cost:Double}
    private struct Heap{
        var data=[Entry]()
        mutating func push(_ e:Entry){
            data.append(e);var i=data.count-1
            while i>0{let p=(i-1)/2;if data[p].cost<=data[i].cost{break};data.swapAt(i,p);i=p}
        }
        mutating func pop()->Entry?{
            guard !data.isEmpty else{return nil}
            if data.count==1{return data.removeLast()}
            let first=data[0];data[0]=data.removeLast();var i=0
            while i*2+1<data.count{
                var j=i*2+1;if j+1<data.count && data[j+1].cost<data[j].cost{j+=1}
                if data[i].cost<=data[j].cost{break};data.swapAt(i,j);i=j
            }
            return first
        }
    }
    let lanes:[Lane]
    private let edges:[[Edge]]
    static func indexData(directory:URL)throws->Data {
        let url=directory.appendingPathComponent("actors.index.json")
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=32*1024*1024 else{throw V8PackError.invalid("Navigation index size")}
        let data=try Data(contentsOf:url)
        guard data.count==size else{throw V8PackError.invalid("Navigation index changed while loading")}
        return data
    }
    convenience init(directory:URL)throws{
        try self.init(data:Self.indexData(directory:directory))
    }
    convenience init(data:Data)throws{
        try self.init(JSONDecoder().decode(Index.self,from:data))
    }
    init(_ index:Index)throws{
        guard index.schema=="nyc-native-actors.v2",!index.lanes.isEmpty,index.lanes.count<=100_000,index.curves.count<=200_000 else{throw V8PackError.invalid("Navigation schema")}
        let lanes=index.lanes
        var expected=Set<UInt64>()
        func key(_ a:Int,_ b:Int)->UInt64{UInt64(a)<<32|UInt64(b)}
        for (i,l) in lanes.enumerated(){
            guard l.id==i,[l.x,l.z,l.dx,l.dz,l.length].allSatisfy({$0.isFinite}),abs(l.x)<=1e6,abs(l.z)<=1e6,l.length>0,l.length<=10000,abs(simd_length(l.direction)-1)<0.0001,l.links.allSatisfy({lanes.indices.contains($0)}) else{throw V8PackError.invalid("Navigation lane")}
            for link in l.links{guard expected.insert(key(i,link)).inserted else{throw V8PackError.invalid("Duplicate navigation link")}}
        }
        var adjacency=Array(repeating:[Edge](),count:lanes.count)
        for c in index.curves {
            guard lanes.indices.contains(c.from),lanes.indices.contains(c.to),expected.remove(key(c.from,c.to)) != nil,
                  [c.x0,c.z0,c.x1,c.z1,c.x2,c.z2,c.x3,c.z3].allSatisfy({$0.isFinite && abs($0)<=1e6}),
                  simd_distance(c.point(0),lanes[c.from].point(lanes[c.from].length))<0.03,
                  simd_distance(c.point(1),lanes[c.to].start)<0.03 else{throw V8PackError.invalid("Navigation connector")}
            let points=(0...12).map{c.point(Double($0)/12)}
            let length=V10Route(points).length
            adjacency[c.from].append(Edge(to:c.to,points:points,length:length))
        }
        guard expected.isEmpty else{throw V8PackError.invalid("Missing navigation links")}
        self.lanes=lanes;edges=adjacency
    }
    /// Display an authored service leg using the same connector samples as road routing.
    func transitPath(laneIDs:[Int], departure:Double, arrival:Double)->[SIMD2<Double>]? {
        guard (2...512).contains(laneIDs.count),laneIDs.allSatisfy({lanes.indices.contains($0)}),
              let first=laneIDs.first,let last=laneIDs.last,
              (0...lanes[first].length).contains(departure),(0...lanes[last].length).contains(arrival) else{return nil}
        var points=[lanes[first].point(departure)]
        for (from,to) in zip(laneIDs,laneIDs.dropFirst()) {
            guard let connector=edges[from].first(where:{$0.to==to}) else{return nil}
            points.append(contentsOf:connector.points)
        }
        points.append(lanes[last].point(arrival))
        return points
    }
    private func snaps(_ p:SIMD2<Double>)->[Snap]{
        var candidates=[Snap]()
        for l in lanes {
            let along=max(0,min(l.length,simd_dot(p-l.start,l.direction)))
            let distance=simd_distance(p,l.point(along))
            if distance<=70{candidates.append(.init(lane:l.id,along:along,distance:distance))}
        }
        candidates.sort{$0.distance==$1.distance ? $0.lane<$1.lane:$0.distance<$1.distance}
        guard let nearest=candidates.first else{return []}
        return Array(candidates.prefix(12).filter{$0.distance<=nearest.distance+12})
    }
    func route(from start:SIMD2<Double>,to end:SIMD2<Double>)->V10Route?{
        guard [start.x,start.y,end.x,end.y].allSatisfy({$0.isFinite && abs($0)<=1e6}) else{return nil}
        let starts=snaps(start),goals=snaps(end)
        guard !starts.isEmpty,!goals.isEmpty else{return nil}
        let targets=Dictionary(uniqueKeysWithValues:goals.map{($0.lane,$0)})
        var costs=Array(repeating:Double.infinity,count:lanes.count)
        var previous=Array(repeating:-1,count:lanes.count)
        var edgeIndex=Array(repeating:-1,count:lanes.count)
        var seeds=[Int:Snap](),heap=Heap()
        var best=Double.infinity,finish:Int?,finishEdge:Int?,goal:Snap?,direct:Snap?
        for s in starts{
            let l=lanes[s.lane],cost=s.distance*4+l.length-s.along
            costs[s.lane]=cost;seeds[s.lane]=s;heap.push(.init(id:s.lane,cost:cost))
            if let g=targets[s.lane],g.along>=s.along {
                let value=(g.along-s.along)+(s.distance+g.distance)*4
                if value<best{best=value;direct=s;goal=g}
            }
        }
        // Bound worst-case search and reconstruction on mobile. A capped
        // request reports no connected route rather than inventing a shortcut.
        var expanded=0
        while let current=heap.pop(){
            let u=current.id
            if current.cost != costs[u]{continue}
            if current.cost>=best{break}
            expanded+=1
            if expanded>30_000{return nil}
            for (i,e) in edges[u].enumerated(){
                let entry=current.cost+e.length
                if let g=targets[e.to]{
                    let value=entry+g.along+g.distance*4
                    if value<best{best=value;finish=u;finishEdge=i;goal=g;direct=nil}
                }
                let value=entry+lanes[e.to].length
                if value<costs[e.to] && value<best{
                    costs[e.to]=value;previous[e.to]=u;edgeIndex[e.to]=i;heap.push(.init(id:e.to,cost:value))
                }
            }
        }
        guard let goal else{return nil}
        if let direct{return V10Route([lanes[direct.lane].point(direct.along),lanes[goal.lane].point(goal.along)])}
        guard let finish,let finishEdge else{return nil}
        var chain=[finish],cursor=finish
        while previous[cursor]>=0{
            guard chain.count<4096 else{return nil}
            cursor=previous[cursor];chain.append(cursor)
        }
        guard let seed=seeds[cursor] else{return nil}
        chain.reverse()
        var points=[lanes[cursor].point(seed.along),lanes[cursor].point(lanes[cursor].length)]
        for i in 1..<chain.count{
            let u=chain[i-1],v=chain[i]
            points.append(contentsOf:edges[u][edgeIndex[v]].points)
            points.append(lanes[v].point(lanes[v].length))
        }
        points.append(contentsOf:edges[finish][finishEdge].points)
        points.append(lanes[goal.lane].point(goal.along))
        return V10Route(points)
    }
}


// V14: a narrow, conservative corridor around verified game traffic lanes.
// Built once on the asset loader, discarded after filtering tree placements.
struct V14LaneCorridor {
    private struct Cell:Hashable {let x,z:Int}
    private struct Segment {let a,b:SIMD2<Double>}
    private var cells:[Cell:[Segment]]=[:]
    private static let cell=64.0
    static let clearance=1.35
    private struct Input:Decodable {let schema:String;let lanes:[V10RoadRouter.Lane]}
    init(directory:URL)throws {
        let url=directory.appendingPathComponent("actors.index.json")
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=32*1024*1024 else{throw V8PackError.invalid("Lane corridor index size")}
        let input=try JSONDecoder().decode(Input.self,from:Data(contentsOf:url))
        guard input.schema=="nyc-native-actors.v2" else{throw V8PackError.invalid("Lane corridor schema")}
        try self.init(lanes:input.lanes)
    }
    init(lanes:[V10RoadRouter.Lane])throws {
        guard !lanes.isEmpty,lanes.count<=100_000 else{throw V8PackError.invalid("Lane corridor count")}
        var membership=0
        for (i,l) in lanes.enumerated(){
            guard l.id==i,[l.x,l.z,l.dx,l.dz,l.length].allSatisfy({$0.isFinite}),
                  abs(l.x)<=1e6,abs(l.z)<=1e6,l.length>0,l.length<=10000,
                  abs(simd_length(l.direction)-1)<0.0001 else{throw V8PackError.invalid("Lane corridor geometry")}
            let n=max(1,Int(ceil(l.length/32)))
            for j in 0..<n {
                let a=l.point(l.length*Double(j)/Double(n)),b=l.point(l.length*Double(j+1)/Double(n))
                let pad=Self.clearance,c=Self.cell
                for x in Int(floor((min(a.x,b.x)-pad)/c))...Int(floor((max(a.x,b.x)+pad)/c)){
                    for z in Int(floor((min(a.y,b.y)-pad)/c))...Int(floor((max(a.y,b.y)+pad)/c)){
                        membership+=1
                        guard membership<=1_000_000 else{throw V8PackError.invalid("Lane corridor membership budget")}
                        cells[Cell(x:x,z:z),default:[]].append(.init(a:a,b:b))
                    }
                }
            }
        }
    }
    func contains(x:Double,z:Double)->Bool{
        guard x.isFinite,z.isFinite,abs(x)<=1e6,abs(z)<=1e6 else{return false}
        let p=SIMD2(x,z),c=Self.cell
        let id=Cell(x:Int(floor(x/c)),z:Int(floor(z/c)))
        for s in cells[id] ?? [] {
            let v=s.b-s.a,t=max(0,min(1,simd_dot(p-s.a,v)/max(1e-9,simd_dot(v,v))))
            if simd_distance(p,s.a+v*t)<Self.clearance{return true}
        }
        return false
    }
}

// These are game-generated service locations, not MTA geographic records.
struct V14SimulatedBusStop {
    let lane:Int
    let position:SIMD2<Double>
    let heading:Double
    let distanceAlongLane:Double
    // Shared source projection for the map and the world marker. These are
    // simulated stops, not a surveyed or licensed MTA stop inventory.
    static func project(lane:Int,x:Double,z:Double,dx:Double,dz:Double,length:Double,s:Double)throws->Self{
        guard lane>=0,[x,z,dx,dz,length,s].allSatisfy({$0.isFinite}),abs(x)<=1e6,abs(z)<=1e6,
              length>=24,length<=2e6,s>=12,s<=length-12,abs(hypot(dx,dz)-1)<0.0001
        else{throw V8PackError.invalid("Bus stop geometry")}
        let position=SIMD2(x+dx*(s+4.86)-dz*1.45,z+dz*(s+4.86)+dx*1.45)
        guard abs(position.x)<=1e6,abs(position.y)<=1e6 else{throw V8PackError.invalid("Bus stop bounds")}
        return .init(lane:lane,position:position,heading:atan2(-dx,-dz),distanceAlongLane:s)
    }
    private struct Input:Decodable {
        struct Stop:Decodable{let lane:Int;let s:Double}
        let schema:String;let lanes:[V10RoadRouter.Lane];let transitStops:[Stop]?
    }
    static func load(directory:URL)throws->[Self] {
        try load(data:V10RoadRouter.indexData(directory:directory))
    }
    static func load(data:Data)throws->[Self] {
        let input=try JSONDecoder().decode(Input.self,from:data)
        guard input.schema=="nyc-native-actors.v2",input.lanes.count<=100_000 else{throw V8PackError.invalid("Bus stop index schema")}
        let rows=input.transitStops ?? []
        guard rows.count<=input.lanes.count,Set(rows.map(\.lane)).count==rows.count else{throw V8PackError.invalid("Bus stop uniqueness")}
        return try rows.map{row in
            guard input.lanes.indices.contains(row.lane),row.s.isFinite else{throw V8PackError.invalid("Bus stop reference")}
            let l=input.lanes[row.lane]
            guard l.id==row.lane else{throw V8PackError.invalid("Bus stop lane ID")}
            return try project(lane:l.id,x:l.x,z:l.z,dx:l.dx,dz:l.dz,length:l.length,s:row.s)
        }
    }
}
