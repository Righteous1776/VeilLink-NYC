import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Bounded disk-backed altitude authority. Call read/sample on a worker,
/// not a draw or UI callback. The cache never substitutes absent ground.
final class V15ElevationAtlas {
    enum Invalid: Error { case index, tile }
    struct Key: Hashable { let x,z:Int }
    private struct Row: Decodable {
        let x,z:Int
        let offset:UInt64
        let length:Int
        let sha256,source,sourceSHA256:String
        let decodedSHA256:String?
    }
    private struct Index: Decodable {
        let format,verticalDatum:String
        let spacing:Int
        let byteCount:UInt64
        let tiles:[Row]
    }
    let spacing:Int
    let tileCount:Int
    let coverage:V15SurveyCoverage
    private let rows:[Key:Row]
    private let file:FileHandle
    private let lock=NSLock()
    private let capacity:Int
    private let verify:(Data,String)->Bool
    private var cache=[Key:V15ElevationTile]()
    private var order=[Key]()
    init(directory:URL,cacheTiles:Int=64,verify:((Data,String)->Bool)?=nil) throws {
        let indexURL=directory.appendingPathComponent("index.json")
        let dataURL=directory.appendingPathComponent("height.bin")
        guard let indexBytes=try indexURL.resourceValues(forKeys:[.fileSizeKey]).fileSize, indexBytes>0,indexBytes<=64*1024*1024,
              let fileBytes=try dataURL.resourceValues(forKeys:[.fileSizeKey]).fileSize,fileBytes>0,
              (1...256).contains(cacheTiles) else {throw Invalid.index}
        let i=try JSONDecoder().decode(Index.self,from:Data(contentsOf:indexURL))
        guard ["NYCELEV-PACK1","NYCELEV-PACK2"].contains(i.format),i.verticalDatum=="NAVD88",[1,2,4,8,16].contains(i.spacing),
              i.byteCount==UInt64(fileBytes),!i.tiles.isEmpty,i.tiles.count<=250000 else {throw Invalid.index}
        func hashOK(_ s:String)->Bool{s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}}
        let n=64/i.spacing+1, length=24+n*n*4
        var map=[Key:Row](),offset:UInt64=0
        for r in i.tiles {
            let key=Key(x:r.x,z:r.z)
            guard (-10000...10000).contains(r.x),(-10000...10000).contains(r.z),map[key]==nil,r.offset==offset,(i.format == "NYCELEV-PACK1" ? r.length==length && r.decodedSHA256==nil : [length,28+n*n*2].contains(r.length) && r.decodedSHA256.map(hashOK)==true),
                  hashOK(r.sha256),hashOK(r.sourceSHA256),!r.source.isEmpty,r.source.utf8.count<=2048 else {throw Invalid.index}
            offset+=UInt64(r.length);guard offset<=i.byteCount else {throw Invalid.index};map[key]=r
        }
        guard offset==i.byteCount else {throw Invalid.index}
        self.verify=verify ?? Self.checksum
        guard let coverage=V15SurveyCoverage(keys:Set(map.keys)) else{throw Invalid.index}
        spacing=i.spacing;tileCount=map.count;rows=map;self.coverage=coverage
        capacity=cacheTiles;file=try FileHandle(forReadingFrom:dataURL)
    }
    deinit {try? file.close()}
    private static func checksum(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false // Linux harness injects a fixture verifier. Never skip integrity by default.
        #endif
    }
    private func load(_ key:Key)throws->V15ElevationTile?{
        lock.lock();defer{lock.unlock()}
        if let t=cache[key]{order.removeAll{$0==key};order.append(key);return t}
        guard let r=rows[key] else{return nil}
        try file.seek(toOffset:r.offset)
        guard let data=try file.read(upToCount:r.length),data.count==r.length,verify(data,r.sha256) else{throw Invalid.tile}
        let decoded=try V15ElevationTile.expanded(data)
        if let hash=r.decodedSHA256, !verify(decoded,hash){throw Invalid.tile}
        let tile=try V15ElevationTile(data:decoded)
        guard tile.cellX==key.x,tile.cellZ==key.z,tile.spacing==spacing else{throw Invalid.tile}
        if order.count>=capacity {cache.removeValue(forKey:order.removeFirst())}
        cache[key]=tile;order.append(key);return tile
    }
    /// Bounded worker-side access for shared render/collision mesh generation.
    func surveyedTile(x:Int,z:Int)throws->V15ElevationTile?{try load(Key(x:x,z:z))}
    func hasTile(x:Int,z:Int)->Bool{rows[Key(x:x,z:z)] != nil}
    struct Measurement:Equatable{
        let height:Double
        let cell:Key
        let spacing:Int
        let source:String
        let sourceSHA256:String
    }
    func measurement(x:Double,z:Double)throws->Measurement?{
        guard x.isFinite,z.isFinite,abs(x)<=640064,abs(z)<=640064 else{return nil}
        let cx=Int(floor(x/64)),cz=Int(floor(z/64))
        var keys=[Key(x:cx,z:cz)]
        // Shared boundary belongs to either tile; never interpolate across a gap.
        if x==Double(cx*64){keys.append(Key(x:cx-1,z:cz))}
        if z==Double(cz*64){keys.append(Key(x:cx,z:cz-1))}
        if x==Double(cx*64) && z==Double(cz*64){keys.append(Key(x:cx-1,z:cz-1))}
        for key in keys{
            if let h=try load(key)?.height(x:x,z:z),let r=rows[key]{
                return .init(height:h,cell:key,spacing:spacing,source:r.source,sourceSHA256:r.sourceSHA256)
            }
        }
        return nil
    }
    func height(x:Double,z:Double)throws->Double?{
        try measurement(x:x,z:z)?.height
    }
    /// Regular bounded viewport samples, suitable for asynchronous map rasterization.
    /// No-data is retained; both world and map consumers use the same heights.
    func grid(minX:Double,minZ:Double,step:Double,columns:Int,rows:Int)throws->[Double?]{
        guard minX.isFinite,minZ.isFinite,step.isFinite,step>0,step<=100000,
              (1...64).contains(columns),(1...64).contains(rows) else {throw Invalid.index}
        var output=[Double?]();output.reserveCapacity(columns*rows)
        for j in 0..<rows{for i in 0..<columns{output.append(try height(x:minX+Double(i)*step,z:minZ+Double(j)*step))}}
        return output
    }
    /// Gradient in rise/run, using shared ground samples. Missing neighbor is not zero.
    func gradient(x:Double,z:Double)throws->(x:Double,z:Double)?{
        let s=Double(spacing)
        guard let a=try height(x:x-s,z:z),let b=try height(x:x+s,z:z),
              let c=try height(x:x,z:z-s),let d=try height(x:x,z:z+s) else{return nil}
        return ((b-a)/(2*s),(d-c)/(2*s))
    }
    var cachedTileCount:Int{lock.lock();defer{lock.unlock()};return cache.count}
}


