import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Candidate migration contract. This file deliberately does not grant
/// production activation merely because a source chunk was verified.
final class V15PrimaryOwnership{
    enum Invalid:Error,Equatable{case digest,schema,extent,identity,partition,geometry,unresolved}
    static let completeRevision="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
    static let staticRevision="9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6"
    static let massRevision="bc8ebcdac956814e853dc72677480abd8b871bc71510843c5ca23dab0dc9da65"
    static let pinnedRevision="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5"
    static let expandedRevision="203b27393f9d4a784a166d53408d01bde3bd92ab041cc34252db6635ce744781"
    static let expandedWorld="c6cd4925fe751b1454635725384a1d0d4c364dd440b9ad3784cdc8805b1a479a"
    static let expandedHandoff="dc226d52ff836999da81fff40bbdbef17b0ebf28c97518c2b259cbcb0e5b77e9"
    static let maxReceipt=8*1024*1024
    static let maxTriangles=262144
    static let requiredBlockers:Set<String>=["legacy-road-strips","street-scene-anchors","outside-domain-transition"]
    static let allowedBlockers:Set<String>=requiredBlockers.union(["unclassified-static","unresolved-massing"])
    struct Span:Decodable,Equatable{
        let first,count:Int
        init(first:Int,count:Int){self.first=first;self.count=count}
        init(from decoder:Decoder)throws{
            var c=try decoder.unkeyedContainer()
            first=try c.decode(Int.self);count=try c.decode(Int.self)
            guard c.isAtEnd else{throw Invalid.partition}
        }
        var end:Int{first+count}
    }
    struct Component:Decodable,Equatable{
        let id,group,sourceMaterial,faces:Int
        let offsetY,sourceY,translatedY,yaw,tone,seed:Float
        let sourceSHA256:String
        let center,dimensions:[Float]
        let ground:Bool
    }
    struct Cell:Decodable{
        let x,z:Int32
        let status,terrainSHA256,sourceRoadSHA256,sourceContactSHA256:String
        let legacyStaticSHA256,legacyMaterialSHA256,legacyAttributeSHA256:String
        let legacyStaticOffset,legacyStaticTriangles:Int
        let replaceStaticRuns,retainStaticRuns:[Span]
        let replaceStaticTriangles,retainStaticTriangles:Int
        let retainedReasons:[String:Int]
        let sourceMassingIDs,unresolvedMassingIDs,groupIDs:[Int]
        let foundationTriangles,buildingTriangles,padTriangles:Int
        let foundationVisualSHA256,padVisualSHA256:String
        let padRuns,buildingRuns:[Span]
        let groundIDs,airIDs:[Int]
        let blockers:[String]
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,sourceCompleteSHA256,sourceFoundationSHA256,sourceRoadSHA256:String
        let worldRevision,sourceHandoffSHA256,sourceOuterRoadSHA256,sourceFirstDeltaSHA256,sourceSecondDeltaSHA256:String?
        let sourceLegacyStaticSHA256,sourceLegacyMassingSHA256,sourceLegacyMaterialSHA256,sourceLegacyAttributeSHA256:String
        let groups:Int
        let components:[Component]
        let cells:[Cell]
        let totals,blockerCells:[String:Int]
    }
    let revision:String
    let worldRevision:String?
    let cells:[V8CellID:Cell]
    let components:[Int:Component]
    let groupCount:Int
    let totals,blockerCells:[String:Int]
    let materialRevision,attributeRevision:String
    private let verify:(Data,String)->Bool

