import Foundation
import simd

/// Called exclusively by the renderer owner. A cell is physics-ready only
/// after both verified resource packs have delivered its data (including
/// explicitly empty cells). Retains no raw pointers into Swift arrays.
final class V8PhysicsBridge {
    private var installed = Set<V8CellID>()
    func reconcile(world:OpaquePointer,massing:[V8LineChunk],ground:[V8LineChunk]) -> String? {
        let m=Dictionary(uniqueKeysWithValues:massing.map{($0.id,$0)})
        let g=Dictionary(uniqueKeysWithValues:ground.map{($0.id,$0)})
        let ready=Set(m.keys).intersection(g.keys)
        for id in installed.subtracting(ready) {
            nyc_world_remove_physics_cell(world,id.x,id.z)
            installed.remove(id)
        }
        var error:String?
        for id in ready.subtracting(installed).sorted(by:{ $0.x == $1.x ? $0.z < $1.z : $0.x < $1.x }) {
            guard let masses=m[id],let surface=g[id] else { continue }
            var boxes=[NYCObstacle]()
            var air=[NYCAirObstacle]()
            for i in stride(from:0,to:masses.vertices.count,by:3) {
                let p=masses.vertices[i],d=masses.vertices[i+1]
                if p.w<6 {air.append(NYCAirObstacle(x:p.x,z:p.z,halfX:d.x*0.5,halfZ:d.z*0.5,yaw:d.w,minY:p.y-d.y*0.5,maxY:p.y+d.y*0.5))}
                // Only original massing that intersects the vehicle height.
                if p.w<6 && p.y-d.y*0.5<2 && p.y+d.y*0.5>0.35 {
                    boxes.append(NYCObstacle(x:p.x,z:p.z,halfX:d.x*0.5,halfZ:d.z*0.5,yaw:d.w))
                }
            }
            var tris=[NYCGroundTriangle]()
            let ox=Float(id.x)*64,oz=Float(id.z)*64
            for i in stride(from:0,to:surface.vertices.count,by:3) {
                let a=surface.vertices[i],b=surface.vertices[i+1],c=surface.vertices[i+2]
                // Ground-level approximation; do not classify elevated
                // landmarks or bridge decks as driveable surfaces.
                guard [a.y,b.y,c.y].allSatisfy({$0 >= -0.1 && $0 <= 0.5}) else { continue }
                let u=SIMD3(b.x-a.x,b.y-a.y,b.z-a.z),w=SIMD3(c.x-a.x,c.y-a.y,c.z-a.z)
                let n=simd_cross(u,w)
                guard abs(n.y)>0.0001,abs(n.y)>=simd_length(n)*0.85 else { continue }
                tris.append(NYCGroundTriangle(ax:a.x+ox,ay:a.y,az:a.z+oz,bx:b.x+ox,by:b.y,bz:b.z+oz,cx:c.x+ox,cy:c.y,cz:c.z+oz))
            }
            let ok=boxes.withUnsafeBufferPointer { bp in
                tris.withUnsafeBufferPointer { tp in
                    nyc_world_set_physics_cell(world,id.x,id.z,bp.baseAddress,UInt32(bp.count),tp.baseAddress,UInt32(tp.count))
                }
            }
            let airOK=ok != 0 ? air.withUnsafeBufferPointer{nyc_world_set_air_cell(world,id.x,id.z,$0.baseAddress,UInt32($0.count))}:0
            if ok != 0 && airOK != 0 { installed.insert(id) } else {nyc_world_remove_physics_cell(world,id.x,id.z); error="Physics cell rejected: \(id.x),\(id.z)" }
        }
        return error
    }
}
