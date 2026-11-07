# Actual engineering state — five-borough offline asset pinning

- Original NYC: 69 exact verified scene files; source SHA registry intact.
- WebGPU/TSL single HTML: **Assets/City/index.html** now committed; output is 5,444,382 bytes and represents the original full scene with no mobile-only detail removal. Build-time dependency download only.
- Five polygon reference packs: **Assets/NYC/Boroughs/{manhattan,brooklyn,queens,bronx,staten-island}.json**, plus manifest/hashes. These polygon packs are auxiliary GIS data, not new high-poly buildings; original building systems remain embedded in HTML.
- Runtime rendering assets are included in app folder **City/index.html** through XcodeGen `project.yml`; app's WKWebView loads it locally.
- Complete pinned offline asset workflow: https://github.com/Righteous1776/VeilLink-NYC/actions/runs/42393380419 — SUCCESS.
- Original 113 tests and new borough/asset checks run in this workflow.
- iOS simulator compilation of pinned-resource project: PR #4 CI pending until recorded success.
- Native VeilLink BLE/LAN/crypto transport remains **not connected**, signed IPA **not generated**, and real iPhone/iPad WebGPU **not verified**.
- Independent TenGate migration proposal remains Draft PR #3, not an active constitution. Original VeilLink project remains read-only.