    static func validHash(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    static func sortedIDs(_ values:[Int],limit:Int=1000000)->Bool{
        values.count<=8000 && values.allSatisfy{(0..<limit).contains($0)} &&
            zip(values,values.dropFirst()).allSatisfy{$0.0<$0.1}
    }
    static func count(_ ranges:[Span],limit:Int)throws->Int{
        guard (0...maxTriangles).contains(limit),ranges.count<=limit else{throw Invalid.extent}
        var end=0,total=0
        for r in ranges{
            guard r.first>=end,r.count>0,r.count<=limit,r.first<=limit-r.count else{throw Invalid.partition}
            end=r.end;total+=r.count
        }
        return total
    }
    /// Both ordered lists must form an exact disjoint partition.
    static func partition(_ a:[Span],_ b:[Span],limit:Int,firstCount:Int,secondCount:Int)throws{
        guard try count(a,limit:limit)==firstCount,try count(b,limit:limit)==secondCount,
              firstCount+secondCount==limit else{throw Invalid.partition}
        var ai=0,bi=0,end=0
        while ai<a.count || bi<b.count{
            let next:Span
            if bi==b.count || (ai<a.count && a[ai].first<b[bi].first){next=a[ai];ai+=1}
            else{next=b[bi];bi+=1}
            guard next.first==end else{throw Invalid.partition}
            end=next.end
        }
        guard end==limit else{throw Invalid.partition}
    }
    private static func valid(_ c:Component)->Bool{
        (0..<1000000).contains(c.id) && (0..<1000000).contains(c.group) &&
        (0..<6).contains(c.sourceMaterial) && (0..<4096).contains(c.faces) &&
        c.center.count==2 && c.dimensions.count==3 && validHash(c.sourceSHA256) &&
        c.center.allSatisfy{$0.isFinite && abs($0)<=1000000} &&
        c.dimensions.allSatisfy{$0.isFinite && $0>0 && $0<=10000} &&
        c.offsetY.isFinite && abs(c.offsetY)<=100 && c.sourceY.isFinite &&
        abs(c.sourceY)<=10000 && c.translatedY.isFinite &&
        Float(Double(c.sourceY)+Double(c.offsetY)).bitPattern==c.translatedY.bitPattern &&
        c.yaw.isFinite && abs(c.yaw)<=7 && c.tone.isFinite && (0...1).contains(c.tone) &&
        c.seed.isFinite && c.seed>=0 && c.seed<1000
    }
    init(data:Data,expectedRevision:String,verify:((Data,String)->Bool)?=nil,expandedWorld:String?=nil)throws{
        let check=verify ?? Self.hash
        let expanded=expandedWorld != nil
        guard !data.isEmpty,data.count<=Self.maxReceipt,
              expectedRevision==(expanded ? Self.expandedRevision:Self.pinnedRevision),
              !expanded || expandedWorld==Self.expandedWorld,
              check(data,expectedRevision) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard m.schema==(expanded ? "nyc-v15-expanded-ownership.v1":"nyc-v15-primary-ownership.v1"),
              m.status=="candidate-not-active",m.worldRevision==expandedWorld,
              m.sourceHandoffSHA256==(expanded ? Self.expandedHandoff:nil),
              m.sourceCompleteSHA256==Self.completeRevision,m.sourceLegacyStaticSHA256==Self.staticRevision,
              m.sourceLegacyMassingSHA256==Self.massRevision,m.groups==(expanded ? 131:95),
              m.components.count==(expanded ? 433:294),m.cells.count==(expanded ? 110:81),
              [m.sourceFoundationSHA256,m.sourceRoadSHA256,m.sourceLegacyMaterialSHA256,m.sourceLegacyAttributeSHA256].allSatisfy(Self.validHash) else{throw Invalid.schema}
        if expanded{
            guard m.sourceOuterRoadSHA256=="23cbc88c187a75e31249205e402c9d8cda37dcd72189a9bf608f9763da789f79",
                  m.sourceFirstDeltaSHA256=="76b67a83436de00dbacd4d759e14ae929834e9e1baa017b2d4320a451e258899",
                  m.sourceSecondDeltaSHA256=="88f9660279f87d72390cfee5138d19797cbdbdad08792f7e43fd9f24054a2852" else{throw Invalid.schema}
        }
        var map=[Int:Component](),groups=[Int:[Component]]()
        for c in m.components{
            guard Self.valid(c),map.updateValue(c,forKey:c.id)==nil else{throw Invalid.identity}
            groups[c.group,default:[]].append(c)
        }
        guard groups.count==m.groups,groups.values.allSatisfy({g in
            g.contains(where:{$0.ground}) && Set(g.map{$0.offsetY.bitPattern}).count==1
        }) else{throw Invalid.identity}
        var cells=[V8CellID:Cell](),totals=[String:Int](),blockers=[String:Int]()
        var represented=Set<Int>()
        for c in m.cells{
            guard (expanded ? (-5...5):(-4...4)).contains(c.x),
                  (expanded ? (-5...4):(-4...4)).contains(c.z),cells[c.id]==nil,
                  c.status=="migration-review",c.legacyStaticOffset>=0,c.legacyStaticOffset<=512*1024*1024,
                  c.legacyStaticOffset%48==0,c.legacyStaticTriangles>0,
                  (0...Self.maxTriangles).contains(c.legacyStaticTriangles),
                  (0...131072).contains(c.foundationTriangles),
                  [c.terrainSHA256,c.sourceRoadSHA256,c.sourceContactSHA256,c.legacyStaticSHA256,
                   c.legacyMaterialSHA256,c.legacyAttributeSHA256,c.foundationVisualSHA256,c.padVisualSHA256].allSatisfy(Self.validHash),
                  [c.sourceMassingIDs,c.unresolvedMassingIDs,c.groupIDs,c.groundIDs,c.airIDs].allSatisfy({Self.sortedIDs($0)}),
                  c.groupIDs.allSatisfy({groups[$0] != nil}),
                  Set(c.groundIDs).isSubset(of:Set(c.airIDs)),
                  c.airIDs.allSatisfy({map[$0] != nil}),
                  c.groundIDs.allSatisfy({map[$0]?.ground==true}),
                  c.airIDs.allSatisfy({id in map[id].map{c.groupIDs.contains($0.group)}==true}),
                  Set(c.unresolvedMassingIDs)==Set(c.sourceMassingIDs.filter{map[$0]==nil}),
                  c.retainedReasons.count<=1000,c.retainedReasons.allSatisfy({!$0.key.isEmpty && (1...Self.maxTriangles).contains($0.value)}),
                  c.retainedReasons.values.reduce(0,+)==c.retainStaticTriangles else{throw Invalid.identity}
            try Self.partition(c.replaceStaticRuns,c.retainStaticRuns,limit:c.legacyStaticTriangles,
                               firstCount:c.replaceStaticTriangles,secondCount:c.retainStaticTriangles)
            try Self.partition(c.padRuns,c.buildingRuns,limit:c.foundationTriangles,
                               firstCount:c.padTriangles,secondCount:c.buildingTriangles)
            let names=Set(c.blockers)
            var expected=Self.requiredBlockers
            if c.retainStaticTriangles>0{expected.insert("unclassified-static")}
            if !c.unresolvedMassingIDs.isEmpty{expected.insert("unresolved-massing")}
            guard names==expected,c.blockers.count==expected.count else{throw Invalid.unresolved}
            for n in names{blockers[n,default:0]+=1}
            for (k,v) in [
                ("legacyStaticTriangles",c.legacyStaticTriangles),("replaceStaticTriangles",c.replaceStaticTriangles),
                ("retainStaticTriangles",c.retainStaticTriangles),("buildingTriangles",c.buildingTriangles),
                ("padTriangles",c.padTriangles),("unresolvedMassingMemberships",c.unresolvedMassingIDs.count)
            ]{totals[k,default:0]+=v}
            represented.formUnion(c.airIDs)
            cells[c.id]=c
        }
        guard represented==Set(map.keys),totals==m.totals,blockers==m.blockerCells,
              totals["padTriangles"]==(expanded ? 103010:81215),
              totals["buildingTriangles"]==(expanded ? 8834:6524),
              totals["retainStaticTriangles"]==(expanded ? 20288:16224),
              totals["replaceStaticTriangles"]==(expanded ? 2754:2162),
              totals["unresolvedMassingMemberships"]==(expanded ? 51:65)
        else{throw Invalid.identity}
        self.cells=cells;components=map;groupCount=m.groups;self.totals=totals;blockerCells=blockers
        materialRevision=m.sourceLegacyMaterialSHA256;attributeRevision=m.sourceLegacyAttributeSHA256
        revision=expectedRevision;worldRevision=expandedWorld;self.verify=check
    }
    /// No caller may mistake a verified candidate contract for a release
    /// approval. The current schema always declares unresolved ownership.
    var canActivateDefaultWorld:Bool{false}
    private static func appendWord(_ value:UInt32,to data:inout Data){
        var v=value.littleEndian
        withUnsafeBytes(of:&v){data.append(contentsOf:$0)}
    }
    static func word(_ d:Data,_ i:Int)->UInt32{
        UInt32(d[i])|UInt32(d[i+1])<<8|UInt32(d[i+2])<<16|UInt32(d[i+3])<<24
    }
    private static func vertexBytes(_ vertices:[SIMD4<Float>])->Data{
        var data=Data(capacity:vertices.count*16)
        for v in vertices{for n in [v.x,v.y,v.z,v.w]{appendWord(n.bitPattern,to:&data)}}
        return data
    }
    private static func materialBytes(_ ids:[UInt16])->Data{
        var data=Data(capacity:ids.count*2)
        for id in ids{var word=id.littleEndian;withUnsafeBytes(of:&word){data.append(contentsOf:$0)}}
        return data
    }
    /// Validate all source bytes before constructing a retained static chunk.
    /// No original material descriptors or UV/normal sidecars are rewritten.
    func retainedStatic(_ chunk:V8LineChunk)throws->V8LineChunk{
        guard let row=cells[chunk.id],chunk.vertices.count==row.legacyStaticTriangles*3,
              chunk.materialIDs.count==row.legacyStaticTriangles,
              chunk.attributes.count==row.legacyStaticTriangles*36,
              chunk.materialIDs.allSatisfy({Int($0)<chunk.materialTable.count}),
              verify(Self.vertexBytes(chunk.vertices),row.legacyStaticSHA256),
              verify(Self.materialBytes(chunk.materialIDs),row.legacyMaterialSHA256),
              verify(chunk.attributes,row.legacyAttributeSHA256) else{throw Invalid.digest}
        var vertices=[SIMD4<Float>](),ids=[UInt16](),attrs=Data()
        vertices.reserveCapacity(row.retainStaticTriangles*3)
        ids.reserveCapacity(row.retainStaticTriangles)
        attrs.reserveCapacity(row.retainStaticTriangles*36)
        for r in row.retainStaticRuns{
            vertices.append(contentsOf:chunk.vertices[r.first*3..<r.end*3])
            ids.append(contentsOf:chunk.materialIDs[r.first..<r.end])
            attrs.append(chunk.attributes[r.first*36..<r.end*36])
        }
        guard vertices.count==row.retainStaticTriangles*3,ids.count==row.retainStaticTriangles,
              attrs.count==row.retainStaticTriangles*36 else{throw Invalid.partition}
        return .init(id:chunk.id,vertices:vertices,materialIDs:ids,materialTable:chunk.materialTable,
                     attributes:attrs,revision:"v15-retained:"+revision+":"+chunk.revision)
    }
    /// Reconstruct original 48-byte source record from the production
    /// massing SIMD layout. Never infer its identity from a position match.
    static func sourceMassBytes(_ a:SIMD4<Float>,_ b:SIMD4<Float>,_ c:SIMD4<Float>)throws->Data{
        guard [a.x,a.y,a.z,a.w,b.x,b.y,b.z,b.w,c.x,c.y,c.z,c.w].allSatisfy(\.isFinite),
              a.w>=0,a.w<=6,a.w.rounded()==a.w,
              c.x>=0,c.x<1000000,c.x.rounded()==c.x,
              c.z>=0,c.z<4096,c.z.rounded()==c.z else{throw Invalid.geometry}
        var data=Data(capacity:48)
        appendWord(UInt32(c.x),to:&data);appendWord(UInt32(a.w),to:&data)
        for v in [a.x,a.y,a.z,b.x,b.y,b.z,b.w,c.y]{appendWord(v.bitPattern,to:&data)}
        appendWord(UInt32(c.z),to:&data);appendWord(c.w.bitPattern,to:&data)
        return data
    }
    /// Explicit source component conversion, preserving procedural material
    /// code, facade flags, tone, seed, dimensions, yaw, X/Z and instance ID.
    func translatedMass(_ a:SIMD4<Float>,_ b:SIMD4<Float>,_ c:SIMD4<Float>)throws->(SIMD4<Float>,SIMD4<Float>,SIMD4<Float>)?{
        let bytes=try Self.sourceMassBytes(a,b,c)
        let id=Int(c.x)
        guard let component=components[id] else{return nil}
        guard verify(bytes,component.sourceSHA256),a.y.bitPattern==component.sourceY.bitPattern,
              a.x.bitPattern==component.center[0].bitPattern,a.z.bitPattern==component.center[1].bitPattern,
              a.w==Float(component.sourceMaterial),b.x.bitPattern==component.dimensions[0].bitPattern,
              b.y.bitPattern==component.dimensions[1].bitPattern,b.z.bitPattern==component.dimensions[2].bitPattern,
              b.w.bitPattern==component.yaw.bitPattern,c.y.bitPattern==component.tone.bitPattern,
              c.z==Float(component.faces),c.w.bitPattern==component.seed.bitPattern else{throw Invalid.identity}
        var shifted=a;shifted.y=component.translatedY
        return (shifted,b,c)
    }
    /// Return pad-only draw spans after authenticating the full frozen flat
    /// layer and its exact selected expanded bytes. GPU callers keep the
    /// indexed source representation; no second resident visual buffer.
    func foundationPads(_ layer:V15FlatLayer)throws->[Span]{
        guard layer.kind == .foundation,let row=cells[layer.id],
              row.foundationTriangles==layer.triangles else{throw Invalid.identity}
        let all=layer.expand()
        guard all.count==layer.triangles*48,verify(all,row.foundationVisualSHA256) else{throw Invalid.digest}
        var pads=Data(capacity:row.padTriangles*48)
        for r in row.padRuns{pads.append(all[r.first*48..<r.end*48])}
        guard pads.count==row.padTriangles*48,verify(pads,row.padVisualSHA256) else{throw Invalid.digest}
        return row.padRuns
    }
    /// Main-world migration must be staged separately from its default
    /// renderer. Report exact unresolved cells instead of silent fallback.
    func blockers(for ids:Set<V8CellID>)->Set<String>{
        var result=Set<String>()
        for id in ids{
            guard let row=cells[id] else{result.insert("outside-domain-transition");continue}
            result.formUnion(row.blockers)
        }
        return result
    }
}

/// Join the actual road/contact pair, original facade records and pad-only
/// draw ranges before handing any of them to the primary render owner.
/// This subset does not replace unclassified legacy scenery.
extension V15PrimaryOwnership {
    struct Surface {
        let id: V8CellID
        let road: V15FaceRoadReceipt
        let padRuns: [Span]
        let buildingIDs: [Int]
        let blockers: [String]
        fileprivate let owner: ObjectIdentifier
    }

