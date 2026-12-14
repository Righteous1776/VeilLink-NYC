import Foundation

enum V15TerrainMapMode:String,CaseIterable {
    case street,elevation,contours,relief
}

/// Bounded immutable map viewport. All positions are in existing NYC world metres.
struct V15TerrainMapRequest:Equatable {
    static let count=33
    let x,z,step:Double
    init?(x:Double,z:Double,width:Double,height:Double,scale:Double){
        guard x.isFinite,z.isFinite,abs(x)<=100000,abs(z)<=100000,
              width.isFinite,height.isFinite,width>0,height>0,width<=10000,height<=10000,
              scale.isFinite,scale>=0.015,scale<=2 else{return nil}
        self.x=x;self.z=z;step=max(1,max(width,height)/scale/Double(Self.count-1))
    }
    var minX:Double{x-step*16}
    var minZ:Double{z-step*16}
}
struct V15TerrainMapFrame {
    struct Cell {
        let x,z,height,light:Double
    }
    struct Line {
        let a,b:SIMD2<Double>
        let elevation:Double
    }
    let request:V15TerrainMapRequest
    let cells:[Cell]
    let lines:[Line]
    let interval:Double
    let centerHeight:Double?
    let coveredNodes:Int
    let relief:V15ReliefSurface
    static func build(request r:V15TerrainMapRequest,heights h:[Double?])->Self?{
        let n=V15TerrainMapRequest.count
        guard h.count==n*n,h.allSatisfy({v in v.map{$0.isFinite && abs($0)<=10000} ?? true}) else{return nil}
        let valid=h.compactMap{$0}
        let span=(valid.max() ?? 0)-(valid.min() ?? 0)
        // At most roughly 12 contour levels in each viewport; stable multiples of 5 m.
        let interval=max(5,ceil(span/60)*5,ceil(r.step/50)*5)
        var cells=[Cell](),lines=[Line]()
        for j in 0..<(n-1){for i in 0..<(n-1){
            let k=j*n+i
            guard let a=h[k],let b=h[k+1],let c=h[k+n],let d=h[k+n+1] else{continue}
            let x=r.minX+Double(i)*r.step,z=r.minZ+Double(j)*r.step
            let gx=(b+d-a-c)/(2*r.step),gz=(c+d-a-b)/(2*r.step)
            let light=max(0,min(1,0.5+(gx+gz)*0.45/sqrt(1+gx*gx+gz*gz)))
            cells.append(.init(x:x,z:z,height:(a+b+c+d)/4,light:light))
            let p=[SIMD2(x,z),SIMD2(x+r.step,z),SIMD2(x,z+r.step),SIMD2(x+r.step,z+r.step)]
            let heights=[a,b,c,d]
            for tri in [[0,1,3],[0,3,2]]{
                let v=tri.map{heights[$0]}
                let first=Int(ceil(v.min()!/interval)),last=Int(floor(v.max()!/interval))
                guard first<=last else{continue}
                for level in first...last{
                    let y=Double(level)*interval
                    var intersections=[SIMD2<Double>]()
                    for e in 0..<3{
                        let f=(e+1)%3
                        // Half-open rule avoids dividing flat edges and duplicated vertices.
                        if (v[e]<y) != (v[f]<y){
                            let t=(y-v[e])/(v[f]-v[e])
                            intersections.append(p[tri[e]]+(p[tri[f]]-p[tri[e]])*t)
                        }
                    }
                    if intersections.count==2,intersections[0] != intersections[1],lines.count<32768{
                        lines.append(.init(a:intersections[0],b:intersections[1],elevation:y))
                    }
                }
            }
        }}
        guard let relief=V15ReliefSurface(minX:r.minX,minZ:r.minZ,step:r.step,count:n,nodes:h)
        else{return nil}
        return Self(request:r,cells:cells,lines:lines,interval:interval,
                    centerHeight:h[16*n+16],coveredNodes:valid.count,relief:relief)
    }
}


/// A map-only orthographic camera. It never modifies the survey or world physics.
struct V15ReliefCamera: Equatable {
    let yaw, tilt: Double
    init(yaw: Double = 0, tilt: Double = 45) {
        self.yaw = yaw.isFinite ? yaw.truncatingRemainder(dividingBy: 360) : 0
        self.tilt = tilt.isFinite ? min(70, max(0, tilt)) : 45
    }
    private var radians: Double { yaw * .pi / 180 }
    private var incline: Double { tilt * .pi / 180 }
    func rotate(_ p: SIMD2<Double>) -> SIMD2<Double> {
        let c = cos(radians), s = sin(radians)
        return .init(c*p.x-s*p.y, s*p.x+c*p.y)
    }
    func project(_ p: SIMD3<Double>, center: SIMD2<Double>, datum: Double, scale: Double) -> SIMD3<Double> {
        let q = rotate(.init(p.x-center.x,p.z-center.y)), height = p.y-datum
        let c = cos(incline), s = sin(incline)
        return .init(q.x*scale,(q.y*c-height*s)*scale,q.y*s+height*c)
    }
    /// Inverse of the reference plane, for panning only; terrain selection uses triangles.
    func unprojectPlane(_ delta: SIMD2<Double>, scale: Double) -> SIMD2<Double> {
        guard scale.isFinite, scale>0 else { return .zero }
        let q = SIMD2(delta.x/scale,delta.y/(scale*cos(incline)))
        let c = cos(radians), s = sin(radians)
        return .init(c*q.x+s*q.y,-s*q.x+c*q.y)
    }
    /// Conservative square viewport covering the rotated, tilted reference plane.
    func viewport(width:Double,height:Double)->Double{
        guard width.isFinite,height.isFinite,width>0,height>0 else{return 0}
        let q=height/cos(incline),c=abs(cos(radians)),s=abs(sin(radians))
        return max(width*c+q*s,width*s+q*c)
    }
}

