import Foundation
import SwiftUI

/// Full-map-owned worker. One active request and one latest pending request.
/// Terrain IO never runs in Canvas, UI callbacks or the rendering engine.
final class V15TerrainMapModel:ObservableObject {
    @Published private(set) var frame:V15TerrainMapFrame?
    @Published private(set) var status="idle"
    @Published private(set) var selectedPoint:SIMD2<Double>?
    @Published private(set) var selectedHeight:Double?
    @Published private(set) var measurement:V15ElevationAtlas.Measurement?
    @Published private(set) var coverage:V15SurveyCoverage?
    @Published private(set) var coverageStatus="idle"
    private var coverageBusy=false
    @Published private(set) var probeStatus="idle"
    private var queryBusy=false
    private var pendingProbe:SIMD2<Double>?
    private let queue=DispatchQueue(label:"nyc.v15.terrain-map",qos:.utility)
    private var desired:V15TerrainMapRequest?
    private var busy=false
    private var scheduled:DispatchWorkItem?
    // Worker queue only.
    private var atlasResult:Result<V15ElevationAtlas,Error>?
    // Same serial IO owner as the viewport. At most one active point
    // query and one replaceable pending point; no IO on the main thread.
    func probe(_ p:SIMD2<Double>){
        guard p.x.isFinite,p.y.isFinite,abs(p.x)<=100000,abs(p.y)<=100000 else{
            clearProbe(status:"no coverage");return
        }
        selectedPoint=p;selectedHeight=nil;measurement=nil;probeStatus="loading"
        pendingProbe=p
        launchProbe()
    }
    func clearProbe(status:String="idle"){
        selectedPoint=nil;selectedHeight=nil;measurement=nil;probeStatus=status;pendingProbe=nil
    }
    func loadCoverage(){
        guard coverage==nil,!coverageBusy else{return}
        coverageBusy=true;coverageStatus="loading"
        queue.async{[weak self] in
            guard let self else{return}
            let result=Result{try self.atlas().coverage}
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.coverageBusy=false
                switch result{
                case .success(let value):self.coverage=value;self.coverageStatus="ready"
                case .failure:self.coverageStatus="unavailable"
                }
            }
        }
    }
    private func atlas()throws->V15ElevationAtlas{
        if atlasResult==nil{
            let directory=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/Elevation",isDirectory:true)
            atlasResult=Result{try V15ElevationAtlas(directory:directory)}
        }
        return try atlasResult!.get()
    }
    private func launchProbe(){
        guard !queryBusy,let p=pendingProbe else{return}
        pendingProbe=nil;queryBusy=true
        queue.async{[weak self] in
            guard let self else{return}
            let result=Result{try self.atlas().measurement(x:p.x,z:p.y)}
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.queryBusy=false
                if self.selectedPoint==p{
                    switch result{
                    case .success(let value):
                        self.measurement=value;self.selectedHeight=value?.height
                        self.probeStatus=value == nil ? "no coverage":"ready"
                    case .failure:
                        self.measurement=nil;self.selectedHeight=nil;self.probeStatus="unavailable"
                    }
                }
                self.launchProbe()
            }
        }
    }
    func update(_ request:V15TerrainMapRequest?){
        guard request != desired else{return}
        desired=request;frame=nil;scheduled?.cancel();scheduled=nil
        status=request==nil ? "idle":"loading"
        guard request != nil else{return}
        let item=DispatchWorkItem{[weak self] in self?.launch()}
        scheduled=item
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:item)
    }
    private func launch(){
        guard !busy,let request=desired else{return}
        busy=true
        queue.async{[weak self] in
            guard let self else{return}
            let result=Result{()throws->V15TerrainMapFrame? in
                let atlas=try self.atlas()
                let n=V15TerrainMapRequest.count
                let h=try atlas.grid(minX:request.minX,minZ:request.minZ,step:request.step,columns:n,rows:n)
                return V15TerrainMapFrame.build(request:request,heights:h)
            }
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.busy=false
                if self.desired==request{
                    switch result{
                    case .success(let value):
                        self.frame=value
                        self.status=(value?.cells.isEmpty == false) ? "ready":"no coverage"
                    case .failure:self.frame=nil;self.status="unavailable"
                    }
                }else if self.desired != nil{
                    self.scheduled?.cancel()
                    self.launch()
                }
            }
        }
    }
}
