import Foundation

/// Worker-owned adapter: one verified aligned cell becomes the same immutable
/// V8LineChunk representation consumed by the existing Metal static renderer.
/// Candidate-only. No automatic replacement of the city's other layers.
struct V15PreparedGround {
    enum Invalid:Error{case material,geometry,attributes,budget}
    let render:V8LineChunk
    let contactVertices:[SIMD3<Float>]
    let sourceGeometrySHA256:String
    let contactTriangles:Int
    let residentBytes:Int
    init(cell:V15AlignedGroundCell,sourceMaterials:[V11MaterialDescriptor],maxBytes:Int=8*1024*1024)throws{
        guard !sourceMaterials.isEmpty,sourceMaterials.count<=65535,sourceMaterials.allSatisfy(\.valid) else{throw Invalid.material}
        guard (-8...7).contains(cell.x),(-8...7).contains(cell.z),!cell.worldVertices.isEmpty,
              cell.worldVertices.count%3==0,cell.worldVertices.count/3<=131072,
              cell.geometrySHA256.utf8.count==64,cell.geometrySHA256.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{throw Invalid.geometry}
        let n=cell.worldVertices.count
        let need=n*16+n/3*2+n*12+n*16
        guard maxBytes>0,maxBytes<=32*1024*1024,need<=maxBytes else{throw Invalid.budget}
        let allowed:Set<String>=["road-surface","sidewalk","curb","park-paving","park-lawn"]
        var vertices=[SIMD4<Float>](),ids=[UInt16](),attrs=Data(),contact=[SIMD3<Float>]()
        vertices.reserveCapacity(n);ids.reserveCapacity(n/3);attrs.reserveCapacity(n*12);contact.reserveCapacity(n)
        var cursor=0
        let ox=Float(cell.x*64),oz=Float(cell.z*64)
        for p in cell.pages{
            guard !p.vertices.isEmpty,p.vertices.count%3==0,p.vertices.count/3<=16000,p.materials.count==p.vertices.count/3,
                  p.attributes.count==p.vertices.count*12,cursor<=n-p.vertices.count else{throw Invalid.geometry}
            try p.attributes.withUnsafeBytes{(raw:UnsafeRawBufferPointer) in
                func word(_ i:Int)->UInt32{
                    UInt32(raw[i]) | UInt32(raw[i+1])<<8 | UInt32(raw[i+2])<<16 | UInt32(raw[i+3])<<24
                }
                for i in stride(from:0,to:raw.count,by:12){
                    let f=word(i),u=Float(bitPattern:word(i+4)),v=Float(bitPattern:word(i+8))
                    let x=f&1023,y=(f>>10)&1023,z=(f>>20)&1023
                    guard x != 512,y != 512,z != 512, (f&0x40000000 != 0) == ((x|y|z) != 0),
                          u.isFinite,v.isFinite,abs(u)<=1000000,abs(v)<=1000000,
                          f&0x80000000 != 0 || (u==0 && v==0) else{throw Invalid.attributes}
                }
            }
            for t in p.materials.indices{
                let id=Int(p.materials[t])
                guard sourceMaterials.indices.contains(id),allowed.contains(sourceMaterials[id].family) else{throw Invalid.material}
                let rgb=Float(sourceMaterials[id].legacyRGB),j=t*3
                for k in j..<j+3{
                    let q=p.vertices[k],w=cell.worldVertices[cursor+k]
                    guard q.w==rgb,(0...64).contains(q.x),(0...64).contains(q.z),q.y.isFinite,abs(q.y)<=10000,
                          SIMD3(q.x+ox,q.y,q.z+oz)==w else{throw Invalid.geometry}
                }
                let A=cell.worldVertices[cursor+j],B=cell.worldVertices[cursor+j+1],C=cell.worldVertices[cursor+j+2]
                let u=B-A,v=C-A,det=Double(u.x)*Double(v.z)-Double(u.z)*Double(v.x)
                guard det < -1e-9 else{throw Invalid.geometry}
                // Preserve all aligned visual triangles; select only ordinary
                // road/sidewalk/park surfaces for contact candidates. Curb is
                // explicitly excluded; no water/deck/tunnel classification.
                if sourceMaterials[id].family != "curb"{contact.append(contentsOf:[A,B,C])}
            }
            vertices.append(contentsOf:p.vertices);ids.append(contentsOf:p.materials);attrs.append(p.attributes)
            cursor+=p.vertices.count
        }
        guard cursor==n else{throw Invalid.geometry}
        render=V8LineChunk(id:.init(x:Int32(cell.x),z:Int32(cell.z)),vertices:vertices,materialIDs:ids,materialTable:sourceMaterials,attributes:attrs,revision:"v15-aligned:"+cell.geometrySHA256)
        contactVertices=contact;sourceGeometrySHA256=cell.geometrySHA256;contactTriangles=contact.count/3
        residentBytes=render.residentBytes+contact.count*MemoryLayout<SIMD3<Float>>.stride
    }
}
