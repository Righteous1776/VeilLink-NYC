import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Independent indexed asset ABI. No legacy mesh replacement until the
/// texture/material, pivot, admission and visual gates are satisfied.
enum V14IndexedVehicle {
    enum Fault: Error { case invalid(String) }
    struct Index: Decodable {
        struct Geometry: Decodable { let path,sha256:String; let bytes:Int }
        struct Stream: Decodable { let format:String; let components,count,offset,bytes:Int }
        struct Primitive: Decodable {
            let attributes:[String:Int]
            let index:Int?
            let vertexCount,indexCount,triangles:Int
            let material:Int?
        }
        struct Mesh: Decodable { let primitives:[Primitive] }
        struct Node: Decodable {
            let name:String?
            let mesh:Int?
            let children:[Int]?
            let matrix,translation,rotation,scale:[Double]?
        }
        let schema,source,sourceSHA256,sourceUnits,sourceUp,sourceForward:String
        let geometry:Geometry
        let triangles:Int
        let streams:[Stream]
        let meshes:[Mesh]
        let nodes:[Node]
        let sceneRoots:[Int]
    }
    struct Candidate {
        let index:Index
        let geometry:Data
        let indexData:Data // Retain complete authored material/image/texture metadata.
    }
    private static let maxGeometry=64*1024*1024,maxIndex=4*1024*1024
    private static func require(_ valid:Bool,_ message:String)throws{
        if !valid{throw Fault.invalid(message)}
    }
    private static func hashString(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func word(_ data:Data,_ offset:Int)->UInt32{
        data.withUnsafeBytes{UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:offset,as:UInt32.self))}
    }
    /// Digest closure is injected for portable regression fixtures; production
    /// file opening below always uses SHA-256 on Apple platforms.
    static func validate(indexData:Data,geometry:Data,expectedIndexHash:String,digest:(Data)->String)throws->Candidate{
        try require(indexData.count>0 && indexData.count<=maxIndex,"index extent")
        try require(hashString(expectedIndexHash) && digest(indexData)==expectedIndexHash,"index SHA256")
        let j=try JSONDecoder().decode(Index.self,from:indexData)
        try require(j.schema=="nyc-indexed-vehicle.v1" && j.sourceUnits=="meters" && j.sourceUp=="+Y" && j.sourceForward=="+Z","schema/axes")
        try require(hashString(j.sourceSHA256) && hashString(j.geometry.sha256),"hash format")
        try require(j.geometry.path=="lod0.meshbin" || j.geometry.path=="lod1.meshbin" || j.geometry.path=="lod2.meshbin","geometry path")
        try require(j.geometry.bytes==geometry.count && geometry.count>0 && geometry.count<=maxGeometry && digest(geometry)==j.geometry.sha256,"geometry extent/hash")
        let raw=try JSONSerialization.jsonObject(with:indexData) as? [String:Any]
        guard let materials=raw?["materials"] as? [[String:Any]],materials.count<=256 else{throw Fault.invalid("materials")}
        try require(!j.streams.isEmpty && j.streams.count<=8192 && !j.meshes.isEmpty && j.meshes.count<=512 && !j.nodes.isEmpty && j.nodes.count<=1024,"table count")
        var end=0
        for s in j.streams{
            try require(s.count>0 && s.count<=3_000_000 && (1...4).contains(s.components) && s.offset>=end && s.offset%4==0,"stream layout")
            let size=s.count*s.components*4
            try require(s.bytes==size && s.offset<=geometry.count && size<=geometry.count-s.offset,"stream extent")
            end=s.offset+size
            try require(s.format=="float32" || (s.format=="uint32" && s.components==1),"stream format")
            if s.format=="float32" {
                for i in stride(from:s.offset,to:end,by:4){try require(Float(bitPattern:word(geometry,i)).isFinite,"nonfinite stream")}
            }
        }
        var meshTriangles=[Int]()
        for m in j.meshes{
            try require(!m.primitives.isEmpty && m.primitives.count<=256,"primitive count")
            var count=0
            for q in m.primitives{
                try require(q.vertexCount>0 && q.vertexCount<=3_000_000 && q.indexCount>0 && q.indexCount<=9_000_000 && q.indexCount%3==0 && q.triangles==q.indexCount/3,"primitive counts")
                guard let pos=q.attributes["POSITION"],j.streams.indices.contains(pos),j.streams[pos].components==3 else{throw Fault.invalid("position")}
                for (key,i) in q.attributes{
                    try require(!key.isEmpty && j.streams.indices.contains(i),"attribute index")
                    let s=j.streams[i]
                    try require(s.format=="float32" && s.count==q.vertexCount,"attribute format/count")
                }
                if let ix=q.index{
                    try require(j.streams.indices.contains(ix),"index reference")
                    let s=j.streams[ix]
                    try require(s.format=="uint32" && s.count==q.indexCount,"index stream")
                    for i in stride(from:s.offset,to:s.offset+s.bytes,by:4){try require(word(geometry,i)<UInt32(q.vertexCount),"vertex index")}
                }else{try require(q.vertexCount==q.indexCount,"nonindexed extent")}
                if let mi=q.material{try require(materials.indices.contains(mi),"material reference")}
                count+=q.triangles
                try require(count<=1_000_000,"mesh triangle budget")
            }
            meshTriangles.append(count)
        }
        var parents=Array(repeating:0,count:j.nodes.count)
        for n in j.nodes{
            for (values,length) in [(n.matrix,16),(n.translation,3),(n.rotation,4),(n.scale,3)]{
                if let values{try require(values.count==length && values.allSatisfy{$0.isFinite && abs($0)<=1e6},"node transform")}
            }
            if let mi=n.mesh{try require(j.meshes.indices.contains(mi),"node mesh")}
            for child in n.children ?? []{
                try require(j.nodes.indices.contains(child),"child reference")
                parents[child]+=1;try require(parents[child]==1,"multiple parents")
            }
        }
        var visited=Set<Int>(),triangles=0
        func walk(_ i:Int,_ depth:Int)throws{
            try require(j.nodes.indices.contains(i) && depth<=64 && visited.insert(i).inserted,"cycle or duplicate root")
            let n=j.nodes[i]
            if let mi=n.mesh{triangles+=meshTriangles[mi];try require(triangles<=1_000_000,"scene budget")}
            for child in n.children ?? []{try walk(child,depth+1)}
        }
        try require(!j.sceneRoots.isEmpty,"empty scene")
        for root in j.sceneRoots{
            try require(j.nodes.indices.contains(root) && parents[root]==0,"root parent")
            try walk(root,0)
        }
        try require(triangles==j.triangles && triangles>0,"scene triangle total")
        return Candidate(index:j,geometry:geometry,indexData:indexData)
    }
    /// The production SUV binding is pinned only for its existing authored LOD2.
    /// Keep all prior families' LOD policy and reject unqualified SUV variants.
    static func supportsIdentity(vehicle:String,lod:Int)->Bool{
        if vehicle=="suv"{return lod==2}
        return ["family-sedan","city-bicycle","sport-motorcycle","light-helicopter","yellow-taxi","city-bus"].contains(vehicle) && (0...2).contains(lod)
    }
    #if canImport(CryptoKit)
    private static func digest(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    static func open(root:URL,vehicle:String,lod:Int,expectedIndexHash:String)throws->Candidate{
        try require(supportsIdentity(vehicle:vehicle,lod:lod),"vehicle/LOD")
        let folder=root.appendingPathComponent(vehicle,isDirectory:true)
        let indexURL=folder.appendingPathComponent("lod\(lod).json"),geometryURL=folder.appendingPathComponent("lod\(lod).meshbin")
        func read(_ u:URL,_ cap:Int)throws->Data{
            let info=try u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            try require(info.isRegularFile==true && (info.fileSize ?? 0)>0 && (info.fileSize ?? 0)<=cap,"file extent")
            return try Data(contentsOf:u,options:.mappedIfSafe)
        }
        let candidate=try validate(indexData:read(indexURL,maxIndex),geometry:read(geometryURL,maxGeometry),expectedIndexHash:expectedIndexHash,digest:digest)
        try require(candidate.index.geometry.path=="lod\(lod).meshbin" && candidate.index.source=="\(vehicle)/lod\(lod).glb","asset identity")
        return candidate
    }
    #endif
}
