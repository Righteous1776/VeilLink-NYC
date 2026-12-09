import Foundation

/// Position/color ABI: two float4 values, 32-byte stride.
struct V15GalleryVertex {
    var position:SIMD4<Float>
    var color:SIMD4<Float>
}
struct V15GalleryMesh {
    private(set) var vertices:[V15GalleryVertex]=[]
    static let maximumVertices=60000
    var valid:Bool {
        !vertices.isEmpty && vertices.count<=Self.maximumVertices &&
        vertices.count%3==0 && vertices.allSatisfy {
            [$0.position.x,$0.position.y,$0.position.z,$0.position.w,
             $0.color.x,$0.color.y,$0.color.z,$0.color.w].allSatisfy{$0.isFinite}
        }
    }
    mutating func triangle(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,color:SIMD3<Float>) {
        guard vertices.count<=Self.maximumVertices-3 else{return}
        for p in [a,b,c] {
            vertices.append(.init(position:SIMD4(p.x,p.y,p.z,1),color:SIMD4(color.x,color.y,color.z,1)))
        }
    }
    mutating func quad(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ d:SIMD3<Float>,color:SIMD3<Float>) {
        triangle(a,b,c,color:color)
        triangle(a,c,d,color:color)
    }
    mutating func box(center:SIMD3<Float>,size:SIMD3<Float>,color:SIMD3<Float>) {
        let half=size*0.5
        let a=center+SIMD3(-half.x,-half.y,-half.z)
        let b=center+SIMD3(half.x,-half.y,-half.z)
        let c=center+SIMD3(half.x,half.y,-half.z)
        let d=center+SIMD3(-half.x,half.y,-half.z)
        let e=center+SIMD3(-half.x,-half.y,half.z)
        let f=center+SIMD3(half.x,-half.y,half.z)
        let g=center+SIMD3(half.x,half.y,half.z)
        let h=center+SIMD3(-half.x,half.y,half.z)
        quad(a,b,c,d,color:color*0.75)
        quad(e,h,g,f,color:color*0.9)
        quad(a,d,h,e,color:color*0.65)
        quad(b,f,g,c,color:color*0.83)
        quad(d,c,g,h,color:color)
        quad(a,e,f,b,color:color*0.48)
    }
    mutating func crystal(center:SIMD3<Float>,radius:Float,height:Float,color:SIMD3<Float>) {
        let top=center+SIMD3(0,height/2,0)
        let bottom=center-SIMD3(0,height/2,0)
        for i in 0..<6 {
            let a=Float(i)*Float.pi/3
            let b=Float(i+1)*Float.pi/3
            let p=center+SIMD3(cos(a)*radius,0,sin(a)*radius)
            let q=center+SIMD3(cos(b)*radius,0,sin(b)*radius)
            let shade:Float=0.55+0.45*Float(i%3)/2
            triangle(top,p,q,color:color*shade)
            triangle(bottom,q,p,color:color*(shade*0.78))
        }
    }
    mutating func ring(center:SIMD3<Float>,radius:Float,width:Float,color:SIMD3<Float>) {
        for i in 0..<40 {
            let a=Float(i)*2*Float.pi/40
            let b=Float(i+1)*2*Float.pi/40
            let outerA=SIMD3(cos(a)*radius,sin(a)*radius,0)
            let outerB=SIMD3(cos(b)*radius,sin(b)*radius,0)
            let innerA=SIMD3(cos(a)*(radius-width),sin(a)*(radius-width),0)
            let innerB=SIMD3(cos(b)*(radius-width),sin(b)*(radius-width),0)
            quad(center+outerA,center+outerB,center+innerB,center+innerA,color:color)
        }
    }
    static func vector(_ p:V15GalleryVector)->SIMD3<Float> {
        SIMD3(Float(p.x),Float(p.y),Float(p.z))
    }
    static func gallery(_ layout:V15GalleryLayout)->Self {
        var mesh=Self()
        let floor=SIMD3<Float>(0.065,0.085,0.13)
        let wall=SIMD3<Float>(0.09,0.11,0.18)
        let trim=SIMD3<Float>(0.20,0.34,0.46)
        mesh.box(center:SIMD3(0,-0.22,-6.5),size:SIMD3(36,0.4,39),color:floor)
        mesh.box(center:SIMD3(-17.7,3.6,-6.5),size:SIMD3(0.4,7.8,39),color:wall)
        mesh.box(center:SIMD3(17.7,3.6,-6.5),size:SIMD3(0.4,7.8,39),color:wall)
        mesh.box(center:SIMD3(0,3.6,-25.7),size:SIMD3(36,7.8,0.4),color:wall)
        mesh.box(center:SIMD3(0,3.6,12.7),size:SIMD3(36,7.8,0.4),color:wall)
        for x in stride(from:-16,through:16,by:2) {
            mesh.box(center:SIMD3(Float(x),0.015,-6.5),size:SIMD3(0.025,0.02,37),color:trim*0.5)
        }
        for z in stride(from:-24,through:12,by:2) {
            mesh.box(center:SIMD3(0,0.015,Float(z)),size:SIMD3(34,0.02,0.025),color:trim*0.5)
        }
        for z in stride(from:-23,through:11,by:4) {
            for x:Float in [-17.4,17.4] {
                mesh.box(center:SIMD3(x,3.4,Float(z)),size:SIMD3(0.08,5.8,0.15),color:trim)
                mesh.box(center:SIMD3(x,0.6,Float(z)),size:SIMD3(0.09,0.08,3.8),color:trim)
            }
        }
        for pillar in layout.pillars {
            let a=vector(pillar.bounds.minimum)
            let b=vector(pillar.bounds.maximum)
            mesh.box(center:(a+b)*0.5,size:b-a,color:pillar.palette.rgb*0.35)
            mesh.box(center:SIMD3((a.x+b.x)/2,b.y,(a.z+b.z)/2),
                     size:SIMD3(b.x-a.x+0.15,0.12,b.z-a.z+0.15),color:pillar.palette.rgb)
        }
        for exhibit in layout.exhibits {
            let center=vector(exhibit.center)
            let color=exhibit.palette.rgb
            mesh.box(center:SIMD3(center.x,0.18,center.z),size:SIMD3(2,0.35,2),color:color*0.18)
            mesh.box(center:SIMD3(center.x,0.38,center.z),size:SIMD3(1.55,0.06,1.55),color:color*0.75)
            switch exhibit.shape {
            case .crystal:
                mesh.crystal(center:center,radius:0.68,height:2,color:color)
                mesh.ring(center:center,radius:1.2,width:0.07,color:color*0.55)
            case .ring:
                mesh.ring(center:center,radius:1.25,width:0.18,color:color)
                mesh.ring(center:center,radius:0.86,width:0.08,color:color*0.55)
                mesh.crystal(center:center,radius:0.22,height:0.7,color:color)
            case .sculpture:
                for i in 0..<5 {
                    let shift=Float(i)-2
                    mesh.box(center:center+SIMD3(shift*0.36,abs(shift)*0.24-0.5,shift*0.12),
                             size:SIMD3(0.29,1.3,0.29),color:color*(0.55+Float(i)*0.1))
                }
            case .mosaic:
                for y in 0..<4 {
                    for x in 0..<5 {
                        let p=center+SIMD3(Float(x-2)*0.34,Float(y)*0.34-0.5,0)
                        mesh.box(center:p,size:SIMD3(0.29,0.29,0.16),
                                 color:color*(0.4+0.12*Float((x+y)%5)))
                    }
                }
            case .lantern:
                mesh.box(center:center,size:SIMD3(0.48,1.0,0.48),color:color)
                mesh.crystal(center:center+SIMD3(0,0.85,0),radius:0.52,height:0.65,color:color*0.78)
                mesh.ring(center:center,radius:1.05,width:0.06,color:color*0.65)
            }
        }
        return mesh
    }
    static func craft()->Self {
        var mesh=Self()
        let body=SIMD3<Float>(0.23,0.38,0.48)
        let light=SIMD3<Float>(0.36,0.90,0.75)
        mesh.box(center:SIMD3(0,-0.07,0),size:SIMD3(0.9,0.20,1.15),color:body)
        mesh.box(center:SIMD3(0,0.09,-0.08),size:SIMD3(0.42,0.24,0.58),color:light*0.72)
        for side:Float in [-1,1] {
            mesh.box(center:SIMD3(side*0.58,-0.04,0.08),size:SIMD3(0.35,0.15,0.76),color:body*0.85)
            mesh.box(center:SIMD3(side*0.58,-0.14,0.08),size:SIMD3(0.26,0.06,0.66),color:light)
        }
        mesh.box(center:SIMD3(0,-0.02,0.61),size:SIMD3(0.58,0.11,0.05),color:light)
        return mesh
    }
}
