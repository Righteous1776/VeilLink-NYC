# V15 Batch 01 progress accounting — 2026-12-14

This is a newly introduced, equal-weight implementation checklist derived from V15_BATCH_PLAN.md revision 03 and the existing closeout ledger. It is not an official estimate of remaining engineering time, a release percentage, or a change in Owner scope. Each row is worth ten implementation points. Mark an implementation point only when the actual canonical source exists and its scoped checks have passed (or the real asset producer has passed); separately track real resource and integrated runtime evidence. All incomplete rows remain release-blocking where applicable. Batch 05 still owns sustained device acceptance. No IPA.

| ID | Stable implementation milestone | Before this increment | After this increment | Evidence / remaining |
|---|---|---|---|---|
| 01 | Dated survey atlas, datum, verified offline source and boundaries | Implemented | Implemented | Retained regional atlas 47984218732 |
| 02 | Indexed regional terrain geometry, exact inherited cell bytes, independent source/seam checks | Implemented | Implemented | 49301281225: 2259 geometry cells, 19664746 triangles |
| 03 | Regional original road/sidewalk/curb projection and independent source attribute parity | Open | Implemented and producer verified | 49306024521: four sectors, 2063 new cells, 78101170 faces; not installed contact |
| 04 | Regional grouped building/foundation compiler with original component transforms, solid membership and targeted regression | Open | Implemented, targeted fixture checks passed | a92e1026; 49306816803 real asset compilation still pending at ledger snapshot |
| 05 | Original street overlay source assets re-aligned and compiled over the expanded primary district | Implemented | Implemented | 49279301545; runtime combined overlay integration remains open |
| 06 | Four offline terrain map modes, source elevation readout and map core checks | Implemented | Implemented | 2672faa, 7a68779; Native checks 49284149411; full Apple and contact agreement separate |
| 07 | Continuous regional city render/physical contact and classified surface-layer composition, terrain/map parity and traversal | Open | Open | Primary candidate evidence exists; regional composed road, foundation, obstacle, renderer and full seam/grade admission not complete |
| 08 | Expanded authored enterable civilian locations, functional interaction, persistent exploration and tested entry/exit | Open | Open | Existing market entrance and discovery work is partial, 48f814c; more connected spaces and full persistence needed |
| 09 | Authored transport facilities and explicit additional scene interfaces with source-backed access and bounded scene boundaries | Open | Open | Shared handoff and registry only do not complete this |
| 10 | Full-world compatibility, offline integration, source completeness and coherent candidate activation contract | Open | Open | Legacy save migration, remaining unclassified layers/held terrain, cross-batch authority and default activation not qualified |

Implementation milestone coverage reconstructed under this fixed checklist: 4/10 before (40%), 6/10 after (60%), +20 percentage points. Independently verified milestone coverage (source/geometry/asset or scoped core, not end-to-end release): 4/10 before (40%), 5/10 after (50%), +10 points while the real foundation producer/verification remains pending. Reconcile later results against these same rows; never count a submitted or queued task as verified. Row 04 is implementation credit only, not real asset or runtime credit. Keep the complete Owner scope and do not substitute this checklist for device or release evidence.


## Regional rendering increment — 2026-12-14

The fixed implementation checklist is unchanged at 6/10 (60%); no new whole milestone is claimed. Row 04's real producer and independent verifier now passed, run 49306816803, yielding 5385 groups, 13133 original components, 1771 cells, 1889963 candidate foundation triangles, 17173 ground and 19918 air membership records. Independently verified milestone coverage therefore advances from 50% to 60%. Row 07 is still open: the regional road codec, reader and Metal staging are useful intermediate work, not an installed composed city or continuous traversal. Original implementation percentage is not a release percentage. No IPA.


## 2026-12-15 resource reader continuation

