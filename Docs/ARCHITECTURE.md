# Architecture — 0.1.0 bootstrap

- **Engine/Scene**: immutable user-supplied original city files (source-manifest.tsv), licensed MIT; geographic data may additionally be subject to ODbL/NYC attribution.
- **Scripts/build-offline.mjs**: builds complete scene dependency graph (Three.js r187, WebGPU/TSL) into `Build/City/index.html`; no runtime CDN imports. Never changes geometry or textures.
- **Apps/NYC-iOS**: independent SwiftUI application embedding a local-file WKWebView, landscape orientation and isolated JavaScript message handler.
- **Runtime/bridge.js**: an intentionally passive protocol boundary, no actual Bluetooth/LAN link and no encryption keys in browser.
- **Packages/VeilLinkCoreAdapter** (future): independently tested Swift Package for game transport and security; inspect original VeilLink protocols before porting.
- **Data flow**: native owns peer identity, authenticated encrypted transport and message acceptance; renderer owns visuals and game actions. Players store same city files locally. No 3D world streaming over BLE.