    struct PreparedSurface {
        let visual: Surface
        let physics: V15CompleteUrbanNativeCell
    }

    func prepareSurface(source: V15FrozenUrbanSource, road: V15FaceRoadReceipt,
                        contact: Data, context: V15FlatLayer,
                        foundation: V15FlatLayer) throws -> PreparedSurface {
        let id = road.id
        guard worldRevision==nil,let row = cells[id], context.id == id, context.kind == .context,
              foundation.id == id, foundation.kind == .foundation,
              row.sourceRoadSHA256 == road.sourceRoadRevision,
              row.sourceContactSHA256 == road.sourceContactRevision,
              contact.count == road.contactTriangles * 36,
              verify(contact, row.sourceContactSHA256) else { throw Invalid.identity }
        let native = try source.native(id: id, receipt: road, contact: contact,
                                       foundation: foundation, contextTriangles: context.triangles)
        guard native.terrainRevision == row.terrainSHA256,
              native.groupIDs == row.groupIDs,
              native.boxes.map({ Int($0.id) }) == row.groundIDs,
              native.air.map({ Int($0.box.id) }) == row.airIDs,
              native.padTriangles == row.padTriangles,
              native.buildingTriangles == row.buildingTriangles else { throw Invalid.identity }
        for obstacle in native.air {
            let b = obstacle.box
            guard let c = components[Int(b.id)], b.x == c.center[0], b.z == c.center[1],
                  b.halfX == c.dimensions[0] * 0.5, b.halfZ == c.dimensions[2] * 0.5,
                  b.yaw == c.yaw, abs(obstacle.maxY - (c.translatedY + c.dimensions[1] * 0.5)) < 0.001,
                  obstacle.minY <= c.translatedY - c.dimensions[1] * 0.5 + 0.001 else { throw Invalid.geometry }
        }
        let visual = Surface(id: id, road: road, padRuns: try foundationPads(foundation),
                             buildingIDs: row.airIDs, blockers: row.blockers,
                             owner: ObjectIdentifier(self))
        return PreparedSurface(visual: visual, physics: native)
    }

