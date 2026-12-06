# V14 Batch 02 — Render and weather
Implementation scope: the original render/weather batch after merging batches 1–4. No world compiler inputs or save schema changes.

- Time: overnight hold, dawn bridge, original four fixed presets exact; 112-byte environment ABI unchanged, previously unused sunColor.w carries baseline wetness.
- Environment authority: advance weather before movement, use one sampled tick for tyres and scene. Preserve regional retained water; source preset wetness remains a stylistic floor shared with Metal.
- Roads: full-resolution family-12 asphalt now uses the same procedural road BRDF and SSR weight as the coarse road layer. Sidewalks use the same wetness floor. Preserve real plazas and material classification.
- Lighting/shadows: near-ground wall bounce, resolution-aware slope bias, 9-tap tent PCF (no new shadow allocation or samples). No forced resolution/quality reduction.
- Atmosphere: both directions of cloud slab intersection; bounded precipitation ceiling and periodic wind; avoid double attenuation of light rain; cockpit shelter.
- UI: selected weather plus last GPU-completed weather phase; XCUITest switches rain/fog/clear and waits for actual completed frames.
- CPU harness: exact preset/day boundaries, dawn, source floor and weather continuation; GPU fixture checks precipitation height/depth and retains existing shadow/HDR checks.
- Acceptance: source/CPU/GPU/UI/IPA same-commit CI and A15 device screenshots/performance remain mandatory. Visual improvement is not certified by source inspection. No third-generation index compression reintroduced; reuse verified world fingerprint.

## Weather presentation regression
Run 47672490686 passed native build, IPA, visual smoke and seven existing UI tests; the new weather UI test failed because neither Rain button identifier nor label appeared after tapping the system Menu. Replace that menu with a stable in-game two-column environment panel; isolate movement input while the world continues rendering, close explicitly or on selection/background, retain GPU-completed phase proof. Verify cancel plus rain/fog/overcast/clear; do not bypass the UI gate.
