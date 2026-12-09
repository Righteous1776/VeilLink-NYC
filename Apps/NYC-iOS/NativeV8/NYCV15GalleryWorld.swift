import Foundation

/// All dimensions are arbitrary game units in an original enclosed art gallery.
struct V15GalleryVector: Codable, Equatable {
    var x: Double
    var y: Double
    var z: Double
    static let zero = Self(x:0,y:0,z:0)
    var valid: Bool {
        x.isFinite && y.isFinite && z.isFinite &&
        abs(x) <= 1000 && abs(y) <= 1000 && abs(z) <= 1000
    }
    static func + (a:Self,b:Self)->Self {
        .init(x:a.x+b.x,y:a.y+b.y,z:a.z+b.z)
    }
    static func - (a:Self,b:Self)->Self {
        .init(x:a.x-b.x,y:a.y-b.y,z:a.z-b.z)
    }
    static func * (a:Self,b:Double)->Self {
        .init(x:a.x*b,y:a.y*b,z:a.z*b)
    }
    var length: Double { sqrt(x*x+y*y+z*z) }
    func distance(_ other:Self)->Double { (self-other).length }
    var normalized:Self {
        let magnitude=length
        return magnitude > 0.00001 ? self*(1/magnitude):.zero
    }
}
struct V15GalleryBounds: Equatable {
    let minimum:V15GalleryVector
    let maximum:V15GalleryVector
    var valid:Bool {
        minimum.valid && maximum.valid &&
        minimum.x<maximum.x && minimum.y<maximum.y && minimum.z<maximum.z
    }
    func contains(_ p:V15GalleryVector)->Bool {
        p.valid && p.x>=minimum.x && p.x<=maximum.x &&
        p.y>=minimum.y && p.y<=maximum.y && p.z>=minimum.z && p.z<=maximum.z
    }
    func clamp(_ p:V15GalleryVector)->V15GalleryVector {
        .init(x:max(minimum.x,min(maximum.x,p.x)),
              y:max(minimum.y,min(maximum.y,p.y)),
              z:max(minimum.z,min(maximum.z,p.z)))
    }
    func overlaps(_ other:Self)->Bool {
        minimum.x<other.maximum.x && maximum.x>other.minimum.x &&
        minimum.y<other.maximum.y && maximum.y>other.minimum.y &&
        minimum.z<other.maximum.z && maximum.z>other.minimum.z
    }
}
enum V15GalleryPalette:String,Codable,CaseIterable {
    case mint, violet, gold, blue, rose
    var rgb:SIMD3<Float> {
        switch self {
        case .mint:return SIMD3(0.24,0.78,0.66)
        case .violet:return SIMD3(0.61,0.44,0.92)
        case .gold:return SIMD3(0.94,0.72,0.28)
        case .blue:return SIMD3(0.28,0.54,0.94)
        case .rose:return SIMD3(0.90,0.40,0.61)
        }
    }
}
enum V15GalleryShape:String,Codable,CaseIterable {
    case crystal, ring, sculpture, mosaic, lantern
}
struct V15GalleryExhibit:Equatable,Identifiable {
    let id:String
    let title:String
    let chinese:String
    let center:V15GalleryVector
    let palette:V15GalleryPalette
    let shape:V15GalleryShape
    let radius:Double
    let points:Int
    var valid:Bool {
        V15ActivityRules.token(id) && !title.isEmpty && !chinese.isEmpty &&
        title.utf8.count<=96 && chinese.utf8.count<=96 &&
        center.valid && (1...4).contains(radius) && (1...20).contains(points)
    }
}
struct V15GalleryPillar:Equatable {
    let bounds:V15GalleryBounds
    let palette:V15GalleryPalette
}
struct V15GalleryLayout {
    let revision:String
    let bounds:V15GalleryBounds
    let spawn:V15GalleryVector
    let exhibits:[V15GalleryExhibit]
    let pillars:[V15GalleryPillar]
    init(revision:String,bounds:V15GalleryBounds,spawn:V15GalleryVector,
         exhibits:[V15GalleryExhibit],pillars:[V15GalleryPillar]) throws {
        guard V15ActivityRules.token(revision),bounds.valid,bounds.contains(spawn),
              (1...24).contains(exhibits.count),pillars.count<=24,
              exhibits.allSatisfy({$0.valid && bounds.contains($0.center)}),
              Set(exhibits.map{$0.id}).count==exhibits.count,
              pillars.allSatisfy({$0.bounds.valid &&
                  bounds.contains($0.bounds.minimum) &&
                  bounds.contains($0.bounds.maximum) &&
                  !$0.bounds.contains(spawn)}) else {throw V15GalleryError.layout}
        for i in pillars.indices {
            for j in pillars.indices where j>i {
                guard !pillars[i].bounds.overlaps(pillars[j].bounds) else {
                    throw V15GalleryError.layout
                }
            }
        }
        for e in exhibits {
            guard !pillars.contains(where:{$0.bounds.contains(e.center)}) else {
                throw V15GalleryError.layout
            }
        }
        self.revision=revision
        self.bounds=bounds
        self.spawn=spawn
        self.exhibits=exhibits
        self.pillars=pillars
    }
    func exhibit(_ id:String)->V15GalleryExhibit? {
        exhibits.first{$0.id==id}
    }
    func clear(_ p:V15GalleryVector)->Bool {
        bounds.contains(p) && !pillars.contains{$0.bounds.contains(p)}
    }
    func nearest(_ p:V15GalleryVector, maximum:Double)->V15GalleryExhibit? {
        guard p.valid,maximum.isFinite,(0...20).contains(maximum) else{return nil}
        return exhibits.filter{$0.center.distance(p)<=min(maximum,$0.radius)}.min {
            let a=$0.center.distance(p), b=$1.center.distance(p)
            return a==b ? $0.id<$1.id:a<b
        }
    }
    static func standard() throws ->Self {
        func point(_ x:Double,_ y:Double,_ z:Double)->V15GalleryVector {
            .init(x:x,y:y,z:z)
        }
        func art(_ id:String,_ en:String,_ zh:String,_ x:Double,_ y:Double,_ z:Double,
                 _ color:V15GalleryPalette,_ shape:V15GalleryShape,_ score:Int)->V15GalleryExhibit {
            .init(id:id,title:en,chinese:zh,center:point(x,y,z),palette:color,shape:shape,radius:2.5,points:score)
        }
        func pillar(_ x:Double,_ z:Double,_ color:V15GalleryPalette)->V15GalleryPillar {
            .init(bounds:.init(minimum:point(x-0.8,0.6,z-0.8),maximum:point(x+0.8,6,z+0.8)),palette:color)
        }
        let artList:[V15GalleryExhibit]=[
            art("aura","Aurora crystal","极光晶体",-8,2,6,.mint,.crystal,5),
            art("orbital-art","Floating rings","悬浮圆环",8,3,6,.violet,.ring,6),
            art("sun-mosaic","Sun mosaic","日光拼图",-12,2,-4,.gold,.mosaic,7),
            art("blue-form","Blue sculpture","蓝色雕塑",12,2,-4,.blue,.sculpture,8),
            art("rose-light","Rose lantern","玫瑰灯",0,4,-12,.rose,.lantern,9),
            art("archive-form","Archive crystal","档案晶体",-8,3,-15,.violet,.crystal,10),
            art("ocean-ring","Ocean ring","海洋圆环",8,4,-15,.mint,.ring,11),
            art("last-light","Last light","最后一束光",0,2,-21,.gold,.lantern,12)
        ]
        return try .init(revision:"gallery-v1",
                         bounds:.init(minimum:point(-17,0.6,-25),maximum:point(17,7,12)),
                         spawn:point(0,1.8,9),exhibits:artList,
                         pillars:[pillar(-4,0,.mint),pillar(4,0,.blue),
                                  pillar(-4,-10,.violet),pillar(4,-10,.rose)])
    }
}
enum V15GalleryError:Error,Equatable {
    case layout, profile, unavailable, protectedSave, writeFailed, renderer
}
