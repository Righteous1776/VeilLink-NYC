# Next engineering tasks

1. Verify exact-source importer succeeds in Actions (69/69 sha-matched files) and confirm the offline HTML artifact actually builds, including WebGPU modules and all 113 original tests.
2. Port the user's later offline/mobile additions from `纽约城市_VeilLink_离线构建工程.zip` as an isolated patch set, with mobile landscape play tests and no visual quality reduction.
3. Run XcodeGen + Xcode simulator compilation, fix real errors, then investigate iPhone 13 / iPad Air 4 WKWebView renderer and performance.
4. Read the VeilLink source architecture and governance in read-only mode. Draft `VeilLinkCoreAdapter` public API. Do not claim any encrypted transport until tested on two actual devices.
5. Set up provisioning/signing securely only after Owner authorizes the developer team and test devices.
