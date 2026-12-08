import Foundation

/// Shared geometry contract for future Metal and native collision adapters.
/// Coordinates are local to a 64 m tile, Y is NAVD88 metres.
/// No bridge, tunnel, building, water or unknown surface is synthesized.
struct V15GroundMesh {
    struct Triangle {
        let a,b,c:SIMD3<Double>
        var normal:SIMD3<Double>{
            let u=b-a,v=c-a
            let n=SIMD3(u.y*v.z-u.z*v.y,u.z*v.x-u.x*v.z,u.x*v.y-u.y*v.x)
            return n/sqrt(n.x*n.x+n.y*n.y+n.z*n.z)
        }
    }
    let cellX,cellZ,spacing,count:Int
    let triangles:[Triangle]
    let missingQuads:Int
    private let tile:V15ElevationTile
    init(tile:V15ElevationTile){
        self.tile=tile;cellX=tile.cellX;cellZ=tile.cellZ;spacing=tile.spacing;count=tile.count
        var output=[Triangle](),missing=0
        output.reserveCapacity(2*(count-1)*(count-1))
        let step=Double(spacing)
        for j in 0..<(count-1){for i in 0..<(count-1){
            guard let a=tile.node(column:i,row:j),let b=tile.node(column:i+1,row:j),
                  let c=tile.node(column:i,row:j+1),let d=tile.node(column:i+1,row:j+1) else{missing+=1;continue}
            let x=Double(i)*step,z=Double(j)*step
            let p=SIMD3(x,a,z),q=SIMD3(x+step,b,z),r=SIMD3(x,c,z+step),t=SIMD3(x+step,d,z+step)
            // Counterclockwise as seen from above; shared diagonal p -> t.
            output.append(.init(a:p,b:t,c:q))
            output.append(.init(a:p,b:r,c:t))
        }}
        triangles=output;missingQuads=missing
    }
    /// World-space Float vertices shared by the native collision adapter and future
    /// render upload. Use the same quantized positions, not a second height sampler.
    func worldTriangleVertices()->[SIMD3<Float>]{
        let origin=SIMD3(Double(cellX*64),0,Double(cellZ*64))
        return triangles.flatMap{triangle in
            [triangle.a,triangle.b,triangle.c].map{p in
                let q=p+origin
                return SIMD3(Float(q.x),Float(q.y),Float(q.z))
            }
        }
    }
    /// Height on the identical piecewise-planar mesh, not bilinear DEM interpolation.
    /// At exact grid boundaries try neighboring valid quads rather than inventing ground.
    func height(worldX x:Double,worldZ z:Double)->Double?{
        let u=(x-Double(cellX*64))/Double(spacing),v=(z-Double(cellZ*64))/Double(spacing)
        guard u.isFinite,v.isFinite,u>=0,v>=0,u<=Double(count-1),v<=Double(count-1) else{return nil}
        let i=min(count-2,Int(floor(u))),j=min(count-2,Int(floor(v)))
        var columns=[i],rows=[j]
        if u==Double(i),i>0{columns.append(i-1)}
        if v==Double(j),j>0{rows.append(j-1)}
        for row in rows{for col in columns{
            guard let a=tile.node(column:col,row:row),let b=tile.node(column:col+1,row:row),
                  let c=tile.node(column:col,row:row+1),let d=tile.node(column:col+1,row:row+1) else{continue}
            let fx=u-Double(col),fz=v-Double(row)
            return fx>=fz ? a+(b-a)*fx+(d-b)*fz : a+(d-c)*fx+(c-a)*fz
        }}
        return nil
    }
    /// Exact affine road grade for a segment on the ground mesh; nil at missing endpoints.
    /// Not a road profile or bridge/tunnel classifier.
    func grade(from a:SIMD2<Double>,to b:SIMD2<Double>)->Double?{
        let dx=b.x-a.x,dz=b.y-a.y,length=hypot(dx,dz)
        guard length.isFinite,length>0,let h0=height(worldX:a.x,worldZ:a.y),let h1=height(worldX:b.x,worldZ:b.y) else{return nil}
        return (h1-h0)/length
    }
}
