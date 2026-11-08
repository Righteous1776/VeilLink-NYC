# NYC-OFFLINE-001 — Zero-network iOS game enforcement (inert Inbox proposal)

- task_id: NYC-OFFLINE-001
- agent_id: offline-runtime-auditor
- status: DROPPED_FOR_REVIEW / LEARNING_BLOCKED
- baseline main: `09e33f4196b58a999873f237249b6a076d075f59`
- branch: `agent-drop/offline-runtime/NYC-OFFLINE-001`
- scope: native WKWebView remote-request blocker, offline CSP and tests
- user goal: never download game assets during play; assets must ship in IPA
- user carry-over instruction: **INBOX ONLY, NO IPA PACKAGING**
- affected implementation paths (in PATCH.diff only): `Apps/NYC-iOS/NYCWebView.swift`, `Scripts/build-offline.mjs`, new `Apps/NYC-iOS/OfflineCityPolicy.swift`, new `Tests/offline-network-policy.test.mjs`
- overlaps: PR #10 `NYC-BOOT-001` edits `NYCWebView.swift` and `Scripts/build-offline.mjs`; Governor must resolve ordered integration and rebase. No shared path has been modified in this PR.
- no active source edits, no workflow dispatch, no IPA, no binary downloads, no merge to main

## Exact IPA inventory — read-only audit

Examined local artifact `VeilLinkNYC-unsigned-ios15-arm64.ipa` previously produced by run 42402648512:
- compressed IPA size: **1,416,861 bytes**
- total ZIP uncompressed size: **6,157,683 bytes**
- ZIP entries: **15** (including directory entries)
- `Payload/VeilLinkNYC.app/City/index.html`: **5,457,644 bytes** uncompressed / **1,249,544 bytes** compressed
- ARM64 executable: **364,016 bytes** uncompressed
- five region JSON payloads: **331,434 bytes** uncompressed combined
- no embedded GLB/GLTF, image texture pack or other high-poly asset files; the world is generated procedurally from embedded JS/geodata.
- original `Engine/Scene/index.html` still contains external jsDelivr/Google Fonts references, but build-time bundling strips those from actual `City/index.html`.
- shipped HTML's only observed external markup navigation was a GitHub anchor, not an automatic script/image/font load; existing navigation delegate blocks HTTP(S) page transitions.
- static search cannot rule out every dynamically composed URL or WebKit behavior, and offline playback has NOT been verified on an iOS 15 device.

No resource materialization/claim of new street-level models is included in this proposal.
