import SwiftUI

struct V15ArchiveArtView: View {
    let entry: V15ArchiveEntry
    let display: V15ArchiveDisplay
    let chinese: Bool
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private var art: V15ArchiveArtwork { V15ArchiveGeometry.build(entry.form) }
    private var color: Color { V15ArchiveCopy.color(entry.color,finish:display.finish) }
    var body: some View {
        ZStack {
            backdrop
            if display.ornament && !reducedMotion {
                TimelineView(.animation(minimumInterval:1.0/20.0)) { timeline in
                    canvas(phase:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:12)/12)
                }
            } else {
                canvas(phase:0)
            }
            if display.labels {
                VStack {
                    HStack {
                        Text("NYC / COSMOS")
                        Spacer()
                        Text(entry.id.uppercased())
                            .lineLimit(1)
                    }
                    Spacer()
                    HStack {
                        Text(chinese ? entry.form.chinese:entry.form.title)
                        Spacer()
                        Text("CONCEPT ART")
                    }
                }
                .font(.system(size:9,weight:.medium,design:.monospaced))
                .foregroundColor(.white.opacity(0.58))
                .padding(10)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius:12))
        .accessibilityLabel(V15ArchiveCopy.title(entry,chinese:chinese))
    }
    @ViewBuilder private var backdrop: some View {
        switch display.backdrop {
        case .dark:
            Color(red:0.025,green:0.04,blue:0.07)
        case .studio:
            LinearGradient(colors:[Color(white:0.25),Color(white:0.08)],
                           startPoint:.top,endPoint:.bottom)
        case .gradient:
            RadialGradient(colors:[color.opacity(0.32),Color(red:0.035,green:0.045,blue:0.08)],
                           center:.center,startRadius:8,endRadius:180)
        }
    }
    private func canvas(phase: Double)->some View {
        let art=art
        return Canvas { context,size in
            let center=CGPoint(x:size.width/2,y:size.height/2)
            let scale=max(1,min(size.width,size.height)*0.40)
            func screen(_ point:V15ArchivePoint)->CGPoint {
                .init(x:center.x+CGFloat(point.x)*scale,y:center.y+CGFloat(point.y)*scale)
            }
            guard art.valid else{return}
            for polygon in art.polygons {
                guard let first=polygon.points.first else{continue}
                var path=Path()
                path.move(to:screen(first))
                for point in polygon.points.dropFirst(){path.addLine(to:screen(point))}
                path.closeSubpath()
                if polygon.filled{
                    context.fill(path,with:.color(color.opacity(polygon.shade*0.78)))
                }
                context.stroke(path,with:.color(color.opacity(polygon.shade)),
                               lineWidth:polygon.filled ? 0.6:1.2)
            }
            if display.ornament{
                for ring in art.orbits {
                    let rect=CGRect(x:center.x-CGFloat(ring.radiusX)*scale,
                                    y:center.y-CGFloat(ring.radiusY)*scale,
                                    width:CGFloat(ring.radiusX)*scale*2,
                                    height:CGFloat(ring.radiusY)*scale*2)
                    let transform=CGAffineTransform(translationX:-center.x,y:-center.y)
                        .concatenating(.init(rotationAngle:CGFloat(ring.angle)))
                        .concatenating(.init(translationX:center.x,y:center.y))
                    context.stroke(Path(ellipseIn:rect).applying(transform),
                                   with:.color(color.opacity(ring.shade)),
                                   style:StrokeStyle(lineWidth:0.8,dash:[4,3]))
                }
                let light=0.82+0.18*sin(phase*2*Double.pi)
                for dot in art.dots {
                    let c=screen(dot.point)
                    let diameter=CGFloat(dot.size)*scale*2
                    let rect=CGRect(x:c.x-diameter/2,y:c.y-diameter/2,width:diameter,height:diameter)
                    context.fill(Path(ellipseIn:rect),with:.color(color.opacity(dot.shade*light)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
struct V15ArchiveThumbnail:View {
    let item:V15ArchiveEntry
    let finish:V15ArchiveFinish
    let chinese:Bool
    var body:some View {
        V15ArchiveArtView(entry:item,display:.init(finish:finish,backdrop:.dark,
                                                   ornament:false,labels:false),chinese:chinese)
    }
}
