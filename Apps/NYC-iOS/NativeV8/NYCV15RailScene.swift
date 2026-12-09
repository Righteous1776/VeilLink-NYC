import SwiftUI
import UIKit
import SceneKit

// Original procedural art for the fictional district. No external downloads.
// This scene is separate from the main Metal renderer and its resident budget.
final class V15RailScene {
    let scene=SCNScene()
    let camera=SCNNode()
    let district:V15RailDistrict
    private let scenery=SCNNode()
    private let rolling=SCNNode()
    private let materials:Palette
    private var cars=[Car]()
    private var importedCars=[V15RailImportedModel.Instance]()
    private var importedTrack:V15RailImportedModel?
    private(set) var usesImportedModels=false
    private(set) var assetNotice="Original procedural preview"
    private var lastCamera:V15RailCameraMode?
    private var lastTick:UInt64=0
    private var lastDoor=false
    let readySections:Set<String>
    private struct Car {
        let root:SCNNode
        let doors:[SCNNode]
        let doorHomes:[Float]
        let wheels:[SCNNode]
    }
    private struct Palette {
        let rail=V15RailScene.material(UIColor(red:0.47,green:0.53,blue:0.58,alpha:1),metal:0.8)
        let ties=V15RailScene.material(UIColor(red:0.18,green:0.15,blue:0.13,alpha:1))
        let ballast=V15RailScene.material(UIColor(red:0.29,green:0.31,blue:0.33,alpha:1))
        let concrete=V15RailScene.material(UIColor(red:0.52,green:0.55,blue:0.58,alpha:1))
        let darkConcrete=V15RailScene.material(UIColor(red:0.16,green:0.19,blue:0.23,alpha:1))
        let grass=V15RailScene.material(UIColor(red:0.18,green:0.27,blue:0.22,alpha:1))
        let body=V15RailScene.material(UIColor(red:0.69,green:0.75,blue:0.79,alpha:1),metal:0.45)
        let trim=V15RailScene.material(UIColor(red:0.07,green:0.15,blue:0.20,alpha:1),metal:0.2)
        let glass=V15RailScene.material(UIColor(red:0.07,green:0.19,blue:0.25,alpha:1),metal:0.3)
        let rubber=V15RailScene.material(UIColor(white:0.07,alpha:1))
        let interior=V15RailScene.material(UIColor(red:0.73,green:0.75,blue:0.72,alpha:1))
        let seat=V15RailScene.material(UIColor(red:0.11,green:0.36,blue:0.40,alpha:1))
        let stripe=V15RailScene.material(UIColor(red:0.02,green:0.48,blue:0.51,alpha:1))
        let yellow=V15RailScene.material(UIColor(red:0.95,green:0.76,blue:0.20,alpha:1))
        let lamp=V15RailScene.material(UIColor(red:0.82,green:0.92,blue:1,alpha:1),glow:0.6)
        let redLamp=V15RailScene.material(UIColor(red:0.75,green:0.11,blue:0.10,alpha:1),glow:0.4)
        let roof=V15RailScene.material(UIColor(red:0.35,green:0.42,blue:0.45,alpha:1))
        let tile=V15RailScene.material(UIColor(red:0.57,green:0.63,blue:0.65,alpha:1))
    }
    init(district:V15RailDistrict) {
        self.district=district
        materials=Palette()
        readySections=Set(district.sections)
        scene.rootNode.addChildNode(scenery)
        scene.rootNode.addChildNode(rolling)
        scene.background.contents=UIColor(red:0.44,green:0.60,blue:0.72,alpha:1)
        scene.fogStartDistance=95
        scene.fogEndDistance=220
        scene.fogColor=UIColor(red:0.44,green:0.60,blue:0.72,alpha:1)
        setupLights()
        setupCamera()
        if let root=V15RailImportedModel.bundledRoot(){
            do{
                let train=try V15RailImportedModel(root:root,id:"metro-train-car")
                let track=try V15RailImportedModel(root:root,id:"rail-track-straight")
                let instances=try (0..<district.source.vehicle.cars).map{_ in try train.instantiate(length:district.source.vehicle.carLength)}
                importedCars=instances
                importedTrack=track
                usesImportedModels=true
                assetNotice="Tevy imported metro + track"
            }catch{assetNotice="Imported model rejected: "+String(describing:error)}
        }
        buildDistrict()
        if usesImportedModels{
            for car in importedCars{rolling.addChildNode(car.root)}
        }else{
        for index in 0..<district.source.vehicle.cars {
            let car=makeCar(index:index,length:district.source.vehicle.carLength)
            rolling.addChildNode(car.root)
            cars.append(car)
        }
        }
    }
    static func material(_ color:UIColor,metal:CGFloat=0,glow:CGFloat=0)->SCNMaterial {
        let m=SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents=color
        m.metalness.contents=metal
        m.roughness.contents=0.72
        if glow>0 {
            m.emission.contents=color
            m.emission.intensity=glow
        }
        return m
    }
    private func vector(_ p:V15RailPoint)->SCNVector3 {
        SCNVector3(Float(p.x),Float(p.y),Float(p.z))
    }
    private func box(_ parent:SCNNode,_ x:Double,_ y:Double,_ z:Double,
                     _ w:Double,_ h:Double,_ l:Double,_ material:SCNMaterial,
                     round:Double=0)->SCNNode {
        let g=SCNBox(width:CGFloat(w),height:CGFloat(h),length:CGFloat(l),chamferRadius:CGFloat(round))
        g.chamferSegmentCount=1
        g.materials=[material]
        let n=SCNNode(geometry:g)
        n.position=SCNVector3(Float(x),Float(y),Float(z))
        parent.addChildNode(n)
        return n
    }
    @discardableResult private func piece(_ parent:SCNNode,_ x:Double,_ y:Double,_ z:Double,
                     _ w:Double,_ h:Double,_ l:Double,_ material:SCNMaterial,
                     round:Double=0)->SCNNode {
        box(parent,x,y,z,w,h,l,material,round:round)
    }
    private func cylinder(_ parent:SCNNode,x:Double,y:Double,z:Double,radius:Double,
                          height:Double,material:SCNMaterial)->SCNNode {
        let g=SCNCylinder(radius:CGFloat(radius),height:CGFloat(height))
        g.radialSegmentCount=12
        g.materials=[material]
        let node=SCNNode(geometry:g)
        node.position=SCNVector3(Float(x),Float(y),Float(z))
        parent.addChildNode(node)
        return node
    }
    private func setupLights() {
        let ambient=SCNNode()
        ambient.light=SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color=UIColor(red:0.77,green:0.83,blue:0.94,alpha:1)
        ambient.light?.intensity=620
        scene.rootNode.addChildNode(ambient)
        let sun=SCNNode()
        sun.light=SCNLight()
        sun.light?.type = .directional
        sun.light?.color=UIColor(red:1,green:0.91,blue:0.76,alpha:1)
        sun.light?.intensity=1050
        sun.eulerAngles=SCNVector3(-0.85,-0.65,0)
        scene.rootNode.addChildNode(sun)
    }
    private func setupCamera() {
        camera.camera=SCNCamera()
        camera.camera?.zNear=0.08
        camera.camera?.zFar=250
        camera.camera?.fieldOfView=60
        camera.camera?.wantsHDR=false
        scene.rootNode.addChildNode(camera)
    }
    private func oriented(_ sample:V15RailRoute.Sample)->SCNNode {
        let root=SCNNode()
        root.position=vector(sample.position)
        root.eulerAngles=SCNVector3(Float(sample.pitch),Float(-sample.heading),0)
        return root
    }
    private func buildDistrict() {
        // Small static scene. Geometry is grouped once per authored span,
        // and flattened so the render loop only updates the rolling stock.
        for span in district.spans {
            let middle=span.start.position.mix(span.end.position,0.5)
            let sample=V15RailRoute.Sample(position:middle,heading:span.start.heading,
                pitch:span.start.pitch,layer:span.start.layer,segment:span.start.segment,
                offset:(span.start.offset+span.end.offset)/2)
            let node=oriented(sample)
            buildTrack(node,length:span.length,layer:span.start.layer)
            scenery.addChildNode(node.flattenedClone())
        }
        for platform in district.platforms {
            let node=oriented(platform.center)
            buildPlatform(node,platform)
            scenery.addChildNode(node.flattenedClone())
        }
        buildSurroundings()
    }
    private func buildTrack(_ root:SCNNode,length:Double,layer:V15RailLayer) {
        piece(root,0,-0.27,0,3.9,0.48,length+0.03,materials.ballast)
        if let model=importedTrack,let track=try? model.instantiate(length:length){
            root.addChildNode(track.root)
        }else{
            for side in [-1.0,1.0] {
                piece(root,side*0.73,0.02,0,0.10,0.16,length+0.02,materials.rail)
            }
            let count=max(1,Int(ceil(length/0.85)))
            for i in 0..<count {
                let z=length/2-(Double(i)+0.5)*length/Double(count)
                piece(root,0,-0.1,z,2.5,0.13,0.22,materials.ties)
            }
        }
        switch layer {
        case .surface:
            piece(root,0,-0.70,0,20,0.50,length+0.06,materials.grass)
        case .elevated:
            piece(root,0,-0.69,0,4.4,0.65,length+0.04,materials.concrete)
            for side in [-1.0,1.0] {
                piece(root,side*2.2,0.13,0,0.20,0.55,length,materials.concrete)
            }
            if root.position.y>1.0 {
                let h=max(0.8,Double(root.position.y)-0.8)
                piece(root,0,-0.8-h/2,0,1.1,h,1.1,materials.concrete)
            }
        case .tunnel:
            for side in [-1.0,1.0] {
                piece(root,side*6.5,2.6,0,0.32,6.0,length+0.04,materials.darkConcrete)
                piece(root,side*6.25,4.4,0,0.09,0.13,length*0.75,materials.lamp)
            }
            piece(root,0,5.65,0,13.2,0.35,length+0.04,materials.darkConcrete)
            piece(root,0,-0.68,0,13.2,0.30,length+0.04,materials.concrete)
        }
    }
    private func stationMaterial(_ index:Int)->SCNMaterial {
        let colors:[UIColor]=[
            UIColor(red:0.11,green:0.38,blue:0.29,alpha:1),
            UIColor(red:0.17,green:0.34,blue:0.52,alpha:1),
            UIColor(red:0.22,green:0.27,blue:0.60,alpha:1),
            UIColor(red:0.50,green:0.26,blue:0.18,alpha:1)
        ]
        return Self.material(colors[max(0,min(3,index))])
    }
    private func buildPlatform(_ root:SCNNode,_ platform:V15RailPlatform) {
        let length=platform.info.platformLength
        let side=Double(platform.info.side)
        let x=side*3.7
        let accent=stationMaterial(platform.info.color)
        piece(root,x,0.39,0,3.8,0.8,length,materials.tile)
        piece(root,side*1.87,0.82,0,0.22,0.035,length,materials.yellow)
        piece(root,side*5.55,0.85,0,0.10,0.15,length,accent)
        let segments=max(1,Int(length/3))
        for i in 0..<segments {
            let z=length/2-Double(i)*3
            piece(root,x,0.802,z,3.5,0.015,0.03,materials.darkConcrete)
        }
        for i in 0..<5 {
            let z=(Double(i)-2)*6
            piece(root,side*5.15,2.1,z,0.18,2.6,0.18,accent)
            piece(root,side*3.95,3.4,z,2.55,0.15,0.16,accent)
            piece(root,side*3.65,3.29,z,1.1,0.065,0.18,materials.lamp)
        }
        piece(root,side*3.65,3.52,0,3.5,0.13,30,materials.roof)
        for z in [-11.0,0,11] {
            bench(root,x:side*4.75,z:z,accent:accent)
        }
        sign(root,at:SCNVector3(Float(side*4.9),2.35,-4),title:platform.info.title,accent:accent)
        sign(root,at:SCNVector3(Float(side*4.9),2.35,12),title:platform.info.chinese,accent:accent)
        for end in [-1.0,1.0] {
            piece(root,side*3.7,1.35,end*(length/2-0.3),3.5,0.11,0.10,accent)
            for j in 0..<5 {
                piece(root,side*(2.1+Double(j)*0.8),1.05,end*(length/2-0.3),0.08,0.6,0.08,accent)
            }
        }
    }
    private func bench(_ root:SCNNode,x:Double,z:Double,accent:SCNMaterial) {
        piece(root,x,1.17,z,0.65,0.13,2.1,accent,round:0.03)
        piece(root,x+0.25,1.45,z,0.13,0.52,2.1,accent,round:0.03)
        for end in [-0.8,0.8] {
            piece(root,x,0.99,z+end,0.16,0.39,0.14,materials.rail)
        }
    }
    private func sign(_ root:SCNNode,at:SCNVector3,title:String,accent:SCNMaterial) {
        let node=SCNNode()
        node.position=at
        node.eulerAngles.y=Float.pi/2
        piece(node,0,0,0,2.8,0.54,0.10,accent,round:0.025)
        let text=SCNText(string:title,extrusionDepth:0)
        text.font=UIFont.systemFont(ofSize:0.24,weight:.semibold)
        text.flatness=0.5
        text.materials=[materials.lamp]
        let letters=SCNNode(geometry:text)
        let bounds=text.boundingBox
        letters.position=SCNVector3(-(bounds.max.x+bounds.min.x)/2,-0.08,0.055)
        node.addChildNode(letters)
        root.addChildNode(node)
    }
    private func buildSurroundings() {
        // Authored decorative buildings, not NYC geography.
        let facade=Self.material(UIColor(red:0.38,green:0.45,blue:0.49,alpha:1))
        let windows=Self.material(UIColor(red:0.17,green:0.26,blue:0.33,alpha:1))
        for i in 0..<15 {
            let z = -Double(i)*27-10
            for side in [-1.0,1.0] {
                let x=side*(17+Double(i%3)*5)
                let h=Double(9+i%5*3)
                let group=SCNNode()
                piece(group,x,h/2,z,11,h,15,facade)
                for floor in 0..<Int(h/3) {
                    for column in 0..<3 {
                        piece(group,x+Double(column-1)*3,1.8+Double(floor)*3,z+7.51,
                              1.3,1.35,0.03,windows)
                    }
                }
                scenery.addChildNode(group.flattenedClone())
            }
        }
    }
    private func makeCar(index:Int,length:Double)->Car {
        let root=SCNNode()
        let l=length
        let half=l/2
        piece(root,0,0.64,0,2.7,0.25,l-0.10,materials.trim,round:0.06)
        piece(root,0,0.86,0,2.68,0.18,l-0.10,materials.interior)
        piece(root,0,3.38,0,2.76,0.28,l-0.15,materials.body,round:0.11)
        piece(root,0,3.57,0,2.10,0.12,l-0.6,materials.roof,round:0.04)
        for end in [-1.0,1.0] {
            piece(root,0,1.43,end*(half-0.13),2.65,1.0,0.22,materials.body,round:0.08)
            piece(root,0,2.78,end*(half-0.13),2.65,0.8,0.22,materials.body,round:0.08)
            for side in [-1.0,1.0] {
                piece(root,side*1.18,2.14,end*(half-0.13),0.30,0.63,0.22,materials.body)
                piece(root,side*0.9,1.20,end*half,0.26,0.13,0.06,
                      end<0 && index==0 ? materials.lamp:materials.redLamp)
            }
            if end<0 && index==0 {
                piece(root,0,2.18,end*(half-0.05),1.88,0.70,0.04,materials.glass)
            } else {
                piece(root,0,2.18,end*(half-0.05),1.1,0.72,0.06,materials.glass)
            }
        }
        var doors=[SCNNode]()
        var homes=[Float]()
        for side in [-1.0,1.0] {
            let x=side*1.34
            piece(root,x,1.13,0,0.11,0.45,l-0.35,materials.body)
            piece(root,x,3.04,0,0.12,0.32,l-0.35,materials.body)
            piece(root,x+side*0.065,1.38,0,0.035,0.12,l-0.32,materials.stripe)
            for z in [-4.2,0,4.2] {
                piece(root,x,2.18,z,0.13,1.45,1.35,materials.body)
                piece(root,x+side*0.07,2.37,z,0.035,0.74,1.12,materials.glass)
            }
            for z in [-2.15,2.15] {
                for direction in [-1.0,1.0] {
                    let home=z+direction*0.43
                    let door=box(root,x,2.01,home,0.13,1.88,0.84,materials.body,round:0.015)
                    piece(door,side*0.075,0.30,0,0.025,0.60,0.54,materials.glass)
                    piece(door,side*0.075,-0.68,0,0.025,0.12,0.75,materials.stripe)
                    doors.append(door)
                    homes.append(Float(home))
                }
            }
            for z in [-4.2,0,4.2] {
                piece(root,side*0.97,1.33,z,0.62,0.16,1.12,materials.seat,round:0.04)
                piece(root,side*1.23,1.72,z,0.15,0.65,1.12,materials.seat,round:0.04)
            }
        }
        for z in [-4.5,-1.1,1.1,4.5] {
            _=cylinder(root,x:0,y:2.04,z:z,radius:0.035,height:2.25,material:materials.rail)
            piece(root,0,3.12,z,1.9,0.045,0.12,materials.lamp)
        }
        var wheels=[SCNNode]()
        for z in [-3.9,3.9] {
            piece(root,0,0.39,z,2.18,0.33,1.65,materials.trim)
            for dz in [-0.55,0.55] {
                for side in [-1.0,1.0] {
                    let wheel=cylinder(root,x:side*0.74,y:0.32,z:z+dz,
                        radius:0.32,height:0.18,material:materials.rubber)
                    wheel.eulerAngles.z=Float.pi/2
                    wheels.append(wheel)
                }
            }
        }
        return .init(root:root,doors:doors,doorHomes:homes,wheels:wheels)
    }
    func update(_ frame:V15RailGameFrame) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration=0
        for pose in frame.rail.cars where importedCars.indices.contains(pose.index){
            let car=importedCars[pose.index]
            car.root.position=vector(pose.front.mix(pose.rear,0.5))
            car.root.eulerAngles=SCNVector3(Float(pose.pitch),Float(-pose.heading),0)
            let side=district.platform(frame.rail.nextStop)?.info.side ?? 0
            for (name,node) in car.joints{
                guard let rest=car.rest[name] else{continue}
                if name.hasPrefix("door_"){
                    // Source forward +Z is rotated into scene -Z. Retain the
                    // authored rest transform and move only the named leaves.
                    let onSide=(name.hasPrefix("door_L") && side==1)||(name.hasPrefix("door_R") && side == -1)
                    let travel:Float=name.hasSuffix("a") ? -0.45:0.45
                    node.position=SCNVector3(rest.x,rest.y,rest.z+(frame.rail.doorsOpen && onSide ? travel:0))
                }
            }
        }
        for pose in frame.rail.cars where cars.indices.contains(pose.index) {
            let car=cars[pose.index]
            // Use the bogie chord midpoint so the rendered rigid shell
            // follows the same 3D endpoint contract as the simulation.
            car.root.position=vector(pose.front.mix(pose.rear,0.5))
            car.root.eulerAngles=SCNVector3(Float(pose.pitch),Float(-pose.heading),0)
            let open=frame.rail.doorsOpen
            let platform=district.platform(frame.rail.nextStop)
            let openSide=platform?.info.side ?? 0
            for i in car.doors.indices {
                let side=i<4 ? -1:1
                let direction:Float=i%2==0 ? -1:1
                car.doors[i].position.z=car.doorHomes[i]+(open && side==openSide ? direction*0.73:0)
            }
            for wheel in car.wheels {
                wheel.eulerAngles.x=Float(frame.rail.offset/0.32).truncatingRemainder(dividingBy:2*Float.pi)
            }
        }
        if let view=V15RailCameraMath.frame(frame,district:district) {
            let target=vector(view.position)
            if lastCamera != frame.camera || frame.rail.tick<lastTick {
                camera.position=target
            } else {
                let old=camera.position
                camera.position=SCNVector3(old.x+(target.x-old.x)*0.24,
                    old.y+(target.y-old.y)*0.24,old.z+(target.z-old.z)*0.24)
            }
            camera.look(at:vector(view.target))
            camera.camera?.fieldOfView=CGFloat(view.fieldOfView)
        }
        lastCamera=frame.camera
        lastTick=frame.rail.tick
        lastDoor=frame.rail.doorsOpen
        SCNTransaction.commit()
    }
}
struct V15RailSceneView:UIViewRepresentable {
    let renderer:V15RailScene
    let frame:V15RailGameFrame
    func makeUIView(context:Context)->SCNView {
        let view=SCNView()
        view.scene=renderer.scene
        view.pointOfView=renderer.camera
        view.backgroundColor = .black
        view.allowsCameraControl=false
        view.autoenablesDefaultLighting=false
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond=30
        view.isPlaying=true
        renderer.update(frame)
        return view
    }
    func updateUIView(_ view:SCNView,context:Context) {
        renderer.update(frame)
        view.isPlaying = !frame.paused
    }
    static func dismantleUIView(_ uiView:SCNView,coordinator:()) {
        uiView.isPlaying=false
        uiView.scene=nil
    }
}
