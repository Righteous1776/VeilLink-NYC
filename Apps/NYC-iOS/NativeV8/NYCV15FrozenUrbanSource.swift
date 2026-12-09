import Foundation

/// Read-only frozen V15 city source. All paths are virtual: no expansion
/// directory, duplicated legacy road pages or separate contact files.
final class V15FrozenUrbanSource{
    enum Invalid:Error{case path,budget,identity,unavailable}
    static let entropyRevision="be4a867239def01ba2ee4353de66fd6558c29f05c7000d9199e78f2c226dd264"
    static let columnRevision="7bb4fe2160c863a9539e33db29b90fb468a412cacf2f86fa713f3aa3e10dfe2f"
    static let budgetRevision="548a3fbc58758c6c752d49b1e5b808f81fdd430e1634357169190a6f7e6eb828"
    static let obstacleRevision="cfcad40278ebffb01cef4ca93c21ccd2ea1a15352f20552dfe9824a390cd5d0e"
    static let payloadBytes=47565984
    static let pinnedStagingRevision="1ef383432449bc47873cb43f647696b49a917c844770959700b74c25cf596a06"
    private struct Parent:Decodable{
        let schema,status:String
        let cells:[Row]
    }
    struct Row:Decodable{
        let x,z:Int32
        let status,terrainSHA256,contactSHA256,roadGeometrySHA256:String
        let roadTriangles,roadPages,contactTriangles,contextTriangles,foundationTriangles:Int
        let buildingTriangles,padTriangles,groundBoxes,airBoxes:Int
        let contactBytes:Int
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Staging:Decodable{
        struct Scenario:Decodable{
            struct Cell:Decodable{
                let x,z:Int32
                let finalBytes,requestBytes,gpuBufferModel,nativeMeasured:Int
                let originalRequestBytes,fusedRequestBytes,additionalOuterCharge:Int
                let priorFusedPeak,outerRoadPeak,outerContextPeak,outerFoundationPeak,outerNativePeak,foundationReconstructionPeak:Int
                var id:V8CellID{.init(x:x,z:z)}
            }
            let alignmentBytes,keyAllowanceBytes:Int
            let cellsWithinRequestModel,halosWithinModel,cardinalOverlapEdges,diagonalOverlapEdges,largestOverlapComponent:Int
            let maximumCellRequest,maximumHaloPeak,maximumAddedOuterBytes:Int
            let cells:[Cell]
        }
        let schema,status,sourceEntropySHA256,sourceCompleteSHA256,sourceBudgetSHA256:String
        let residentBudgetBytes,requestBudgetBytes,columnScratchBytes,zlibScratchBytes,controlBytes:Int
        let scenarios:[Scenario]
    }
    let entropy:V15EntropyInstallPack
    let face:V15FaceRoadPack
    let flat:V15FlatLayerPack
    let obstacles:V15CompactNativeObstaclePack
    let budget:V15CombinedVisualBudget
    let rows:[V8CellID:Row]
    let stagingRevision:String
    let requestLimits:[V8CellID:Int]
    let maximumRequest:Int
    let maximumHalo:Int