    /// Expanded candidate surface join. The reader already authenticated the
    /// complete foundation bytes and its obstacle sidecar. Verify the same
    /// original body identities and exact pad partition here before drawing.
    func prepareExpandedSurface(road:V15FaceRoadReceipt,contact:Data,
                                context:V15FlatLayer,foundation:V15FlatLayer,
                                native:V15CompactNativeObstaclePack.Cell)throws->Surface{
        guard context.kind == .context else{throw Invalid.identity}
        return try prepareExpandedSurface(road:road,contact:contact,contextID:context.id,
                                          foundation:foundation,native:native)
    }

    func prepareExpandedSurface(road:V15FaceRoadReceipt,contact:Data,
                                contextID:V8CellID,foundation:V15FlatLayer,
                                native:V15CompactNativeObstaclePack.Cell)throws->Surface{
        let id=road.id
        guard worldRevision==Self.expandedWorld,let row=cells[id],native.id==id,
              contextID==id,foundation.id==id,
              foundation.kind == .foundation,
              road.sourceRoadRevision==row.sourceRoadSHA256,
              road.sourceContactRevision==row.sourceContactSHA256,
              contact.count==road.contactTriangles*36,verify(contact,row.sourceContactSHA256),
              native.terrainRevision==row.terrainSHA256,
              native.groups.sorted()==row.groupIDs,
              native.ground.map({Int($0.id)})==row.groundIDs,
              native.air.map({Int($0.box.id)})==row.airIDs,
              native.padTriangles==row.padTriangles,native.buildingTriangles==row.buildingTriangles
        else{throw Invalid.identity}
        for obstacle in native.air{
            let b=obstacle.box
            guard let c=components[Int(b.id)],b.x==c.center[0],b.z==c.center[1],
                  b.halfX==c.dimensions[0]*0.5,b.halfZ==c.dimensions[2]*0.5,b.yaw==c.yaw,
                  abs(obstacle.maxY-(c.translatedY+c.dimensions[1]*0.5))<0.001,
                  obstacle.minY<=c.translatedY-c.dimensions[1]*0.5+0.001 else{throw Invalid.geometry}
        }
        return .init(id:id,road:road,padRuns:try foundationPads(foundation),
            buildingIDs:row.airIDs,blockers:row.blockers,owner:ObjectIdentifier(self))
    }


