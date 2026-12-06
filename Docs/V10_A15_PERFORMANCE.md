# V10 phase 7 — A15 performance architecture

Native Metal path. Normal-quality resolution, geometry, textures, 2048 shadow size and shader settings are unchanged. Existing thermal/memory emergency policies remain; they are not a new fidelity tier. Cadence starts at 30 FPS, promotes to 60 after 120 consecutive qualified CPU/GPU samples <=12 ms and drops to 30 after 12 consecutive samples >17 ms or immediately on pressure/serious thermal state. Diagnostic facade/GPU fixtures remain at 30. These are target requests and provisional thresholds, not measured A15 FPS.

Automatic near-cache profile starts with 136 MiB decoded budget across five stores, grows to 208 MiB after 5 seconds of >=768 MiB reported process headroom on >=5 GiB hardware, contracts below 384 MiB or on pressure. Explicit standard disables growth. Expanded is a ceiling, never a bypass. 56 MiB coarse terrain/borough store budgets and other allocations are separate. Headroom is os_proc_available_memory; not total device RAM or a jetsam guarantee. Emergency pressure at <128 MiB headroom uses existing warning policy. Expanded visual ring respects radius up to 12 cells, not asset downsampling. Four to six bounded asynchronous admissions per near store; worker still owns its file handle. Identical demand/reply-free reconciliations reuse snapshots; duplicate cell requests are deduplicated.

The two existing HDR frame leases own reusable shadow and borough indirect-culling scratch allocations. Only the render owner modifies slot allocations; completed handlers read indirect counts before releasing the HDR slot. Unsubmitted work releases the slot via defer. Diagnostic shadow fixture uses a standalone target. Actual Metal currentAllocatedSize, headroom, target cadence and backpressure counters enter the black box. Lamp spatial indexing preserves exact 115 m selection and tie order. CPU tree/borough frusta now match the first-person shader eye.

CI policy harness tests thresholds and hysteresis. Real A15 benchmark, simulator full-city interaction, thermals over long sessions and IPA are separate gates. No default entrypoint or version change.

## V13 successor program
Owner-authorized [Batch 10 performance and resource governance](V13_PERF10.md) extends this baseline; the V10 thresholds above are historical/current starting policy, not new V13 device measurements.
