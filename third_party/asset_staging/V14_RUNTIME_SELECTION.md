# V14 curated runtime conversion queue

Source evidence: 05d1da736a9bccc0325368273c78aa195a59d800. No new download, no IPA, no world build or main merge. A/B classifications are source-based; no rendered visual or device admission implied.

| Asset | Tier | Source MB | Gate |
|---|---|---:|---|
| family-sedan | A | 3.63 | LOD0/1 cabin; preserve native OBB and fit seat, sightline, glass. LOD2 exterior only. |
| city-bicycle | A | 4.44 | Retarget rider IK and verify lean/steer signs. |
| sport-motorcycle | A | 4.25 | Retarget rider and fork; retain native physics. |
| light-helicopter | A | 5.23 | LOD2 exterior only (no interior); cabin camera, rotor pivot and flight fit. |
| yellow-taxi | A | 0.31 | Existing NYC taxi color/traffic state retained, generic vehicle not official fleet. |
| city-bus | A | 0.35 | Door frames do not prove articulated doors; preserve route and collision, no MTA identity. |
| glass-bus-shelter | B | 1.39 | Only verified sidewalk sites; clear glass and original advert art replaced by own neutral content. |
| traffic-signal-mast | A | 0.71 | Map existing signal phase, lane direction, pole clearance. |
| bollard | A | 0.18 | Do not place in lanes; instance. |
| street_lamp_01 | A | 2.17 | Not universal NYC lamp; bind existing light position. |
| street_lamp_02 | B | 1.87 | No universal replacement; mount verification. |
| manhole-cover | B | 2.18 | Bake low profile mesh/material; no road collision. |
| concrete_road_barrier_02 | B | 2.93 | No arbitrary lane blockage. |
| subway-entrance | B | 0.83 | Verified station position and pavement opening; block inaccessible stairs; no fictitious entry. |
| modular_fire_escape | A | 4.81 | Instanced facade fit; no navigable stairs yet. |
| utility_box_02 | A | 2.03 | Keep pedestrian/road clearance. |
| storm-drain | B | 1.44 | Flush placement, bake or instance. |
| metal_trash_can | B | 4.99 | Use one material variant first, deduplicate; keep dependencies during conversion. |
| road-patched | A | 4.42 | Preserve road semantic classification and wetness BRDF. |
| glass-facade | A | 1.16 | Apply only compatible building families. |
| sidewalk | A | 2.81 | Do not paint lanes as sidewalk. |
| fire-hydrant | A | 5.52 | Fit to curb outside traffic; select one texture variant. |
| Asphalt021 | A | 5.04 | sRGB color vs linear data maps; texture compression and wetness tests. |
| Concrete012 | A | 4.16 | sRGB color vs linear data maps; texture compression and wetness tests. |
| nyc-street-signs | A | 0.07 | Rasterize atlas and apply only at matching streets; preserve PD notices. |
| generic-billboard | B | 1.34 | Own ad artwork; no reference photos or third-party marks. |
| red-brick | A | 2.00 | Use atlas and preserve windows/geometry. |
| interface-sounds | A | 0.05 | Audition and map actions; avoid duplicate cues. |
| jazz-bed | B | 1.37 | Audition and normalize, retain music toggle; verify attribution and license file. |
| surface-footsteps | B | 0.21 | Verify per-file licenses and CC-BY credit before bundling; normalize, bind existing landed events. |
| universal-animation | B | 7.62 | Retarget only after inspecting clips; preserve planted IK and contact events. |

Excluded: Kenney low-poly cars/buildings: Style conflict with realistic near-camera models; retain existing geometry and only reconsider proven distant LODs.; Quaternius redistributed city/nature models: Stylized derivative assets; provenance and scale not yet admitted.; Batch07 stylized characters, pets, houses, unrelated props: No near-view replacement; not required for V14.; Batch07 fictional weapon assets: Out of scope; excluded from selected runtime set.; CMU motion capture: Dataset-specific redistribution terms not cleared.; Times Square video and reference photos: Reference only; not cleared for runtime depiction/redistribution.; Separate dashboard: Redundant with full sedan interior; retain as fallback only.; HDRI: Do not replace existing dynamic sky with a baked environment; possible later lighting reference.; Unused high LOD of NPC taxis, buses and shelter: Retained in staging; initial runtime selection uses lower LODs.
