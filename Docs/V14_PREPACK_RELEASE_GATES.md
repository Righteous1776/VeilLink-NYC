# V14 pre-pack release gates

Owner direction, 2026-12-07: before producing the V14 IPA, append three independent engineering batches for storage compression, runtime memory optimization, and maintenance. This is a planning/evidence contract, not completed implementation or release certification.

Baseline: 458e2b011e534489f59de59e85ae04e2cf64835f. Native Development Checks 47749166231 passed. Apple SDK 47748661435 is for prior 8f8576f; source compilation passed, simulator evidence still pending at baseline capture. Do not transfer earlier evidence to a newer revision. No IPA dispatch in this change.

## Entry gate: finish functional integration
- Complete remaining selected street assets and actor/animation integration; audit staged assets against actual runtime use.
- Validate five authored interior layouts, model placements, transitions, collisions and original material roles with actual GPU receipts and screenshots.
- Revisit V13 road/signal/landmark defects on same-commit native runtime; do not claim authentic MTA geography for fictional stations.
- Keep source-pinned world reuse; rebuild only when generation inputs change.

## PREPACK-A — storage / lossless packaging
- Capture measured logical world bytes, each resource root, duplicate hashes, compressed distribution estimate and installed bytes; compare like-for-like.
- Keep archival original inputs and provenance in repository/build staging; ship only required runtime assets. Remove redundant source KTX2 copies only after verifying all native texture references, digests, fallback and offline reinstall.
- Deduplicate byte-identical textures/meshes, share indexed geometry, evaluate reversible block compression with random access. Never relabel ETC2 transcode or mesh quantization as mathematically lossless.
- Keep full-resolution intended assets and LOD variants unless proven unused; no visual or geographic scope reduction. Existing 256 KiB block ABI, corruption checks, resume performance, raw mapped index stability are mandatory regression constraints.
- Prior storage generation 3 had runtime regression; do not revive it solely for size reduction. Report measured before/after bytes and percentage, decompression costs and equal-content verification. Target proposal: >=20% reduction of eligible duplicated/runtime data where achievable without regression; measured total IPA savings unknown until actual single final build.
- Gate: independently verified inventory, byte-exact retained decoded assets, offline install, corruption rejection, cold start/resume and same-commit visual regression; no unexplained missing content.

## PREPACK-B — runtime memory
- Measure process physical footprint, CPU/GPU resident resources, transient allocation peaks and memory pressure on A15/iPhone 13 Pro; use same route, settings and workloads before/after. Simulator is not physical A15 certification.
- Trace all 9 installed third-party resource roots, outdoor/interior/vehicle transitions, texture and mesh loads, mapped pages, allocator reservations, HDR/depth and command-buffer lifetimes. Distinguish storage from memory and logical GPU bytes from measured resident bytes.
- Share identical material textures across room modules, retain one active room, evict obsolete resources after in-flight receipts retire, budget async decode/upload staging, add stable LOD selection, throttle/predict city streaming, preserve valid fallback and pressure recovery.
- Proposed measurement goals: reduce comparable peak footprint by >=15% where feasible; no FPS/frame-time/visual regression, no monotonic growth in repeated transitions. Report P50/P95/P99 frame times and peak memory rather than unsupported FPS promises.
- Gate: no ledger admission mismatch, no missing assets, no memory-related crashes, repeated entry/exit and background/resume regression; physical A15 evidence required for release acceptance.

## PREPACK-C — maintenance / reliability
- Audit concurrency, stale tasks, resource ownership, checkpoint/save migration, error recovery, startup/retirement, asset/license manifests and build reproducibility.
- Consolidate duplicated code and obsolete paths only after call-site/behavior audit; remove temporary diagnostics only if evidence and black-box usability retained; document intentional fallback.
- Audit all open P0/P1 issues and regressions; no unresolved blocking defect. Keep source tests and targeted integration evidence; record dependencies, known nonblocking limitations and exact commits.
- Validate same-commit Swift/C++/Metal, offline pack, physics, runtime, UI, checkpoint, simulator and physical A15 tests. Retain one reproducible release candidate and rollback baseline.

## Final packaging order
Functional closeout -> PREPACK-A -> PREPACK-B -> PREPACK-C -> same-commit final acceptance -> one V14 IPA build and installed-package verification. No automatic IPA dispatch in any prepack batch. The final build itself is required to measure actual archive size and confirm its inventory. If a gate fails, repair and rerun only relevant checks before release. No waiver of existing release gates. Owner decides whether to freeze after evidence is reported.