    /// Immutable, diagnostic facade presentation for one complete expanded
    /// halo. Only previously authenticated Surface values may be consumed.
    /// This does not authorize publication or validate driver allocations.
    struct ExpandedPresentation{
        let center:V8CellID
        let cells:Set<V8CellID>
        let instances:[SIMD4<Float>]
        let buildingIDs:[Int]
        let padRuns:[V8CellID:[Span]]
        let rawBytes,modeledGPUBytes,modeledStagingBytes:Int
        fileprivate let owner:ObjectIdentifier
    }

    static let expandedPresentationLimit=256*1024

    private static func facadeHalo(_ center:V8CellID)throws->Set<V8CellID>{
        guard (-4...4).contains(center.x),(-4...3).contains(center.z) else{throw Invalid.extent}
        var ids=Set<V8CellID>()
        for x in -1...1{for z in -1...1{
            ids.insert(.init(x:center.x+Int32(x),z:center.z+Int32(z)))
        }}
        return ids
    }

    /// GPU estimates use the same conservative 64 KiB alignment as the
    /// expanded residency report. CPU staging is charged independently.
    func expandedPresentation(center:V8CellID,surfaces:[Surface])throws->ExpandedPresentation{
        guard worldRevision==Self.expandedWorld,surfaces.count==9 else{throw Invalid.identity}
        let expected=try Self.facadeHalo(center)
        var ids=Set<Int>(),ranges=[V8CellID:[Span]]()
        for surface in surfaces{
            guard surface.owner==ObjectIdentifier(self),expected.contains(surface.id),
                  let row=cells[surface.id],
                  ranges.updateValue(surface.padRuns,forKey:surface.id)==nil,
                  surface.padRuns==row.padRuns,surface.buildingIDs==row.airIDs,
                  surface.road.sourceRoadRevision==row.sourceRoadSHA256,
                  surface.road.sourceContactRevision==row.sourceContactSHA256
            else{throw Invalid.identity}
            guard row.unresolvedMassingIDs.isEmpty else{throw Invalid.unresolved}
            ids.formUnion(surface.buildingIDs)
        }
        guard Set(ranges.keys)==expected else{throw Invalid.identity}
        let records=try facadeInstances(surfaces)
        let ordered=ids.sorted()
        guard records.count==ordered.count*3,records.count<=433*3 else{throw Invalid.identity}
        let raw=records.count*MemoryLayout<SIMD4<Float>>.stride
        let gpu=raw==0 ? 0:((raw+65535)/65536)*65536
        // Charge the original instance vector and upload copy separately;
        // metadata remains covered by the existing shared allowance.
        let staging=raw*2
        guard gpu+staging<=Self.expandedPresentationLimit else{throw Invalid.extent}
        return .init(center:center,cells:expected,instances:records,buildingIDs:ordered,padRuns:ranges,
            rawBytes:raw,modeledGPUBytes:gpu,modeledStagingBytes:staging,owner:ObjectIdentifier(self))
    }

