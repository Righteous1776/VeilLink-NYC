import Foundation

/// Exact visual-only conversion to the existing flat Metal ABI.
/// The source visual reader must authenticate the input first. No world,
/// player, contact or collision state is modified by this conversion.
enum V15RegionalFoundationIndex {
    enum Invalid:Error,Equatable{case extent,budget,identity}
    private struct Vertex:Hashable{
        let x,y,z,rgb:UInt32
    }
    struct Plan:Equatable{
        let rawBytes,maximumWorkspace:Int
        init(triangles:Int)throws{
            guard (0...131072).contains(triangles) else{throw Invalid.extent}
            rawBytes=triangles*48
            // Bound all scratch buffers, dictionary entries, and the
            // simultaneously retained source. Fall back to exact raw bytes
            // when indexing cannot fit the caller's transient reservation.
            maximumWorkspace=65536+triangles*3*128+rawBytes*3
        }
    }
    struct Output{
        let layer:V15FlatLayer
        let originalBytes:Int
        let usedIndex:Bool
        var savedBytes:Int{originalBytes-layer.renderBytes}
    }
    static func convert(_ visual:V15RegionalFoundationVisual.Visual,budget:Int)throws->Output{
        let r=visual.receipt
        let plan=try Plan(triangles:r.triangles)
        guard r.key.valid,visual.bytes.count==plan.rawBytes,
              r.visualBytes==plan.rawBytes else{throw Invalid.identity}
        guard budget>=plan.rawBytes else{throw Invalid.budget}
        let id=V8CellID(x:Int32(r.key.x),z:Int32(r.key.z))
        func raw()->Output{
            .init(layer:.init(id:id,kind:.foundation,mode:.raw,triangles:r.triangles,
                              vertexCount:r.triangles*3,vertices:visual.bytes,indices:Data()),
                  originalBytes:plan.rawBytes,usedIndex:false)
        }
        guard r.triangles>0,budget>=plan.maximumWorkspace else{return raw()}
        // UInt32 bit identities preserve signed zero and all original
        // Float32 positions and color words. First occurrence defines
        // ordering, independent of Dictionary hash randomization.
        var unique=[Vertex:UInt32]()
        var positions=Data(capacity:plan.rawBytes)
        var corners=[UInt32]()
        corners.reserveCapacity(r.triangles*3)
        unique.reserveCapacity(min(r.triangles*3,65536))
        visual.bytes.withUnsafeBytes{p in
            func word(_ n:Int)->UInt32{
                UInt32(littleEndian:p.loadUnaligned(fromByteOffset:n,as:UInt32.self))
            }
            for i in stride(from:0,to:plan.rawBytes,by:16){
                let key=Vertex(x:word(i),y:word(i+4),z:word(i+8),rgb:word(i+12))
                if let existing=unique[key]{
                    corners.append(existing)
                }else{
                    let next=UInt32(unique.count)
                    unique[key]=next
                    corners.append(next)
                    positions.append(contentsOf:UnsafeRawBufferPointer(rebasing:p[i..<(i+16)]))
                }
            }
        }
        let count=unique.count
        let narrow=count<=65536
        let indexBytes=corners.count*(narrow ? 2:4)
        guard positions.count+indexBytes<plan.rawBytes else{return raw()}
        var indices=Data(capacity:indexBytes)
        if narrow{
            for c in corners{
                var le=UInt16(c).littleEndian
                withUnsafeBytes(of:&le){indices.append(contentsOf:$0)}
            }
        }else{
            for c in corners{
                var le=c.littleEndian
                withUnsafeBytes(of:&le){indices.append(contentsOf:$0)}
            }
        }
        guard indices.count==indexBytes,positions.count==count*16 else{throw Invalid.identity}
        let layer=V15FlatLayer(id:id,kind:.foundation,mode:narrow ? .index16:.index32,
            triangles:r.triangles,vertexCount:count,vertices:positions,indices:indices)
        return .init(layer:layer,originalBytes:plan.rawBytes,usedIndex:true)
    }
}
