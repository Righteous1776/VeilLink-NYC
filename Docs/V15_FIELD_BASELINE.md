# V15 first engineering increment — 2026-12-08

V14 device commit: f7fb5984248eb0ace1e04d99e412520984a21861. Owner device: iPhone14,2 / iOS 26.0.1. Three exports, two unique current session IDs. Requested 60, adaptive 30, render scale 100, shadow 2048. Long-session repeated traffic snapshot rejection; traffic tick 7565 stalls while world tick advances. 

## Changes in this candidate
- Native traffic: connector admission and crossing renewal share conservative hull conflict rule. Regression reproduces previously mismatched hull/centerline case and checks tick continuity and clearance after release.
- Actor owner: distinguish obstacle validation and active crossing conflict; clear transient error after successful simulation step. No bypass of conflict checks, no actor reset.
- Metal: cache decoded chunk AABBs and conservatively skip shadow mesh chunks wholly outside the existing light clip volume. Same shadow resolution, projection, material and receiver; no change to main color pass. Missing/invalid bounds fall back to original submission.
- Frame governor: submission backpressure interrupts promotion window; repeated consecutive skips demote 60 Hz. Existing thermal/memory gates and explicit quality settings unchanged. Regression added to A15 harness.

## Evidence and gates
These are source changes; C++ and Swift regression harnesses must execute, Apple SDK and GPU visual parity must be checked. Original field freeze may also have other causes (including invalid obstacles or persisted conflicts); do not claim device root-cause closure. Verify legacy and candidate paths, resume, parking, crossings, rainy streets, indoor transitions, and frame pacing with fresh Blackbox. No IPA authorized; no change to assets, default version or quality.

V15 50% target comprises full simulation reliability + Metal optimization + partial scheduling. This increment is not a 50% completion receipt. Remaining: live reproduction and recovery, per-pass GPU profiling, broader batching/culling/overdraw, power and queue analysis, device acceptance.

## Second engineering increment
- Exterior color: cache the three mesh pipeline state kinds within the consecutive static/scenery/street loops, bind unchanged camera constants once, preserve exact draw order, material IDs and original triangles. No visibility/quality gate changed.
- Label directional shadow, exterior color and HDR composite encoders for GPU capture. Capture CPU encoding timings separately from actual command-buffer GPU execution and report shadow considered/culled/drawn mesh counts and color pipeline switches once per second in Blackbox v15RenderPass. This is not per-pass GPU timing; Apple GPU counter captures remain open.
- Existing native CI was automatically queued by first source push; no manual IPA workflow dispatch. New source evidence must pass CI before acceptance.


## Third engineering increment
- Existing 176 m pedestrian retirement executes before active-crossing lease renewal, not only inside the gated actor step; nearby entities and all active nearby reservations remain protected. Adds deterministic Swift regression for near preservation, far retirement, zero stale renewal requests, idempotence. Rejected ticks stop advancing presentation elapsed and cannot publish new actor checkpoints. Separate rejection streak/recovery/retirement Blackbox counters. Near inconsistent saved leases still fail closed; no forced actor reset or unsafe bypass.
- Conservative camera-frustum sphere from actual mesh AABBs for scenery and street opaque color queues only; 1 m padding, finite fail-open, unchanged static ground/physics proof and independent shadow casters. A/B override --nyc-v15-no-mesh-frustum. Logs culled chunks and triangles. No claimed occlusion culling or GPU timing benefit until device evidence.


## Fourth engineering increment
- Saturating submission debt detects recurring alternating GPU submission misses at 60 Hz; isolated misses decay on successful measured completions. Preserves 30 Hz floor, thermal/memory guardrails and existing promotion hysteresis. Adds intermittent-backpressure regression.
- Run Foundation-only pedestrian and crossing regressions on Ubuntu Native Development Checks, not only optional macOS gates. Skip pre-lease retirement sweep when no active crossing exists; ordinary tick retirement remains unchanged.


## Field feedback amendment (2026-12-08)
The owner directed insertion of the new IPS/Jetsam and Blackbox findings into the existing V15 five batches. [V15_BATCH_PLAN.md](V15_BATCH_PLAN.md) now governs sequencing, defect traceability and acceptance. Prior engineering work remains intact; the expanded scope is not a new release or completion receipt. No IPA authorization.
