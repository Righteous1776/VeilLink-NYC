import Foundation

struct V8CellID: Hashable {
    let x: Int32
    let z: Int32
}
// V11 material data is independent of the v1 geometry/GPU ABI.
struct V11MaterialDescriptor:Decodable,Equatable {
    let family:String
    let baseRGB,legacyRGB,emissiveRGB:UInt32
    let roughness,metalness,opacity,alphaTest,emissiveIntensity:Double
    let side:Int
    let transparent,nodeColor,nodeEmission,textureReferenced:Bool
    let parameters:[String:Double]
    var valid:Bool {
        let families=["standard","texture","unresolved-node","prewar","curtain-wall","chrysler-crown","billboard","landmark-weathered","emissive-trim","striped-stack","glass-band","bridge-lamp","sign","urban-water","park-lawn","road-surface","sidewalk","curb","park-paving","borough-land","bulkhead","park-wall"]
        if family=="billboard"{
            guard textureReferenced,!transparent,alphaTest==0,let theme=parameters["themeIndex"],theme.isFinite,(0...5).contains(theme),theme.rounded()==theme else{return false}
        }
        return families.contains(family) && [baseRGB,legacyRGB,emissiveRGB].allSatisfy{$0<=0xffffff}
            && [roughness,metalness,opacity,alphaTest].allSatisfy{$0.isFinite && (0...1).contains($0)}
            && emissiveIntensity.isFinite && (0...10000).contains(emissiveIntensity) && (0...2).contains(side)
            && parameters.count<=64 && parameters.allSatisfy{!$0.key.isEmpty && $0.key.utf8.count<=64 && $0.value.isFinite && abs($0.value)<=Double(0xffffff)}
    }
}
struct V8LineChunk {
    let id: V8CellID
    let vertices: [SIMD4<Float>]
    let materialIDs:[UInt16]
    let materialTable:[V11MaterialDescriptor]
    let attributes:Data
    let revision:String
    // Identity of the immutable descriptor table, scoped to the opened pack.
    let materialRevision:String?
    // Immutable local bounds are built once with the decoded chunk, never
    // by scanning mesh vertices on the render thread for each shadow pass.
    let shadowBounds:(lo:SIMD3<Float>,hi:SIMD3<Float>)?
    init(id:V8CellID,vertices:[SIMD4<Float>],materialIDs:[UInt16]=[],materialTable:[V11MaterialDescriptor]=[],attributes:Data=Data(),revision:String?=nil,materialRevision:String?=nil){
        self.id=id;self.vertices=vertices;self.materialIDs=materialIDs;self.materialTable=materialTable;self.attributes=attributes
        self.revision=revision ?? (vertices.isEmpty ? "empty":UUID().uuidString)
        self.materialRevision=materialTable.isEmpty ? nil:(materialRevision ?? UUID().uuidString)
        var lo=SIMD3<Float>(repeating:.infinity),hi=SIMD3<Float>(repeating:-.infinity)
        var finite = !vertices.isEmpty
        for v in vertices {
            if !v.x.isFinite || !v.y.isFinite || !v.z.isFinite {finite=false;break}
            lo=SIMD3(min(lo.x,v.x),min(lo.y,v.y),min(lo.z,v.z))
            hi=SIMD3(max(hi.x,v.x),max(hi.y,v.y),max(hi.z,v.z))
        }
        shadowBounds=finite ? (lo,hi):nil
    }
    // GPU callers still use geometry bytes. Streaming accounts for the sidecar separately.
    var bytes: Int { vertices.count * MemoryLayout<SIMD4<Float>>.stride }
    var residentBytes:Int {bytes+materialIDs.count*MemoryLayout<UInt16>.stride+attributes.count}
    func material(forTriangle index:Int)->V11MaterialDescriptor? {
        guard materialIDs.indices.contains(index),materialTable.indices.contains(Int(materialIDs[index])) else{return nil}
        return materialTable[Int(materialIDs[index])]
    }
}