## PREPACK-B physical-device comparison contract
Export stopped device QA JSON before and after on iPhone 13 Pro (iPhone14,2), same OS, route, settings, power mode, and at least 120 continuous seconds per run. Retain exact commit IDs. Run:
`python3 Tools/CI/compare-v14-device-traces.py baseline.json candidate.json protocol.json comparison.json`
Protocol JSON: {"baseline":{"route":"declared-route-id","settings":"declared-settings-id"},"candidate":{"route":"declared-route-id","settings":"declared-settings-id"}}.
The comparison reports sampled physical footprint, Metal bytes, reservations, retired bytes, CPU/GPU/presented frame P50/P95/P99, FPS, pressure and thermal behavior. A passing comparison is not full release certification. Identical route identifiers are tester declarations. Missing physical data, insufficient samples, mismatched quality/cadence or route metrics cannot pass. Preserve source visual, lifecycle and final package tests.

## V14 motion admission boundary
Three straight CMU locomotion sources were converted into 64-sample cyclic upper-body curves per speed band from 5 complete gait cycles. Derived output SHA256 9d6d9f69c59f67233059d6c341b8b1e37fec0e709b354682424a08bd58471b57; source terms retained. The 15-bone native planted solver retains the world root, pelvis, legs, contacts, simulation and collision. Source curves influence only upper-arm pitch and elbow flexion (up to 55% walking blend), with procedural fallback and no direct root-motion replay. Player and nearby native NPCs share the immutable curves. The 13 stylized Kenney meshes and other clips remain staged, not visually admitted. Require actual Swift interpolation, corruption rejection, Apple native planted-foot parity and physical device visual/animation review. Do not mark the full staged inventory runtime integrated.

## Simulator compressed upload regression (2026-12-07)
Apple run 47758978944 at 5d8d7ad failed the first interior entry. The xcresult archive 16035060054 contains incident 6703220F-8C33-4FF4-961D-5F7F21467B08: EXC_BAD_ACCESS on asset worker, `_platform_memmove -> MTLSimTexture.replaceRegion -> V14GPUTexture.makeTexture` at line 141 during interior allocation. The crash is a real memory read fault, not just an accessibility timeout. The simulator now uses full mip, explicit 256-byte aligned staging rows and a completed Metal blit; device build retains the 256 KiB stripe upload. Same logical blocks, no resolution change. This repair must pass five-room GPU receipt and visual checks; physical A15 striped upload remains unverified. Simulator staging memory is separately bounded and is not the physical-device stripe-buffer claim.

## All seven CMU source motion files
Run 47763731206 verified four remaining authored turn curves, each 64 samples. Pinned derived SHA256 48936e334355faf5e34f4ad78b5e40a25d33feae50fc9a3b07756541e0c2d27d. Native selection uses signed accepted yaw and walking/standing hysteresis; progress follows accepted yaw and the measured monotone source heading envelope, not root translation. Non-looping playback fades to the native walk/idle pose and preserves procedural pelvis, world root, leg IK and contact events. Only source-derived arm flexion/elbow components are applied, not full 31-joint retargeting. All seven source files have a derived representation; actual Apple planted-rig parity and visual use remain independent gates. No IPA dispatch.

## Repeated transition memory evidence
Device trace schema 1 has an optional additive `sceneDomain` field recording the published indoor/outdoor state. No private location is exported by this field. Set `"requireTransitionEvidence":true` in the comparison protocol for the transition workload. Three complete indoor/outdoor cycles are required: at least five seconds inside and fifteen seconds outside per return; compare the final five-second outdoor plateaus after retirement. The proposed bounds are +5% or 16 MiB (footprint) and +5% or 8 MiB (Metal), whichever is greater, with retired/reserved bytes at most 8 MiB during settled plateaus. Strict sample time, epoch, continuity, frame counters and measured pressure must pass. Domain observation is not rendered image proof; no physical-device trace has been provided yet.

## Packaging authorization and same-run gate
The manual native workflow defaults to validation only. No IPA job starts unless its same-run world, visual, all ten required UI cases and C++/Swift evidence pass the prepack gate, package_ipa is true and approved_commit matches the exact workflow SHA. The automated gate is not physical-device certification and cannot activate the candidate or claim release approval. An unsigned test candidate still requires explicit Owner authorization; final device performance and visual acceptance remain open.

## Final no-IPA acceptance evidence
Run 47764098107 (source 5e96f9a062adc71889c490c813c2d06154b6b9a1) passed the full compressed-world Apple bridge, all seven CMU source curves with preserved root/feet, 93 packed GPU hashes, full Swift/Metal build, 22 candidate completed frames, and the five-room GPU-receipt UI test. Artifact 16035984040 contains all five room attachments. Visual inspection of the original app screenshot attachments shows rotation/clipping and black regions; it does not establish image quality. The current no-IPA Apple workflow now exercises all ten UI cases, actual full-screen and app screenshot attachments, facade/Liberty A/B, targeted road audit, latest resource lifecycle and evidence tests, and same-commit prepack verification. No device binary or IPA is generated by this workflow. A15 physical memory/FPS and visual validation remain independent gates; do not claim 100% release certification solely from simulator completion.