    /// Old GPU buffers must remain alive until the final frame fence.
    /// Two complete presentations and the proposed upload scratch are
    /// charged before admitting a candidate transition.
    func expandedPresentationOverlap(from old:ExpandedPresentation,to new:ExpandedPresentation)throws->Int{
        guard old.owner==ObjectIdentifier(self),new.owner==ObjectIdentifier(self),
              abs(Int(old.center.x)-Int(new.center.x))+abs(Int(old.center.z)-Int(new.center.z))==1,
              old.cells.intersection(new.cells).count==6 else{throw Invalid.identity}
        let total=old.modeledGPUBytes+new.modeledGPUBytes+new.modeledStagingBytes+old.rawBytes
        guard total<=Self.expandedPresentationLimit else{throw Invalid.extent}
        return total
    }

    /// A building can span several cells. Keep stable IDs on the CPU and
    /// emit one original 48-byte instance for the entire visible set.
    func facadeInstances(_ surfaces: [Surface]) throws -> [SIMD4<Float>] {
        var seen = Set<V8CellID>(), ids = Set<Int>()
        for cell in surfaces {
            guard cell.owner == ObjectIdentifier(self), seen.insert(cell.id).inserted else {
                throw Invalid.identity
            }
            ids.formUnion(cell.buildingIDs)
        }
        var result = [SIMD4<Float>]()
        result.reserveCapacity(ids.count * 3)
        for id in ids.sorted() {
            guard let c = components[id] else { throw Invalid.identity }
            let center = SIMD4(c.center[0], c.sourceY, c.center[1], Float(c.sourceMaterial))
            let size = SIMD4(c.dimensions[0], c.dimensions[1], c.dimensions[2], c.yaw)
            let info = SIMD4(Float(id), c.tone, Float(c.faces), c.seed)
            guard let (moved, dims, fields) = try translatedMass(center, size, info) else {
                throw Invalid.identity
            }
            var upload = fields
            // nycV8MassVertex removes the same group shift for floor indexing.
            upload.x = -2048 - c.offsetY
            result.append(contentsOf: [moved, dims, upload])
        }
        return result
    }
}
