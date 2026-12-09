import SwiftUI
import Combine
import UIKit

struct V15GalleryPanel:View {
    @StateObject private var model=V15GalleryModel()
    @Environment(\.scenePhase) private var phase
    @State private var running=false
    @State private var showCollection=false
    @State private var confirmHome=false
    @State private var settings=false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    let chinese:Bool
    private let timer=Timer.publish(every:1.0/30.0,on:.main,in:.common).autoconnect()
    private func tr(_ en:String,_ zh:String)->String {chinese ? zh:en}
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            heading
            if let layout=model.layout,let snapshot=model.snapshot {
                metrics(snapshot,layout:layout)
                if running {
                    stage(snapshot,layout:layout)
                    controls(snapshot)
                } else {
                    launchCard(snapshot,layout:layout)
                }
                if model.preferences.showGuide{
                    V15GalleryGuideCard(target:V15GalleryGuide.target(snapshot:snapshot,layout:layout,selected:model.selectedGuide),chinese:chinese,highContrast:model.preferences.highContrast)
                }
                if settings && !running{V15GalleryPreferencesView(value:$model.preferences,chinese:chinese)}
                collection(snapshot,layout:layout)
                V15GalleryAwardShelf(progress:V15GalleryAchievements.progress(collected:snapshot.collected,layout:layout),chinese:chinese)
                V15GalleryDiagnosticsView(report:model.timing,chinese:chinese)
                if let error=model.error {
                    Label(V15GalleryCopy.error(error,chinese:chinese),systemImage:"exclamationmark.circle")
                        .font(.caption).foregroundColor(.orange)
                        .accessibilityIdentifier("nyc.v15.gallery.error")
                }
            } else if let error=model.error {
                Text(V15GalleryCopy.error(error,chinese:chinese)).foregroundColor(.orange)
            } else {
                ProgressView(tr("Opening gallery","加载展馆"))
            }
        }
        .onAppear {model.load()}
        .onDisappear {running=false;model.activate(false)}
        .onChange(of:phase) {value in
            if value != .active {
                running=false
                model.activate(false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in model.trimAudio()}
        .onReceive(timer) {_ in
            if running && phase == .active {
                model.pulse(ProcessInfo.processInfo.systemUptime)
            }
        }
        .confirmationDialog(tr("Return to gallery entrance?","返回展馆入口？"),
                            isPresented:$confirmHome,titleVisibility:.visible) {
            Button(tr("Return","返回")) {model.home()}
            Button(tr("Cancel","取消"),role:.cancel) {}
        }
        .accessibilityIdentifier("nyc.v15.gallery.panel")
    }
    private var heading:some View {
        HStack(spacing:10) {
            Image(systemName:"cube.transparent")
                .font(.title2)
                .foregroundColor(.mint)
                .frame(width:46,height:46)
                .background(Color.mint.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:3) {
                Text(tr("COSMOS / IMMERSIVE GALLERY","COSMOS / 三维探索展馆"))
                    .font(.headline)
                Text(tr("Original 3D art scene · Native Metal","原创三维艺术场景 · 原生 Metal"))
                    .font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            if !running{Button{settings.toggle()}label:{Image(systemName:"slider.horizontal.3")}.buttonStyle(.bordered).accessibilityLabel(tr("Settings","设置"))}
            if running {
                Button(tr("Pause & save","暂停并保存")) {
                    running=false
                    model.activate(false)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("nyc.v15.gallery.pause")
            }
        }
    }
    private func metrics(_ snapshot:V15GallerySnapshot,layout:V15GalleryLayout)->some View {
        HStack(spacing:8) {
            V15GalleryMetric(title:tr("Collection","收藏"),value:"\(snapshot.collected.count)/\(layout.exhibits.count)",symbol:"sparkles",color:.mint)
            V15GalleryMetric(title:tr("Score","收藏分"),value:"\(snapshot.score)",symbol:"star.circle",color:.yellow)
            V15GalleryMetric(title:tr("Controls","控制"),value:model.controller ? tr("Pad","手柄"):tr("Touch","触控"),symbol:model.controller ? "gamecontroller":"hand.tap",color:.blue)
        }
    }
    private func launchCard(_ snapshot:V15GallerySnapshot,layout:V15GalleryLayout)->some View {
        VStack(alignment:.leading,spacing:10) {
            V15GalleryMiniMap(layout:layout,snapshot:snapshot,chinese:chinese)
                .frame(height:160)
            Text(tr("Explore the enclosed gallery in an original floating art cart. Discover and collect the eight exhibits.",
                    "驾驶原创悬浮观光车探索封闭展馆，发现并收藏八件展品。"))
                .font(.caption).foregroundColor(.secondary)
            Button {
                model.activate(true)
                running=true
            } label: {
                Label(tr("Enter 3D gallery","进入三维展馆"),systemImage:"cube")
                    .frame(maxWidth:.infinity,minHeight:34)
            }
            .buttonStyle(.borderedProminent).tint(.mint)
            .disabled(model.error == .renderer)
            .accessibilityIdentifier("nyc.v15.gallery.enter")
        }
        .padding(10)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }
    private func stage(_ snapshot:V15GallerySnapshot,layout:V15GalleryLayout)->some View {
        let generation=model.renderGeneration
        return ZStack(alignment:.topLeading) {
            V15GalleryMetalView(layout:layout,snapshot:snapshot,motion:reducedMotion ? .still:model.preferences.motion,failure:{
                running=false
                model.failRenderer()
            },receipt:{model.acceptFrame($0,generation:generation)})
            .accessibilityIdentifier("nyc.v15.gallery.metal")
            VStack(alignment:.leading,spacing:4) {
                Text(tr("GALLERY 01","展馆 01")).font(.caption.bold())
                Text(tr("Scene tick","场景帧") + " \(snapshot.tick)")
                    .font(.system(size:9,design:.monospaced))
                Text(model.hasCompletedFrame ? tr("GPU frame complete","GPU 已完成帧"):tr("Awaiting GPU frame","等待 GPU 帧"))
                    .font(.system(size:9)).foregroundColor(model.hasCompletedFrame ? .mint:.orange)
                    .accessibilityIdentifier("nyc.v15.gallery.gpuReceipt")
                if let exhibit=snapshot.nearby {
                    Text(chinese ? exhibit.chinese:exhibit.title)
                        .font(.caption.bold())
                        .foregroundColor(V15GalleryCopy.color(exhibit.palette))
                }
            }
            .padding(8)
            .background(Color.black.opacity(0.55),in:RoundedRectangle(cornerRadius:7))
            .padding(8)
            .allowsHitTesting(false)
            VStack {
                HStack {
                    Spacer()
                    V15GalleryMiniMap(layout:layout,snapshot:snapshot,chinese:chinese)
                        .frame(width:112,height:122)
                        .padding(5)
                        .background(Color.black.opacity(0.55),in:RoundedRectangle(cornerRadius:8))
                }
                Spacer()
                if model.preferences.showCaptions,let caption=model.caption{V15GalleryCaptionView(event:caption,chinese:chinese,highContrast:model.preferences.highContrast)}
            }
            .padding(8)
            .allowsHitTesting(false)
        }
        .frame(height:300)
        .clipShape(RoundedRectangle(cornerRadius:12))
    }
    private func controls(_ snapshot:V15GallerySnapshot)->some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(alignment:.top,spacing:12) {
                VStack(alignment:.leading,spacing:5) {
                    Text(tr("Move","移动")).font(.caption2).foregroundColor(.secondary)
                    V15GalleryPad(label:tr("Movement pad","移动控制区"),horizontalTitle:"↔",verticalTitle:"↕") {x,y,active in
                        model.setTouch(.movement,.init(horizontal:x,depth:y),active:active)
                    }
                }
                VStack(alignment:.leading,spacing:5) {
                    Text(tr("Turn / rise","转向 / 升降")).font(.caption2).foregroundColor(.secondary)
                    V15GalleryPad(label:tr("View and height pad","转向与高度控制区"),horizontalTitle:"↻",verticalTitle:"↕") {x,y,active in
                        model.setTouch(.viewpoint,.init(vertical:y,yaw:x),active:active)
                    }
                }
                Spacer(minLength:0)
                VStack(alignment:.trailing,spacing:6) {
                    Button {
                        model.collectNearby()
                    } label: {
                        Label(tr("Collect","收藏"),systemImage:"sparkles")
                            .frame(minWidth:70,minHeight:32)
                    }
                    .buttonStyle(.borderedProminent).tint(.mint)
                    .disabled(!model.hasCompletedFrame || snapshot.nearby == nil || snapshot.complete || snapshot.speed>0.8)
                    .accessibilityIdentifier("nyc.v15.gallery.collect")
                    Button(tr("Entrance","入口")) {confirmHome=true}
                        .buttonStyle(.bordered)
                    Text(snapshot.speed>0.8 ? tr("Moving","移动中"):tr("Stopped","已停稳"))
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            if model.controller {
                Text(tr("Left stick: move · Right stick: turn / height · A: collect when stopped",
                        "左摇杆移动 · 右摇杆转向 / 高度 · 停稳后 A 收藏"))
                    .font(.caption2).foregroundColor(.secondary)
            }
            if let near=snapshot.nearby {
                Label((chinese ? near.chinese:near.title) + " · " +
                      (snapshot.complete ? tr("Collected","已收藏"):tr("Nearby","附近")),
                      systemImage:snapshot.complete ? "checkmark.seal.fill":"sparkle")
                    .font(.caption)
                    .foregroundColor(V15GalleryCopy.color(near.palette))
            }
        }
    }
    private func collection(_ snapshot:V15GallerySnapshot,layout:V15GalleryLayout)->some View {
        VStack(alignment:.leading,spacing:8) {
            Button {
                showCollection.toggle()
            } label: {
                HStack {
                    Text(tr("Exhibit collection","展品收藏")).font(.subheadline.bold())
                    Spacer()
                    Text("\(snapshot.collected.count)/\(layout.exhibits.count)").font(.caption.monospacedDigit())
                    Image(systemName:showCollection ? "chevron.up":"chevron.down")
                }
            }
            .buttonStyle(.plain)
            if showCollection {
                V15GalleryExhibitBrowser(layout:layout,snapshot:snapshot,chinese:chinese,select:{model.selectedGuide=$0},selected:model.selectedGuide)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    }
}
private struct V15GalleryMetric:View {
    let title:String
    let value:String
    let symbol:String
    let color:Color
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            Label(title,systemImage:symbol).font(.caption2).foregroundColor(color)
            Text(value).font(.headline.monospacedDigit())
        }
        .padding(8)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
    }
}
private struct V15GalleryPad:View {
    let label:String
    let horizontalTitle:String
    let verticalTitle:String
    let update:(Double,Double,Bool)->Void
    @State private var point=CGSize.zero
    var body:some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.05))
            Circle().strokeBorder(Color.white.opacity(0.16),lineWidth:1)
            Text(horizontalTitle).font(.caption2).offset(x:-34)
            Text(verticalTitle).font(.caption2).offset(y:-34)
            Circle().fill(Color.mint.opacity(0.65))
                .frame(width:31,height:31)
                .offset(point)
        }
        .frame(width:90,height:90)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local).onChanged {value in
            let x=max(-1,min(1,Double(value.location.x-45)/35))
            let y=max(-1,min(1,Double(45-value.location.y)/35))
            point=CGSize(width:x*31,height:-y*31)
            update(x,y,true)
        }.onEnded {_ in
            point = .zero
            update(0,0,false)
        })
        .onDisappear {update(0,0,false)}
        .accessibilityLabel(label)
    }
}
struct V15GalleryMiniMap:View {
    let layout:V15GalleryLayout
    let snapshot:V15GallerySnapshot
    let chinese:Bool
    private func position(_ p:V15GalleryVector,_ size:CGSize)->CGPoint {
        let bounds=layout.bounds
        let x=(p.x-bounds.minimum.x)/(bounds.maximum.x-bounds.minimum.x)
        let z=(p.z-bounds.minimum.z)/(bounds.maximum.z-bounds.minimum.z)
        return CGPoint(x:8+x*Double(max(1,size.width-16)),
                       y:8+z*Double(max(1,size.height-16)))
    }
    var body:some View {
        Canvas {context,size in
            let border=CGRect(x:1,y:1,width:max(1,size.width-2),height:max(1,size.height-2))
            context.fill(Path(roundedRect:border,cornerRadius:8),with:.color(Color(red:0.05,green:0.08,blue:0.14)))
            context.stroke(Path(roundedRect:border,cornerRadius:8),with:.color(.white.opacity(0.15)),lineWidth:1)
            for pillar in layout.pillars {
                let a=position(pillar.bounds.minimum,size)
                let b=position(pillar.bounds.maximum,size)
                let rect=CGRect(x:a.x,y:a.y,width:max(1,b.x-a.x),height:max(1,b.y-a.y))
                context.fill(Path(rect),with:.color(.white.opacity(0.18)))
            }
            for exhibit in layout.exhibits {
                let p=position(exhibit.center,size)
                let owned=snapshot.collected.contains(exhibit.id)
                let rect=CGRect(x:p.x-4,y:p.y-4,width:8,height:8)
                context.fill(Path(ellipseIn:rect),with:.color(V15GalleryCopy.color(exhibit.palette).opacity(owned ? 0.35:1)))
            }
            let center=position(snapshot.pose.position,size)
            let yaw=snapshot.pose.yaw
            let tip=CGPoint(x:center.x+CGFloat(sin(yaw)*8),y:center.y-CGFloat(cos(yaw)*8))
            var path=Path()
            path.move(to:tip)
            path.addLine(to:CGPoint(x:center.x-4,y:center.y+3))
            path.addLine(to:CGPoint(x:center.x+4,y:center.y+3))
            path.closeSubpath()
            context.fill(path,with:.color(.white))
        }
        .accessibilityLabel(chinese ? "三维展馆小地图":"3D gallery minimap")
    }
}
