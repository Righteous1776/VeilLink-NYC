# iOS Runtime V2 — exclusive GPU maintenance and residency

This change follows the V1 hardware contract. V1 CI was queued when development began; no successful visual boot claim is made. Prior confirmed evidence was failure at capture face 2 fence allocation (run 47344078388).

- Verified from the actual r187 bundle: PMREMGenerator.dispose() frees _sourceTarget, cubemap/equirect/blur/GGX/integration materials and box geometry, but not the returned PMREM render target. Dispose scratch after the cooperative bake, preserve final target and stable fog texture identity; lazily create a generator on the next preset.
- Use an exclusive latest-intent GPUWorkGate for all mobile cooperative day/night transitions. Drain previous frame, pause animation and viewport resizing during the bake, serialize requests, resume rendering after completion; terminal GPU failure closes gate. Document hidden pauses new jobs and normal mobile frames; already running GPU work is not forcibly suspended. Keep original desktop preset path and existing geometry/lighting effects.
- Native memory warning relayed to web diagnostics; this is observability, not an unsupported claim of GPU memory measurement or automatic eviction.
- Tests actually execute the gate and extracted disposal method against deterministic fakes, checking coalescing, single concurrency, pause/resume, terminal failure, and output ownership. Simulator/real A15 proof still required.
- World-chunk streaming, persistent baked HDR/PMREM assets, and Metal renderer are not implemented here. Existing source-integrity allowlist remains explicit. No IPA publication.