struct V15ReliefTriangle {
    let a,b,c: SIMD3<Double>
    let light: Double
    var height: Double { (a.y+b.y+c.y)/3 }
}

struct V15ReliefSurface {
    struct Projected {
        let triangle: V15ReliefTriangle
        let a,b,c: SIMD3<Double>
        let index: Int
        var depth: Double { (a.z+b.z+c.z)/3 }
        func intersection(_ p: SIMD2<Double>) -> (world:SIMD3<Double>,depth:Double)? {
            let u=SIMD2(b.x-a.x,b.y-a.y), v=SIMD2(c.x-a.x,c.y-a.y)
            let q=p-SIMD2(a.x,a.y)
            let determinant=u.x*v.y-u.y*v.x
            guard abs(determinant)>1e-10 else { return nil }
            let s=(q.x*v.y-q.y*v.x)/determinant
            let t=(u.x*q.y-u.y*q.x)/determinant
            guard s>=(-1e-9),t>=(-1e-9),s+t<=1+1e-9 else {return nil}
            let weights=SIMD3(1-s-t,s,t)
            return (triangle.a*weights.x+triangle.b*weights.y+triangle.c*weights.z,
                    a.z*weights.x+b.z*weights.y+c.z*weights.z)
        }
    }
    let minX,minZ,step: Double
    let count: Int
    let nodes:[Double?]
    let triangles:[V15ReliefTriangle]
    let datum:Double
    init?(minX:Double,minZ:Double,step:Double,count:Int,nodes:[Double?]) {
        guard minX.isFinite,minZ.isFinite,step.isFinite,step>0,step<=100000,
              (2...65).contains(count),nodes.count==count*count,
              nodes.allSatisfy({$0.map{$0.isFinite && abs($0)<=10000} ?? true}) else{return nil}
        self.minX=minX;self.minZ=minZ;self.step=step;self.count=count;self.nodes=nodes
        let values=nodes.compactMap{$0}
        datum=values.isEmpty ? 0:values.reduce(0,+)/Double(values.count)
        var ts=[V15ReliefTriangle]()
        ts.reserveCapacity((count-1)*(count-1)*2)
        for j in 0..<count-1 { for i in 0..<count-1 {
            let k=j*count+i
            // A missing corner suppresses the complete quad. No invented relief.
            guard let a=nodes[k],let b=nodes[k+1],let c=nodes[k+count],let d=nodes[k+count+1] else{continue}
            let x=minX+Double(i)*step,z=minZ+Double(j)*step
            let p=SIMD3(x,a,z),q=SIMD3(x+step,b,z),r=SIMD3(x,c,z+step),s=SIMD3(x+step,d,z+step)
            let gx=(b+d-a-c)/(2*step),gz=(c+d-a-b)/(2*step)
            let light=min(1,max(0,0.5+(gx+gz)*0.45/sqrt(1+gx*gx+gz*gz)))
            ts.append(.init(a:p,b:q,c:s,light:light));ts.append(.init(a:p,b:s,c:r,light:light))
        }}
        triangles=ts
    }
    /// Piecewise triangle height for drawing the map overlays only. The exact
    /// tap readout is independently queried from the original elevation atlas.
    func height(_ p:SIMD2<Double>)->Double?{
        guard p.x.isFinite,p.y.isFinite else{return nil}
        let x=(p.x-minX)/step,z=(p.y-minZ)/step,last=Double(count-1)
        guard x>=0,z>=0,x<=last,z<=last else{return nil}
        let i=min(count-2,Int(floor(x))),j=min(count-2,Int(floor(z)))
        let k=j*count+i,u=x-Double(i),v=z-Double(j)
        guard let a=nodes[k],let b=nodes[k+1],let c=nodes[k+count],let d=nodes[k+count+1] else{return nil}
        if u>=v{return a+(b-a)*u+(d-b)*v}
        return a+(d-c)*u+(c-a)*v
    }
    func projected(camera:V15ReliefCamera,center:SIMD2<Double>,scale:Double)->[Projected]{
        guard scale.isFinite,scale>0 else{return []}
        return triangles.enumerated().map{(i,t) in
            Projected(triangle:t,a:camera.project(t.a,center:center,datum:datum,scale:scale),
                      b:camera.project(t.b,center:center,datum:datum,scale:scale),
                      c:camera.project(t.c,center:center,datum:datum,scale:scale),index:i)
        }.sorted{a,b in a.depth==b.depth ? a.index<b.index:a.depth<b.depth}
    }
    func pick(_ screen:SIMD2<Double>,camera:V15ReliefCamera,center:SIMD2<Double>,scale:Double)->SIMD2<Double>?{
        guard screen.x.isFinite,screen.y.isFinite else{return nil}
        var best:(world:SIMD3<Double>,depth:Double)?
        for t in projected(camera:camera,center:center,scale:scale){
            if let q=t.intersection(screen),best.map({q.depth>$0.depth}) ?? true{best=q}
        }
        return best.map{SIMD2($0.world.x,$0.world.z)}
    }
}
