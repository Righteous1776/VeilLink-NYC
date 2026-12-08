import Foundation

enum V15TerrainMapMode:String,CaseIterable {
    case street,elevation,contours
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
        return Self(request:r,cells:cells,lines:lines,interval:interval,centerHeight:h[16*n+16],coveredNodes:valid.count)
    }
}
