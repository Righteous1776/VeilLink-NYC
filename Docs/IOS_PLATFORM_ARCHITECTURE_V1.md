# iOS platform architecture V1 — 2026-12-04

Scope: iPhone 13 family (A15) and later are primary targets; iOS 26 WebGPU is probed at runtime, not assumed. Existing desktop scene geometry, original HUD, material graph, PMREM resolution/samples, offline assets remain shared. No physical-device GPU performance certification yet. iOS15 fallback remains.

Evidence: run 47344078388 failed normal scene-ready. Real simulator journal: capture face 0 and 1 finished; third face (face index 2) rendered then fence allocation failed at elapsed 18.487 s; context lost followed. Simulator has no WebGPU adapter and is not a physical A15 test. Root cause below WebKit not proven.

Implemented boundaries:
- Native NYCPlatformProfile: model, simulator vs physical, Metal availability/family, RAM, display; inject versioned frozen capability contract into WKWebView and persist it in black box. Metal capabilities do not equal WebKit GPU budget. No device-name-only quality profile.
- Platform scheduler: choose one GPU submission at a time; WebGL PMREM partitions full-resolution faces/mips into 64/128-pixel scissor tiles, with unchanged camera and viewport. All texels covered exactly once; source cube mip generation happens only at final face/tile. WebGPU uses face-level queue completion. GPU error/timeout is terminal for that attempt; never declare success on missing fence.
- Native progress watchdog: 75s idle and 300s total on iOS26, real completed GPU units reset idle clock; diagnostics record timeout reason. CI allows full bounded startup and requires scene-ready.
- Tests exercise actual extracted patched method with fake render target: mip coverage, non-overlap, final mip generation, and state restoration even on error. This is a unit-level scheduling proof, not a pixel-level equivalence proof.

Next architectural phases (not implemented): pre-baked environment assets generated from original pipeline with reproducible quality comparisons; segmented world resource residency/eviction; stable thermal/foreground/background frame pacing; Metal renderer evaluation as long-term alternative, separate from this patch. No IPA or main merge until device validation. Known risk: WebGL driver may still fail even on smaller tiles; simulator GPU limitations and true hardware results must be distinguished.
