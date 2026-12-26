import Foundation
import SceneKit
import UIKit
import CryptoKit

// SceneKit bridge for the isolated railway lab only. The mesh, hierarchy and
// texture references come from the source-pinned V14 indexed geometry ABI.
final class V15RailImportedModel {
    private struct Receipt:Decodable {
        struct File:Decodable {
            let path,sha256:String
            let bytes:Int
        }
        struct Image:Decodable {
            let sourceSHA256,path,sha256:String
            let bytes:Int
            let width,height:Int?
            let sourceMip:Int
        }
        struct Row:Decodable {
            let id,sourceSHA256:String
            let lod,triangles:Int
            let index,geometry:File
            let images:[Image]
        }
        let schema,convertedRun:Int
        let sourceCommit:String
        // Schema 2 is a rebuilt same-source artifact. The historical
        // schema remains readable; no old conversion run is relabelled.
        let producerCommit,conversionManifestSHA256:String?
        let rows:[Row]
    }
    struct Instance {
        let root:SCNNode
        let joints:[String:SCNNode]
        let rest:[String:SCNVector3]
        let scale:Double
    }
    enum Fault:Error {
        case invalid(String)
    }
    private static let sourceCommit="9687180c5d3c71562059e5bb9ef8c6aff6a208ec"
    private static let sourcePins=[
        "metro-train-car":"1f1f057a56cb11a9d1d7953577a40fb6e0c90600a0f37a7b59bb077f47ca3701",
        "rail-track-straight":"eb44bb388731619cebf1c3e977575188977e1b96569633a0b0721d9c13c0b0e1"
    ]
    // Keep rail defaults unchanged. Aerospace previews use a separately
    // pinned receipt and preserve the original LOD0 geometry.
    enum Profile:Equatable { case rail, aerospace, aerospaceExhibits }
    private static let aerospaceCommit="855a6482d0bf11d9e63a6c9481b1e281d53dd9d2"
    private static let aerospacePins=[
        "baggage-tractor":"15f59f862360e5e78dbc42f328df1a519fb54453ea1238bc414f65fd3d6d607a",
        "narrowbody-airliner":"77022c6c7b9f72633af2e0b9e28a010ee856ebbaaa4e1ffa5d5559756e520e54",
        "scifi-shuttle":"a4c00ffd3e6c8d8ca769f7be5be029057668b671f078645678b5af619fc966f7",
        "scifi-freighter":"053e9b6449b3544795b41b62f0623038bdecc8f4250ec4ae2db7a7c40fe666f1"
    ]
    private static let exhibitPins=[
        "aircraft-hangar":"6d3f1e75ddaf448ff35dc1031f47016e2f878d0cb87a8ec0e5699970b370297d",
        "jet-bridge":"83b816880f83d7aa1a094f442f867a4bc625cef40044fb7dd28387ece95c3af8",
        "cratered-stony-asteroid":"18415d2963d37ec166f7f73866bdcf5447f65728fd7a0033b871c07a3740c2b5",
        "scifi-airlock":"4410c023443ac747ae98302e3a6043d4ac0e204c29e37dd4bfacdbcee703ac8b",
        "scifi-bridge-room":"4579803cd64aa9226c9d68cd6ea4cd739b68f10fbe390115a3e426caa4d551df",
        "scifi-hangar":"f6eef55e0c96972ab5f0078568352ce7b48cc5faae65f294543da23114b40c67"
    ]
    private let template:SCNNode
    private let names:[String]
    private let min,max:SCNVector3
    private let id:String
    private static func require(_ condition:Bool,_ message:String)throws {
        if !condition { throw Fault.invalid(message) }
    }
    private static func digest(_ data:Data)->String {
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    private static func read(_ root:URL,path:String,bytes:Int,hash:String,cap:Int)throws->Data {
        let components=path.split(separator:"/",omittingEmptySubsequences:false)
        try require(!components.isEmpty && components.allSatisfy{!$0.isEmpty && $0 != "." && $0 != ".."} &&
            !path.contains("\\") && bytes>0 && bytes<=cap,"asset file path/size")
        let url=root.appendingPathComponent(path)
        let values=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        try require(values.isRegularFile==true && values.isSymbolicLink != true && values.fileSize==bytes,"asset file extent")
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        try require(data.count==bytes && digest(data)==hash,"asset digest")
        return data
    }
    static func bundledRoot()->URL? {
        let roots=[
            Bundle.main.resourceURL?.appendingPathComponent("V15TransportRuntime",isDirectory:true),
            Bundle.main.resourceURL?.appendingPathComponent("NativeWorld/V15TransportRuntime",isDirectory:true)
        ]
        return roots.compactMap{$0}.first {
            FileManager.default.fileExists(atPath:$0.appendingPathComponent("RAIL_MODELS.json").path)
        }
    }
    static func bundledAerospaceRoot()->URL? {
        let roots=[
            Bundle.main.resourceURL?.appendingPathComponent("V15AerospacePreview",isDirectory:true),
            Bundle.main.resourceURL?.appendingPathComponent("NativeWorld/V15AerospacePreview",isDirectory:true)
        ]
        return roots.compactMap{$0}.first {
            FileManager.default.fileExists(atPath:$0.appendingPathComponent("AEROSPACE_PREVIEW.json").path)
        }
    }
    static func bundledAerospaceExhibitRoot()->URL? {
        let roots=[
            Bundle.main.resourceURL?.appendingPathComponent("V15AerospaceExhibits",isDirectory:true),
            Bundle.main.resourceURL?.appendingPathComponent("NativeWorld/V15AerospaceExhibits",isDirectory:true)
        ]
        return roots.compactMap{$0}.first {
            FileManager.default.fileExists(atPath:$0.appendingPathComponent("AEROSPACE_EXHIBITS.json").path)
        }
    }
    init(root:URL,id:String,profile:Profile = .rail)throws {
        self.id=id
        let aerospace=profile != .rail
        let pins=profile == .aerospaceExhibits ? Self.exhibitPins : aerospace ? Self.aerospacePins : Self.sourcePins
        let receiptName=profile == .aerospaceExhibits ? "AEROSPACE_EXHIBITS.json" :
            aerospace ? "AEROSPACE_PREVIEW.json" : "RAIL_MODELS.json"
        let receiptURL=root.appendingPathComponent(receiptName)
        let meta=try receiptURL.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        try Self.require(meta.isRegularFile==true && (meta.fileSize ?? 0)>0 && (meta.fileSize ?? 0)<=128*1024,"receipt extent")
        let receipt=try JSONDecoder().decode(Receipt.self,from:Data(contentsOf:receiptURL))
        let historical=receipt.schema==1 && receipt.convertedRun==(aerospace ? 48213389101:48207647807)
        let recordedBuild=Bundle.main.object(forInfoDictionaryKey:"NYCBuildCommit") as? String
        let rebuilt = !aerospace && receipt.schema==2 && receipt.convertedRun>0 &&
            recordedBuild != nil && receipt.producerCommit==recordedBuild &&
            receipt.producerCommit?.count==40 &&
            receipt.producerCommit?.allSatisfy{"0123456789abcdef".contains($0)}==true &&
            receipt.conversionManifestSHA256?.count==64 &&
            receipt.conversionManifestSHA256?.allSatisfy{"0123456789abcdef".contains($0)}==true
        try Self.require((historical || rebuilt) && receipt.sourceCommit==(aerospace ? Self.aerospaceCommit:Self.sourceCommit) &&
                         receipt.rows.count==pins.count && Set(receipt.rows.map(\.id))==Set(pins.keys),"receipt version")
        guard let row=receipt.rows.first(where:{$0.id==id}),let pin=pins[id],
              row.sourceSHA256==pin else { throw Fault.invalid("source pin") }
        try Self.require(row.lod==(aerospace ? 0:id=="metro-train-car" ? 1:2) && row.images.count<=32 &&
                         row.index.path==id+"/lod\(row.lod).json" && row.geometry.path==id+"/lod\(row.lod).meshbin","asset identity")
        let index=try Self.read(root,path:row.index.path,bytes:row.index.bytes,hash:row.index.sha256,cap:4*1024*1024)
        let geometry=try Self.read(root,path:row.geometry.path,bytes:row.geometry.bytes,hash:row.geometry.sha256,cap:64*1024*1024)
        let candidate=try V14IndexedVehicle.validate(indexData:index,geometry:geometry,
                                                     expectedIndexHash:row.index.sha256,digest:Self.digest)
        try Self.require(candidate.index.sourceSHA256==pin && candidate.index.triangles==row.triangles &&
                         candidate.index.source==id+"/lod\(row.lod).glb","source identity")
        guard let raw=try JSONSerialization.jsonObject(with:index) as? [String:Any],
              let sourceMaterials=raw["materials"] as? [[String:Any]],
              let textures=raw["textures"] as? [[String:Any]],
              let images=raw["images"] as? [[String:Any]] else { throw Fault.invalid("material metadata") }
        var decoded=[String:UIImage]()
        var imageBytes=0
        for image in row.images {
            if decoded[image.sourceSHA256] != nil { continue }
            try Self.require(image.path=="images/"+image.sourceSHA256+".png" ||
                             image.path=="images/"+image.sourceSHA256+".jpg","image identity")
            try Self.require(!aerospace || image.sourceMip==0,"aerospace source mip")
            let bytes=try Self.read(root,path:image.path,bytes:image.bytes,hash:image.sha256,cap:(aerospace ? 64:16)*1024*1024)
            guard let ui=UIImage(data:bytes),let cg=ui.cgImage else { throw Fault.invalid("image decode") }
            let dimensionCap=aerospace ? 4096:2048
            try Self.require(cg.width<=dimensionCap && cg.height<=dimensionCap &&
                             (image.width==nil || image.width==cg.width) &&
                             (image.height==nil || image.height==cg.height),"image shape")
            imageBytes+=cg.width*cg.height*4
            try Self.require(imageBytes<=(aerospace ? 192:64)*1024*1024,"decoded image budget")
            decoded[image.sourceSHA256]=ui
        }
        func color(_ values:Any?,fallback:[Double])->UIColor {
            let a=(values as? [Double]) ?? fallback
            guard a.count>=3,a.allSatisfy({$0.isFinite}) else { return .white }
            return UIColor(red:CGFloat(Swift.max(0,Swift.min(1,a[0]))),
                           green:CGFloat(Swift.max(0,Swift.min(1,a[1]))),
                           blue:CGFloat(Swift.max(0,Swift.min(1,a[2]))),
                           alpha:CGFloat(a.count>3 ? Swift.max(0,Swift.min(1,a[3])):1))
        }
        func image(_ info:Any?)throws->UIImage? {
            guard let info else { return nil }
            guard let t=info as? [String:Any],let i=t["index"] as? Int,textures.indices.contains(i) else {
                throw Fault.invalid("material texture index")
            }
            try Self.require((t["texCoord"] as? Int ?? 0)==0 && t["extensions"]==nil,"rail texture transform")
            let tx=textures[i]
            let ext=(tx["extensions"] as? [String:Any])?["KHR_texture_basisu"] as? [String:Any]
            guard let n=(ext?["source"] ?? tx["source"]) as? Int,images.indices.contains(n),
                  let hash=images[n]["sha256"] as? String,let value=decoded[hash] else { throw Fault.invalid("material texture source") }
            return value
        }
        var materials=[SCNMaterial]()
        for rawMaterial in sourceMaterials {
            let material=SCNMaterial()
            material.lightingModel = .physicallyBased
            let pbr=rawMaterial["pbrMetallicRoughness"] as? [String:Any] ?? [:]
            material.diffuse.contents=try image(pbr["baseColorTexture"]) as Any? ?? color(pbr["baseColorFactor"],fallback:[1,1,1,1])
            material.metalness.contents=pbr["metallicFactor"] as? Double ?? 1
            material.roughness.contents=pbr["roughnessFactor"] as? Double ?? 1
            if let normal=try image(rawMaterial["normalTexture"]) {
                material.normal.contents=normal
            }
            if let occlusion=try image(rawMaterial["occlusionTexture"]) {
                material.ambientOcclusion.contents=occlusion
            }
            if let emission=try image(rawMaterial["emissiveTexture"]) {
                material.emission.contents=emission
            } else {
                material.emission.contents=color(rawMaterial["emissiveFactor"],fallback:[0,0,0])
            }
            // Packed metallic/roughness channels are preserved by the full
            // native conversion artifact; this isolated preview uses factors.
            material.isDoubleSided=rawMaterial["doubleSided"] as? Bool ?? false
            if rawMaterial["alphaMode"] as? String == "BLEND" {
                material.blendMode = .alpha
                material.writesToDepthBuffer=false
            }
            for property in [material.diffuse,material.normal,material.emission,material.ambientOcclusion] {
                property.wrapS = .repeat
                property.wrapT = .repeat
                property.minificationFilter = .linear
                property.magnificationFilter = .linear
            }
            materials.append(material)
        }
        let defaultMaterial=SCNMaterial()
        defaultMaterial.lightingModel = .physicallyBased
        let j=candidate.index
        func source(_ stream:Int,semantic:SCNGeometrySource.Semantic)->SCNGeometrySource {
            let s=j.streams[stream]
            return SCNGeometrySource(data:geometry,semantic:semantic,vectorCount:s.count,
                    usesFloatComponents:true,componentsPerVector:s.components,bytesPerComponent:4,
                    dataOffset:s.offset,dataStride:s.components*4)
        }
        func mesh(_ primitive:V14IndexedVehicle.Index.Primitive)throws->SCNGeometry {
            guard let pos=primitive.attributes["POSITION"] else { throw Fault.invalid("position") }
            var sources=[source(pos,semantic:.vertex)]
            if let n=primitive.attributes["NORMAL"] { sources.append(source(n,semantic:.normal)) }
            if let uv=primitive.attributes["TEXCOORD_0"] { sources.append(source(uv,semantic:.texcoord)) }
            let data:Data
            if let index=primitive.index {
                let s=j.streams[index]
                data=geometry.subdata(in:s.offset..<(s.offset+s.bytes))
            } else {
                var words=(0..<primitive.vertexCount).map{UInt32($0).littleEndian}
                data=words.withUnsafeMutableBytes{Data($0)}
            }
            let element=SCNGeometryElement(data:data,primitiveType:.triangles,
                                           primitiveCount:primitive.triangles,bytesPerIndex:4)
            let result=SCNGeometry(sources:sources,elements:[element])
            result.materials=[primitive.material.map{materials[$0]} ?? defaultMaterial]
            return result
        }
        var jointNames=[String]()
        func visit(_ index:Int)throws->SCNNode {
            let authored=j.nodes[index]
            let node=SCNNode()
            node.name=authored.name
            let matrix=try V14VehicleDrawPlan.Matrix.local(authored)
            let v=matrix.v.map(Float.init)
            node.transform=SCNMatrix4(m11:v[0],m12:v[1],m13:v[2],m14:v[3],
                                      m21:v[4],m22:v[5],m23:v[6],m24:v[7],
                                      m31:v[8],m32:v[9],m33:v[10],m34:v[11],
                                      m41:v[12],m42:v[13],m43:v[14],m44:v[15])
            if let name=authored.name,
               name.range(of:"^(wheelset_[1-6]|door_[LR][1-4][ab])$",options:.regularExpression) != nil {
                jointNames.append(name)
            }
            if let m=authored.mesh {
                for primitive in j.meshes[m].primitives {
                    node.addChildNode(SCNNode(geometry:try mesh(primitive)))
                }
            }
            for child in authored.children ?? [] { node.addChildNode(try visit(child)) }
            return node
        }
        let content=SCNNode()
        for index in j.sceneRoots { content.addChildNode(try visit(index)) }
        let bounds=content.boundingBox
        let dx=Double(bounds.max.x-bounds.min.x),dy=Double(bounds.max.y-bounds.min.y),dz=Double(bounds.max.z-bounds.min.z)
        try Self.require([dx,dy,dz].allSatisfy{$0.isFinite && $0>0.001 && $0<(aerospace ? 1000:100)},"authored bounds")
        if id=="metro-train-car" {
            try Self.require(Set(jointNames).count==20 && jointNames.count==20,"metro authored joints")
        }
        template=content
        names=jointNames
        min=bounds.min
        max=bounds.max
    }
    /// Uniformly fit original proportions into a schematic preview world;
    /// no original vertex edits and no claim of real-world physical scale.
    func instantiateAerospacePreview(span:Double)throws->SCNNode {
        let extent=Double(Swift.max(max.x-min.x,Swift.max(max.y-min.y,max.z-min.z)))
        let scale=span/extent
        try Self.require((Self.aerospacePins[id] != nil || Self.exhibitPins[id] != nil) && span.isFinite && span>0 &&
                         scale.isFinite && scale>0.0001 && scale<100,"preview scale")
        let root=SCNNode()
        let fit=SCNNode()
        let content=template.clone()
        fit.scale=SCNVector3(Float(scale),Float(scale),Float(scale))
        content.position=SCNVector3(-(max.x+min.x)/2,-min.y,-(max.z+min.z)/2)
        fit.eulerAngles.y=Float.pi
        fit.addChildNode(content)
        root.addChildNode(fit)
        return root
    }
    func instantiate(length:Double)throws->Instance {
        let extent=Double(max.z-min.z)
        let scale=length/extent
        try Self.require(scale.isFinite && scale>0.1 && scale<10,"asset scale")
        let width=Double(max.x-min.x)*scale,height=Double(max.y-min.y)*scale
        if id=="metro-train-car" {
            try Self.require(width>0.8 && width<3.5 && height>0.8 && height<4.8,"train envelope")
        }
        let root=SCNNode()
        let fit=SCNNode()
        let content=template.clone()
        fit.scale=SCNVector3(Float(scale),Float(scale),Float(scale))
        content.position=SCNVector3(-(max.x+min.x)/2,-min.y,-(max.z+min.z)/2)
        if id=="metro-train-car" { fit.eulerAngles.y=Float.pi }
        fit.addChildNode(content)
        root.addChildNode(fit)
        var joints=[String:SCNNode](),rest=[String:SCNVector3]()
        for name in names {
            guard let node=content.childNode(withName:name,recursively:true) else { throw Fault.invalid("joint instance") }
            joints[name]=node
            rest[name]=node.position
        }
        return .init(root:root,joints:joints,rest:rest,scale:scale)
    }
}
