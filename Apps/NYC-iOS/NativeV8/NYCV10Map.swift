import SwiftUI
import UIKit
import Foundation
import simd

struct V10MapPose:Equatable {
    var x:Double=0
    var z:Double=0
    var heading:Double=0
}
private struct V10MapSource:Decodable {let id:Int;let kind,name:String}
private struct V10MapIndex:Decodable {let sources:[V10MapSource]}
private struct V10MapSegment {
    let a,b:SIMD2<Double>;let kind:Int;let name:String
    func distance(to p:SIMD2<Double>)->Double{
        let v=b-a,w=p-a
        let u=max(0,min(1,simd_dot(w,v)/max(simd_dot(v,v),0.0001)))
        return simd_length(w-v*u)
    }
}
private final class V10MapAtlas {
    let cells:[V8CellID:[V10MapSegment]]
    let landmarks:[V13Landmark]
    init(directory:URL)throws {
        let pack=try V8LinePack(directory:directory,kind:.lines)
        let data=try V14BlockFile.indexData(url:directory.appendingPathComponent("world-lines.index.json"),maximum:32*1024*1024)
        let index=try JSONDecoder().decode(V10MapIndex.self,from:data)
        guard Set(index.sources.map(\.id)).count==index.sources.count else{throw V8PackError.invalid("Duplicate map source IDs")}
        let names=Dictionary(uniqueKeysWithValues:index.sources.map{($0.id,$0.name)})
        var bounds=[String:(minX:Double,minZ:Double,maxX:Double,maxZ:Double)]()
        var result=[V8CellID:[V10MapSegment]]()
        for id in pack.indexedCells {
            let chunk=try pack.read(id),origin=SIMD2(Double(id.x)*64,Double(id.z)*64)
            var segments=[V10MapSegment]()
            for i in stride(from:0,to:chunk.vertices.count,by:2){
                let a=chunk.vertices[i],b=chunk.vertices[i+1]
                let raw=names[Int(a.w)] ?? ""
                let name=Int(a.z)==1 ? String(raw.split(separator:":",maxSplits:1).last ?? ""):raw
                let start=origin+SIMD2(Double(a.x),Double(a.y)),end=origin+SIMD2(Double(b.x),Double(b.y))
                segments.append(.init(a:start,b:end,kind:Int(a.z),name:name))
                if Int(a.z)==3,V13PlayerProfile.validID(name){
                    let b=bounds[name] ?? (minX:start.x,minZ:start.y,maxX:start.x,maxZ:start.y)
                    bounds[name]=(min(b.minX,start.x,end.x),min(b.minZ,start.y,end.y),max(b.maxX,start.x,end.x),max(b.maxZ,start.y,end.y))
                }
            }
            result[id]=segments
        }
        cells=result
        landmarks=bounds.keys.sorted().compactMap{name in
            guard let b=bounds[name] else{return nil}
            return V13Landmark(id:name,x:(b.minX+b.maxX)/2,z:(b.minZ+b.maxZ)/2)
        }
    }
    func visible(center:SIMD2<Double>,half:SIMD2<Double>)->[V10MapSegment] {
        let left=Int32(floor((center.x-half.x)/64)),right=Int32(floor((center.x+half.x)/64))
        let top=Int32(floor((center.y-half.y)/64)),bottom=Int32(floor((center.y+half.y)/64))
        if Int64(right-left+1)*Int64(bottom-top+1)>Int64(cells.count)*2 {
            return cells.filter{$0.key.x>=left && $0.key.x<=right && $0.key.z>=top && $0.key.z<=bottom}.values.flatMap{$0}
        }
        var output=[V10MapSegment]()
        for x in left...right{for z in top...bottom{if let c=cells[.init(x:x,z:z)]{output.append(contentsOf:c)}}}
        return output
    }
    func street(at p:SIMD2<Double>)->String{
        let roads=visible(center:p,half:SIMD2(repeating:96)).filter{$0.kind==1 && !$0.name.isEmpty}
        return roads.min{$0.distance(to:p)<$1.distance(to:p)}?.name ?? "New York"
    }
}
final class V10OfflineMap:ObservableObject {
    @Published private var atlas:V10MapAtlas?
    @Published private(set) var error:String?
    @Published private(set) var simulatedStops:[V14SimulatedBusStop]=[]
    @Published private(set) var transitError:String?
    @Published private(set) var transitGuide:V15TransitGuide?
    @Published private(set) var journeyProgress:V15JourneyProgress?
    @Published private(set) var journeyError:String?
    @Published private(set) var transitObservation:V15TransitObservation?
    private var liveTransit=V15TransitLiveState()
    private var savedJourney:V15JourneySaved?
    private let journeyStore=V15JourneyStore(url:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NYC-Player/TransitGuide-v1.json"))

    func acceptTransit(_ sample:V15TransitObservation){
        if liveTransit.accept(sample,at:ProcessInfo.processInfo.systemUptime){transitObservation=sample}
    }

    // Called on the existing main-thread health pulse even when simulation
    // and the full map's view updates are paused.
    func expireTransit(now:Double=ProcessInfo.processInfo.systemUptime){
        if liveTransit.expire(at:now){transitObservation=nil}
    }

    func invalidateTransit(){
        liveTransit.invalidate()
        if transitObservation != nil{transitObservation=nil}
    }

    func currentTransit()->V15TransitObservation?{
        liveTransit.current(at:ProcessInfo.processInfo.systemUptime)
    }

    func currentTransitHistory(matching sample:V15TransitObservation?)->[V15TransitHistory.Sample]{
        liveTransit.history.current(at:ProcessInfo.processInfo.systemUptime,matching:sample)
    }

    func startJourney(_ plan:V15JourneyPlan){
        guard journeyProgress==nil,plan.valid,let transitGuide else{return}
        let proposed=V15JourneyProgress(plan:plan)
        guard let resolved=V15JourneySaved(proposed).resolve(V15JourneyNetwork(transitGuide)) else{return}
        do{try journeyStore.save(resolved);journeyProgress=resolved;journeyError=nil}
        catch{journeyError="Transit guide: "+String(describing:error)}
    }

    func cancelJourney(){
        do{try journeyStore.reset();journeyProgress=nil;savedJourney=nil;journeyError=nil}
        catch{journeyError="Transit guide: "+String(describing:error)}
    }

    func confirmJourney(){
        guard var progress=journeyProgress,let sample=lastQualified else{return}
        guard progress.confirmArrival(epoch:sample.epoch,frame:sample.frame,position:SIMD2(sample.x,sample.z)) else{
            journeyError="Reach the arrival stop on foot before confirming";return
        }
        do{try journeyStore.save(progress);journeyProgress=progress;journeyError=nil}
        catch{journeyError="Transit guide: "+String(describing:error)}
    }

    private func observeJourney(_ sample:V13VisitSample,passenger:V15JourneyPassengerEvidence?){
        guard var progress=journeyProgress else{return}
        let changed=progress.observe(epoch:sample.epoch,frame:sample.frame,position:SIMD2(sample.x,sample.z),
                                    mode:sample.mode,indoors:sample.indoors,speed:sample.speed,passenger:passenger)
        if changed{
            do{try journeyStore.save(progress);journeyError=nil}
            catch{journeyError="Transit guide: "+String(describing:error);return}
        }
        journeyProgress=progress
    }
    @Published private(set) var waypoint:SIMD2<Double>?
    @Published private(set) var route:V10Route?
    @Published private(set) var navigationText="Choose destination"
    @Published private(set) var remainingMeters:Int?
    private var router:V10RoadRouter?
    private var generation=0
    private var planning=false
    private let routeQueue=DispatchQueue(label:"nyc.offline.navigation",qos:.userInitiated)
    private var pendingPlan:DispatchWorkItem?
    private var lastRequest=Date.distantPast
    private var lastPlanOrigin=SIMD2<Double>(repeating:0)
    private var routeSegment=0
    private var lastPose=V10MapPose()
    private var routeLoadError:String?
    private var started=false
    private let profileStore=V13ProfileStore(url:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NYC-Player/Profile-v1.json"))
    @Published private(set) var profile=V13PlayerProfile()
    @Published private(set) var profileError:String?
    private var lastQualified:V13VisitSample?
    var landmarks:[V13Landmark]{atlas?.landmarks ?? []}
    var ready:Bool{atlas != nil}
    var missionTitle:String?{localizedMissionTitle(.english)}
    func localizedMissionTitle(_ language:V14Language)->String?{
        guard let m=profile.mission else{return nil}
        let title=landmarks.first{$0.id==m.target}?.title ?? m.target
        let action=m.kind == .taxi ? language.text(m.stage==0 ? "Pickup":"Drop-off"):(language == .english ? "Stop \(m.stage+1)/\(m.stops.count)":"第 \(m.stage+1)/\(m.stops.count) 站")
        return language.text(m.kind.title)+" · "+action+" · "+title
    }
    @discardableResult private func commitProfile(_ next:V13PlayerProfile)->Bool{
        guard next != profile else{return true}
        do{try profileStore.save(next);profile=next;profileError=nil;return true}
        catch{profileError="Player profile: "+String(describing:error);return false}
    }
    func observe(_ sample:V13VisitSample,passenger:V15JourneyPassengerEvidence?=nil){
        if let last=lastQualified,(sample.epoch<last.epoch || (sample.epoch==last.epoch && sample.frame<=last.frame)){return}
        lastQualified=sample
        observeJourney(sample,passenger:passenger)
        var next=profile
        if sample.indoors{
            guard sample.mode=="walk" else{return}
            _ = next.observeInterior(sample)
            commitProfile(next)
            return
        }
        guard ready else{return}
        let previous=next.mission
        _ = next.observe(sample,landmarks:landmarks)
        if commitProfile(next),previous != profile.mission,let mission=profile.mission{
            routeToMission(mission,pose:.init(x:sample.x,z:sample.z))
        }
    }
    func recordPhoto(){var next=profile;next.recordPhoto();_ = commitProfile(next)}
    func selectLandmark(_ landmark:V13Landmark,pose:V10MapPose){choose(SIMD2(landmark.x,landmark.z),pose:pose)}
    private func routeToMission(_ mission:V13Mission,pose:V10MapPose){
        guard let target=landmarks.first(where:{$0.id==mission.target}) else{profileError="Mission target unavailable in this offline atlas";return}
        selectLandmark(target,pose:pose)
    }
    func beginMission(_ kind:V13MissionKind,pose:V10MapPose){
        guard profile.mission==nil,let sample=lastQualified,sample.ground else{profileError="Use ground travel before accepting a mission";return}
        let ordered=landmarks.sorted{a,b in
            let d1=a.distance(x:sample.x,z:sample.z),d2=b.distance(x:sample.x,z:sample.z)
            return d1==d2 ? a.id<b.id:d1<d2
        }
        var selected=[V13Landmark]()
        let count=kind == .taxi ? 2:3
        for candidate in ordered where selected.count<count{
            if selected.allSatisfy({$0.distance(x:candidate.x,z:candidate.z)>150}){selected.append(candidate)}
        }
        guard selected.count==count else{profileError="Not enough distinct source landmarks";return}
        var next=profile
        guard next.begin(kind,stops:selected.map(\.id)),commitProfile(next),let mission=profile.mission else{return}
        routeToMission(mission,pose:pose)
    }
    func cancelMission(){var next=profile;next.mission=nil;if commitProfile(next){clear()}}
    func resumeMission(pose:V10MapPose){if let mission=profile.mission{routeToMission(mission,pose:pose)}}
    func load(){
        guard !started else{return};started=true
        do{savedJourney=try journeyStore.load()}catch{journeyError="Transit guide protected: "+String(describing:error)}
        do{profile=try profileStore.load();if let w=profile.waypoint{waypoint=SIMD2(w.x,w.z)}}catch{profileError="Player profile protected: "+String(describing:error)}
        let directory=Bundle.main.bundleURL.appendingPathComponent("NativeWorld",isDirectory:true)
        DispatchQueue.global(qos:.utility).async{[weak self] in
            let result=Result{try V10MapAtlas(directory:directory)}
            let actorIndex=Result{try V10RoadRouter.indexData(directory:directory)}
            let routing=Result{try V10RoadRouter(data:actorIndex.get())}
            let transit=Result{try V14SimulatedBusStop.load(data:actorIndex.get())}
            let guide=try? V15TransitGuide(data:actorIndex.get(),router:routing.get(),stops:transit.get())
            DispatchQueue.main.async {
                switch result{case .success(let atlas):self?.atlas=atlas;case .failure(let error):self?.error=error.localizedDescription}
                switch routing{case .success(let router):self?.router=router;case .failure(let error):self?.routeLoadError=error.localizedDescription}
                switch transit{case .success(let stops):self?.simulatedStops=stops;case .failure(let error):self?.transitError=error.localizedDescription}
                self?.transitGuide=guide
                if let self{
                    if let guide,let saved=self.savedJourney{
                        self.journeyProgress=saved.resolve(V15JourneyNetwork(guide))
                        if self.journeyProgress==nil{self.journeyError="Saved guide does not match current service; reset to discard"}
                    }
                    if let mission=self.profile.mission{self.routeToMission(mission,pose:self.lastPose)}
                    else if self.waypoint != nil{self.plan()}
                }
            }
        }
    }
    func choose(_ target:SIMD2<Double>,pose:V10MapPose){
        let destination=V13Destination(x:target.x,z:target.y)
        guard destination.valid else{return}
        var next=profile;next.waypoint=destination;_ = commitProfile(next)
        pendingPlan?.cancel();generation+=1;planning=false;route=nil;remainingMeters=nil;routeSegment=0;waypoint=target;lastPose=pose;plan()
    }
    func clear(){var next=profile;next.waypoint=nil;_ = commitProfile(next);pendingPlan?.cancel();generation+=1;planning=false;waypoint=nil;route=nil;remainingMeters=nil;routeSegment=0;navigationText="Choose destination"}
    private func plan(){
        guard let target=waypoint else{return}
        guard let router else{navigationText=routeLoadError == nil ? "Loading road network…":"Road network unavailable";return}
        guard !planning else{return}
        planning=true;lastRequest=Date();generation+=1;let ticket=generation
        let start=SIMD2(lastPose.x,lastPose.z);lastPlanOrigin=start;navigationText="Calculating road route…"
        let item=DispatchWorkItem{[weak self] in
            let result=router.route(from:start,to:target)
            DispatchQueue.main.async{[weak self] in
                guard let self,self.generation==ticket else{return}
                self.planning=false;self.route=result;self.routeSegment=0
                if result==nil{self.remainingMeters=nil;self.navigationText="No connected road route"}
                else{self.update(self.lastPose)}
            }
        }
        pendingPlan=item;routeQueue.async(execute:item)
    }
    func update(_ pose:V10MapPose){
        lastPose=pose
        guard let target=waypoint,!planning else{return}
        let p=SIMD2(pose.x,pose.z)
        guard let route else{
            if simd_distance(p,lastPlanOrigin)>35 && Date().timeIntervalSince(lastRequest)>3{plan()}
            return
        }
        if simd_distance(p,route.points.last ?? target)<15 && simd_distance(p,target)<85{remainingMeters=0;navigationText="Destination reached (road access)";return}
        let local=route.project(p,from:max(0,routeSegment-8),through:routeSegment+48)
        guard let projection=(local.map{$0.distance<=35} == true ? local:route.project(p)) else{
            if Date().timeIntervalSince(lastRequest)>3{plan()};return
        }
        routeSegment=projection.segment
        remainingMeters=Int(max(0,route.length-projection.along).rounded())
        if projection.distance>35 && Date().timeIntervalSince(lastRequest)>3 {plan();return}
        navigationText=route.cue(at:projection)
    }
    func street(_ pose:V10MapPose)->String{atlas?.street(at:SIMD2(pose.x,pose.z)) ?? "New York"}
    fileprivate func segments(center:SIMD2<Double>,half:SIMD2<Double>)->[V10MapSegment]{atlas?.visible(center:center,half:half) ?? []}
}
struct V10MapCanvas:View {
    @ObservedObject var map:V10OfflineMap
    let pose:V10MapPose
    let center:SIMD2<Double>
    let scale:Double
    var detailed=false
    var terrain:V15TerrainMapFrame?=nil
    var terrainMode:V15TerrainMapMode = .street
    var reliefCamera=V15ReliefCamera()
    var terrainProbe:SIMD2<Double>?
    var surveyCoverage:V15SurveyCoverage?
    var shuttleDirection:V15TransitGuide.Direction?
    var journeyPreview:V15JourneyPlan?
    var walkingPreview:V15WalkItinerary?
    var retailPortals:[V15RetailPortal]=[]
    var fixedVehicleMarkers:[V15FixedVehicleMapIndex.Marker]=[]
    var explorationStops:[V15PlayStop]=[]
    var explorationWalk:V15WalkRoute?
    @AppStorage(V14Language.key) private var languageRaw=V14Language.english.rawValue
    private func tr(_ value:String)->String{(V14Language(rawValue:languageRaw) ?? .english).text(value)}
    private func drawExplorationStops(in context:GraphicsContext,size:CGSize,point:(SIMD2<Double>)->CGPoint){
        for stop in explorationStops where detailed || stop.state == .current{
            let p=point(SIMD2(stop.landmark.x,stop.landmark.z))
            let radius:CGFloat=detailed ? 10:8
            guard p.x>=radius,p.y>=radius,p.x<=size.width-radius,p.y<=size.height-radius else{continue}
            let marker=Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:2*radius,height:2*radius))
            let color:Color=stop.state == .current ? .purple : stop.state == .visited ? .green : Color(white:0.32)
            context.fill(marker,with:.color(color))
            context.stroke(marker,with:.color(.white),lineWidth:stop.state == .current ? 2:1)
            context.draw(Text(String(stop.number)).font(.system(size:detailed ? 11:9,weight:.bold))
                .foregroundColor(stop.state == .visited ? .black:.white),at:p)
        }
    }
    private func drawWalk(_ walking:V15WalkRoute,in context:GraphicsContext,point:(SIMD2<Double>)->CGPoint){
        var sidewalk=Path(),crossing=Path()
        for section in walking.sections{
            if section.kind == .crossing{
                crossing.move(to:point(section.a))
                crossing.addLine(to:point(section.b))
            }else{
                sidewalk.move(to:point(section.a))
                sidewalk.addLine(to:point(section.b))
            }
        }
        context.stroke(sidewalk,with:.color(.mint),style:StrokeStyle(lineWidth:2.5,lineCap:.round))
        context.stroke(crossing,with:.color(.orange),style:StrokeStyle(lineWidth:2.5,lineCap:.round))
        var connector=Path()
        connector.move(to:point(walking.from));connector.addLine(to:point(walking.start.point))
        connector.move(to:point(walking.end.point));connector.addLine(to:point(walking.to))
        context.stroke(connector,with:.color(.gray),style:StrokeStyle(lineWidth:2,dash:[3,4]))
    }
    var body:some View {
        Canvas {context,size in
            let w=Double(size.width),h=Double(size.height),s=max(0.015,scale)
            let relief=terrainMode == .relief ? terrain?.relief:nil
            func point(_ p:SIMD2<Double>)->CGPoint {
                if terrainMode == .relief{
                    // Reference-plane overlays outside measured coverage are
                    // labelled as such; the mesh itself never fills holes.
                    let datum=relief?.datum ?? 0
                    let q=reliefCamera.project(.init(p.x,relief?.height(p) ?? datum,p.y),
                        center:center,datum:datum,scale:s)
                    return CGPoint(x:w/2+q.x,y:h/2+q.y)
                }
                return CGPoint(x:w/2+(p.x-center.x)*s,y:h/2+(p.y-center.y)*s)
            }
            if let relief{
                for face in relief.projected(camera:reliefCamera,center:center,scale:s){
                    var path=Path()
                    path.move(to:CGPoint(x:w/2+face.a.x,y:h/2+face.a.y))
                    path.addLine(to:CGPoint(x:w/2+face.b.x,y:h/2+face.b.y))
                    path.addLine(to:CGPoint(x:w/2+face.c.x,y:h/2+face.c.y))
                    path.closeSubpath()
                    let y=face.triangle.height
                    let color:Color=y<0 ? .blue:y<20 ? .green:y<50 ? .yellow:y<100 ? .orange:.brown
                    context.fill(path,with:.color(color.opacity(0.45+0.48*face.triangle.light)))
                    context.stroke(path,with:.color(.black.opacity(0.12)),lineWidth:0.35)
                }
            }else if let terrain,terrainMode != .street && terrainMode != .relief{
                for cell in terrain.cells{
                    let p=point(SIMD2(cell.x,cell.z))
                    let v=cell.height
                    let tint:Color=v<0 ? .blue:v<20 ? .green:v<50 ? .yellow:v<100 ? .orange:.brown
                    let base=terrainMode == .contours ? Color.gray:tint
                    let side=CGFloat(terrain.request.step*s)
                    context.fill(Path(CGRect(x:p.x,y:p.y,width:side,height:side)),with:.color(base.opacity(0.27+0.30*cell.light)))
                }
                if terrainMode == .contours{
                    var path=Path()
                    for line in terrain.lines{path.move(to:point(line.a));path.addLine(to:point(line.b))}
                    context.stroke(path,with:.color(.white.opacity(0.65)),lineWidth:0.7)
                }
            }
            let extent=terrainMode == .relief ? reliefCamera.viewport(width:w,height:h)/(2*s)+64:0
            if let surveyCoverage,let coverage=surveyCoverage.viewport(center:center,
                half:SIMD2(max(extent,w/(2*s)+64),max(extent,h/(2*s)+64)),scale:s){
                for block in coverage.blocks{
                    let x=block.worldX,z=block.worldZ,q=block.worldSize
                    var path=Path()
                    path.move(to:point(.init(x,z)));path.addLine(to:point(.init(x+q,z)))
                    path.addLine(to:point(.init(x+q,z+q)));path.addLine(to:point(.init(x,z+q)))
                    path.closeSubpath()
                    context.fill(path,with:.color(.cyan.opacity(0.06+0.16*block.fraction)))
                    context.stroke(path,with:.color(.cyan.opacity(0.48)),lineWidth:0.6)
                }
            }
            let segments=map.segments(center:center,half:SIMD2(max(extent,w/(2*s)+64),max(extent,h/(2*s)+64)))
            let colors:[Color]=[.clear,Color(red:0.42,green:0.47,blue:0.53),Color(red:0.22,green:0.27,blue:0.32),Color(red:0.68,green:0.60,blue:0.41),Color(red:0.33,green:0.53,blue:0.62)]
            for kind in [4,2,1,3] {
                var path=Path()
                for e in segments where e.kind==kind {path.move(to:point(e.a));path.addLine(to:point(e.b))}
                context.stroke(path,with:.color(colors[kind]),lineWidth:kind==1 ? (detailed ? 2:1.5):1)
            }
            if detailed && s>0.19{
                var seen=Set<String>(),labelCount=0
                for e in segments where e.kind==1 && !e.name.isEmpty{
                    if seen.contains(e.name)||labelCount>=30{continue}
                    let p=point((e.a+e.b)/2)
                    if p.x<15||p.y<12||p.x>size.width-15||p.y>size.height-12{continue}
                    seen.insert(e.name);labelCount+=1
                    context.draw(Text(e.name).font(.system(size:9,weight:.medium)).foregroundColor(.white.opacity(0.72)),at:p)
                }
            }
            if detailed{
                let explorationIDs=Set(explorationStops.map(\.id))
                for landmark in map.landmarks where !explorationIDs.contains(landmark.id){
                    let p=point(SIMD2(landmark.x,landmark.z))
                    guard p.x>=0,p.y>=0,p.x<=size.width,p.y<=size.height else{continue}
                    let discovered=map.profile.visited.contains(landmark.id)
                    context.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(discovered ? .green:.orange))
                    if s>0.25{context.draw(Text(landmark.title).font(.system(size:9,weight:.semibold)).foregroundColor(discovered ? .green:.orange),at:CGPoint(x:p.x,y:p.y-10))}
                }
            }
            if let shuttleDirection,let first=shuttleDirection.points.first {
                var shape=Path()
                shape.move(to:point(first))
                for vertex in shuttleDirection.points.dropFirst(){shape.addLine(to:point(vertex))}
                context.stroke(shape,with:.color(.black),style:StrokeStyle(lineWidth:6,lineCap:.round,lineJoin:.round))
                context.stroke(shape,with:.color(.cyan),style:StrokeStyle(lineWidth:3,lineCap:.round,lineJoin:.round))
                for (station,label) in [(shuttleDirection.origin,"A"),(shuttleDirection.destination,"B")] {
                    let p=point(station.position)
                    context.fill(Path(ellipseIn:CGRect(x:p.x-9,y:p.y-9,width:18,height:18)),with:.color(.cyan))
                    context.draw(Text(label).font(.system(size:10,weight:.bold)).foregroundColor(.black),at:p)
                }
            }else if detailed && s>=0.16 {
                var drawn=0
                let servedLanes=map.transitGuide?.servedLanes ?? []
                for stop in map.simulatedStops {
                    guard servedLanes.isEmpty || servedLanes.contains(stop.lane) else{continue}
                    let p=point(stop.position)
                    guard p.x>=7,p.y>=7,p.x<=size.width-7,p.y<=size.height-7 else{continue}
                    guard drawn<160 else{break}
                    drawn+=1
                    context.fill(Path(roundedRect:CGRect(x:p.x-6,y:p.y-6,width:12,height:12),cornerRadius:3),with:.color(.cyan.opacity(0.85)))
                    context.draw(Text("B").font(.system(size:8,weight:.bold)).foregroundColor(.black),at:p)
                }
            }
            if let journeyPreview{
                let palette:[Color]=[.cyan,.mint,.orange]
                for (index,leg) in journeyPreview.legs.enumerated(){
                    guard let first=leg.points.first else{continue}
                    var path=Path();path.move(to:point(first))
                    for q in leg.points.dropFirst(){path.addLine(to:point(q))}
                    context.stroke(path,with:.color(.black),style:StrokeStyle(lineWidth:6,lineCap:.round,lineJoin:.round))
                    context.stroke(path,with:.color(palette[index%palette.count]),style:StrokeStyle(lineWidth:3,lineCap:.round,lineJoin:.round))
                    for (station,label) in [(leg.origin,"A"),(leg.destination,"B")]{
                        let p=point(station.position)
                        context.fill(Path(ellipseIn:CGRect(x:p.x-8,y:p.y-8,width:16,height:16)),with:.color(palette[index%palette.count]))
                        context.draw(Text("\(index+1)\(label)").font(.system(size:8,weight:.bold)).foregroundColor(.black),at:p)
                    }
                }
                let links=[(journeyPreview.from,journeyPreview.legs[0].origin.position)]+zip(journeyPreview.legs,journeyPreview.legs.dropFirst()).map{($0.0.destination.position,$0.1.origin.position)}+[(journeyPreview.legs[journeyPreview.legs.count-1].destination.position,journeyPreview.to)]
                if let walkingPreview,walkingPreview.matches(journeyPreview){
                    for access in walkingPreview.access{
                        switch access.outcome{
                        case .routed(let walking):
                            drawWalk(walking,in:context,point:point)
                        case .sameLocation:
                            break
                        case .unavailable:
                            var estimated=Path()
                            estimated.move(to:point(access.from))
                            estimated.addLine(to:point(access.to))
                            context.stroke(estimated,with:.color(.gray),style:StrokeStyle(lineWidth:2,dash:[3,4]))
                        }
                    }
                }else{
                    for (a,b) in links{
                        var path=Path();path.move(to:point(a));path.addLine(to:point(b))
                        context.stroke(path,with:.color(.white.opacity(0.75)),style:StrokeStyle(lineWidth:2,dash:[4,4]))
                    }
                }
            }
            for portal in retailPortals.prefix(8){
                let p=point(SIMD2(portal.approachX,portal.approachZ))
                guard p.x>=8,p.y>=8,p.x<=size.width-8,p.y<=size.height-8 else{continue}
                let marker=Path(roundedRect:CGRect(x:p.x-5,y:p.y-5,width:10,height:10),cornerRadius:2)
                context.fill(marker,with:.color(.mint))
                context.stroke(marker,with:.color(.black),lineWidth:1)
                context.draw(Text("S").font(.system(size:7,weight:.bold)).foregroundColor(.black),at:p)
            }
            for row in fixedVehicleMarkers where detailed{
                let p=point(row.point)
                guard p.x>=10,p.y>=10,p.x<=size.width-10,p.y<=size.height-10 else{continue}
                let color:Color=row.state == .parked ? .cyan:row.state == .occupied ? .orange:.gray
                let marker=Path(roundedRect:CGRect(x:p.x-7,y:p.y-7,width:14,height:14),cornerRadius:3)
                context.fill(marker,with:.color(.black.opacity(0.85)))
                context.stroke(marker,with:.color(color),lineWidth:1.5)
                let icon:String
                switch row.slot.family{
                case .service:icon="T"
                case .passenger:icon="A"
                case .shuttle:icon="S"
                case .freighter:icon="F"
                }
                context.draw(Text(icon).font(.system(size:9,weight:.bold)).foregroundColor(color),at:p)
            }
            let player=point(SIMD2(pose.x,pose.z))
            if let target=map.waypoint{
                let p=point(target)
                if let route=map.route,let first=route.points.first{
                    var path=Path();path.move(to:point(first))
                    for q in route.points.dropFirst(){path.addLine(to:point(q))}
                    context.stroke(path,with:.color(.black.opacity(0.8)),style:StrokeStyle(lineWidth:5,lineCap:.round,lineJoin:.round))
                    context.stroke(path,with:.color(.yellow),style:StrokeStyle(lineWidth:3,lineCap:.round,lineJoin:.round))
                }
                context.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.yellow))
            }
            if let explorationWalk{drawWalk(explorationWalk,in:context,point:point)}
            drawExplorationStops(in:context,size:size,point:point)
            var arrow=Path()
            let heading=SIMD2(sin(pose.heading),-cos(pose.heading))
            let oriented=terrainMode == .relief ? reliefCamera.rotate(heading):heading
            let direction=SIMD2(oriented.x,oriented.y*(terrainMode == .relief ? cos(reliefCamera.tilt * .pi / 180):1))
            let length=max(0.01,hypot(direction.x,direction.y))
            let forward=direction/length,right=SIMD2(-forward.y,forward.x)
            func a(_ distance:Double,_ side:Double)->CGPoint{CGPoint(x:Double(player.x)+forward.x*distance+right.x*side,y:Double(player.y)+forward.y*distance+right.y*side)}
            arrow.move(to:a(10,0));arrow.addLine(to:a(-6,5));arrow.addLine(to:a(-3,0));arrow.addLine(to:a(-6,-5));arrow.closeSubpath()
            context.fill(arrow,with:.color(.white));context.stroke(arrow,with:.color(.black),lineWidth:1)
            if let probe=terrainProbe{
                let p=point(probe)
                let ring=Path(ellipseIn:CGRect(x:p.x-7,y:p.y-7,width:14,height:14))
                context.stroke(ring,with:.color(.white),lineWidth:2)
                var cross=Path()
                cross.move(to:CGPoint(x:p.x-10,y:p.y));cross.addLine(to:CGPoint(x:p.x+10,y:p.y))
                cross.move(to:CGPoint(x:p.x,y:p.y-10));cross.addLine(to:CGPoint(x:p.x,y:p.y+10))
                context.stroke(cross,with:.color(.white.opacity(0.8)),lineWidth:1)
            }
        }.background(Color(red:0.09,green:0.12,blue:0.15))
        .overlay(alignment:.topLeading){
            if terrainMode == .relief{
                HStack(spacing:4){
                    Image(systemName:"location.north.line").rotationEffect(.degrees(reliefCamera.yaw))
                    Text(String(format:"%.0f° · %.0f°",reliefCamera.yaw,reliefCamera.tilt))
                }.font(.system(size:10,weight:.bold)).padding(6).foregroundColor(.white.opacity(0.8))
            }else{Text("N ↖").font(.system(size:10,weight:.bold)).padding(6).foregroundColor(.white.opacity(0.8))}
        }
        .overlay(alignment:.bottomLeading){
            if detailed && shuttleDirection == nil {
                Text(tr(map.transitError != nil ? "Bus stops unavailable" : "B · Simulated bus stop (not MTA)"))
                    .font(.system(size:9,weight:.medium)).padding(5).background(.black.opacity(0.7)).foregroundColor(.cyan)
                    .allowsHitTesting(false)
            }
        }
        .overlay{if !map.ready{Text(tr(map.error == nil ? "Loading offline map…":"Map unavailable")).font(.caption2).padding(8).background(.black.opacity(0.7))}}
        .clipped()
    }
}
struct V10FullMap:View{
    @ObservedObject var map:V10OfflineMap
    let pose:V10MapPose
    let close:()->Void
    let controllerCommand:V14PadMapCommand
    let controllerConnected:Bool
    let explorationStops:[V15PlayStop]
    let startExplorationWalk:Bool
    let canPreviewExplorationWalk:Bool
    let retailPortals:[V15RetailPortal]
    let fixedVehicles:V15FixedVehicleMapIndex?
    @State private var fixedVehicleFamily:V15ParkingFamily?=nil
    @State private var fixedVehicleParkedOnly=false
    @State private var showFixedVehicles=false
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var explorationWalk=V15WalkPreviewModel<V15WalkRoute>()
    @State private var controllerLandmarkIndex:Int?
    @State private var controllerMissionIndex:Int?
    private var explorationStop:V15PlayStop?{explorationStops.first{$0.state == .current}}
    private var focusExplorationTitle:String{
        language == .simplifiedChinese ? "定位探索当前站":"Center on exploration stop"
    }
    private var explorationWalkTitle:String{
        switch explorationWalk.state {
        case .idle,.failed:
            return language == .simplifiedChinese ? "预览当前站步行路线":"Preview walk to exploration stop"
        case .working,.result:
            return language == .simplifiedChinese ? "关闭步行预览":"Close walking preview"
        }
    }
    private var explorationWalkRoute:V15WalkRoute?{
        guard case .result(let route)=explorationWalk.state else{return nil}
        return route
    }
    private var missionActions:[String]{
        let existing=map.missionTitle != nil ? [tr("Navigate to current stop"),tr("Cancel mission")] : [tr("Start taxi service"),tr("Start city tour")]
        guard explorationStop != nil else{return existing}
        return existing+[focusExplorationTitle]+(canPreviewExplorationWalk ? [explorationWalkTitle]:[])
    }
    private func toggleExplorationWalk(){
        switch explorationWalk.state {
        case .working,.result:explorationWalk.cancel()
        case .idle,.failed:requestExplorationWalk()
        }
    }
    private func requestExplorationWalk(){
        guard canPreviewExplorationWalk,let stop=explorationStop else{return}
        journeyDestination=nil;journeyPreview=nil;walkingPreview=nil;shuttleServiceID=nil
        let from=SIMD2(pose.x,pose.z),to=SIMD2(stop.landmark.x,stop.landmark.z)
        explorationWalk.request { graph,_,token in
            try graph.route(from:from,to:to,cancellation:token)
        }
    }
    private func centerOnExplorationStop(_ stop:V15PlayStop){
        center=SIMD2(stop.landmark.x,stop.landmark.z)
    }
    private func activateMissionAction(_ index:Int){
        guard missionActions.indices.contains(index) else{return}
        if index==3{
            toggleExplorationWalk()
        }else if index==2,let stop=explorationStop{
            centerOnExplorationStop(stop)
        }else if map.missionTitle != nil{
            if index==0{map.resumeMission(pose:pose)}else{map.cancelMission()}
        }else{map.beginMission(index==0 ? .taxi:.tour,pose:pose)}
        controllerMissionIndex=nil
    }
    @State private var center:SIMD2<Double>
    @State private var scale=0.35
    @State private var terrainMode:V15TerrainMapMode = .street
    @State private var reliefCamera=V15ReliefCamera()
    @State private var showSurveyCoverage=false
    @State private var shuttleServiceID:Int?
    @State private var shuttleReversed=false
    @State private var journeyDestination:SIMD2<Double>?
    @State private var journeyPreview:V15JourneyPlan?
    @State private var walkingPreview:V15WalkItinerary?
    @StateObject private var terrain=V15TerrainMapModel()
    @State private var panStart:SIMD2<Double>?
    @AppStorage(V14Language.key) private var languageRaw=V14Language.english.rawValue
    private var language:V14Language{V14Language(rawValue:languageRaw) ?? .english}
    private func tr(_ value:String)->String{language.text(value)}
    private var fixedVehicleParcels:[V15FixedVehicleMapIndex.Parcel]{
        fixedVehicles?.parcels(observer:SIMD2(pose.x,pose.z),family:fixedVehicleFamily,
                              parkedOnly:fixedVehicleParkedOnly) ?? []
    }
    private func fixedVehicleTitle(_ family:V15ParkingFamily)->String{
        if language == .simplifiedChinese{return family.title}
        switch family{
        case .service:return "Baggage tractor"
        case .passenger:return "Civilian airliner"
        case .shuttle:return "Fictional shuttle"
        case .freighter:return "Fictional freighter"
        }
    }
    private func fixedVehicleRowLabel(_ row:V15FixedVehicleMapIndex.Marker,index:V15FixedVehicleMapIndex)->String{
        let chinese=language == .simplifiedChinese
        let state:String
        switch row.state{
        case .parked:state=chinese ? "停放":"Parked"
        case .occupied:state=chinese ? "占用":"Occupied"
        case .refreshing:
            let seconds=Int(ceil(min(600,row.remaining(at:index.gameSeconds) ?? 0)))
            state=(chinese ? "刷新中 ":"Refresh ")+String(seconds)+"s"
        }
        let distance=row.distance(from:SIMD2(pose.x,pose.z)) ?? 0
        let label=distance>=1000 ? String(format:"%.1f km",distance/1000):"\(Int(distance.rounded())) m"
        return fixedVehicleTitle(row.slot.family)+" · "+state+" · "+label
    }
    private func focusFixedVehicle(_ row:V15FixedVehicleMapIndex.Marker){
        guard let point=fixedVehicles?.waypoint(id:row.id) else{return}
        explorationWalk.cancel()
        journeyDestination=nil;journeyPreview=nil;walkingPreview=nil;shuttleServiceID=nil
        center=point
        map.choose(point,pose:pose)
        terrain.probe(point)
    }
    private var shuttleServices:[V15TransitGuide.Service]{map.transitGuide?.services ?? []}
    private var selectedShuttleIndex:Int?{shuttleServices.firstIndex{$0.id==shuttleServiceID}}

