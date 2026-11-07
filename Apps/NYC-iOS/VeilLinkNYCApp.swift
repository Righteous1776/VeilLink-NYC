import SwiftUI

@main
struct VeilLinkNYCApp: App {
    var body: some Scene {
        WindowGroup {
            NYCWebView()
                .ignoresSafeArea()
                .persistentSystemOverlays(.hidden)
        }
    }
}
