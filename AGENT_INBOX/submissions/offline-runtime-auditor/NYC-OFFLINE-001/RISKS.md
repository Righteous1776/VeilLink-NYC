# Risks and integration conflicts

1. **Root cause unknown:** white/black scene may be unsupported iOS15 WebGL2 features or GPU memory, not missing online assets. Larger IPA does not fix shaders.
2. **Native resource blocker:** `WKContentRuleList` compilation is asynchronous and may fail on older WebKit or unsupported rule syntax. Must fail closed and show an offline error. No untested claims of effectiveness.
3. **CSP compatibility:** `connect-src 'none'` intentionally disallows all WebView fetch/XHR/WebSocket. WebGL shader generation and local Canvas2D must be checked on an actual device before activation. Don't remove shader or fidelity features to make CSP pass.
4. **Potential overlap:** PR #10 edits same `NYCWebView.swift` and bundler. Main-head changes require a fresh three-way review, no blind cherry-pick.
5. **Not all borough detail equal:** five JSON packs are shoreline/reference polygons, not five complete photogrammetry city meshes. Obtaining real additional texture/model files requires provenance, license, distribution-size and iOS15 memory assessment.
6. **Offline asset audit limitations:** static HTTP strings inside Three.js include documentation links; automatically treating every `https://` text literal as an actual download gives false positives. Scan resource tags and actual network events separately.
7. **External source preview:** user might open the original `Engine/Scene/index.html`, which does reference CDNs; must clearly distinguish it from bundled `Assets/City/index.html` in documentation.
8. **No builds or installs:** Owner requested Inbox-first/no packaging. No PR automation, no AppStore signing, no exposure of `.p12`, and no direct VeilLink communication repo modifications.
9. **Learning gate:** TenGate A/B/C not installed or ratified in NYC main; cannot assert mandatory ACK or STUDY_GATE_PASS. Only an inert six-file proposal may be staged.
10. **Security:** Content blocker/CSP is defense-in-depth, not a replacement for network firewall verification or review of native third-party SDK behavior.
