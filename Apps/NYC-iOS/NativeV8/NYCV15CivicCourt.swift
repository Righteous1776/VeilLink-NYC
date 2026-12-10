import Foundation

/// Recreation surface admitted from measured source geometry. No invented
/// hoops, ball simulation, or claimed real NYC court coordinates.
struct V15CivicCourt:Decodable{
    let id,sourceSHA256,geometrySHA256:String
    let triangles,width,height,walkableCells:Int
    let bounds:[[Double]]
    let groundOffset,step,radius:Double
    let origin:[Double]
    let components:[Int]
    let anchors:[[Double]]
    let rows:[String]
    static let pin="7a7ec4a82e3430b9d9e919c0555febd1e348ba0073d8abc0a69f21482e0f346c"
    static let sourceTriangles=1556
    static let expectedCells=9324
    static let lobby=SIMD2<Double>(-0.125,-2.125)
    var valid:Bool{
        guard id=="basketball-court",sourceSHA256==Self.pin,geometrySHA256.utf8.count==64,
              geometrySHA256.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),
              triangles==Self.sourceTriangles,walkableCells==Self.expectedCells,components==[walkableCells],
              step==0.25,radius==0.30,groundOffset.isFinite,abs(groundOffset)<0.10,
              (1...160).contains(width),(1...160).contains(height),width*height<=16000,
              origin.count==2,origin.allSatisfy({$0.isFinite && abs($0)<=40}),
              bounds.count==2,bounds.allSatisfy({$0.count==3 && $0.allSatisfy{$0.isFinite && abs($0)<=40}}),
              (0..<3).allSatisfy({bounds[1][$0]>bounds[0][$0]}),
              abs(bounds[0][1]-groundOffset)<0.0001,
              rows.count==height,rows.allSatisfy({$0.utf8.count==width && $0.utf8.allSatisfy{$0==48 || $0==49}}),
              rows.reduce(0,{$0+$1.utf8.filter{$0==49}.count})==walkableCells,
              anchors.count==2,anchors.allSatisfy({$0.count==2 && $0.allSatisfy{$0.isFinite && abs($0)<=40}}),
              clear(anchors[0][0],anchors[0][1]),clear(anchors[1][0],anchors[1][1]) else{return false}
        // Independently verify the claimed connected component in Swift.
        let start=Int(floor((anchors[0][1]-origin[1])/step))*width+Int(floor((anchors[0][0]-origin[0])/step))
        var queue=[start],visited=Set(queue),cursor=0
        while cursor<queue.count{
            let i=queue[cursor];cursor+=1
            for (dx,dz) in [(1,0),(-1,0),(0,1),(0,-1)]{
                let x=i%width+dx,z=i/width+dz
                if open(x,z),visited.insert(z*width+x).inserted{queue.append(z*width+x)}
            }
        }
        return visited.count==walkableCells
    }
    private func open(_ x:Int,_ z:Int)->Bool{
        guard (0..<width).contains(x),rows.indices.contains(z) else{return false}
        let row=rows[z].utf8
        guard x<row.count else{return false}
        return row[row.index(row.startIndex,offsetBy:x)]==49
    }
    func clear(_ x:Double,_ z:Double)->Bool{
        guard origin.count==2,step==0.25,x.isFinite,z.isFinite,abs(x)<=40,abs(z)<=40 else{return false}
        return open(Int(floor((x-origin[0])/step)),Int(floor((z-origin[1])/step)))
    }
    var entry:SIMD2<Double>{.init(anchors[0][0],anchors[0][1])}
    var far:SIMD2<Double>{.init(anchors[1][0],anchors[1][1])}
    var floorBounds:CGRect{.init(x:origin[0],y:origin[1],width:Double(width)*step,height:Double(height)*step)}
    var walkable:[CGRect]{
        var runs=[CGRect]()
        for z in 0..<height{
            var x=0
            while x<width{
                guard open(x,z) else{x+=1;continue}
                let start=x
                repeat{x+=1}while open(x,z)
                runs.append(.init(x:origin[0]+Double(start)*step,y:origin[1]+Double(z)*step,width:Double(x-start)*step,height:step))
            }
        }
        return runs
    }
    func nearExit(x:Double,z:Double)->Bool{
        clear(x,z) && hypot(x-entry.x,z-entry.y)<=0.42
    }
    func markers(fallback:Bool)->[SIMD4<Float>]{
        var result=[SIMD4<Float>]()
        if fallback{
            for r in walkable{result+=Self.quad(x:r.minX,z:r.minY,w:r.width,d:r.height,y:0.012,color:0x35444e)}
        }
        result+=Self.quad(x:entry.x-0.17,z:entry.y-0.17,w:0.34,d:0.34,y:0.065,color:0xe4bf70)
        return result
    }
    private static func quad(x:Double,z:Double,w:Double,d:Double,y:Float,color:UInt32)->[SIMD4<Float>]{
        let a=Float(x),b=Float(z),c=Float(x+w),e=Float(z+d),v=Float(color)
        return [.init(a,y,b,v),.init(c,y,b,v),.init(c,y,e,v),.init(a,y,b,v),.init(c,y,e,v),.init(a,y,e,v)]
    }
    static func lobbyMarker()->[SIMD4<Float>]{
        guard installed != nil else{return []}
        return quad(x:lobby.x-0.12,z:lobby.y-0.12,w:0.24,d:0.24,y:0.026,color:0x769bcc)
    }
    static func nearLobby(x:Double,z:Double)->Bool{
        x.isFinite && z.isFinite && hypot(x-lobby.x,z-lobby.y)<=0.30
    }
    private struct Catalogue:Decodable{
        let schema:Int
        let records:[V15CivicCourt]
        // Only court is decoded as the runtime-admitted record. The diner
        // has no walkable surface and cannot be admitted as an interior.
        init(from decoder:Decoder)throws{
            let c=try decoder.container(keyedBy:Keys.self)
            schema=try c.decode(Int.self,forKey:.schema)
            records=try c.decode([V15CivicCourt].self,forKey:.records)
        }
        enum Keys:String,CodingKey{case schema,records}
    }
    static func load(_ root:URL)->Self?{
        let file=root.appendingPathComponent("CIVIC_GEOMETRY.json")
        guard let v=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              v.isRegularFile==true,v.isSymbolicLink != true,let size=v.fileSize,size>0,size<=512*1024,
              let data=try? Data(contentsOf:file),data.count==size,
              let result=try? JSONDecoder().decode(Catalogue.self,from:data),result.schema==1,
              result.records.count==2,Set(result.records.map{$0.id})==["basketball-court","roadside-diner"],
              let court=result.records.first(where:{$0.id=="basketball-court"}),court.valid else{return nil}
        let geometry=root.appendingPathComponent("basketball-court.meshbin")
        guard let g=try? geometry.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              g.isRegularFile==true,g.isSymbolicLink != true,g.fileSize==sourceTriangles*96 else{return nil}
        return court
    }
    static let installed=load(Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15CivicProps"))
}
enum V15CourtAction:Equatable{
    case enter,leave
    var token:String{self == .enter ? "court-enter":"court-leave"}
    var title:String{self == .enter ? "Enter recreation court":"Return to pavilion"}
}
struct V15CourtEvidence:Equatable{
    let action:V15CourtAction
    let epoch,frame:UInt64
    let time:Double
    func fresh(now:Double,epoch:UInt64)->Bool{
        self.epoch==epoch && epoch>0 && frame>0 && time.isFinite && now.isFinite && now>=time && now-time<=1.25
    }
}
