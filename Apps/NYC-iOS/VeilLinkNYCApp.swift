import SwiftUI

@main
struct VeilLinkNYCApp: App {
    var body: some Scene {
        WindowGroup {
            #if NYC_V8_RC
            #if targetEnvironment(simulator)
            if V15WalkerGPURegression.enabled{
                V15WalkerGPUTestScreen()
            }else if V15RetailUITestScreen.fixtureID != nil{
                V15RetailUITestScreen()
            }else if V15PlayUITestScreen.fixtureID != nil{
                V15PlayUITestScreen()
            }else{nativeRC}
            #else
            nativeRC
            #endif
            #elseif NYC_V7_PREVIEW
            if #available(iOS 26.0, *) {
                NYCV7DebugScreen()
            } else {
                NYCGameScreen()
            }
            #elseif DEBUG
            if ProcessInfo.processInfo.arguments.contains("--nyc-v8-native-preview") {
                NYCV8PreviewScreen()
            } else if ProcessInfo.processInfo.arguments.contains("--nyc-v7-webgl2-integration") {
                NYCV7DebugScreen()
            } else {
                NYCGameScreen()
            }
            #else
            NYCGameScreen()
            #endif
        }
    }
    #if NYC_V8_RC
    @ViewBuilder private var nativeRC:some View{
            if V15PickupPixelRegression.enabled{
                V15PickupPixelTestScreen()
            }else if V15ParkingPixelRegression.enabled{
                V15ParkingPixelTestScreen()
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-lab"){
                V15ExpandedMetalScreen()
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-frozen-urban"){
                V15CompleteUrbanScreen(useCompact:true,useFrozen:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-compact-urban"){
                V15CompleteUrbanScreen(useCompact:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-complete-urban"){
                V15CompleteUrbanScreen()
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-road-stream"){
                V15RoadStreamScreen()
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-road-lod"){
                V15IndexedRoadScreen(lodEnabled:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-indexed-road"){
                V15IndexedRoadScreen()
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-green-urban"){
                V15GroundPilotScreen(urban:true,street:true,expanded:true,paint:true,roof:true,trees:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-detailed-urban"){
                V15GroundPilotScreen(urban:true,street:true,expanded:true,paint:true,roof:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-painted-urban"){
                V15GroundPilotScreen(urban:true,street:true,expanded:true,paint:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-urban"){
                V15GroundPilotScreen(urban:true,street:true,expanded:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-slope-street-pilot"){
                V15GroundPilotScreen(urban:true,street:true,slope:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-slope-pilot"){
                V15GroundPilotScreen(urban:true,slope:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-street-pilot"){
                V15GroundPilotScreen(urban:true,street:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-urban-pilot"){
                V15GroundPilotScreen(urban:true)
            }else if ProcessInfo.processInfo.arguments.contains("--nyc-v15-ground-pilot"){
                V15GroundPilotScreen()
            }else{
                NYCV8PreviewScreen()
            }
    }
    #endif

}
