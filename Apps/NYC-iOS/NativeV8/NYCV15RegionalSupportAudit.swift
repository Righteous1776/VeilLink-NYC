import Foundation
import CryptoKit

/// Read-only source-backed support comparison. Terrain, road/sidewalk and
/// emitted horizontal foundation pads retain independent identities.
/// Highest-surface agreement is evidence about the current native query,
/// not permission to select an elevated pad for gameplay. No skirt or
/// building face is ever converted to a support triangle.
enum V15RegionalSupportAudit {
    typealias Catalog=V15RegionalCandidateCatalog
    typealias Key=Catalog.Key
    enum Invalid:Error,Equatable{
        case identity,extent,budget,geometry,native,reference
    }
    enum Layer:Int,CaseIterable,Hashable{case terrain,road,pad}
    struct Probe:Equatable,Hashable {
        let x,z:Double
    }
    struct Heights:Equatable {
        let terrain,road,pad:Double?
        subscript(_ layer:Layer)->Double?{
            switch layer{case .terrain:return terrain;case .road:return road;case .pad:return pad}
        }
        var highest:Double?{[terrain,road,pad].compactMap{$0}.max()}
        var base:Double?{[terrain,road].compactMap{$0}.max()}
        var coverageMask:Int{
            Layer.allCases.reduce(0){mask,layer in self[layer]==nil ? mask:mask|(1<<layer.rawValue)}
        }
    }
    struct CellReport:Codable,Equatable {
        let x,z:Int
        let terrainTriangles,roadTriangles,padTriangles:Int
        let padGroups:Int
        let probes,known,unknown,nativeProbes:Int
        let coverageMasks:[Int]
        let padAboveBase,padBelowBase,padCoincident,padOnly:Int
        let maximumPadSeparation,maximumNativeDelta:Double
        let nonUpwardPads:Int
        let layeredQueries,continuityQueries:Int
        let maximumContinuityDelta:Double
        let combinedNativeAccepted:Bool
        let sourceSemanticSHA256,contactSHA256:String
        let padPrecedenceQualified:Bool
    }
    struct Report:Codable {
        let cells:[CellReport]
        let peakReservation:Int
        let semanticRevision:String
        var probes:Int{cells.reduce(0){$0+$1.probes}}
        var padTriangles:Int{cells.reduce(0){$0+$1.padTriangles}}
        var nativeAccepted:Int{cells.filter(\.combinedNativeAccepted).count}
        let defaultActivation=false
        let padPrecedenceQualified=false
    }
    private struct Triangle {
        let ax,ay,az,bx,by,bz,cx,cy,cz:Float
        var native:NYCGroundTriangle{
            .init(ax:ax,ay:ay,az:az,bx:bx,by:by,bz:bz,cx:cx,cy:cy,cz:cz)
        }
        // Native admission evaluates the Float32 coordinate differences
        // before promoting to Double. Keep the original winding exactly.
        var nativeDet:Double{
            Double(bx-ax)*Double(cz-az)-Double(bz-az)*Double(cx-ax)
        }
        var centroid:Probe{
            .init(x:(Double(ax)+Double(bx)+Double(cx))/3,
                  z:(Double(az)+Double(bz)+Double(cz))/3)
        }
        var xBounds:(Double,Double){(Double(min(ax,min(bx,cx))),Double(max(ax,max(bx,cx))))}
        var zBounds:(Double,Double){(Double(min(az,min(bz,cz))),Double(max(az,max(bz,cz))))}
        func height(_ p:Probe)->Double?{
            let ux=Double(bx)-Double(ax),uz=Double(bz)-Double(az)
            let vx=Double(cx)-Double(ax),vz=Double(cz)-Double(az)
            let determinant=ux*vz-uz*vx
            guard abs(determinant)>1e-9 else{return nil}
            let dx=p.x-Double(ax),dz=p.z-Double(az)
            let b=(dx*vz-dz*vx)/determinant,c=(ux*dz-uz*dx)/determinant
            guard b >= -1e-6,c >= -1e-6,b+c<=1.000001 else{return nil}
            return Double(ay)+b*(Double(by)-Double(ay))+c*(Double(cy)-Double(ay))
        }
    }
    /// Independent exhaustive reference, with a bounded sampling budget.
    /// No synthetic geometry, interpolation between absent triangles or
    /// automatic winding correction is allowed.
    private struct Surface {
        let triangles:[Triangle]
        let key:Key
        init(data:Data,count:Int,key:Key,allowEmpty:Bool)throws{
            guard key.valid,count>=0,count<=131072,(allowEmpty || count>0),
                  data.count==count*36 else{throw Invalid.extent}
            let ox=Double(key.x)*64,oz=Double(key.z)*64
            var result=[Triangle]();result.reserveCapacity(count)
            try data.withUnsafeBytes{raw in
                func f(_ at:Int)->Float{
                    Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:at,as:UInt32.self)))
                }
                for i in 0..<count{
                    let p=i*36
                    let t=Triangle(ax:f(p),ay:f(p+4),az:f(p+8),bx:f(p+12),by:f(p+16),bz:f(p+20),
                                   cx:f(p+24),cy:f(p+28),cz:f(p+32))
                    guard [t.ax,t.ay,t.az,t.bx,t.by,t.bz,t.cx,t.cy,t.cz].allSatisfy(\.isFinite),
                          t.xBounds.0>=ox,t.xBounds.1<=ox+64,
                          t.zBounds.0>=oz,t.zBounds.1<=oz+64,
                          [t.ay,t.by,t.cy].allSatisfy({abs($0)<=10000}),
                          abs(t.nativeDet)>1e-9 else{throw Invalid.geometry}
                    result.append(t)
                }
            }
            triangles=result;self.key=key
        }
        func height(_ point:Probe)->Double?{
            var result:Double?
            for t in triangles{
                if let y=t.height(point){result=max(result ?? y,y)}
            }
            return result
        }
    }
    private static func contains(_ p:Probe,key:Key)->Bool{
        let ox=Double(key.x)*64,oz=Double(key.z)*64
        return p.x>=ox && p.x<ox+64 && p.z>=oz && p.z<oz+64
    }
    private static func probes(_ surfaces:[Surface],key:Key)->[Probe]{
        var result=[Probe](),seen=Set<Probe>()
        func add(_ p:Probe){
            if contains(p,key:key),seen.insert(p).inserted{result.append(p)}
        }
        let x=Double(key.x)*64,z=Double(key.z)*64
        // Grid + both sides of every half-open cell boundary.
        for iz in 0..<8{for ix in 0..<8{
            add(.init(x:x+4+8*Double(ix),z:z+4+8*Double(iz)))
        }}
        for i in 0..<8{
            let m=4+8*Double(i)
            add(.init(x:x+0.001,z:z+m));add(.init(x:x+63.999,z:z+m))
            add(.init(x:x+m,z:z+0.001));add(.init(x:x+m,z:z+63.999))
        }
        // Deterministic stratified source-face centroids; include platform
        // centroids even if their small footprint is missed by the grid.
        for surface in surfaces where !surface.triangles.isEmpty{
            let count=surface.triangles.count
            for i in 0..<min(64,count){
                let index=i*count/min(64,count)
                add(surface.triangles[index].centroid)
            }
        }
        return result
    }
    private static func install(_ triangles:[NYCGroundTriangle],key:Key,world:OpaquePointer)->Bool{
        triangles.withUnsafeBufferPointer{rows in
            nyc_world_set_complete_physics_cell(world,Int32(key.x),Int32(key.z),nil,0,
                rows.baseAddress,UInt32(rows.count),nil,0,1) != 0
        }
    }
    private static func native(_ world:OpaquePointer,_ p:Probe)throws->Double?{
        var y=0.0
        let status=nyc_world_actor_ground(world,p.x,p.z,&y)
        if status==UInt32(NYC_ACTOR_GROUND_SURVEYED){
            guard y.isFinite else{throw Invalid.native}
            return y
        }
        guard status==UInt32(NYC_ACTOR_GROUND_UNKNOWN) else{throw Invalid.native}
        return nil
    }
    private static func compare(_ got:Double?,_ expected:Double?)throws->Double{
        switch (got,expected){
        case (nil,nil):return 0
        case let (g?,e?):
            let delta=abs(g-e)
            guard delta<=1e-6 else{throw Invalid.reference}
            return delta
        default:throw Invalid.reference
        }
    }
    /// Source audit for a bounded visual/contact batch. It measures
    /// independent highest-support parity and overlapping layers, but
    /// leaves all actual pad priority and traversal decisions unqualified.
    static func run(catalog:Catalog,visual:Catalog.ConnectedBatch,
        contact:Catalog.ContactBatch,budget:Int=128*1024*1024)throws->Report{
        guard catalog.matchesContact(contact,to:visual),let revision=contact.semanticRevision,
              !contact.cells.isEmpty,contact.cells.count<=9 else{throw Invalid.identity}
        guard budget>0,budget<=128*1024*1024,contact.reservedBytes>=0,
              contact.reservedBytes<=budget else{throw Invalid.budget}
        var reports=[CellReport](),peak=contact.reservedBytes
        for cell in contact.cells{
            guard let platform=cell.platform,platform.sourceSemanticSHA256==revision,
                  platform.receipt==cell.obstacles.receipt,
                  platform.padTriangles>=0,
                  cell.terrain.triangles+cell.road.contactTriangles+platform.padTriangles<=131072
            else{throw Invalid.identity}
            let key=cell.key
            let count=cell.terrain.triangles+cell.road.contactTriangles+platform.padTriangles
            // One cell at a time, source reference structs, native array
            // copies, native bins plus both isolated native worlds.
            let rowBytes=count*MemoryLayout<Triangle>.stride
            let reserve=rowBytes*5+16*1024*1024+65536
            guard reserve<=budget-contact.reservedBytes else{throw Invalid.budget}
            peak=max(peak,contact.reservedBytes+reserve)
            let terrain=try Surface(data:cell.terrain.contact,count:cell.terrain.triangles,key:key,allowEmpty:false)
            let road=try Surface(data:cell.road.contact,count:cell.road.contactTriangles,key:key,allowEmpty:false)
            let pad=try Surface(data:platform.positions,count:platform.padTriangles,key:key,allowEmpty:true)
            let base=terrain.triangles.map(\.native)+road.triangles.map(\.native)
            let wrongWinding=pad.triangles.filter{$0.nativeDet >= -1e-9}.count
            guard let baseline=nyc_world_create() else{throw Invalid.native}
            defer{nyc_world_destroy(baseline)}
            guard let combined=nyc_world_create() else{throw Invalid.native}
            defer{nyc_world_destroy(combined)}
            guard install(base,key:key,world:baseline) else{throw Invalid.native}
            // Preserve original bytes. A rejection is recorded explicitly;
            // never flip a pad or substitute a flat support to make a pass.
            let layered=base+pad.triangles.map(\.native)
            let accepted=wrongWinding==0 && layered.withUnsafeBufferPointer{rows in
                nyc_world_set_layered_physics_cell(combined,Int32(key.x),Int32(key.z),nil,0,
                    rows.baseAddress,UInt32(rows.count),UInt32(terrain.triangles.count),
                    UInt32(road.triangles.count),UInt32(pad.triangles.count),nil,0) != 0
            }
            var masks=[Int](repeating:0,count:8)
            var above=0,below=0,same=0,only=0,known=0,unknown=0,nativeCount=0
            var separation=0.0,nativeDelta=0.0,continuityDelta=0.0
            var layeredQueries=0,continuityQueries=0
            let points=probes([terrain,road,pad],key:key)
            for point in points{
                let h=Heights(terrain:terrain.height(point),road:road.height(point),pad:pad.height(point))
                masks[h.coverageMask]+=1
                if h.highest != nil{known+=1}else{unknown+=1}
                nativeDelta=max(nativeDelta,try compare(native(baseline,point),h.base))
                nativeCount+=1
                if accepted{
                    nativeDelta=max(nativeDelta,try compare(native(combined,point),h.highest))
                    nativeCount+=1
                    var result=NYCSupportLayers()
                    guard nyc_world_support_layers(combined,point.x,point.z,&result) != 0,
                          Int(result.mask)==h.coverageMask else{throw Invalid.reference}
                    for (value,expected,bit) in [(result.terrain,h.terrain,1),(result.road,h.road,2),(result.pad,h.pad,4)]{
                        nativeDelta=max(nativeDelta,try compare(result.mask&UInt32(bit) != 0 ? value:nil,expected))
                        if let expected{
                            // Probe continuity at each exact authored
                            // support height, even when another layer
                            // overlaps at a different elevation.
                            var selected=NYCSupportChoice()
                            guard nyc_world_resolve_support(combined,point.x,point.z,expected,
                                0.35,0.35,7,UInt32(bit),&selected) != 0,
                                selected.layer==UInt32(bit),
                                abs(selected.height-expected)<=1e-6 else{throw Invalid.reference}
                            continuityDelta=max(continuityDelta,abs(selected.height-expected))
                            continuityQueries+=1
                        }
                    }
                    layeredQueries+=1
                }
                if let p=h.pad{
                    if let b=h.base{
                        let delta=p-b
                        separation=max(separation,abs(delta))
                        if delta>1e-6{above+=1}
                        else if delta < -1e-6{below+=1}
                        else{same+=1}
                    }else{only+=1}
                }
            }
            guard masks.reduce(0,+)==points.count,known+unknown==points.count,
                  masks[0]==unknown,above+below+same+only==masks[4...7].reduce(0,+)
            else{throw Invalid.reference}
            var sha=SHA256()
            for bytes in [cell.terrain.contact,cell.road.contact,platform.positions]{
                var extent=UInt64(bytes.count).littleEndian
                withUnsafeBytes(of:&extent){sha.update(data:Data($0))}
                sha.update(data:bytes)
            }
            reports.append(.init(x:key.x,z:key.z,terrainTriangles:terrain.triangles.count,
                roadTriangles:road.triangles.count,padTriangles:pad.triangles.count,
                padGroups:platform.padGroups.count,probes:points.count,known:known,unknown:unknown,
                nativeProbes:nativeCount,coverageMasks:masks,padAboveBase:above,padBelowBase:below,
                padCoincident:same,padOnly:only,maximumPadSeparation:separation,maximumNativeDelta:nativeDelta,
                nonUpwardPads:wrongWinding,layeredQueries:layeredQueries,continuityQueries:continuityQueries,
                maximumContinuityDelta:continuityDelta,combinedNativeAccepted:accepted,
                sourceSemanticSHA256:revision,contactSHA256:sha.finalize().map{String(format:"%02x",$0)}.joined(),
                padPrecedenceQualified:false))
        }
        return .init(cells:reports,peakReservation:peak,semanticRevision:revision)
    }
}
