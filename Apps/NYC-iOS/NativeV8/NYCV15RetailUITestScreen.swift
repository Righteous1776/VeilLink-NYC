#if targetEnvironment(simulator)
import SwiftUI

/// Explicit simulator fixture for the real shop and city wallet. Samples
/// are synthetic and cannot serve as production interior/GPU evidence.
struct V15RetailUITestScreen:View{
    static var fixtureID:UUID?{
        let args=ProcessInfo.processInfo.arguments
        guard let i=args.firstIndex(of:"--nyc-v15-retail-ui-test"),
              args.indices.contains(i+1) else{return nil}
        return UUID(uuidString:args[i+1])
    }
    @StateObject private var play=V15PlayModel()
    @StateObject private var retail=V15RetailModel()
    @State private var frame:UInt64=0
    @State private var epoch:UInt64=1
    @State private var outlet=0
    @State private var pad=false
    @State private var wallet=false
    @State private var pulse=V15TourPadPulse()
    private let landmarks=[V13Landmark(id:"alpha",x:0,z:0),V13Landmark(id:"beta",x:250,z:0)]
    private var context:V15RetailStockContext{
        .init(outlet:outlet==0 ? "market-10-0":"market-15-2",period:1)
    }
    private var status:String{
        guard let profile=play.snapshot?.profile,let account=retail.account else{return "loading"}
        return "credits=\(profile.balance) hp=\(profile.activity.wellbeing.hp) owned=\(account.ownedUnits) spent=\(account.spent) receipts=\(account.receipts.count) cart=\(retail.basketUnits) review=\(retail.review != nil)"
    }
    private func observation(_ point:V15RetailPoint,ready:Bool=true)->V15RetailObservation{
        frame+=1
        return .init(epoch:epoch,frame:frame,room:2,layout:15,x:point.x,z:point.z,
            sourceReady:ready,time:ProcessInfo.processInfo.systemUptime,context:context)
    }
    private func visit(_ station:V15RetailStation){
        wallet=false
        retail.close()
        if let point=V15RetailLayout.position(station){
            retail.observe(observation(point),eligible:true)
            _=retail.begin(eligible:true)
        }
    }
    private func changeOutlet(){
        outlet=1-outlet
        retail.observe(observation(V15RetailLayout.checkout),eligible:true)
    }
    private func changeEpoch(){
        epoch+=1;frame=0
        retail.observe(observation(V15RetailLayout.checkout),eligible:true)
    }
    private func press(_ button:V15RetailButton,_ key:V15TourPadKey){
        if wallet{
            pulse=V15TourPadPulse(serial:pulse.serial+1,key:key)
        }else{
            retail.poll([],eligible:true)
            retail.poll([button],eligible:true)
            retail.poll([],eligible:true)
        }
    }
    var body:some View{
        VStack(spacing:2){
            Text(status).font(.caption.monospacedDigit())
                .accessibilityIdentifier("nyc.retail.fixture.state")
            HStack(spacing:5){
                Button("Drinks"){visit(.shelf(.drinks))}.accessibilityIdentifier("nyc.retail.fixture.drinks")
                Button("Bakery"){visit(.shelf(.bakery))}.accessibilityIdentifier("nyc.retail.fixture.bakery")
                Button("Counter"){visit(.checkout)}.accessibilityIdentifier("nyc.retail.fixture.counter")
                Button("Store"){changeOutlet()}.accessibilityIdentifier("nyc.retail.fixture.store")
                Button("Epoch"){changeEpoch()}.accessibilityIdentifier("nyc.retail.fixture.epoch")
                Button("Wallet"){retail.close();wallet=true}.accessibilityIdentifier("nyc.retail.fixture.wallet")
                Button(pad ? "Touch":"Pad"){pad.toggle();retail.resetController()}.accessibilityIdentifier("nyc.retail.fixture.pad")
            }.buttonStyle(.bordered).font(.caption2)
            if pad{
                HStack{
                    Button("A"){press(.confirm,.confirm)}.accessibilityIdentifier("nyc.retail.fixture.a")
                    Button("B"){press(.back,.back)}.accessibilityIdentifier("nyc.retail.fixture.b")
                    Button("↑"){press(.up,.up)}.accessibilityIdentifier("nyc.retail.fixture.up")
                    Button("↓"){press(.down,.down)}.accessibilityIdentifier("nyc.retail.fixture.down")
                    Button("→"){press(.right,.right)}.accessibilityIdentifier("nyc.retail.fixture.right")
                }.buttonStyle(.bordered).font(.caption2)
            }
            if wallet,let profile=play.snapshot?.profile,let catalog=retail.catalog{
                V15RetailJournalPanel(account:profile.retail ?? .fresh(catalog:catalog),balance:profile.balance,
                    catalog:catalog,chinese:false,controller:pad,pulse:pulse,close:{wallet=false})
            }else if retail.active != nil{
                V15RetailPanel(model:retail,chinese:false,controller:pad,close:{retail.close()})
            }else{
                Spacer()
                Text("Qualified store sample fixture").font(.caption)
                Spacer()
            }
        }
        .onAppear{
            if let id=Self.fixtureID{
                play.configureRetailSimulatorFixture(landmarks:landmarks,id:id)
                retail.connect(play)
            }
        }
        .onChange(of:play.snapshot){_ in retail.sync()}
    }
}
#endif
