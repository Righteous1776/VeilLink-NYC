import Foundation

/// A single immutable heightfield cell generated from verified samples.
/// Rendering and contact triangles share the same index topology and Float32
/// vertices. No independent collision interpolation, no invented missing nodes.
/// Bare-earth survey coverage is not a land or road classification.
struct V15IndexedTerrain {
    enum Invalid:Error{case mask,coordinate}
    enum Usage {case surveyPreview,classifiedGround}
    let x,z,spacing:Int
    let vertices:[SIMD3<Float>]
    let indices:[UInt16]
    let omittedQuads:Int
    let usage:Usage
    var triangleCount:Int{indices.count/3}
    var bytes:Int{vertices.count*MemoryLayout<SIMD3<Float>>.stride+indices.count*2}
    init(tile:V15ElevationTile,allowedQuads:[Bool]?=nil)throws{
        let n=tile.count,side=n-1
        if let mask=allowedQuads,mask.count != side*side{throw Invalid.mask}
        x=tile.cellX;z=tile.cellZ;spacing=tile.spacing
        usage=allowedQuads == nil ? .surveyPreview:.classifiedGround
        var v=[SIMD3<Float>](),valid=[Bool]()
        v.reserveCapacity(n*n);valid.reserveCapacity(n*n)
        for j in 0..<n{for i in 0..<n{
            let h=tile.node(column:i,row:j)
            // Unreferenced placeholders never form a triangle.
            v.append(SIMD3(Float(i*spacing),Float(h ?? 0),Float(j*spacing)))
            valid.append(h != nil)
        }}
        var ids=[UInt16](),omitted=0
        ids.reserveCapacity(side*side*6)
        for j in 0..<side{for i in 0..<side{
            let a=j*n+i,b=a+1,c=a+n,d=c+1
            guard allowedQuads?[j*side+i] != false,valid[a],valid[b],valid[c],valid[d] else{omitted+=1;continue}
            ids.append(contentsOf:[UInt16(a),UInt16(d),UInt16(b),UInt16(a),UInt16(c),UInt16(d)])
        }}
        vertices=v;indices=ids;omittedQuads=omitted
    }
    /// Render ABI: local xyz and caller-provided legacy packed RGB.
    /// Caller uses original material assignment; this is not a road replacement.
    func renderVertices(rgb:UInt32)->[SIMD4<Float>]{
        precondition(rgb<=0xffffff)
        return vertices.map{SIMD4($0.x,$0.y,$0.z,Float(rgb))}
    }
    /// Native contact adapter must require a classified ground mask, not a
    /// bare-earth preview. World integer metre positions are exact in this range.
    func worldTriangles()->[SIMD3<Float>]{
        let ox=Float(x*64),oz=Float(z*64)
        return indices.map{let p=vertices[Int($0)];return SIMD3(p.x+ox,p.y,p.z+oz)}
    }
    func classifiedContactVertices()->[SIMD3<Float>]?{
        guard usage == .classifiedGround else{return nil}
        return worldTriangles()
    }
}

/// Worker-side bounded mesh cache. Call serially on the asset worker; no
/// filesystem access or mesh generation is performed on the render thread.
/// Only survey previews are cached here. Classification is a separate input.
final class V15TerrainMeshCache{
    private let atlas:V15ElevationAtlas,budget:Int
    private var order=[V15ElevationAtlas.Key]()
    private var items=[V15ElevationAtlas.Key:V15IndexedTerrain]()
    private(set) var residentBytes=0
    var residentCells:Int{items.count}
    init(atlas:V15ElevationAtlas,budget:Int=4*1024*1024){
        precondition(budget>0 && budget<=32*1024*1024)
        self.atlas=atlas;self.budget=budget
    }
    func preview(x:Int,z:Int)throws->V15IndexedTerrain?{
        let key=V15ElevationAtlas.Key(x:x,z:z)
        if let mesh=items[key]{order.removeAll{$0==key};order.append(key);return mesh}
        guard let tile=try atlas.surveyedTile(x:x,z:z) else{return nil}
        let mesh=try V15IndexedTerrain(tile:tile)
        guard mesh.bytes<=budget else{return nil}
        while residentBytes+mesh.bytes>budget,let old=order.first{
            order.removeFirst()
            if let item=items.removeValue(forKey:old){residentBytes-=item.bytes}
        }
        items[key]=mesh;order.append(key);residentBytes+=mesh.bytes
        return mesh
    }
    func trim(){items.removeAll();order.removeAll();residentBytes=0}
}