    init(root:URL,stagingData:Data,stagingRevision:String,verify:((Data,String)->Bool)?=nil)throws{
        guard V15EntropyInflate.available else{throw Invalid.unavailable}
        let e=try V15EntropyInstallPack(root:root,expectedRevision:Self.entropyRevision,
            expectedColumnRevision:Self.columnRevision,verify:verify)
        guard e.storedBytes==Self.payloadBytes else{throw Invalid.identity}
        let prefix=root.standardizedFileURL.path+"/"
        let read:(URL,Int)throws->Data={url,limit in
            let path=url.standardizedFileURL.path
            guard path.hasPrefix(prefix),limit>0 else{throw Invalid.path}
            let name=String(path.dropFirst(prefix.count))
            guard V15ColumnInstallPack.safePath(name) else{throw Invalid.path}
            let data=try e.read(name)
            guard data.count<=limit else{throw Invalid.path}
            return data
        }
        let old=root.appendingPathComponent("V15CompleteUrban",isDirectory:true)
        let compact=root.appendingPathComponent("V15CompactUrban",isDirectory:true)
        let complete=old.appendingPathComponent("complete.json")
        let b=try V15CombinedVisualBudget(data:read(compact.appendingPathComponent("Budget/receipt.json"),8*1024*1024),
            expectedRevision:Self.budgetRevision,verify:verify)
        let check=verify ?? V15CombinedVisualBudget.check
        guard stagingData.count<=8*1024*1024,stagingRevision==Self.pinnedStagingRevision,
              check(stagingData,stagingRevision) else{throw Invalid.identity}
        let stage=try JSONDecoder().decode(Staging.self,from:stagingData)
        guard stage.schema=="nyc-v15-entropy-staging-model.v1",stage.status=="diagnostic-only",
              stage.sourceEntropySHA256==Self.entropyRevision,stage.sourceCompleteSHA256==V15CombinedVisualBudget.completeRevision,
              stage.sourceBudgetSHA256==Self.budgetRevision,stage.residentBudgetBytes==V15CombinedVisualBudget.globalLimit,
              stage.requestBudgetBytes==V15CombinedVisualBudget.requestLimit,stage.columnScratchBytes==131072,
              stage.zlibScratchBytes==262144,stage.controlBytes==65536,stage.scenarios.count==9 else{throw Invalid.budget}
        var seen=Set<String>(),maxRequest=0,maxHalo=0
        var selectedLimits=[V8CellID:Int]()
        for s in stage.scenarios{
            guard [4096,16384,65536].contains(s.alignmentBytes),[64,96,128].contains(s.keyAllowanceBytes),
                  seen.insert("\(s.alignmentBytes):\(s.keyAllowanceBytes)").inserted,
                  s.cells.count==81,s.cellsWithinRequestModel==81,s.halosWithinModel==49,
                  s.cardinalOverlapEdges==168,s.diagonalOverlapEdges==144,s.largestOverlapComponent==49,
                  s.maximumAddedOuterBytes==0,s.maximumCellRequest<=V15CombinedVisualBudget.requestLimit,
                  s.maximumHaloPeak<=V15CombinedVisualBudget.globalLimit else{throw Invalid.budget}
            var ids=Set<V8CellID>()
            for c in s.cells{
                let phases=[c.priorFusedPeak,c.outerRoadPeak,c.outerContextPeak,c.outerFoundationPeak,
                    c.outerNativePeak,c.foundationReconstructionPeak]
                guard ids.insert(c.id).inserted,(-4...4).contains(c.x),(-4...4).contains(c.z),
                      c.finalBytes>0,c.finalBytes<=c.requestBytes,c.requestBytes<=V15CombinedVisualBudget.requestLimit,
                      c.gpuBufferModel>0,c.nativeMeasured>0,c.gpuBufferModel<=c.finalBytes,
                      c.nativeMeasured==c.finalBytes-c.gpuBufferModel,
                      c.originalRequestBytes<=c.fusedRequestBytes,c.fusedRequestBytes==c.priorFusedPeak,
                      c.requestBytes==c.fusedRequestBytes,c.additionalOuterCharge==0,
                      phases.allSatisfy({$0>0 && $0<=c.requestBytes}),
                      max(c.finalBytes,phases.max()!)==c.requestBytes else{throw Invalid.budget}
                if s.alignmentBytes==65536 && s.keyAllowanceBytes==128{
                    guard let old=b.cells[c.id],old.finalBytes==c.finalBytes,
                          old.requestBytes==c.originalRequestBytes,old.nativeMeasured==c.nativeMeasured,
                          old.gpuBufferModel==c.gpuBufferModel,c.requestBytes>=old.requestBytes else{throw Invalid.budget}
                    selectedLimits[c.id]=c.requestBytes
                }
            }
            guard ids==Set(b.cells.keys),s.cells.map(\.requestBytes).max()==s.maximumCellRequest else{throw Invalid.budget}
            maxRequest=max(maxRequest,s.maximumCellRequest);maxHalo=max(maxHalo,s.maximumHaloPeak)
        }
        guard selectedLimits.count==81 else{throw Invalid.budget}
        for center in b.halos.keys{
            let ids=V15CombinedVisualBudget.demand(center)
            let total=ids.reduce(0){$0+b.cells[$1]!.finalBytes}
            let scratch=ids.map{selectedLimits[$0]!-b.cells[$0]!.finalBytes}.max()!
            guard total+scratch<=V15CombinedVisualBudget.globalLimit else{throw Invalid.budget}
        }
        let m=try JSONDecoder().decode(Parent.self,from:read(complete,8*1024*1024))
        guard m.schema=="nyc-v15-complete-urban.v1",m.status=="diagnostic-only",m.cells.count==81 else{throw Invalid.identity}
        var cells=[V8CellID:Row]()
        for r in m.cells{
            guard r.status=="admitted",b.cells[r.id] != nil,cells.updateValue(r,forKey:r.id)==nil,
                  (1...131072).contains(r.contactTriangles),r.contactBytes==r.contactTriangles*36,
                  r.roadTriangles>0,(1...17).contains(r.roadPages),
                  r.contextTriangles>=0,r.foundationTriangles>=0,r.buildingTriangles>=0,
                  r.padTriangles>=0,r.buildingTriangles+r.padTriangles==r.foundationTriangles else{throw Invalid.identity}
        }
        let f=try V15FaceRoadPack(root:compact.appendingPathComponent("FaceRoads"),complete:old,
            expectedComplete:V15CombinedVisualBudget.completeRevision,expectedCompact:V15CombinedVisualBudget.faceRevision,
            verify:verify,resourceRead:read)
        let l=try V15FlatLayerPack(root:compact.appendingPathComponent("FlatLayers"),completeManifest:complete,
            expectedRevision:V15CombinedVisualBudget.flatRevision,verify:verify,resourceRead:read)
        let o=try V15CompactNativeObstaclePack(root:compact.appendingPathComponent("Native"),completeManifest:complete,
            expectedRevision:Self.obstacleRevision,verify:verify,resourceRead:read)
        guard f.cellCount==81,Set(l.ids)==Set(cells.keys),Set(o.ids)==Set(cells.keys) else{throw Invalid.identity}
        entropy=e;face=f;flat=l;obstacles=o;budget=b;rows=cells
        self.stagingRevision=stagingRevision;requestLimits=selectedLimits;maximumRequest=maxRequest;maximumHalo=maxHalo
    }
    func native(id:V8CellID,receipt:V15FaceRoadReceipt,contact:Data,foundation:V15FlatLayer,
                contextTriangles:Int)throws->V15CompleteUrbanNativeCell{
        guard let row=rows[id],receipt.id==id,receipt.sourceRoadRevision==row.roadGeometrySHA256,
              receipt.sourceContactRevision==row.contactSHA256,receipt.contactTriangles==row.contactTriangles,
              receipt.triangles==row.roadTriangles,receipt.pageCount==row.roadPages,
              contextTriangles==row.contextTriangles,foundation.triangles==row.foundationTriangles,
              contact.count==row.contactBytes else{throw Invalid.identity}
        let native=try obstacles.load(id,foundation:foundation)
        guard native.terrainRevision==row.terrainSHA256,native.ground.count==row.groundBoxes,
              native.air.count==row.airBoxes,native.buildingTriangles==row.buildingTriangles,
              native.padTriangles==row.padTriangles else{throw Invalid.identity}
        return .init(id:id,terrainRevision:row.terrainSHA256,contact:contact,
            contactTriangles:row.contactTriangles,roadTriangles:row.roadTriangles,
            contextTriangles:row.contextTriangles,foundationTriangles:row.foundationTriangles,
            buildingTriangles:row.buildingTriangles,padTriangles:row.padTriangles,
            boxes:native.ground,air:native.air,groupIDs:native.groups)
    }
}
