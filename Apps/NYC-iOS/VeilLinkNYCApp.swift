import SwiftUI

@main
struct VeilLinkNYCApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--nyc-v7-webgl2-integration") {
                NYCV7DebugScreen()
            } else {
                NYCGameScreen()
            }
            #else
            NYCGameScreen()
            #endif
        }
    }
}
