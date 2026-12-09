import Foundation

/// Original source coordinates are preserved exactly. Navigation evidence is
/// generated offline from the same converted triangle stream as the renderer.
enum V15HospitalRoom:String,Codable,CaseIterable{
    case corridor="hospital-corridor-straight"
    case junction="hospital-corridor-end-doors"
    case ward="hospital-ward"
    var title:String{
        switch self{
        case .corridor:return "CARE CORRIDOR"
        case .junction:return "CARE JUNCTION"
        case .ward:return "CARE WARD"
        }
    }
    var chinese:String{
        switch self{
        case .corridor:return "医院走廊"
        case .junction:return "医院通道"
        case .ward:return "医院病房"
        }
    }
    var triangles:Int{
        switch self{case .corridor:return 3478;case .junction:return 4410;case .ward:return 40510}
    }
    var pin:String{
        switch self{
        case .corridor:return "93cb8c6f47a20de0de51df5cd74ba995d270b0bb058494a2b4398dc2e283cba2"
        case .junction:return "80527a9c4601329bd17647d88a01c776223ef1a58f0ea03379ad725eb64a9466"
        case .ward:return "673fcc743fcb84cb1fd01253526902b4067a4711f2b7e7a194d0cca4a1ecfcf2"
        }
    }
    var triangleBudget:Int{self == .ward ? 42000:32768}
    var next:Self?{self == .corridor ? .junction:self == .junction ? .ward:nil}
    var previous:Self?{self == .ward ? .junction:self == .junction ? .corridor:nil}
}
struct V15HospitalGrid:Decodable{
    let id:V15HospitalRoom
    let sourceSHA256,geometrySHA256:String
    let origin:[Double]
    let step,radius:Double
    let width,height,triangles,walkableCells:Int
    let componentSizes:[Int]
    let rows:[String]
    private var count:Int{rows.reduce(0){$0+$1.utf8.filter{$0==49}.count}}
    private func hash(_ value:String)->Bool{
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    var valid:Bool{
        guard sourceSHA256==id.pin,hash(geometrySHA256),origin.count==2,
              origin.allSatisfy({$0.isFinite && abs($0)<=20}),
              step==0.125,radius==0.30,(1...160).contains(width),(1...160).contains(height),
              width*height<=16000,rows.count==height,triangles==id.triangles,
              triangles<=id.triangleBudget,!componentSizes.isEmpty,componentSizes.count<=16000,
              componentSizes.allSatisfy({(1...16000).contains($0)}),
              componentSizes.reduce(0,+)==walkableCells,walkableCells<=width*height,
              rows.allSatisfy({$0.utf8.count==width && $0.utf8.allSatisfy{$0==48 || $0==49}}),
              count==componentSizes[0],componentSizes[0]>=100 else{return false}
        return connectedCount()==count
    }
    func open(_ x:Int,_ z:Int)->Bool{
        guard (0..<width).contains(x),(0..<height).contains(z),rows.indices.contains(z) else{return false}
        let row=rows[z].utf8
        guard x<row.count else{return false}
        return row[row.index(row.startIndex,offsetBy:x)]==49
    }
    func center(_ x:Int,_ z:Int)->SIMD2<Double>{
        .init(origin[0]+(Double(x)+0.5)*step,origin[1]+(Double(z)+0.5)*step)
    }
    func clear(_ x:Double,_ z:Double)->Bool{
        guard x.isFinite,z.isFinite,abs(x)<=20,abs(z)<=20,origin.count==2 else{return false}
        return open(Int(floor((x-origin[0])/step)),Int(floor((z-origin[1])/step)))
    }
    private func connectedCount()->Int{
        guard let z=rows.firstIndex(where:{$0.contains("1")}),
              let x=rows[z].utf8.firstIndex(of:49).map({rows[z].utf8.distance(from:rows[z].utf8.startIndex,to:$0)}) else{return 0}
        var queue=[z*width+x],visited=Set(queue),cursor=0
        while cursor<queue.count{
            let i=queue[cursor];cursor+=1
            for (dx,dz) in [(1,0),(-1,0),(0,1),(0,-1)]{
                let a=i%width+dx,b=i/width+dz
                if open(a,b),visited.insert(b*width+a).inserted{queue.append(b*width+a)}
            }
        }
        return visited.count
    }
    var bounds:CGRect{.init(x:origin[0],y:origin[1],width:Double(width)*step,height:Double(height)*step)}
    var walkable:[CGRect]{
        var result=[CGRect]()
        for z in 0..<height{
            var x=0
            while x<width{
                guard open(x,z) else{x+=1;continue}
                let start=x
                repeat{x+=1}while open(x,z)
                result.append(.init(x:origin[0]+Double(start)*step,y:origin[1]+Double(z)*step,width:Double(x-start)*step,height:step))
            }
        }
        return result
    }
    /// Portal markers are game-assigned positions within the admitted
    /// component, not claims that source doors have an animation.
    private func endpoint(front:Bool)->SIMD2<Double>?{
        let levels=front ? Array((0..<height).reversed()):Array(0..<height)
        for z in levels{
            let candidates=(0..<width).filter{open($0,z)}
            if let x=candidates.min(by:{
                let a=abs(center($0,z).x),b=abs(center($1,z).x)
                return a==b ? $0<$1:a<b
            }){return center(x,z)}
        }
        return nil
    }
    var entry:SIMD2<Double>?{endpoint(front:true)}
    var exit:SIMD2<Double>?{endpoint(front:false)}
    func near(_ point:SIMD2<Double>,_ target:SIMD2<Double>?)->Bool{
        guard let target,clear(point.x,point.y) else{return false}
        return hypot(point.x-target.x,point.y-target.y)<=0.28
    }
    func markers(fallback:Bool)->[SIMD4<Float>]{
        var output=[SIMD4<Float>]()
        func quad(_ x:Double,_ z:Double,_ w:Double,_ d:Double,_ y:Float,_ color:UInt32){
            let a=Float(x),b=Float(z),c=Float(x+w),e=Float(z+d)
            output += [SIMD4(a,y,b,Float(color)),SIMD4(c,y,b,Float(color)),SIMD4(c,y,e,Float(color)),
                       SIMD4(a,y,b,Float(color)),SIMD4(c,y,e,Float(color)),SIMD4(a,y,e,Float(color))]
        }
        if fallback{
            for rect in walkable{quad(rect.minX,rect.minY,rect.width,rect.height,0.012,0x35444e)}
        }
        if let p=entry{quad(p.x-0.10,p.y-0.10,0.20,0.20,0.027,0xe4bf70)}
        if let p=exit{quad(p.x-0.10,p.y-0.10,0.20,0.20,0.027,id == .ward ? 0x82c6a0:0x62b7ad)}
        return output
    }
}
struct V15HospitalCatalogue:Decodable{
    let schema:Int
    let rooms:[V15HospitalGrid]
    var valid:Bool{
        schema==1 && rooms.count==V15HospitalRoom.allCases.count &&
        Set(rooms.map{$0.id})==Set(V15HospitalRoom.allCases) &&
        rooms.allSatisfy{$0.valid && $0.entry != nil && $0.exit != nil}
    }
    func grid(_ room:V15HospitalRoom)->V15HospitalGrid?{rooms.first{$0.id==room}}
    static func load(_ root:URL)->Self?{
        let file=root.appendingPathComponent("CARE_NAVIGATION_EVIDENCE.json")
        guard let v=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,n>0,n<=512*1024,
              let data=try? Data(contentsOf:file),data.count==n,
              let value=try? JSONDecoder().decode(Self.self,from:data),value.valid,
              value.rooms.allSatisfy({room in
                  let path=root.appendingPathComponent(room.id.rawValue+".meshbin")
                  return (try? path.resourceValues(forKeys:[.fileSizeKey]).fileSize)==room.triangles*96
              }) else{return nil}
        return value
    }
    static let installed=load(Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15CareProps"))
}
enum V15HospitalAction:Equatable{
    case enter,forward,back
    var token:String{
        switch self{case .enter:return "care-enter";case .forward:return "care-forward";case .back:return "care-back"}
    }
    var title:String{
        switch self{case .enter:return "Enter care wing";case .forward:return "Continue to next room";case .back:return "Return to previous room"}
    }
}
enum V15HospitalAccess{
    static let lobby=SIMD2<Double>(-0.125,2.625)
    static var available:Bool{V15HospitalCatalogue.installed != nil}
    static func lobbyMarker()->[SIMD4<Float>]{
        guard available else{return []}
        let x=Float(lobby.x),z=Float(lobby.y),w:Float=0.115,y:Float=0.025,c=Float(0x62b7ad)
        return [.init(x-w,y,z-w,c),.init(x+w,y,z-w,c),.init(x+w,y,z+w,c),.init(x-w,y,z-w,c),.init(x+w,y,z+w,c),.init(x-w,y,z+w,c)]
    }
    static func nearLobby(x:Double,z:Double)->Bool{
        x.isFinite && z.isFinite && hypot(x-lobby.x,z-lobby.y)<=0.30
    }
    static func action(room:V15HospitalRoom,grid:V15HospitalGrid,x:Double,z:Double)->V15HospitalAction?{
        let p=SIMD2(x,z)
        if grid.near(p,grid.entry){return .back}
        if room.next != nil && grid.near(p,grid.exit){return .forward}
        return nil
    }
}
struct V15HospitalEvidence:Equatable{
    let action:V15HospitalAction
    let epoch,frame:UInt64
    let time:Double
    func fresh(now:Double,epoch:UInt64)->Bool{
        self.epoch==epoch && epoch>0 && frame>0 && time.isFinite && now.isFinite && now>=time && now-time<=1.25
    }
}
