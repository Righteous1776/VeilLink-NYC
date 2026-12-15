#if targetEnvironment(simulator)
import SwiftUI

/// Simulator-only regression host for the real activity panel and model.
/// The arrival buttons supply synthetic samples, never production GPU proof.
struct V15PlayUITestScreen:View{
    static var fixtureID:UUID?{
        let args=ProcessInfo.processInfo.arguments
        guard let i=args.firstIndex(of:"--nyc-v15-activity-ui-test"),
              args.indices.contains(i+1) else{return nil}
        return UUID(uuidString:args[i+1])
    }
    @StateObject private var model=V15PlayModel()
    @State private var rail=false
    @State private var serial:UInt64=0
    @State private var controller=false
    @State private var pulse=V15TourPadPulse()
    @State private var closed=false
    @State private var statusClock:Double=0
    @State private var statusEpoch:UInt64=1
    @State private var statusPaused=false
    private var statusFixture:Bool{ProcessInfo.processInfo.arguments.contains("--nyc-v15-activity-ui-status")}
    private var reducedCatalog:Bool{ProcessInfo.processInfo.arguments.contains("--nyc-v15-activity-ui-reduced")}
    private let landmarks=[
        V13Landmark(id:"alpha",x:0,z:0),
        V13Landmark(id:"beta",x:250,z:0),
        V13Landmark(id:"gamma",x:500,z:0)
    ]
    private var status:String{
        if let proposal=model.recoveryProposal{
            return "protected credits=\(proposal.balance) visits=\(proposal.visits) completed=\(proposal.completedTours)"
        }
        guard let s=model.snapshot else{return model.error == nil ? "loading":"protected error "+(model.recoveryDiagnostic ?? String(describing:model.error))}
        let p=s.profile
        let route=p.currentTour == nil ? "idle":s.isReplay ? "revisit":"first"
        return "route=\(route) paused=\(s.isSuspended) credits=\(p.balance) visits=\(p.visits) records=\(p.recordedTours.count) completed=\(p.completedTours)"
    }
    private func arrive(){
        guard let point=model.snapshot?.nextLandmark else{return}
        serial+=1
        model.observe(.init(epoch:statusEpoch,frame:serial,x:point.x,z:point.z,speed:0,mode:"walk",indoors:false),paused:false,blocked:false)
    }
    // Synthetic simulator samples only. No default world evidence or
    // production save path is created by these controls.
    private func status(_ contact:V15GameStatusObservation.Contact?){
        guard statusFixture else{return}
        serial+=1
        statusClock+=0.6
        let sample=V13VisitSample(epoch:statusEpoch,frame:serial,x:0,z:0,speed:0,
            mode:"sedan",indoors:false,gameStatus:contact.map{
                .init(contact:$0,gameSeconds:statusClock)
            })
        model.observe(sample,paused:statusPaused,blocked:false)
    }
    private func pad(_ key:V15TourPadKey){
        pulse=V15TourPadPulse(serial:pulse.serial+1,key:key)
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                Text(status).font(.caption.monospacedDigit()).accessibilityIdentifier("nyc.fixture.state")
                Text(String(model.snapshot?.profile.activity.wellbeing.hp ?? -1))
                    .font(.caption.monospacedDigit()).accessibilityIdentifier("nyc.fixture.hp")
            }
            HStack(spacing:12){
                Button("Synthetic arrival",action:arrive).accessibilityIdentifier("nyc.fixture.arrive")
                Button(controller ? "Touch":"Pad"){controller.toggle()}.accessibilityIdentifier("nyc.fixture.controller")
                if controller{
                    Button("A"){pad(.confirm)}.accessibilityIdentifier("nyc.fixture.a")
                    Button("X"){pad(.details)}.accessibilityIdentifier("nyc.fixture.x")
                    Button("Y"){pad(.walk)}.accessibilityIdentifier("nyc.fixture.y")
                    Button("B"){pad(.back)}.accessibilityIdentifier("nyc.fixture.b")
                }
            }.buttonStyle(.bordered).padding(3)
            if statusFixture{
                HStack(spacing:6){
                    Button("Clear"){status(.clear)}.accessibilityIdentifier("nyc.fixture.status.clear")
                    Button("Blocked"){status(.blocked)}.accessibilityIdentifier("nyc.fixture.status.blocked")
                    Button("Unknown"){status(nil)}.accessibilityIdentifier("nyc.fixture.status.unknown")
                    Button(statusPaused ? "Resume samples":"Pause samples"){
                        statusPaused.toggle()
                        model.clearFeedback()
                    }.accessibilityIdentifier("nyc.fixture.status.pause")
                    Button("New scene"){
                        statusEpoch+=1
                        statusClock=0
                        model.clearFeedback()
                    }.accessibilityIdentifier("nyc.fixture.status.epoch")
                }.buttonStyle(.bordered).font(.caption2)
                if let feedback=model.feedback{
                    V15PlayFeedbackHUD(feedback:feedback,now:ProcessInfo.processInfo.systemUptime+0.2,chinese:false)
                }
            }
            if closed{
                Button("Open panel"){closed=false}.accessibilityIdentifier("nyc.fixture.open")
            }else{
                V15PlayPanel(model:model,chinese:false,controller:controller,padPulse:pulse,
                    showRailDistrict:$rail,close:{closed=true},canPreviewWalk:false,
                    showWalk:{},navigate:{_ in})
            }
        }
        .onAppear{
            if let id=Self.fixtureID{model.configureSimulatorFixture(landmarks:reducedCatalog ? Array(landmarks.prefix(1)):landmarks,id:id,
                exhausted:ProcessInfo.processInfo.arguments.contains("--nyc-v15-activity-ui-exhausted"))}
        }
    }
}
#endif
