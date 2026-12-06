import Foundation
import CryptoKit
import simd

/// Offline original lamp locations. Select a bounded, camera-relative pool.
final class V9StreetLights {
    private struct Index:Decodable {let lampSites:Int;let lampSitesSHA256:String}
    private struct Site:Decodable {
        let x,y,z,tx,tz,intensity,range:Float
        let color:UInt32;let spot:Bool;let store:Bool?
    }
    private struct SpatialSites {let sites:[Site];let cells:[V8CellID:[Int]]}
    private let lock=NSLock()
    private var reply:Result<SpatialSites,Error>?
    private var sites:[Site]?
    private var cells=[V8CellID:[Int]]()
    private(set) var error:String?
    private(set) var count=0
    var ready:Bool {sites != nil && error==nil}
    init(directory:URL,reserve:((Int)->V8StreamPermit?)?=nil){
        let permit=reserve?(0)
        if reserve != nil && permit==nil{error="Asset worker admission rejected";return}
        DispatchQueue.global(qos:.userInitiated).async{[weak self,permit] in
            defer{permit?.finish()}
            let result=Result{()throws->SpatialSites in
                let url=directory.appendingPathComponent("world-street.index.json")
                let idx=try JSONDecoder().decode(Index.self,from:Data(contentsOf:url))
                let file=directory.appendingPathComponent("world-lamps.json")
                guard idx.lampSites>=100,idx.lampSites<=100_000,
                      let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=32*1024*1024 else{throw V8PackError.invalid("Lamp index")}
                let b=try Data(contentsOf:file)
                guard SHA256.hash(data:b).map({String(format:"%02x",$0)}).joined()==idx.lampSitesSHA256 else{throw V8PackError.invalid("Lamp checksum")}
                let list=try JSONDecoder().decode([Site].self,from:b)
                guard list.count==idx.lampSites,list.allSatisfy({s in
                    [s.x,s.y,s.z,s.tx,s.tz,s.intensity,s.range].allSatisfy{$0.isFinite && abs($0)<=1_000_000} &&
                    s.y>0 && s.y<=100 && s.range>0 && s.range<=50 && s.intensity>0 && s.intensity<=1000 && s.color<=0xffffff && (s.store != true || (s.spot && s.range==12))
                }) else{throw V8PackError.invalid("Lamp records")}
                var cells=[V8CellID:[Int]]()
                for (i,s) in list.enumerated(){
                    let cell=V8CellID(x:Int32(floor(s.x/128)),z:Int32(floor(s.z/128)))
                    cells[cell,default:[]].append(i)
                }
                return SpatialSites(sites:list,cells:cells)
            }
            guard let self else{return}
            self.lock.lock();self.reply=result;self.lock.unlock()
        }
    }
    func sample(params:SIMD4<Float>,mode:SIMD4<Float>,environment:V9Environment,pressure:UInt32)->[SIMD4<Float>]{
        lock.lock();let response=reply;reply=nil;lock.unlock()
        if let response {switch response{case .success(let s):sites=s.sites;cells=s.cells;case .failure(let e):error=e.localizedDescription}}
        var values=Array(repeating:SIMD4<Float>.zero,count:36)
        count=0
        let scale=max(0,min(1.25,(environment.state.x-0.36)*1.15))
        guard let sites,scale>0.001,mode.w<0.5,pressure<2 else{return values}
        let cap=pressure==1 ? 6:12
        let eye=SIMD2<Float>(params.x,params.y)
        var nearest=[(Float,Int)]()
        let cx=Int32(floor(eye.x/128)),cz=Int32(floor(eye.y/128))
        for dx in -1...1 {for dz in -1...1 {
            guard let candidates=cells[V8CellID(x:cx+Int32(dx),z:cz+Int32(dz))] else{continue}
            for i in candidates {
                let s=sites[i],delta=SIMD2(s.x,s.z)-eye,d=simd_length_squared(delta)
                // Retail lamps have a shorter physical reach; do not let
                // distant storefronts displace useful street lighting.
                if s.store==true && d>40*40{continue}
                guard d<115*115 else{continue}
                if nearest.count==cap,let last=nearest.last,d>last.0 || (d==last.0 && i>last.1){continue}
                let insert=nearest.firstIndex{$0.0>d || ($0.0==d && $0.1>i)} ?? nearest.count
                nearest.insert((d,i),at:insert)
                if nearest.count>cap{nearest.removeLast()}
            }
        }}
        for (j,p) in nearest.enumerated(){
            let s=sites[p.1],color=V9Environment.rgb(s.color)
            let delta=SIMD3<Float>(s.tx-s.x,-s.y,s.tz-s.z)
            let dir=simd_normalize(delta)
            let fade=max(0,min(1,(115-sqrt(p.0))/44))
            values[j*3]=SIMD4(s.x-params.x,s.y,s.z-params.y,s.range)
            values[j*3+1]=SIMD4(color.x,color.y,color.z,s.intensity*scale*fade*fade*(3-2*fade))
            values[j*3+2]=SIMD4(dir.x,dir.y,dir.z,s.store==true ? 2:(s.spot ? 1:0))
        }
        count=nearest.count;return values
    }
}
