import Foundation

/// A single immutable atlas covers the entire shop, regardless of stock.
/// Its labels describe real catalog entries and actual fixture positions.
struct V15RetailLabelTile:Equatable{
    let index:Int
    let title:String
    let detail:String
    let color:UInt32
    let foreground:UInt32
    static let width=256,height=64,columns=4,rows=8
    static let atlasWidth=width*columns
    static let atlasHeight=height*rows
    var valid:Bool{
        (0..<(Self.columns*Self.rows)).contains(index) &&
        !title.isEmpty && title.utf8.count<=64 && detail.utf8.count<=64 &&
        color<=0xffffff && foreground<=0xffffff
    }
    var pixelRect:CGRect{
        .init(x:(index%Self.columns)*Self.width,y:(index/Self.columns)*Self.height,
              width:Self.width,height:Self.height)
    }
    var uv:SIMD4<Float>{
        let r=pixelRect
        return .init(Float(r.minX+1)/Float(Self.atlasWidth),
                     Float(r.minY+1)/Float(Self.atlasHeight),
                     Float(r.maxX-1)/Float(Self.atlasWidth),
                     Float(r.maxY-1)/Float(Self.atlasHeight))
    }
}
struct V15RetailLabelVertex:Equatable{
    let position:SIMD4<Float>
    let uv:SIMD4<Float>
    var valid:Bool{
        position.x.isFinite && position.y.isFinite && position.z.isFinite &&
        abs(position.x)<=3 && (0...4.45).contains(position.y) &&
        abs(position.z)<=6 && position.w==1 &&
        (0...1).contains(uv.x) && (0...1).contains(uv.y) && uv.z==0 && uv.w==0
    }
}
struct V15RetailLabelLayout{
    let tiles:[V15RetailLabelTile]
    let vertices:[V15RetailLabelVertex]
    var triangles:Int{vertices.count/3}
    var valid:Bool{
        !tiles.isEmpty && tiles.count<=32 &&
        Set(tiles.map{$0.index}).count==tiles.count &&
        tiles.allSatisfy{$0.valid} && vertices.count==tiles.count*6 &&
        vertices.allSatisfy{$0.valid} && triangles<=64
    }
    private struct Builder{
        var tiles:[V15RetailLabelTile]=[]
        var vertices:[V15RetailLabelVertex]=[]
        mutating func sign(title:String,detail:String="",color:UInt32,foreground:UInt32=0xffffff,
                           center:SIMD3<Float>,right:SIMD3<Float>,width:Float,height:Float){
            let tile=V15RetailLabelTile(index:tiles.count,title:title,detail:detail,color:color,foreground:foreground)
            tiles.append(tile)
            let half=right*(width/2),up=SIMD3<Float>(0,height/2,0)
            let p=[center-half+up,center+half+up,center+half-up,center-half-up]
            let uv=tile.uv
            let coords=[SIMD2(uv.x,uv.y),SIMD2(uv.z,uv.y),SIMD2(uv.z,uv.w),SIMD2(uv.x,uv.w)]
            for i in [0,1,2,0,2,3]{
                let v=p[i],t=coords[i]
                vertices.append(.init(position:.init(v.x,v.y,v.z,1),uv:.init(t.x,t.y,0,0)))
            }
        }
    }
    static func lodgingCorridor()->Self?{
        var b=Builder()
        for door in V15LodgingLayout.doors{
            b.sign(title:"GUEST ROOM "+String(door.id),detail:"VISITOR ACCOMMODATION",
                   color:0x354955,center:door.sign,right:.init(0,0,1),width:0.64,height:0.14)
        }
        b.sign(title:"RECEPTION",detail:"CHECK IN / CHECK OUT",color:0x68563d,
               center:.init(-1.17,1.60,Float(V15LodgingLayout.reception.y)),
               right:.init(0,0,-1),width:0.78,height:0.18)
        let result=Self(tiles:b.tiles,vertices:b.vertices)
        return result.valid ? result:nil
    }
    static func build(catalog:V15RetailCatalog)->Self?{
        var b=Builder()
        for fixture in V15RetailLayout.fixtures{
            let rect=fixture.footprint
            let front=fixture.facesRight ? rect.maxX-0.02:rect.minX+0.02
            let sign:Float=fixture.facesRight ? 1:-1
            let right=SIMD3<Float>(0,0,-sign)
            let z=Float(rect.center.z)
            b.sign(title:fixture.department.title.uppercased(),detail:"CITY MARKET",
                   color:fixture.department.color,
                   center:.init(Float(front)+sign*0.026,1.70,z),right:right,
                   width:Float(rect.depth-0.15),height:0.145)
            let products=catalog.products(in:fixture.department)
            guard !products.isEmpty else{return nil}
            for (level,y) in [Float(0.24),0.62,1.0,1.38].enumerated(){
                let item=products[level%products.count]
                b.sign(title:item.title,detail:String(item.price)+" CR  /  "+item.unit,
                       color:0xf2efe6,foreground:0x263238,
                       center:.init(Float(front)+sign*0.015,y+0.01,z),
                       right:right,width:0.48,height:0.048)
            }
        }
        // Sign faces the aisle, over the source coffee counter. No collision
        // is added outside the existing counter footprint.
        b.sign(title:"CHECKOUT",detail:"GAME CREDITS ONLY",color:0x33424b,
               center:.init(-1.284,1.45,-2),right:.init(0,0,-1),
               width:0.67,height:0.19)
        let result=Self(tiles:b.tiles,vertices:b.vertices)
        return result.valid ? result:nil
    }
}
