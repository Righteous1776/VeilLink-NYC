import Foundation
import SwiftUI

/// Full-map-owned worker. One active request and one latest pending request.
/// Terrain IO never runs in Canvas, UI callbacks or the rendering engine.
final class V15TerrainMapModel:ObservableObject {
    @Published private(set) var frame:V15TerrainMapFrame?
    @Published private(set) var status="idle"
    private let queue=DispatchQueue(label:"nyc.v15.terrain-map",qos:.utility)
    private var desired:V15TerrainMapRequest?
    private var busy=false
    private var scheduled:DispatchWorkItem?
    // Worker queue only.
    private var atlasResult:Result<V15ElevationAtlas,Error>?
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
                if self.atlasResult==nil{
                    let directory=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/Elevation",isDirectory:true)
                    self.atlasResult=Result{try V15ElevationAtlas(directory:directory)}
                }
                guard let atlas=try self.atlasResult?.get() else{return nil}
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
