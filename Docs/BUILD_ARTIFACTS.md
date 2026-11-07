# Engineering build artifacts — iOS 15

The **production target remains an independent iOS/iPadOS IPA game**; the current native app uses SwiftUI for controls and a **locally embedded** WKWebView/Three.js for 3D city rendering. It is not a remotely loaded website.

## Verified build stages
1. `npm ci && npm run build:offline && npm run pin:offline`: bundles the complete world at `Assets/City/index.html`; no CDN needed at game runtime.
2. `npm test && swift test --package-path Packages/VeilLinkCoreAdapter`: scene/controls and Swift GameSync checks.
3. `xcodegen generate --spec project.yml`: produces the native Xcode project for deployment target iOS 15.0.
4. `xcodebuild ... -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build`: compiles an unsigned **simulator** `.app`.
5. `node Scripts/verify-ios-app-bundle.mjs Build/iOSDerivedData/Build/Products/Debug-iphonesimulator/VeilLinkNYC.app`: compares actual bundled `City/index.html` and all five `Boroughs/*.json` resources byte-for-byte and SHA-256 against the checked-in assets. The CI asserts the Info.plist MinimumOSVersion is 15.x.
6. GitHub Actions uploads an unsigned **simulator** `.app` artifact for engineering inspection. It is **not installable on a normal iPhone**.

## Required to generate a truly installable iPhone IPA
An Apple development/distribution signing identity, provisioning profile and intended distribution route (registered device, TestFlight, or App Store). Do not commit P12/private keys/cert secrets. The owner must authorize signing setup and device tests. Mac simulator passing alone does **not** validate runtime WebGL2 performance or touch handling on an iOS 15 phone.

## Real-device acceptance
- Cold-launch from airplane mode, five local borough assets available
- WebGL2 first frame on iOS 15 and no JavaScript runtime errors; record device/iOS build, graphics backend, FPS, peak memory
- Right brake overrides throttle, state resets on app background and map display, left steering remains independently responsive
- Fullscreen touch-orbit and pinch zoom avoid conflict with SwiftUI controls
- Signed IPA installed through an authorized Apple provisioning flow
