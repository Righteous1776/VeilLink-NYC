# V15 batch plan — field-evidence amendment, 2026-12-08

Owner decision: insert all findings from the V14 field feedback into the existing five V15 batches. No separate release, no new IPA authorization. This is the controlling batch plan; historical engineering receipts remain in [V15_FIELD_BASELINE.md](V15_FIELD_BASELINE.md). Keep five nominal 20-point milestones. Rebaseline scope, not claimed progress. In-flight first-half work is not lost; credit only verified work against its amended acceptance criteria.

## Evidence and support boundaries

- V14 RC1 f7fb5984248eb0ace1e04d99e412520984a21861: four Blackbox exports, three unique current sessions (A15 and A14), three historical sessions. Five of six have retained traffic snapshot rejection; four show sustained fixed traffic ticks. The shared legacy simulation is implicated, but exact field cause is not yet proven. All four exports report candidateRuntime=false.
- Six iPhone 7 / A10 / iOS 15.8.3 application IPS reports: FRONTBOARD 0x8BADF00D scene-create watchdog, repeated synchronous Metal pipeline compilation in V9FurnitureRenderer.init -> NYCV8Renderer.configure -> makeUIView. Two Jetsam system snapshots: MTLCompilerService in the final NYC coalition consumes about 579 MiB resident pages, lifetime high about 613 MiB; neither snapshot identifies NYC as the jetsam victim. Do not equate virtual address space with physical footprint. Match dSYM UUID before precise pipeline-call attribution.
- A15 short-session GPU P95 approximately 60.22 ms; A14 retained ordinary frame-log P95 approximately 57.25 ms (different statistical windows and loads). A14 1878 / (11094+1878) submission backpressure. GPU command-buffer elapsed is not per-pass timing or display FPS.
- A14 only three DeviceTrace samples; QA start explicitly clears samples. Ordinary suspend/resume does not itself clear the entire recording. Cause of that particular short trace unproven. Ordinary diagnostic ring overwrites early records.
- Keep iPhone 13 Pro / A15 as primary fidelity and performance target; A14 as secondary device regression. A10 startup failure is a P0 architecture finding; test A10 separately without promising full A10 gameplay support, changing deployment target, or silently lowering A15 fidelity. Product support policy remains owner decision. No unsupported-device claim can be treated as a passed test.

## Batch 01 — 0–20: startup and city simulation reliability (P0)

- NYC-1501: immediately present native launcher, remove blocking Metal PSO compilation from UI scene creation. Bounded serial/asynchronous compiler admission, cancellation/retirement epoch, readiness barrier, error state and retry. Measure launch UI first paint separately from first qualifying game frame; timestamp all pipeline stages. Do not move UIKit/MTKView mutation onto worker queues.
- NYC-1502: investigate compiler-service peak alongside app footprint; split optional furniture/glass and other complex material pipeline initialization, evaluate compatible binary archives keyed by device/OS/shader descriptor/build, cache miss and corruption fallback; no concurrent compilation storm or hidden quality downgrade. Validate on cold and warm startup.
- NYC-1503: finish crossing lease consistency, local recovery for persisted nearby conflicts, obstacle validation and scoped lifecycle. Preserve existing symmetric admission and pre-lease retirement patches. Recover safely without clearing the city, dropping valid leases or jumping identities.
- NYC-1504: separate actor health, render-proof eligibility and checkpoint ownership. A healthy visual frame must not certify an invalid simulation checkpoint; transient actor failure must not permanently suppress safe visual proof or independent governor evidence. Separate reject causes, stall duration, recovery and restart counters.
- Acceptance: responsive native launch UI before expensive compilation; no main-thread synchronous PSO wait; cold/warm launch and background/foreground interruption tests; A10 reproduce and retest against OS IPS with explicit compatibility status. A15/A14 60-minute actor stress run without sustained global actor freeze, invalid lease admission, duplicate entities or corrupt checkpoint; prove recovery on forced fault and restored conflict. No new watchdog failure on supported launch targets. Existing patches are implementation evidence, not field closure.

## Batch 02 — 20–40: Metal rendering, pipeline specialization and visibility

- NYC-1505: separate vertex/fragment or pass GPU timing where supported, calibrated/fallback instrumentation otherwise; record actual GPU command time, CPU encoding time, geometry counts and presentation independently. Use identical routes, camera, weather and quality for A/B comparisons.
- Finish actual conservative frustum/occlusion work, shadow reuse and culling, static mesh/material batching, state change reduction, overdraw/transparency and local lighting costs. Preserve committed shadow and secondary mesh frustum work with visual parity and static proof checks.
- NYC-1511: inspect Borough candidate/visible zero counts by position and pack coverage; distinguish legitimate empty candidates, failed load, culling and telemetry errors.
- Reduce complex furniture shader compile/runtime costs with material-specific variants only if visual equivalence and fallback are demonstrated; startup ownership belongs to Batch 01.
- Acceptance: A15 render scale 100%, shadow 2048, unchanged asset fidelity. Paired screenshot/scene geometry evidence including dense streets, fog/rain, night, glass and skyline; no missing collisions or landmark geometry. GPU P95 target <=33.3 ms at stable 30 FPS and <=16.7 ms for 60 FPS qualification; measured presentation P95 <=41.7/20.8 ms, average >=29/58 FPS respectively. If unachieved, report measured gap, do not mark accepted. Per-pass evidence required or document unsupported counters and equivalent external capture.