/// Index coverage represents stored survey tiles only, not a complete
/// dry-land surface, a verified sample, or a playable-world authorization.
/// Immutable and sparse; far zoom uses exact occupancy counts per block.
struct V15SurveyCoverage {
    typealias Key=V15ElevationAtlas.Key
    struct Bounds:Equatable{
        let minX,minZ,maxX,maxZ:Int
        var width:Int{maxX-minX+1}
        var height:Int{maxZ-minZ+1}
        var center:SIMD2<Double>{.init(Double(minX+maxX+1)*32,Double(minZ+maxZ+1)*32)}
        var meters:SIMD2<Double>{.init(Double(width)*64,Double(height)*64)}
    }
    struct Block:Equatable{
        let x,z,side,count:Int
        var fraction:Double{Double(count)/Double(side*side)}
        var worldX:Double{Double(x)*64}
        var worldZ:Double{Double(z)*64}
        var worldSize:Double{Double(side)*64}
    }
    struct Viewport{
        let bounds:Bounds
        let side:Int
        let blocks:[Block]
        /// At coarse scales edge blocks may straddle viewport bounds.
        let representedTiles:Int
    }
    let bounds:Bounds
    let tileCount:Int
    private let keys:Set<Key>
    private let levels:[[Key:Int]]
    static let maxBlocks=1024
    init?(keys:Set<Key>){
        guard !keys.isEmpty,keys.count<=250000,
              keys.allSatisfy({(-10000...10000).contains($0.x) && (-10000...10000).contains($0.z)})
        else{return nil}
        guard let minX=keys.map(\.x).min(),let maxX=keys.map(\.x).max(),
              let minZ=keys.map(\.z).min(),let maxZ=keys.map(\.z).max() else{return nil}
        bounds = .init(minX:minX,minZ:minZ,maxX:maxX,maxZ:maxZ)
        self.keys=keys;tileCount=keys.count
        // Build exact signed power-of-two aggregates once on the atlas
        // worker. Use floor division, not truncation toward zero.
        var previous=[Key:Int](uniqueKeysWithValues:keys.map{($0,1)})
        var levels=[[Key:Int]]()
        levels.append(previous)
        for _ in 1...15{
            var next=[Key:Int]()
            for (k,count) in previous{
                let p=Key(x:Self.floorDiv(k.x,2),z:Self.floorDiv(k.z,2))
                next[p,default:0]+=count
            }
            levels.append(next);previous=next
        }
        self.levels=levels
    }
    static func floorDiv(_ n:Int,_ d:Int)->Int{
        precondition(d>0)
        let q=n/d,r=n%d
        return r<0 ? q-1:q
    }
    func contains(_ point:SIMD2<Double>)->Bool{
        guard point.x.isFinite,point.y.isFinite,abs(point.x)<=640064,abs(point.y)<=640064 else{return false}
        return keys.contains(.init(x:Int(floor(point.x/64)),z:Int(floor(point.y/64))))
    }
    /// At most 1024 visited screen blocks, independent of total source
    /// tile count. A block's alpha is its actual stored tile density.
    func viewport(center:SIMD2<Double>,half:SIMD2<Double>,scale:Double)->Viewport?{
        guard center.x.isFinite,center.y.isFinite,half.x.isFinite,half.y.isFinite,
              abs(center.x)<=640064,abs(center.y)<=640064,
              half.x>0,half.y>0,half.x<=1280128,half.y<=1280128,
              scale.isFinite,scale>0,scale<=2 else{return nil}
        let loX=max(bounds.minX,Int(floor((center.x-half.x)/64)))
        let loZ=max(bounds.minZ,Int(floor((center.y-half.y)/64)))
        let hiX=min(bounds.maxX,Int(floor((center.x+half.x)/64)))
        let hiZ=min(bounds.maxZ,Int(floor((center.y+half.y)/64)))
        guard loX<=hiX,loZ<=hiZ else{return nil}
        let region=Bounds(minX:loX,minZ:loZ,maxX:hiX,maxZ:hiZ)
        var level=0,side=1
        while level<levels.count-1{
            let cols=Self.floorDiv(hiX,side)-Self.floorDiv(loX,side)+1
            let rows=Self.floorDiv(hiZ,side)-Self.floorDiv(loZ,side)+1
            if cols*rows<=Self.maxBlocks && Double(side)*64*scale>=3{break}
            level+=1;side*=2
        }
        let lx=Self.floorDiv(loX,side),lz=Self.floorDiv(loZ,side)
        let hx=Self.floorDiv(hiX,side),hz=Self.floorDiv(hiZ,side)
        guard (hx-lx+1)*(hz-lz+1)<=Self.maxBlocks else{return nil}
        var blocks=[Block](),total=0
        for z in lz...hz{for x in lx...hx{
            guard let count=levels[level][.init(x:x,z:z)] else{continue}
            blocks.append(.init(x:x*side,z:z*side,side:side,count:count));total+=count
        }}
        return .init(bounds:region,side:side,blocks:blocks,representedTiles:total)
    }
}
