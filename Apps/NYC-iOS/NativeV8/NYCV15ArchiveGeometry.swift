import Foundation

struct V15ArchivePoint: Equatable {
    let x: Double
    let y: Double
    var valid: Bool { x.isFinite && y.isFinite && abs(x) <= 1 && abs(y) <= 1 }
    func rotated(_ angle: Double) -> Self {
        .init(x:x*cos(angle)-y*sin(angle),y:x*sin(angle)+y*cos(angle))
    }
    static func radial(_ radius: Double, _ angle: Double) -> Self {
        .init(x:radius*cos(angle),y:radius*sin(angle))
    }
}
struct V15ArchivePolygon: Equatable {
    let points: [V15ArchivePoint]
    let shade: Double
    let filled: Bool
    var valid: Bool {
        (3...48).contains(points.count) && points.allSatisfy{$0.valid} &&
        shade.isFinite && (0...1).contains(shade)
    }
}
struct V15ArchiveOrbit: Equatable {
    let radiusX: Double
    let radiusY: Double
    let angle: Double
    let shade: Double
    var valid: Bool {
        radiusX.isFinite && radiusY.isFinite && angle.isFinite &&
        (0.02...0.98).contains(radiusX) && (0.02...0.98).contains(radiusY) &&
        (0...1).contains(shade)
    }
}
struct V15ArchiveDot: Equatable {
    let point: V15ArchivePoint
    let size: Double
    let shade: Double
    var valid: Bool { point.valid && size.isFinite && (0.005...0.12).contains(size) && (0...1).contains(shade) }
}
struct V15ArchiveArtwork: Equatable {
    let polygons: [V15ArchivePolygon]
    let orbits: [V15ArchiveOrbit]
    let dots: [V15ArchiveDot]
    var valid: Bool {
        (1...48).contains(polygons.count) && orbits.count <= 16 && dots.count <= 64 &&
        polygons.allSatisfy{$0.valid} && orbits.allSatisfy{$0.valid} && dots.allSatisfy{$0.valid}
    }
}
enum V15ArchiveGeometry {
    private static func regular(sides: Int, radius: Double, offset: Double = 0) -> [V15ArchivePoint] {
        (0..<sides).map {
            .radial(radius,offset + Double($0) * 2 * Double.pi / Double(sides))
        }
    }
    private static func p(_ x: Double, _ y: Double) -> V15ArchivePoint { .init(x:x,y:y) }
    private static func facet(_ points: [V15ArchivePoint], _ shade: Double,
                              fill: Bool = true) -> V15ArchivePolygon {
        .init(points:points,shade:shade,filled:fill)
    }
    private static func orbit(_ x: Double, _ y: Double, _ angle: Double,
                              _ shade: Double) -> V15ArchiveOrbit {
        .init(radiusX:x,radiusY:y,angle:angle,shade:shade)
    }
    private static func dots(count: Int, radius: Double, shift: Double = 0) -> [V15ArchiveDot] {
        guard count > 0 else { return [] }
        let increment = 2.0 * Double.pi / Double(count)
        return (0..<count).map { i -> V15ArchiveDot in
            let angle = shift + Double(i) * increment
            let point = V15ArchivePoint.radial(radius,angle)
            let major = i % 3 == 0
            return V15ArchiveDot(point:point,size:major ? 0.028 : 0.015,
                                 shade:major ? 0.9 : 0.55)
        }
    }
    static func build(_ form: V15ArchiveForm) -> V15ArchiveArtwork {
        switch form {
        case .crest: return crest()
        case .monolith: return monolith()
        case .halo: return halo()
        case .prism: return prism()
        case .constellation: return constellation()
        case .bloom: return bloom()
        }
    }
    private static func crest() -> V15ArchiveArtwork {
        let top = p(0,-0.66), bottom = p(0,0.68)
        let left = p(-0.54,-0.18), right = p(0.54,-0.18)
        let waistLeft = p(-0.34,0.34), waistRight = p(0.34,0.34)
        let core = p(0,-0.06)
        return .init(polygons:[
            facet([top,left,waistLeft,bottom,waistRight,right],0.21),
            facet([top,left,core],0.66),
            facet([top,core,right],0.88),
            facet([left,waistLeft,core],0.38),
            facet([core,waistRight,right],0.52),
            facet([waistLeft,bottom,core],0.73),
            facet([core,bottom,waistRight],0.42),
            facet(regular(sides:4,radius:0.23,offset:Double.pi/2),0.96,fill:false)
        ],orbits:[orbit(0.82,0.82,0,0.23)],dots:dots(count:8,radius:0.78))
    }
    private static func monolith() -> V15ArchiveArtwork {
        let a=p(-0.26,-0.7), b=p(0.26,-0.7), c=p(0.48,-0.38)
        let d=p(0.48,0.4), e=p(0.22,0.67), f=p(-0.22,0.67)
        let g=p(-0.48,0.4), h=p(-0.48,-0.38)
        return .init(polygons:[
            facet([a,b,c,d,e,f,g,h],0.28),
            facet([a,b,p(0.13,-0.32),p(-0.13,-0.32)],0.8),
            facet([b,c,d,e,p(0.13,0.31),p(0.13,-0.32)],0.5),
            facet([a,h,g,f,p(-0.13,0.31),p(-0.13,-0.32)],0.38),
            facet([p(-0.13,-0.32),p(0.13,-0.32),p(0.13,0.31),p(-0.13,0.31)],0.93),
            facet([f,e,p(0.13,0.31),p(-0.13,0.31)],0.65)
        ],orbits:[orbit(0.73,0.84,0,0.25),orbit(0.86,0.43,0,0.28)],
        dots:dots(count:10,radius:0.83))
    }
    private static func halo() -> V15ArchiveArtwork {
        var polygons = [V15ArchivePolygon]()
        for i in 0..<12 {
            let a=Double(i)*2*Double.pi/12
            let b=Double(i+1)*2*Double.pi/12
            polygons.append(facet([.radial(0.69,a),.radial(0.69,b),
                                   .radial(0.48,b),.radial(0.48,a)],0.45+Double(i%4)*0.13))
        }
        polygons.append(facet(regular(sides:6,radius:0.22,offset:0),0.85))
        polygons.append(facet(regular(sides:6,radius:0.32,offset:Double.pi/6),0.72,fill:false))
        return .init(polygons:polygons,orbits:[orbit(0.85,0.85,0,0.27),
                     orbit(0.91,0.41,-0.42,0.5)],dots:dots(count:12,radius:0.8))
    }
    private static func prism() -> V15ArchiveArtwork {
        let top=p(0,-0.74), base=p(0,0.74)
        let l=p(-0.52,0), r=p(0.52,0), center=p(0,-0.08)
        let front=p(0,0.31)
        return .init(polygons:[
            facet([top,l,center],0.65),
            facet([top,center,r],0.95),
            facet([l,front,center],0.48),
            facet([center,front,r],0.73),
            facet([l,base,front],0.30),
            facet([front,base,r],0.62),
            facet([top,r,base,l],0.9,fill:false)
        ],orbits:[orbit(0.8,0.42,0.42,0.35),orbit(0.8,0.42,-0.42,0.32)],
        dots:dots(count:6,radius:0.87,shift:0.2))
    }
    private static func constellation() -> V15ArchiveArtwork {
        var polygons=[V15ArchivePolygon]()
        var stars=dots(count:9,radius:0.77,shift:0.3)
        for index in 0..<5 {
            let angle=Double(index)*2*Double.pi/5
            let center=V15ArchivePoint.radial(0.42,angle)
            let points=regular(sides:4,radius:0.14,offset:angle).map {
                p($0.x+center.x,$0.y+center.y)
            }
            polygons.append(facet(points,0.5+Double(index)*0.09))
            stars.append(.init(point:center,size:0.05,shade:0.9))
        }
        polygons.append(facet(regular(sides:5,radius:0.18,offset:0),0.92,fill:false))
        return .init(polygons:polygons,orbits:[orbit(0.68,0.68,0,0.25),
                     orbit(0.91,0.47,0.65,0.38),orbit(0.91,0.47,-0.65,0.38)],dots:stars)
    }
    private static func bloom() -> V15ArchiveArtwork {
        var polygons=[V15ArchivePolygon]()
        for index in 0..<8 {
            let angle=Double(index)*Double.pi/4
            let petal=[p(0.12,0),p(0.41,-0.14),p(0.72,0),
                       p(0.41,0.14)].map { $0.rotated(angle) }
            polygons.append(facet(petal,0.45+Double(index%4)*0.15))
        }
        polygons.append(facet(regular(sides:8,radius:0.19),0.92))
        polygons.append(facet(regular(sides:8,radius:0.27,offset:Double.pi/8),0.75,fill:false))
        return .init(polygons:polygons,orbits:[orbit(0.82,0.82,0,0.3)],
                     dots:dots(count:16,radius:0.83))
    }
}