    private func showShuttle(_ service:V15TransitGuide.Service,reversed:Bool){
        explorationWalk.cancel()
        journeyDestination=nil;journeyPreview=nil
        shuttleServiceID=service.id
        shuttleReversed=reversed
        center=service.direction(reversed:reversed).origin.position
    }

    private func navigateToStop(_ stop:V15TransitGuide.Station){
        map.choose(stop.position,pose:pose)
        center=stop.position
    }
    init(map:V10OfflineMap,pose:V10MapPose,controllerCommand:V14PadMapCommand = .init(),
         controllerConnected:Bool=false,explorationStops:[V15PlayStop]=[],
         startExplorationWalk:Bool=false,canPreviewExplorationWalk:Bool=false,
         retailPortals:[V15RetailPortal]=[],fixedVehicles:V15FixedVehicleMapIndex?=nil,close:@escaping()->Void){
        self.map=map;self.pose=pose;self.controllerCommand=controllerCommand
        self.controllerConnected=controllerConnected;self.explorationStops=explorationStops;self.close=close
        self.startExplorationWalk=startExplorationWalk;self.canPreviewExplorationWalk=canPreviewExplorationWalk
        self.retailPortals=retailPortals
        self.fixedVehicles=fixedVehicles
        _center=State(initialValue:SIMD2(pose.x,pose.z))
    }
    @ViewBuilder private var explorationWalkReadout:some View{
        let chinese=language == .simplifiedChinese
        switch explorationWalk.state{
        case .idle:EmptyView()
        case .working:
            Text(chinese ? "正在核算步行路线…":"Calculating walking route…")
        case .result(let route):
            Text(chinese
                 ? "步行路网 \(Int(route.networkMeters.rounded())) 米 · 未验证接驳 \(Int(route.connectorMeters.rounded())) 米（灰色虚线）"
                 : "Walking network \(Int(route.networkMeters.rounded())) m · Unverified access \(Int(route.connectorMeters.rounded())) m (gray dashes)")
                .foregroundColor(.mint)
                .accessibilityIdentifier("nyc.map.exploration.walk.result")
        case .failed(let fault):
            Text(fault == .missingSource
                 ? (chinese ? "未安装人行道路网":"Sidewalk network unavailable")
                 : (chinese ? "无法核算到站步行路线":"No checked walking route to this stop"))
                .foregroundColor(.orange)
                .accessibilityIdentifier("nyc.map.exploration.walk.error")
        }
    }
    var body:some View{
        GeometryReader{g in
            let width=Double(g.size.width),height=Double(g.size.height)
            let reliefExtent=terrainMode == .relief ? reliefCamera.viewport(width:width,height:height):0
            let request=terrainMode == .street ? nil:V15TerrainMapRequest(x:center.x,z:center.y,
                width:max(width,reliefExtent),height:max(height,reliefExtent),scale:scale)
            let current=terrain.frame.flatMap{$0.request==request ? $0:nil}
            let shuttle=selectedShuttleIndex.map{shuttleServices[$0].direction(reversed:shuttleReversed)}
            ZStack(alignment:.top){
                V10MapCanvas(map:map,pose:pose,center:center,scale:scale,detailed:true,terrain:current,terrainMode:terrainMode,reliefCamera:reliefCamera,terrainProbe:terrain.selectedPoint,surveyCoverage:showSurveyCoverage ? terrain.coverage:nil,shuttleDirection:shuttle,journeyPreview:journeyPreview,walkingPreview:walkingPreview,retailPortals:retailPortals,fixedVehicleMarkers:showFixedVehicles ? fixedVehicleParcels.flatMap(\.markers):[],explorationStops:explorationStops,explorationWalk:explorationWalkRoute)
                    .gesture(DragGesture(minimumDistance:0).onChanged{v in
                        if panStart==nil{panStart=center}
                        if let start=panStart,hypot(v.translation.width,v.translation.height)>8{
                            let delta=SIMD2(Double(v.translation.width),Double(v.translation.height))
                            let offset=terrainMode == .relief ? reliefCamera.unprojectPlane(delta,scale:scale):delta/scale
                            let next=start-offset
                            center=SIMD2(max(-100_000,min(100_000,next.x)),max(-100_000,min(100_000,next.y)))
                        }
                    }.onEnded{v in
                        if hypot(v.translation.width,v.translation.height)<=8 {
                            let pixel=SIMD2(Double(v.location.x)-width/2,Double(v.location.y)-height/2)
                            let target:SIMD2<Double>?
                            if terrainMode == .relief{
                                target=current?.relief.pick(pixel,camera:reliefCamera,center:center,scale:scale)
                            }else{target=center+pixel/scale}
                            if let target{
                                map.choose(target,pose:pose)
                                terrain.probe(target)
                            }else{terrain.clearProbe(status:"no coverage")}
                        }
                        panStart=nil
                    })
                if controllerConnected{
                    ZStack{
                        Circle().strokeBorder(V14ConsoleTheme.accent,lineWidth:1).frame(width:26,height:26)
                        Image(systemName:"plus").font(.system(size:18,weight:.medium)).foregroundColor(V14ConsoleTheme.accent)
                    }.shadow(color:.black,radius:2).position(x:g.size.width/2,y:g.size.height/2).allowsHitTesting(false)
                    if let i=controllerLandmarkIndex,map.landmarks.indices.contains(i){
                        V14ConsolePanel{HStack(spacing:6){Image(systemName:"mappin.circle.fill").foregroundColor(V14ConsoleTheme.accent);Text(map.landmarks[i].title).font(.caption.bold()).lineLimit(1);V14ConsoleHint(key:"A",label:language == .simplifiedChinese ? "标记":"Pin")}}
                            .position(x:g.size.width/2,y:g.size.height/2+34).allowsHitTesting(false)
                    }
                }
                if controllerConnected,let selected=controllerMissionIndex{
                    VStack(alignment:.leading,spacing:6){
                        Text(tr("Explorer profile")).font(.headline)
                        ForEach(missionActions.indices,id:\.self){index in
                            V14ConsoleFocusRow(title:missionActions[index],focused:index==selected,enabled:true)
                        }
                        HStack{V14ConsoleHint(key:"A",label:language == .simplifiedChinese ? "确认":"Confirm");V14ConsoleHint(key:"LS",label:language == .simplifiedChinese ? "地图":"Map")}
                    }.padding(12).frame(width:230).background(V14ConsoleTheme.panel.opacity(0.94),in:RoundedRectangle(cornerRadius:12))
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.trailing).padding(.trailing,18)
                        .accessibilityIdentifier("nyc.controller.missions").allowsHitTesting(false)
                }
                HStack{
                    VStack(alignment:.leading,spacing:3){Text(tr("NEW YORK / ATLAS")).font(.headline).accessibilityIdentifier("nyc.map.title");Text(controllerConnected ? (language == .simplifiedChinese ? "LS 平移 · RS 缩放 · B 关闭":"LS Pan · RS Zoom · B Close"):tr("Offline · tap waypoint · drag map")).font(.caption2)}
                    Spacer()
                    V15TransitMenu(guide:map.transitGuide,pose:pose,language:language,selectedID:shuttleServiceID,
                                   waypoint:map.waypoint,select:showShuttle,clear:{shuttleServiceID=nil})
                    if map.transitGuide != nil,let target=map.journeyProgress?.plan.to ?? map.waypoint{
                        Button{
                            if journeyDestination != nil{journeyDestination=nil;journeyPreview=nil}
                            else{explorationWalk.cancel();journeyDestination=target;shuttleServiceID=nil}
                        }label:{Image(systemName:"point.topleft.down.curvedto.point.bottomright.up")}
                        .accessibilityLabel(language == .simplifiedChinese ? "公交行程规划":"Transit journey planner")
                        .accessibilityIdentifier("nyc.map.journey.open")
                    }
                    if let fixedVehicles,!fixedVehicles.markers.isEmpty{
                        Menu{
                            Button{
                                showFixedVehicles.toggle()
                            }label:{
                                Label(language == .simplifiedChinese ? (showFixedVehicles ? "隐藏固定载具点":"显示固定载具点") :
                                    (showFixedVehicles ? "Hide fixed vehicle points":"Show fixed vehicle points"),
                                    systemImage:showFixedVehicles ? "mappin.slash":"mappin")
                            }
                            Button{
                                fixedVehicleFamily=nil
                                showFixedVehicles=true
                            }label:{
                                Text(language == .simplifiedChinese ? "所有载具":"All vehicle families")
                            }
                            ForEach(V15ParkingFamily.allCases,id:\.rawValue){family in
                                Button{
                                    fixedVehicleFamily=family
                                    showFixedVehicles=true
                                }label:{
                                    Label(fixedVehicleTitle(family),systemImage:fixedVehicleFamily==family ? "checkmark.circle.fill":"circle")
                                }
                            }
                            Button{
                                fixedVehicleParkedOnly.toggle()
                                showFixedVehicles=true
                            }label:{
                                Label(language == .simplifiedChinese ? "仅显示停放状态":"Parked status only",
                                    systemImage:fixedVehicleParkedOnly ? "checkmark.square":"square")
                            }
                            Divider()
                            ForEach(fixedVehicleParcels){parcel in
                                Section(header:Text(parcel.id)){
                                    ForEach(parcel.markers){row in
                                        Button{
                                            showFixedVehicles=true
                                            focusFixedVehicle(row)
                                        }label:{
                                            Text(fixedVehicleRowLabel(row,index:fixedVehicles))
                                        }
                                        .disabled(fixedVehicles.waypoint(id:row.id)==nil)
                                        .accessibilityIdentifier("nyc.map.parking.\(row.id)")
                                    }
                                }
                            }
                            Text(language == .simplifiedChinese ? "仅导航至固定点；抵达后重新检查驾驶资格。":"Waypoint only. Entry is revalidated at the fixed point.")
                        }label:{Image(systemName:"parkingsign.circle")}
                            .accessibilityLabel(language == .simplifiedChinese ? "固定载具刷新点":"Fixed vehicle points")
                            .accessibilityIdentifier("nyc.map.parking")
                    }
                    if !retailPortals.isEmpty{
                        Menu{
                            ForEach(retailPortals.prefix(8)){portal in
                                Button{
                                    let point=SIMD2(portal.approachX,portal.approachZ)
                                    center=point;map.choose(point,pose:pose);terrain.probe(point)
                                }label:{
                                    let meters=Int(portal.distance(x:pose.x,z:pose.z).rounded())
                                    Text((language == .simplifiedChinese ? "市场入口 ":"Market entrance ")+String(portal.building)+" · "+String(meters)+" m")
                                }
                            }
                        }label:{Image(systemName:"storefront")}
                        .accessibilityLabel(language == .simplifiedChinese ? "附近已发现市场入口":"Nearby discovered market entrances")
                        .accessibilityIdentifier("nyc.map.retail.entrances")
                    }
                    Menu{
                        Button(language == .simplifiedChinese ? "街道地图":"Street map"){terrainMode = .street}
                        Button(language == .simplifiedChinese ? "海拔地图":"Elevation map"){terrainMode = .elevation}
                        Button(language == .simplifiedChinese ? "等高线地图":"Contour map"){terrainMode = .contours}
                        Button(language == .simplifiedChinese ? "三维地形":"3D relief"){terrainMode = .relief}
                        Divider()
                        Button(showSurveyCoverage
                               ? (language == .simplifiedChinese ? "隐藏测绘覆盖":"Hide survey coverage")
                               : (language == .simplifiedChinese ? "显示测绘覆盖":"Show survey coverage")){
                            showSurveyCoverage.toggle()
                            if showSurveyCoverage{terrain.loadCoverage()}
                        }
                        if let coverage=terrain.coverage{
                            Button(language == .simplifiedChinese ? "定位测绘区域":"Fit survey extent"){
                                let bounds=coverage.bounds
                                center=bounds.center
                                let size=bounds.meters
                                scale=max(0.015,min(2,min(width/max(64,size.x),height/max(64,size.y))*0.8))
                                terrainMode = .elevation;showSurveyCoverage=true
                            }
                        }
                        if terrainMode == .relief{
                            Divider()
                            Button(language == .simplifiedChinese ? "左旋 30°":"Rotate left 30°"){
                                reliefCamera = .init(yaw:reliefCamera.yaw-30,tilt:reliefCamera.tilt)
                            }
                            Button(language == .simplifiedChinese ? "右旋 30°":"Rotate right 30°"){
                                reliefCamera = .init(yaw:reliefCamera.yaw+30,tilt:reliefCamera.tilt)
                            }
                            ForEach([0.0,30,45,60,70],id:\.self){pitch in
                                Button((language == .simplifiedChinese ? "倾角 ":"Tilt ")+String(format:"%.0f°",pitch)){
                                    reliefCamera = .init(yaw:reliefCamera.yaw,tilt:pitch)
                                }
                            }
                            Button(language == .simplifiedChinese ? "重置视角":"Reset view"){reliefCamera = .init()}
                        }
                    }label:{Image(systemName:"map.fill")}
                    .accessibilityLabel(language == .simplifiedChinese ? "地图模式":"Map mode")
                    .accessibilityIdentifier("nyc.map.terrainMode")
                    if controllerConnected{
                        V14ConsoleHint(key:"Y / R3",label:language == .simplifiedChinese ? "定位":"Center")
                        V14ConsoleHint(key:"X",label:language == .simplifiedChinese ? "清除":"Clear")
                        V14ConsoleHint(key:"B",label:language == .simplifiedChinese ? "返回":"Back")
                    }else{
                    Menu{
                        if let stop=explorationStop{
                            Button{centerOnExplorationStop(stop)}label:{
                                Label(focusExplorationTitle,systemImage:"location.circle.fill")
                            }.accessibilityIdentifier("nyc.map.exploration.focus")
                            if canPreviewExplorationWalk{
                                Button(action:toggleExplorationWalk){
                                    Label(explorationWalkTitle,systemImage:"figure.walk")
                                }.accessibilityIdentifier("nyc.map.exploration.walk")
                            }
                        }
                        if map.landmarks.isEmpty{Text(tr("No source landmarks available"))}
                        ForEach(map.landmarks){landmark in
                            Button{map.selectLandmark(landmark,pose:pose);center=SIMD2(landmark.x,landmark.z)}label:{Label(landmark.title,systemImage:map.profile.visited.contains(landmark.id) ? "checkmark.circle.fill":"mappin.circle")}
                        }
                    }label:{Image(systemName:"mappin.and.ellipse")}.accessibilityLabel(tr("Landmarks")).accessibilityIdentifier("nyc.map.landmarks")
                    Menu{
                        Text(language == .simplifiedChinese ? "积分：\(map.profile.credits) · 已发现：\(map.profile.visited.count)":"Credits: \(map.profile.credits) · Discoveries: \(map.profile.visited.count)")
                        if let book=map.profile.indoorDiscoveries{
                            Text(language == .simplifiedChinese ? "室内探索：\(book.sites.count) · 城市商店：\(book.marketCount)":"Indoor discoveries: \(book.sites.count) · Markets: \(book.marketCount)")
                                .accessibilityIdentifier("nyc.map.profile.indoorDiscoveries")
                        }
                        Text(language == .simplifiedChinese ? "出租车：\(map.profile.taxiCompleted) · 观光：\(map.profile.tourCompleted) · 摄影：\(map.profile.photos)":"Taxi: \(map.profile.taxiCompleted) · Tours: \(map.profile.tourCompleted) · Photos: \(map.profile.photos)")
                        if let mission=map.localizedMissionTitle(language){
                            Text(mission)
                            Button(tr("Navigate to current stop")){map.resumeMission(pose:pose)}
                            Button(tr("Cancel mission"),role:.destructive){map.cancelMission()}
                        }else{
                            Button(tr("Start taxi service")){map.beginMission(.taxi,pose:pose)}
                            Button(tr("Start city tour")){map.beginMission(.tour,pose:pose)}
                        }
                        Divider()
                        ForEach(map.profile.achievements,id:\.self){achievement in Label(achievement,systemImage:"trophy")}
                    }label:{Image(systemName:"person.crop.circle")}.accessibilityLabel(tr("Explorer profile")).accessibilityIdentifier("nyc.map.profile")
                    Button{scale=max(0.015,scale/1.5)}label:{Image(systemName:"minus.magnifyingglass")}.accessibilityLabel(tr("Zoom out")).accessibilityIdentifier("nyc.map.zoomOut")
                    Button{scale=min(2,scale*1.5)}label:{Image(systemName:"plus.magnifyingglass")}.accessibilityLabel(tr("Zoom in")).accessibilityIdentifier("nyc.map.zoomIn")
                    Button{center=SIMD2(pose.x,pose.z)}label:{Image(systemName:"location.fill")}.accessibilityLabel(tr("Center on player")).accessibilityIdentifier("nyc.map.center")
                    Button{map.clear();terrain.clearProbe()}label:{Image(systemName:"flag.slash")}.accessibilityLabel(tr("Clear route")).accessibilityIdentifier("nyc.map.clear")
                    Button(action:close){Image(systemName:"xmark.circle.fill")}.accessibilityLabel(tr("Close map")).accessibilityIdentifier("nyc.map.close")
                    }
                }.padding(8).background(.black.opacity(0.8)).buttonStyle(V10HUDButtonStyle()).padding()
                if let target=journeyDestination,let guide=map.transitGuide,controllerMissionIndex==nil{
                    let transit=map.currentTransit()
                    V15JourneyPanel(guide:guide,pose:pose,destination:target,language:language,
                        street:{map.street(.init(x:$0.x,z:$0.y))},
                        observation:transit,transitHistory:map.currentTransitHistory(matching:transit),
                        progress:map.journeyProgress,error:map.journeyError,
                        start:{map.startJourney($0)},confirm:{map.confirmJourney()},cancel:{map.cancelJourney()},
                        preview:{plan in
                            journeyPreview=plan
                            if walkingPreview?.journey != plan{walkingPreview=nil}
                            if let plan,let bounds=V15JourneyBounds(plan){
                                center=bounds.center
                                if let fit=bounds.scale(viewWidth:Double(g.size.width),viewHeight:Double(g.size.height)){scale=fit}
                            }
                        },
                        walkingPreview:{result in
                            if let result,let plan=journeyPreview,result.matches(plan){walkingPreview=result}
                            else{walkingPreview=nil}
                        },
                        navigate:{map.choose($0,pose:pose);center=$0},
                        close:{journeyDestination=nil;journeyPreview=nil})
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.trailing)
                        .padding(.trailing,18)
                }else if let shuttle,let index=selectedShuttleIndex,controllerMissionIndex==nil {
                    V15TransitCard(number:index+1,direction:shuttle,player:SIMD2(pose.x,pose.z),language:language,
                                   streetName:{map.street(.init(x:$0.x,z:$0.y))},
                                   select:navigateToStop,
                                   reverse:{showShuttle(shuttleServices[index],reversed:!shuttleReversed)},
                                   close:{shuttleServiceID=nil})
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.trailing)
                        .padding(.trailing,18)
                }
                VStack{Spacer();VStack(alignment:.leading,spacing:3){
                    if terrainMode != .street{
                        let unavailable=language == .simplifiedChinese ? "地形数据不可用或无覆盖":"Terrain data unavailable or outside coverage"
                        let loading=language == .simplifiedChinese ? "加载地形…":"Loading terrain…"
                        if let current,!current.cells.isEmpty{
                            let centerText=current.centerHeight.map{String(format:"%.1f m NAVD88",$0)} ?? "— NAVD88"
                            let intervalText=terrainMode == .contours ? String(format:" · %.0f m contour",current.interval):""
                            Text(centerText+intervalText+" · "+String(format:"%.0f%% coverage",100*Double(current.coveredNodes)/1089))
                                .accessibilityIdentifier("nyc.map.elevation")
                            if terrainMode == .relief{
                                Text(language == .simplifiedChinese ? "真实高程三角网 · 无数据区保留空白；道路标记为参考叠层":"Survey mesh · gaps preserved; streets are reference overlays")
                                    .accessibilityIdentifier("nyc.map.relief")
                            }
                            if terrainMode == .elevation || terrainMode == .relief{
                                HStack(spacing:8){
                                    ForEach(0..<5,id:\.self){i in
                                        let colors:[Color]=[.blue,.green,.yellow,.orange,.brown]
                                        let names=["<0","0–20","20–50","50–100","100+"]
                                        HStack(spacing:3){Circle().fill(colors[i]).frame(width:6,height:6);Text(names[i])}
                                    }
                                    Text("m")
                                }
                            }
                        }else{Text(terrain.status=="loading" ? loading:unavailable).foregroundColor(.orange).accessibilityIdentifier("nyc.map.terrainStatus")}
                    }
                    if showSurveyCoverage{
                        if let coverage=terrain.coverage{
                            let area=Double(coverage.tileCount)*4096/1_000_000
                            let title=language == .simplifiedChinese ? "已收录测绘地块":"Indexed survey tiles"
                            Text(title+" "+String(coverage.tileCount)+" · "+String(format:"%.3f km²",area))
                                .foregroundColor(.cyan).accessibilityIdentifier("nyc.map.survey.coverage")
                            Text(language == .simplifiedChinese ? "青色为高程索引覆盖，不代表完整测绘或已开放区域":"Cyan: indexed elevation tiles, not complete survey or playable area")
                                .foregroundColor(.secondary)
                        }else{
                            Text(terrain.coverageStatus=="loading"
                                 ? (language == .simplifiedChinese ? "读取区域索引…":"Reading region index…")
                                 : (language == .simplifiedChinese ? "区域索引不可用":"Survey index unavailable"))
                                .foregroundColor(.orange)
                        }
                    }
                    if terrain.probeStatus != "idle"{
                        let result:String = {
                            if let y=terrain.selectedHeight{
                                return (language == .simplifiedChinese ? "选点高程 ":"Selected elevation ")+String(format:"%.2f m NAVD88",y)
                            }
                            if terrain.probeStatus=="loading"{return language == .simplifiedChinese ? "查询选点高程…":"Reading elevation…"}
                            return language == .simplifiedChinese ? "选点无高程覆盖或数据不可用":"Selected point: no elevation data"
                        }()
                        Text(result).foregroundColor(terrain.selectedHeight == nil ? .orange:.mint)
                            .accessibilityIdentifier("nyc.map.elevation.probe")
                        if let measurement=terrain.measurement{
                            let label=language == .simplifiedChinese ? "原始网格":"Source grid"
                            Text(label+" "+String(measurement.spacing)+" m · "+String(measurement.cell.x)+","+String(measurement.cell.z))
                                .foregroundColor(.secondary)
                                .accessibilityIdentifier("nyc.map.elevation.source")
                        }
                    }
                    if let error=map.profileError{Text(error).foregroundColor(.orange).accessibilityIdentifier("nyc.profile.error")}
                    if let mission=map.localizedMissionTitle(language){Text(mission).fontWeight(.semibold).accessibilityIdentifier("nyc.map.mission")}
                    if let stop=explorationStop{
                        let label=language == .simplifiedChinese ? "探索":"Exploration"
                        Text("\(label) \(stop.number)/\(explorationStops.count) · \(stop.landmark.title)")
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("nyc.map.exploration.current")
                        explorationWalkReadout
                    }
                    if controllerConnected{
                        HStack(spacing:10){
                            V14ConsoleHint(key:"LS",label:language == .simplifiedChinese ? "平移":"Pan")
                            V14ConsoleHint(key:"RS / LB RB",label:language == .simplifiedChinese ? "缩放":"Zoom")
                            V14ConsoleHint(key:"← / →",label:language == .simplifiedChinese ? "地标":"Landmarks")
                            V14ConsoleHint(key:"↑ / ↓",label:language == .simplifiedChinese ? "任务":"Missions")
                            V14ConsoleHint(key:"A",label:language == .simplifiedChinese ? "标记 / 确认":"Pin / Confirm")
                        }
                    }
                    HStack{Text("NYC Open Data · © OpenStreetMap contributors");Spacer();Text("\(map.profile.credits) CR · \(map.profile.visited.count) discovered").accessibilityIdentifier("nyc.profile.summary");if map.waypoint != nil{Text(tr(map.navigationText));if let meters=map.remainingMeters{Text("\(meters) m")}}}
                }.font(.caption2).padding(8).background(.black.opacity(0.7))}.allowsHitTesting(false)
            }
            .onAppear{
                terrain.update(request)
                if startExplorationWalk{requestExplorationWalk()}
            }
            .onChange(of:request){terrain.update($0)}
            .onChange(of:explorationWalkRoute){route in
                guard let route,let bounds=V15JourneyBounds(points:route.points+[route.from,route.to]) else{return}
                center=bounds.center
                if let fit=bounds.scale(viewWidth:Double(g.size.width),viewHeight:Double(g.size.height)){scale=fit}
            }
            .onChange(of:explorationStop){_ in explorationWalk.cancel();controllerMissionIndex=nil}
            .onChange(of:canPreviewExplorationWalk){allowed in
                if !allowed{explorationWalk.cancel();controllerMissionIndex=nil}
            }
            .onChange(of:scenePhase){phase in if phase != .active{explorationWalk.cancel()}}
            .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in explorationWalk.cancel()}
            .onDisappear{terrain.update(nil);terrain.clearProbe();explorationWalk.cancel()}
        }.foregroundColor(.white).preferredColorScheme(.dark)
        .onChange(of:controllerConnected){active in if !active{controllerMissionIndex=nil;controllerLandmarkIndex=nil}}
        .onChange(of:controllerCommand){command in
            if command.dx != 0 || command.dy != 0{
                let next=center+SIMD2(command.dx,command.dy)*240/scale
                center=SIMD2(max(-100_000,min(100_000,next.x)),max(-100_000,min(100_000,next.y)));controllerLandmarkIndex=nil;controllerMissionIndex=nil
            }
            if command.zoom != 0{scale=max(0.015,min(2,scale*exp(command.zoom*1.8)))}
            switch command.action{
            case .mapPin:
                if let selected=controllerMissionIndex{activateMissionAction(selected)}
                else{map.choose(center,pose:pose);terrain.probe(center)}
            case .previousItem,.nextItem:
                let n=missionActions.count,delta=command.action == .previousItem ? -1:1
                controllerMissionIndex=((controllerMissionIndex ?? (delta<0 ? 0:n-1))+delta+n)%n
            case .mapClear:map.clear();terrain.clearProbe()
            case .mapCenter:center=SIMD2(pose.x,pose.z);controllerLandmarkIndex=nil
            case .previousLandmark,.nextLandmark:
                controllerMissionIndex=nil
                if !map.landmarks.isEmpty{
                    let n=map.landmarks.count,delta=command.action == .previousLandmark ? -1:1
                    let i=((controllerLandmarkIndex ?? (delta<0 ? 0:n-1))+delta+n)%n
                    controllerLandmarkIndex=i;let landmark=map.landmarks[i];center=SIMD2(landmark.x,landmark.z)
                }
            case .zoomIn:scale=min(2,scale*1.5)
            case .zoomOut:scale=max(0.015,scale/1.5)
            default:break
            }
        }
    }
}