## Batch 03 — 40–60: scheduling, power and Blackbox 2.0

- NYC-1506: bounded GPU in-flight/admission and asynchronous uploads, intermittent backpressure debt and recovery, scheduling fairness, adaptive cadence and near/far work. Retain existing four increments; validate with A14/A15 traces and stale completion tests.
- NYC-1507/1508: persistent append-only segmented diagnostic recording, sequence/recording-segment identity, retained first occurrence and bounded pre/post-trigger anomaly windows, independent critical journal. Explicit new-recording/reset action must not destroy old segments without user choice. Preserve prior sessions through pause/resume, crash and export. Report capacities, gap counts, dropped-by-category, integrity/checksum and export scope. Bounded asynchronous writes, offline, no personal identifiers, storage cap and explicit retention/cleanup. Support incremental and full export; no silent truncation.
- NYC-1501 startup instrumentation persists before first game frame, including stage begin/end, PSO identifiers, time, memory/admission and failure, cross-link to IPS without raw personal identifiers.
- NYC-1509: matched route, brightness, power state, thermal state and recording conditions. Report active vs paused intervals, battery deltas as coarse values, FPS distribution, resource headroom, backpressure and CPU/GPU separately. No fabricated watts or extrapolation from uncontrolled discharge.
- Acceptance: forced crash/restart, start/stop/start, pause/resume, full storage and corrupted segment tests; retained first failure and valid sequence gaps; legacy export compatibility; no synchronous file I/O on draw path; prove stable memory/CPU overhead by A/B trace. A15/A14 long-run cadence and power measurements, no unfinished leases or unbounded queues, 60-minute baseline/120-minute release stress. Preserve no-IPA policy.

## Batch 04 — 60–80: vehicles, animation, interior and spatial continuity

- Existing steering, reverse, suspension, collision recovery, parked entity lifecycle, rider/IK/blending, cockpit/roof, room transitions, preload and persistence remain in scope.
- NYC-1510 (spatial part): scripted repeated indoor/outdoor transitions, all rooms, narrow portals, position/camera/physics continuity, save and resume from both domains. Collect separate scene-domain GPU/CPU/footprint distributions and proof.
- Include local audio and spatial continuity, scene/vehicle transitions, and actual output-route evidence; asset validation is not playback proof.
- Acceptance: no stuck vehicle, permanent parked leak, interior proof mismatch or geometry penetration in scripted scenarios; preserve A15 fidelity, test both legacy and candidate paths. Footprint targets <=1.5 GB at 30 FPS and <=1.3 GB at 60 FPS under documented matched tests, with device-specific headroom limits.

## Batch 05 — 80–100: gameplay, controller and final integrated verification

- Original NPC schedules, city events, shops/houses, exploration, saves and interaction remain. Require city simulation reliability before scaling population or gameplay features.
- NYC-1510 (controller/audio part): GameSir Nova Pro input mapping, dead zones, triggers, disconnect/reconnect, touch/controller transition, haptics and UI; real-device playback and output-route/head-tracking validation where supported.
- NYC-1512: run legacy and candidate separately on A15/A14; do not promote Candidate based on legacy evidence. Verify lifecycle, checkpoint, resource ownership, cancellation, indoor/outdoor and identical visual coverage. Candidate default switch requires explicit evidence and decision.
- All 12 defects disposition, all preceding gates, native + Apple SDK + complete regression on exact head, paired visual and device QA evidence. A10 support disposition explicitly recorded. Reuse previous validated asset artifacts only with matching content hashes. No duplicate full world build for doc-only or source-only work. No IPA build, version freeze, release or App Store submission without owner authorization.

## Traceability and progress rules

| Finding | Primary batch | Dependent gate |
|---|---|---|
| NYC-1501 | 01 | 03 startup diagnostics; 05 launch regression |
| NYC-1502 | 01 | 02 shader variants; 03 memory trace |
| NYC-1503 | 01 | 05 long-run city |
| NYC-1504 | 01 | 03 evidence; 05 saves |
| NYC-1505 | 02 | 03 cadence |
| NYC-1506 | 03 | 05 A14/A15 |
| NYC-1507 | 03 | 05 export |
| NYC-1508 | 03 | 05 session regression |
| NYC-1509 | 03 | 05 matched power |
| NYC-1510 | 04/05 | 05 device acceptance |
| NYC-1511 | 02 | 05 coverage |
| NYC-1512 | 05 | 01/02/03/04 dual-runtime verification |

As of the amendment: four source commits already landed (00b57eb, e3bc829, 82c695e, a6a076f). Latest Native Development Checks run 47949500306 passed. This is not proof of physical device acceptance or the amended 50% milestone. Treat new tasks as inserted, not implemented. Batch 01 P0 work takes precedence over further feature expansion, then resume Batch 02 and the first half of Batch 03. Publish progress as implementation, CI validation and field acceptance separately; never infer percentage from commit count.
