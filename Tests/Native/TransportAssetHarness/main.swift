import Foundation
struct Manifest:Decodable {
    struct Record:Decodable {
        let id,source,sourceSHA256,geometry,index,geometrySHA256,indexSHA256:String
        let lod,geometryBytes,triangles,textureRefs:Int
        let nodeNames,authoredMotionCandidates:[String]
    }
    let records:[Record]
}
func digest(_ url:URL)throws->String {
    let proc=Process()
    proc.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    proc.arguments=[url.path]
    let pipe=Pipe()
    proc.standardOutput=pipe
    try proc.run()
    let data=pipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    guard proc.terminationStatus==0,let result=String(data:data,encoding:.utf8)?.split(separator:" ").first else {
        throw V14IndexedVehicle.Fault.invalid("digest")
    }
    return String(result)
}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let manifest=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:root.appendingPathComponent("CONVERSION_MANIFEST.json")))
let sceneMode=CommandLine.arguments.dropFirst(2).first=="scenes"
precondition(manifest.records.count==(sceneMode ? 38:28) && Set(manifest.records.map(\.id)).count==(sceneMode ? 18:10))
for record in manifest.records {
    let i=root.appendingPathComponent(record.index)
    let g=root.appendingPathComponent(record.geometry)
    let index=try Data(contentsOf:i)
    let geometry=try Data(contentsOf:g)
    let ih=try digest(i),gh=try digest(g)
    precondition(ih==record.indexSHA256 && gh==record.geometrySHA256 && geometry.count==record.geometryBytes)
    let candidate=try V14IndexedVehicle.validate(indexData:index,geometry:geometry,expectedIndexHash:ih,digest:{data in
        if data==index {return ih}
        if data==geometry{return gh}
        return ""
    })
    precondition(candidate.index.triangles==record.triangles && candidate.index.sourceSHA256==record.sourceSHA256)
    print("V15_TRANSPORT_NATIVE",record.id,record.lod,record.triangles,"triangles",record.authoredMotionCandidates)
}
print("V15_INDEXED_NATIVE PASS",manifest.records.count,"variants")
