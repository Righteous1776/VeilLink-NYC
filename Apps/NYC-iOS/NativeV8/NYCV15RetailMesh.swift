import Foundation

/// CPU-generated original low-poly fixtures and packaging. Exact shared
/// collision footprints are defined by V15RetailLayout, not render estimates.
/// Float4 stores local xyz and an exact RGB24 integer, matching the native
/// interior vertex ABI. No external model download or runtime dependencies.
struct V15RetailMesh {
    private(set) var vertices:[SIMD4<Float>]=[]
    static let maximumTriangles=2400
    var triangles:Int{vertices.count/3}
    var valid:Bool{
        vertices.count%3==0 && (1...Self.maximumTriangles).contains(triangles) &&
        vertices.allSatisfy{v in
            v.x.isFinite && v.y.isFinite && v.z.isFinite && v.w.isFinite &&
            abs(v.x)<=3 && abs(v.z)<=6 && v.y>=0 && v.y<=4.45 &&
            v.w>=0 && v.w<=16777215 && v.w.rounded()==v.w
        }
    }
    private mutating func triangle(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ color:UInt32){
        for p in [a,b,c]{vertices.append(.init(p.x,p.y,p.z,Float(color)))}
    }
    private mutating func quad(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ d:SIMD3<Float>,_ color:UInt32){
        triangle(a,b,c,color);triangle(a,c,d,color)
    }
    private static func shaded(_ rgb:UInt32,_ scale:Double)->UInt32{
        func channel(_ shift:UInt32)->UInt32{
            UInt32(max(0,min(255,Double((rgb>>shift)&255)*scale)).rounded())
        }
        return (channel(16)<<16)|(channel(8)<<8)|channel(0)
    }
    private mutating func box(x:Double,y:Double,z:Double,width:Double,height:Double,depth:Double,color:UInt32){
        let a=Float(x-width/2),b=Float(x+width/2)
        let c=Float(y-height/2),d=Float(y+height/2)
        let e=Float(z-depth/2),f=Float(z+depth/2)
        let p:[SIMD3<Float>]=[
            .init(a,c,e),.init(b,c,e),.init(b,d,e),.init(a,d,e),
            .init(a,c,f),.init(b,c,f),.init(b,d,f),.init(a,d,f)
        ]
        quad(p[0],p[3],p[2],p[1],Self.shaded(color,0.93))
        quad(p[4],p[5],p[6],p[7],color)
        quad(p[0],p[4],p[7],p[3],Self.shaded(color,0.82))
        quad(p[1],p[2],p[6],p[5],Self.shaded(color,0.90))
        quad(p[0],p[1],p[5],p[4],Self.shaded(color,0.65))
        quad(p[3],p[7],p[6],p[2],Self.shaded(color,1.06))
    }
    private mutating func cylinder(x:Double,z:Double,base:Double,height:Double,radius:Double,
                                   topRadius:Double?=nil,color:UInt32,sides:Int=8){
        let r=topRadius ?? radius
        let bottom=SIMD3<Float>(Float(x),Float(base),Float(z))
        let top=SIMD3<Float>(Float(x),Float(base+height),Float(z))
        for i in 0..<sides{
            let angle=Double(i)*2*Double.pi/Double(sides)
            let next=Double(i+1)*2*Double.pi/Double(sides)
            let a=bottom+SIMD3<Float>(Float(cos(angle)*radius),0,Float(sin(angle)*radius))
            let b=bottom+SIMD3<Float>(Float(cos(next)*radius),0,Float(sin(next)*radius))
            let c=top+SIMD3<Float>(Float(cos(next)*r),0,Float(sin(next)*r))
            let d=top+SIMD3<Float>(Float(cos(angle)*r),0,Float(sin(angle)*r))
            quad(a,b,c,d,Self.shaded(color,i%2==0 ? 1:0.88))
            triangle(bottom,b,a,Self.shaded(color,0.65))
            triangle(top,d,c,Self.shaded(color,1.06))
        }
    }
    private mutating func package(_ product:V15RetailProduct,x:Double,z:Double,base:Double,facesRight:Bool){
        let p=product.package
        let h=p.height,w=p.width,d=p.depth
        switch p{
        case .bottle:
            cylinder(x:x,z:z,base:base,height:h*0.76,radius:w/2,color:product.color,sides:6)
            cylinder(x:x,z:z,base:base+h*0.76,height:h*0.15,radius:w/2,topRadius:w*0.24,color:product.color,sides:6)
            cylinder(x:x,z:z,base:base+h*0.91,height:h*0.09,radius:w*0.25,color:product.label,sides:6)
        case .can,.jar,.roll:
            cylinder(x:x,z:z,base:base,height:h,radius:w/2,color:product.color,sides:6)
            cylinder(x:x,z:z,base:base+h-0.008,height:0.009,radius:w*0.48,color:product.label,sides:6)
        case .carton,.bag,.box:
            box(x:x,y:base+h/2,z:z,width:d,height:h,depth:w,color:product.color)
            if p == .carton{
                box(x:x,y:base+h+0.008,z:z,width:d*0.75,height:0.016,depth:w*0.7,color:product.label)
            }
        }
        // Thin front label faces the walkway, with no invented external brand.
        let sign=facesRight ? 1.0:-1.0
        box(x:x+sign*(d/2+0.001),y:base+h*0.48,z:z,width:0.002,
            height:h*0.36,depth:w*0.77,color:product.label)
    }
    private mutating func shelf(_ fixture:V15RetailFixture,products:[V15RetailProduct],display:V15RetailDisplayStock?){
        let rect=fixture.footprint,center=rect.center
        let x=center.x,z=center.z,depth=rect.depth,width=rect.width
        let frame:UInt32=0x606B6C,board:UInt32=0xADB2AC,trim=fixture.department.color
        let back=fixture.facesRight ? rect.minX+0.06:rect.maxX-0.06
        let front=fixture.facesRight ? rect.maxX-0.02:rect.minX+0.02
        box(x:x,y:0.075,z:z,width:width,height:0.15,depth:depth,color:frame)
        box(x:back,y:0.99,z:z,width:0.045,height:1.85,depth:depth-0.08,color:board)
        for end in [rect.minZ+0.03,rect.maxZ-0.03]{
            for post in [rect.minX+0.035,rect.maxX-0.035]{
                box(x:post,y:0.96,z:end,width:0.045,height:1.88,depth:0.045,color:frame)
            }
        }
        for (level,y) in [0.24,0.62,1.0,1.38].enumerated(){
            box(x:x,y:y,z:z,width:width-0.045,height:0.035,depth:depth-0.06,color:board)
            box(x:front,y:y+0.01,z:z,width:0.024,height:0.058,depth:depth-0.03,color:trim)
            let product=products[level%products.count]
            // Two display facings on each level; not an exact stock counter.
            let facings=display?.count(product.id) ?? 2
            for dz in [-0.30,0.30].prefix(facings){
                package(product,x:x,z:z+dz,base:y+0.018,facesRight:fixture.facesRight)
            }
        }
        box(x:x,y:1.82,z:z,width:width-0.04,height:0.045,depth:depth,color:frame)
        box(x:front,y:1.70,z:z,width:0.045,height:0.18,depth:depth-0.08,color:trim)
    }
    private mutating func marker(_ point:V15RetailPoint,color:UInt32){
        let x=point.x,z=point.z,y:Float=0.012
        let a:Float=0.18,b:Float=0.023
        let cx=Float(x),cz=Float(z)
        for (dx,dz,wx,wz) in [(-a,0,b,a),(a,0,b,a),(0,-a,a,b),(0,a,a,b)]{
            quad(.init(cx+dx-wx,y,cz+dz-wz),.init(cx+dx+wx,y,cz+dz-wz),
                 .init(cx+dx+wx,y,cz+dz+wz),.init(cx+dx-wx,y,cz+dz+wz),color)
        }
    }
    static func build(catalog:V15RetailCatalog,display:V15RetailDisplayStock?=nil,sourceEquipment:Bool=false)->Self?{
        var mesh=Self()
        for fixture in V15RetailLayout.fixtures{
            let products=catalog.products(in:fixture.department)
            guard !products.isEmpty else{return nil}
            mesh.shelf(fixture,products:products,display:display)
            mesh.marker(fixture.approach,color:fixture.department.color)
        }
        if !sourceEquipment{
        mesh.box(x:-1.9,y:1.00,z:-2,width:0.32,height:0.08,depth:0.26,color:0x353D43)
        mesh.box(x:-1.9,y:1.14,z:-2,width:0.10,height:0.23,depth:0.10,color:0x444B4F)
        mesh.box(x:-1.9,y:1.32,z:-2,width:0.09,height:0.29,depth:0.42,color:0x252D32)
        mesh.box(x:-1.852,y:1.32,z:-2,width:0.004,height:0.23,depth:0.36,color:0x63828B)
        mesh.box(x:-1.9,y:1.00,z:-1.68,width:0.19,height:0.08,depth:0.16,color:0xC2C7C5)
        }
        mesh.box(x:-1.34,y:1.45,z:-2,width:0.10,height:0.21,depth:0.70,color:0x33424B)
        mesh.marker(V15RetailLayout.checkout,color:0xD5A64B)
        return mesh.valid ? mesh:nil
    }
}
