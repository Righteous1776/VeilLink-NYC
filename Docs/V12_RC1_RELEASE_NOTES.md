# V12-RC1 / 0.12.0 — candidate delivery notes
Status: source integration complete, automated test delivery conditional, physical and official release blocked.
Pinned production SHA: 92604a8cf803b10ca86fad963577cebcf284305a. Native Core run: https://github.com/Righteous1776/VeilLink-NYC/actions/runs/47516314196. Do not substitute older V11 metadata or RC1 from a different SHA.
## Changes since V11
- Native living world: traffic route/signals, pedestrian population, dynamic interaction and parked sedan, shared day/weather, offline spatial audio.
- Explicit V12 candidate runtime: independent simulation, immutable snapshots, lifecycle ACK and proof, scoped GPU/IO leases, V3 dual-slot continuation, bounded recovery and diagnostic archive. Legacy remains default and rollback available on cold launch.
- iPhone/iPad: six mobility modes, original offline world assets, existing HDR/material/landmark quality. No new asset reductions or guaranteed 60 FPS.
- Device QA recording: actual completed frame pacing, CPU/GPU distributions, process footprint/headroom, Metal allocation, thermal, movement and route observations. No raw head pose or microphone collection.
## Install/test
Use verified unsigned ARM64 artifact only after matching production CI succeeds. Check delivery.json and SHA256SUMS; authorized signing is required, spatial entitlement must be separately supported by provisioning. In Settings select Use V12 candidate on next launch, fully close and reopen app. For rollback use legacy on next launch. Export black box before process exit or restart. See DEVICE-QA.md. Older V3 build-bound saves may not restore; protected rather than overwritten, no full cross-version migration.
## Outstanding
Five simulator tests and full package/visual gates must pass on pinned SHA; 103 full architecture rows remain separately reviewed, signed A15 device and AirPods physical tests not executed. No official release until applicable gates and owner authorization. This document is not a claim of physical acceptance or published IPA.
