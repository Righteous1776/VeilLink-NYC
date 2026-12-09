import Foundation

/// Draw a game-assigned market plaque on the source facade. No new wall
/// opening, physical obstruction, real-world business or address is claimed.
struct V15MarketFrontage:Equatable{
    let portal:V15RetailPortal
    let vertices:[SIMD4<Float>]
    var origin:SIMD2<Float>{.init(Float(portal.wallX),Float(portal.wallZ))}
    var triangles:Int{vertices.count/3}
    static let maximumVertices=240
    var valid:Bool{
        guard portal.valid,!vertices.isEmpty,vertices.count%3==0,
              vertices.count<=Self.maximumVertices else{return false}
        return vertices.allSatisfy{p in
            let depth=Double(p.x)*portal.normalX+Double(p.z)*portal.normalZ
            return p.x.isFinite && p.y.isFinite && p.z.isFinite && p.w.isFinite &&
                abs(p.x)<=1 && abs(p.z)<=1 &&
                Double(p.y)>=portal.base-0.01 && Double(p.y)<=portal.base+3.1 &&
                (0...16777215).contains(p.w) && p.w.rounded()==p.w &&
                (0.005...0.16).contains(depth)
        }
    }
    private struct Builder{
        let portal:V15RetailPortal
        var vertices:[SIMD4<Float>]=[]
        func point(_ x:Double,_ y:Double,_ depth:Double,color:UInt32)->SIMD4<Float>{
            let dx=portal.normalZ*x+portal.normalX*depth
            let dz = -portal.normalX*x+portal.normalZ*depth
            return .init(Float(dx),Float(portal.base+y),Float(dz),Float(color))
        }
        mutating func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double,
                           depth:Double,color:UInt32){
            let a=point(x,y+h,depth,color:color),b=point(x+w,y+h,depth,color:color)
            let c=point(x+w,y,depth,color:color),d=point(x,y,depth,color:color)
            vertices += [a,b,c,a,c,d]
        }
        mutating func stroke(_ a:SIMD2<Double>,_ b:SIMD2<Double>,width:Double,
                             depth:Double,color:UInt32){
            let dx=b.x-a.x,dy=b.y-a.y,len=hypot(dx,dy)
            guard len>1e-8 else{return}
            let px = -dy/len*width/2,py=dx/len*width/2
            let p=point(a.x+px,a.y+py,depth,color:color)
            let q=point(b.x+px,b.y+py,depth,color:color)
            let r=point(b.x-px,b.y-py,depth,color:color)
            let s=point(a.x-px,a.y-py,depth,color:color)
            vertices += [p,q,r,p,r,s]
        }
        mutating func letters(){
            let glyphs:[[[Double]]]=[
                [[0,0,0,1],[0,1,0.5,0.5],[0.5,0.5,1,1],[1,1,1,0]],
                [[0,0,0.5,1],[0.5,1,1,0],[0.25,0.45,0.75,0.45]],
                [[0,0,0,1],[0,1,0.8,1],[0.8,1,1,0.75],[1,0.75,0.8,0.52],
                 [0.8,0.52,0,0.52],[0.45,0.52,1,0]],
                [[0,0,0,1],[0,0.45,1,1],[0.35,0.65,1,0]],
                [[0,0,0,1],[0,1,1,1],[0,0.52,0.8,0.52],[0,0,1,0]],
                [[0,1,1,1],[0.5,1,0.5,0]]
            ]
            let width=0.105,height=0.18,spacing=0.035
            let total=Double(glyphs.count)*width+Double(glyphs.count-1)*spacing
            for (i,glyph) in glyphs.enumerated(){
                let x = -total/2+Double(i)*(width+spacing)
                for seg in glyph{
                    stroke(.init(x+seg[0]*width,2.48+seg[1]*height),
                           .init(x+seg[2]*width,2.48+seg[3]*height),
                           width:0.018,depth:0.075,color:0xf3f0de)
                }
            }
        }
    }
    static func build(_ portal:V15RetailPortal)->Self?{
        guard portal.valid else{return nil}
        var mesh=Builder(portal:portal)
        mesh.rect(-0.65,2.37,1.30,0.42,depth:0.035,color:0x38434a)
        mesh.rect(-0.60,2.41,1.20,0.34,depth:0.052,color:0x385f59)
        mesh.rect(-0.60,2.41,1.20,0.025,depth:0.063,color:0xc5b17d)
        mesh.rect(-0.60,2.725,1.20,0.025,depth:0.063,color:0xc5b17d)
        mesh.rect(-0.59,0.03,0.055,2.22,depth:0.028,color:0x4e5b5e)
        mesh.rect(0.535,0.03,0.055,2.22,depth:0.028,color:0x4e5b5e)
        mesh.rect(-0.59,2.20,1.18,0.055,depth:0.028,color:0x4e5b5e)
        mesh.rect(-0.52,2.12,1.04,0.045,depth:0.031,color:0x9c8860)
        mesh.letters()
        let result=Self(portal:portal,vertices:mesh.vertices)
        return result.valid ? result:nil
    }
}
struct V15MarketFrontageCache{
    private var cache:[String:V15MarketFrontage]=[:]
    static let maximum=8
    mutating func update(_ portals:[V15RetailPortal])->[V15MarketFrontage]{
        let selected=Array(portals.filter{$0.valid}.prefix(Self.maximum))
        let ids=Set(selected.map{$0.id})
        cache=cache.filter{ids.contains($0.key)}
        var output:[V15MarketFrontage]=[]
        var seen=Set<String>()
        for portal in selected where seen.insert(portal.id).inserted{
            if let cached=cache[portal.id],cached.portal==portal{
                output.append(cached)
            }else if let mesh=V15MarketFrontage.build(portal){
                cache[portal.id]=mesh;output.append(mesh)
            }else{cache.removeValue(forKey:portal.id)}
        }
        return output
    }
    mutating func clear(){cache.removeAll(keepingCapacity:true)}
}