Implementation remains 6/10 (60%) and independently verified milestones 6/10 (60%). Regional lossless face packs and portable reader already passed. Real-face workflow 49313508359 failed before execution because the container default sh does not support pipefail; explicit Bash correction 570929ea is merged. The primary surface simulator 49313508333 failed during archive inventory before Xcode or Metal execution. Current retained metadata lists the original world but does not list original street audio artifact 16065880122 in run 47828924921. Exact archive identity remains mandatory; diagnostic preflight records missing/expired/mismatched receipts rather than substituting unverified resources. New visual-only regional foundation reader b8c6d73 and all-real-cell reader regression do not constitute world composition, indoor expansion, collision installation or a new milestone. No IPA.


## 2026-12-15 — finer progress resolution (not a changed release gate)

Owner requested measurable increments inside the remaining large milestones. The six completed ten-point rows and four incomplete rows retain their original weights. For engineering accounting only, split row 07's ten points into ten one-point deliverables; credit each on successful scoped evidence, not merely a commit. This is an explicit refinement of the equal-weight scheme, not a claim of elapsed or remaining time.

| 07 subtask | Evidence at start of this turn | Evidence now |
|---|---|---|
| Terrain native read | PASS portable reader 49301658701 | PASS |
| Road native page read | PASS 49309947705 | PASS |
| Road lossless pack and independent byte replay | PASS 49311826960 | PASS |
| Foundation native visual read | PASS 49426647812 | PASS |
| Actual foundation full-cell native readback | Pending | PASS 49426894186 |
| Foundation native lossless visual indexing | Open | PASS 49427443219 |
| Actual regional Metal frame with terrain, road and building inputs | Open | Open |
| Regional render-layer ownership/composition | Open | Open |
| Unified physical contact and source/map parity | Open | Open |
| Continuous installed regional traversal and return | Open | Open |

Refined verified implementation coverage at turn start: 64/100; current: 66/100. The original whole-milestone completion remains 6/10 (60%). New real foundation evidence: 1771 cells, 1889963 faces (205052 building, 1684911 pad), 90718224 visual bytes, largest single request 603976 bytes. This validates the visual source reader, not active world admission. Native Development Checks 49426894201 succeeded. Indexing keeps exact original corner bytes, chooses 16- or 32-bit index width by unique vertex count, and falls back to raw bytes under budget or when no reduction is possible. No IPA.


## 2026-12-15 — actual regional Metal and foundation indexing evidence

Row 07 actual regional Metal frame subtask passed in run 49428392353. The isolated offscreen diagnostic drew the retained original 8192 terrain, 41462 road and 1926 foundation triangles (51580 total), completed each individual layer and a combined depth-tested frame, and read back pixels. CPU staging reserved 6289368 modeled bytes, retained 1253076 bytes; measured GPU buffers 917504 bytes. Combined terrain pixels were occluded by other layers; the individual terrain pass was nonempty. Diagnostic shaders are not final HDR fidelity, composed layer ownership, installed physics or traversal. Refined progress moves from 66/100 to 67/100. Whole milestone coverage remains 6/10.

Run 49428561287 replayed all 1771 foundation visual cells and 1889963 triangles under both full and 8 MiB worker budgets: 90718224 original bytes, 43558418 compact bytes, all 1771 index16, no raw or index32 fallback, max modeled workspace 2026000 bytes. Every output expanded to the exact original bytes. This confirms the existing indexing point, not a second point. Road real Swift run 49426423436 also passed all four sectors (2063 cells, 78101170 triangles, 5897 pages). These measurements may inform Batch 04 but do not constitute an installed IPA size.

Row 08: commit fcc642d adds an optional, bounded, deduplicated fictional indoor discovery book to the existing atomic schema-1 profile. Completed authored interior GPU samples supply discovery identity, direct market visits do not grant pavilion activities, the map profile shows discovery counts. Regression includes legacy profiles, invalid identities, repeat visits and the capacity bound. Native and Apple checks are separate and must pass before claiming qualified implementation; complete row 08 still requires further authored spaces, functional access and actual entry/exit evidence. No default change or IPA.
