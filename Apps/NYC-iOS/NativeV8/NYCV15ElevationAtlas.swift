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
        spacing=i.spacing;tileCount=map.count;rows=map;capacity=cacheTiles;file=try FileHandle(forReadingFrom:dataURL)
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
    func height(x:Double,z:Double)throws->Double?{
        guard x.isFinite,z.isFinite,abs(x)<=640064,abs(z)<=640064 else{return nil}
        let cx=Int(floor(x/64)),cz=Int(floor(z/64))
        var keys=[Key(x:cx,z:cz)]
        // Shared boundary belongs to either tile; never interpolate across a gap.
        if x==Double(cx*64){keys.append(Key(x:cx-1,z:cz))}
        if z==Double(cz*64){keys.append(Key(x:cx,z:cz-1))}
        if x==Double(cx*64) && z==Double(cz*64){keys.append(Key(x:cx-1,z:cz-1))}
        for key in keys{if let h=try load(key)?.height(x:x,z:z){return h}}
        return nil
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
