import SwiftUI
import MetalKit

private final class V15GroundPilotModel:ObservableObject {
    @Published var report=V15GroundPilotRenderer.Report(status:"Opening diagnostic assets",ready:false,cells:0,triangles:0,groundY:0,distance:0,chargedBytes:0)
    @Published var x=0.0
    @Published var z=0.0
    @Published var yaw=0.0
    @Published var active=true
    func stop(){x=0;z=0}
}
private struct V15GroundPilotMetalView:UIViewRepresentable{
    @ObservedObject var model:V15GroundPilotModel
    let urban:Bool
    let street:Bool
    let slope:Bool
    let expanded:Bool
    let paint:Bool
    let roof:Bool
    let trees:Bool
    func makeCoordinator()->V15GroundPilotRenderer{
        let directory=trees ? "NativeWorld/V15GreenUrban" : roof ? "NativeWorld/V15DetailedUrban" : paint ? "NativeWorld/V15PaintUrban" : expanded ? "NativeWorld/V15ExpandedUrban" : slope ? (street ? "NativeWorld/V15SlopeStreetPilot":"NativeWorld/V15SlopePilot") : (street ? "NativeWorld/V15StreetPilot":urban ? "NativeWorld/V15UrbanPilot":"NativeWorld/V15GroundPilot")
        let root=Bundle.main.bundleURL.appendingPathComponent(directory,isDirectory:true)
        return V15GroundPilotRenderer(root:root,urban:urban,street:street,paint:paint,roof:roof,trees:trees){[weak model] r in model?.report=r}
    }
    func makeUIView(context:Context)->MTKView{
        let view=MTKView()
        context.coordinator.configure(view)
        view.delegate=context.coordinator
        return view
    }
    func updateUIView(_ view:MTKView,context:Context){
        context.coordinator.setInput(x:model.x,z:model.z,yaw:model.yaw,active:model.active)
        view.isPaused = !model.active
    }
    static func dismantleUIView(_ view:MTKView,coordinator:V15GroundPilotRenderer){
        view.isPaused=true;view.delegate=nil
        coordinator.setInput(x:0,z:0,yaw:0,active:false)
    }
}
/// Explicit launch-argument-only engineering mode, separated from normal
/// game state and normal save files. It displays no unaligned buildings.
struct V15GroundPilotScreen:View {
    var urban:Bool=false
    var street:Bool=false
    var slope:Bool=false
    var expanded:Bool=false
    var paint:Bool=false
    var roof:Bool=false
    var trees:Bool=false
    @StateObject private var model=V15GroundPilotModel()
    @Environment(\.scenePhase) private var phase
    private func arrow(_ name:String,x:Double,z:Double)->some View{
        Image(systemName:name)
            .font(.title2.weight(.semibold))
            .frame(width:58,height:58)
            .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0)
                .onChanged{_ in model.x=x;model.z=z}
                .onEnded{_ in model.stop()})
            .accessibilityLabel(name)
            .accessibilityIdentifier("v15-pilot-"+name)
    }
    var body:some View{
        ZStack{
            V15GroundPilotMetalView(model:model,urban:urban || street || slope || expanded,street:street,slope:slope,expanded:expanded,paint:paint,roof:roof,trees:trees).ignoresSafeArea()
            VStack{
                VStack(alignment:.leading,spacing:7){
                    Text(trees ? "V15 · Vegetated Urban Lab" : roof ? "V15 · Detailed Urban Lab" : paint ? "V15 · Marked Urban Lab" : expanded ? "V15 · Expanded Urban Lab":slope ? "V15 · Graded Urban Lab":street ? "V15 · Survey Street Lab":urban ? "V15 · Survey Urban Lab":"V15 · Survey Ground Lab").font(.headline)
                    Text("真实地形试验 · 非正式城市").font(.caption)
                    Text(model.report.status).font(.subheadline)
                        .accessibilityIdentifier("v15-pilot-status")
                    HStack{
                        Text("Cells \(model.report.cells)/9")
                        Spacer()
                        Text("\(model.report.triangles.formatted()) tris")
                    }
                    HStack{
                        Text(String(format:"NAVD88 %.2f m",model.report.groundY))
                        Spacer()
                        Text(String(format:"%.1f m walked",model.report.distance))
                            .accessibilityIdentifier("v15-pilot-distance")
                    }
                    Text(String(format:"Estimated charged payload %.1f MiB",Double(model.report.chargedBytes)/1048576))
                    Text(model.report.ready ? "GPU ready" : "GPU waiting")
                        .accessibilityIdentifier("v15-pilot-gpu")
                    Text("GPU frames \(model.report.gpuFrames)")
                        .accessibilityIdentifier("v15-pilot-frames")
                    if urban || street || slope || expanded{
                        Text("Building triangles \(model.report.buildingTriangles)")
                            .accessibilityIdentifier("v15-urban-buildings")
                            .accessibilityValue(String(model.report.buildingTriangles))
                        Text("Foundation triangles \(model.report.padTriangles)")
                            .accessibilityIdentifier("v15-urban-foundations")
                            .accessibilityValue(String(model.report.padTriangles))
                        Text("Urban GPU frames \(model.report.urbanGPUFrames)")
                            .accessibilityIdentifier("v15-urban-frames")
                            .accessibilityValue(String(model.report.urbanGPUFrames))
                    }
                    if street{
                        HStack{
                            Text("Street triangles \(model.report.streetTriangles)")
                                .accessibilityIdentifier("v15-street-triangles")
                                .accessibilityValue(String(model.report.streetTriangles))
                            Spacer()
                            Text("Solids \(model.report.streetSolids)")
                                .accessibilityIdentifier("v15-street-solids")
                                .accessibilityValue(String(model.report.streetSolids))
                        }
                        Text("Street GPU frames \(model.report.streetGPUFrames)")
                            .accessibilityIdentifier("v15-street-frames")
                            .accessibilityValue(String(model.report.streetGPUFrames))
                    }
                    if paint{
                        Text("Paint triangles \(model.report.paintTriangles)")
                            .accessibilityIdentifier("v15-paint-triangles")
                            .accessibilityValue(String(model.report.paintTriangles))
                        Text("Paint GPU frames \(model.report.paintGPUFrames)")
                            .accessibilityIdentifier("v15-paint-frames")
                            .accessibilityValue(String(model.report.paintGPUFrames))
                    }
                    if roof{
                        HStack{
                            Text("Roof triangles \(model.report.roofTriangles)")
                                .accessibilityIdentifier("v15-roof-triangles")
                                .accessibilityValue(String(model.report.roofTriangles))
                            Text("Air \(model.report.roofAirBoxes)")
                                .accessibilityIdentifier("v15-roof-air")
                                .accessibilityValue(String(model.report.roofAirBoxes))
                        }
                        Text("Roof GPU frames \(model.report.roofGPUFrames)")
                            .accessibilityIdentifier("v15-roof-frames")
                            .accessibilityValue(String(model.report.roofGPUFrames))
                    }
                    if trees{
                        Text("Trees \(model.report.trees)")
                            .accessibilityIdentifier("v15-tree-count")
                            .accessibilityValue(String(model.report.trees))
                        Text("Tree triangles \(model.report.treeTriangles)")
                            .accessibilityIdentifier("v15-tree-triangles")
                            .accessibilityValue(String(model.report.treeTriangles))
                        Text("Tree GPU frames \(model.report.treeGPUFrames)")
                            .accessibilityIdentifier("v15-tree-frames")
                            .accessibilityValue(String(model.report.treeGPUFrames))
                    }
                    Text(street ? "原始街景设施与地形支撑试验；正式世界未改变。":urban ? "已筛选的建筑组件与水平基底试验；未解决楼体及正式交通未接入。":"道路表面与高程测试；建筑、交通、正式存档未接入。").font(.caption)
                }
                .font(.caption.monospacedDigit())
                .padding(14)
                .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:16))
                Spacer()
                HStack(alignment:.bottom){
                    VStack(spacing:4){
                        arrow("arrow.up",x:0,z:-1)
                        HStack(spacing:4){
                            arrow("arrow.left",x:-1,z:0)
                            arrow("arrow.down",x:0,z:1)
                            arrow("arrow.right",x:1,z:0)
                        }
                    }
                    Spacer(minLength:12)
                    VStack(alignment:.leading){
                        Text("Camera heading").font(.caption)
                        Slider(value:$model.yaw,in:-Double.pi...Double.pi)
                        Button("Reset view"){model.yaw=0;model.stop()}
                            .buttonStyle(.bordered)
                    }
                    .padding(10)
                    .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14))
                    .frame(maxWidth:220)
                }
                .opacity(model.report.ready ? 1:0.5)
                .allowsHitTesting(model.report.ready)
            }
            .padding()
        }
        .onChange(of:phase){value in
            model.active=value == .active
            if !model.active{model.stop()}
        }
        .onDisappear{model.stop();model.active=false}
    }
}
