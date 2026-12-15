# V15 Batch 03 acceptance ledger

First established 2026-12-14 in response to the Owner's requirement to report batch percentages every iteration. This is an explicit engineering estimate, not a change to the controlling V15_BATCH_PLAN.md, not a release gate waiver, and not Owner approval of new feature scope. Five original work packages have four equal implementation/targeted-evidence gates each (5 percentage points per gate). No partial gate credit; one gate cannot be counted twice. Batch 04/05 device performance and subjective visual acceptance remain separate. Do not count cancelled substitutes or diagnostic-only scenes as playable feature completion. This initial baseline is retrospective, not a historical measurement.

| ID | Gate | Prior baseline | Current | Evidence / unresolved boundary |
|---|---|---|---|---|
| A1 | Outdoor exploration, completion history and revisit | PASS | PASS | Native 49289930025; UI 49289930125 |
| A2 | Shop transaction lifecycle with exact review, durable paid ledger, refunds and retained receipt detail | Open | PASS | 49310036650 ledger job 151724791042: review, context fences, journal query, retention; UI gate C2 separate |
| A3 | Venue geometry/navigation and functional lodging/local interactions | PASS | PASS | Native 49289930025 retail geometry/navigation and physical lodging lifecycle; this is not full-device venue visual acceptance |
| A4 | Contextual exploration audio and transient feedback integration | PASS | PASS | Native 49289930025; existing original cue and HUD regressions; device listening remains open |
| B1 | Bounded game HP, recovery and access rules | PASS | PASS | Native 49289930025 care access and HP caps |
| B2 | HP HUD and explicit restart including actual simulator interaction | PASS | PASS | 49289930125 HP restart case |
| B3 | Save compatibility, protected recovery and retained progression | PASS | PASS | Native 49289930025, UI 49289930125 |
| B4 | Actual default world status-event and recovery integration across new activities | Open | Open | HP exhaustion only exercised by isolated fixture; remaining live gameplay integration |
| C1 | Actual exploration touch/controller command parity | PASS | PASS | 49289930125 four simulator cases; not physical controller/device acceptance |
| C2 | Actual retail/venue modal touch/controller lifecycle | Open | Open | New 49310036650 simulator job pending; synthetic station samples cannot substitute for main-world entry proof |
| C3 | Main-world spatial entry/exit and external mobility ownership | Open | Open | Joint issue #22; no production parking admission |
| C4 | Integrated interaction transitions and camera continuity in default world | Open | Open | Missing authored actions/scene handoff |
| D1 | Verified offline source inventory and original geometry for delivered character assets | PASS | PASS | 49289770676 exact walker inventory; 49300806322 source reference |
| D2 | Rig/pose contract, state graph and original walker runtime binding | PASS | PASS | 49289770676 59,235 palettes; 49300806322 portable original mesh/presentation audit |
| D3 | Actual upgraded character GPU and lighting readback | Open | PASS | 49426964981 job 152141740429: actual original 3-LOD/30-view GPU test, source pack before/after and evidence upload PASS; device visual/performance remains separate |
| D4 | Matched required animation roles and reviewed live cross-rig bindings | Open | Open | Ten missing source roles and live mapping not admitted |
| E1 | Original licensed civilian/science-fiction ride asset pack and isolated Metal readback | PASS | PASS | 49201314318 parking model pixels, 49200458421 original asset bundle |
| E2 | Bounded parking identity, optional residency, frame accounting and portable owner interface | PASS | PASS | 49277713221 scope fence and parking plan regression; no main-world admission claimed |
| E3 | Actual fixed parked vehicles deployed in expanded default world with player entry/exit | Open | Open | Waiting on jointly qualified world and ownership |
| E4 | Integrated fictional mobility domain transitions, controls and save round trip | Open | Open | Isolated diagnostics are not acceptance |

Initial retrospective baseline 11/20 = 55%. Current targeted implementation acceptance 12/20 = 60%, +5 percentage points. New retail transaction ledger gate passed; actual UI gate remains open. The count is intentionally not equated to total V15 milestone completion or real-device acceptance. The requested +20 percentage points was not achieved this turn. No IPA.

Current evidence: 49310036650 ledger PASS; four new markers V15_RETAIL_REVIEW_PURCHASE_REFUND_USE, V15_RETAIL_REVIEW_CONTEXT_FENCES, V15_RETAIL_JOURNAL_QUERY, V15_RETAIL_JOURNAL_RETENTION. Existing retail ledger and outlet harnesses PASS. Simulator job 151725224033 was still in progress at measurement. b99b955 fixed ambiguous Apple Data raw buffer overload. Subsequent GPU run 49306977089 stopped in Batch 02 JourneyPanel syntax, reported to issue #22. Latest SDK 49310036614 not confirmed at measurement. No claim of true-device playback, current full-world acceptance or new default vehicle admission.


## Continuation — reviewed commit at the authoritative save boundary

The baseline and current gate count remain 11/20 (55%, retrospective) and 12/20 (60%, measured targeted acceptance). This continuation adds no new PASS gate until fresh evidence is available. Prior retail ledger job 151724791042 completed successfully; its simulator job 151725224033 failed before running tests due to shared Batch 02 JourneyPanel.swift:444 syntax. Batch 02 repaired that parser error in f6022867b9fbeb4e569466455861f348695ed4d4. New retail workflow 49311464669 and original walker GPU workflow 49311504222 use the repaired main lineage; both queued at measurement.

Implemented original runtime commit projection in NYCV15RetailCommit.swift (c15a335), model binding (89a57a9, 1096021), real CityPlay save regression (2504aeb), and independent CI (cf6f01c). Review must match committed profile/account revisions, current HP/balance, exact store/stock context and independently projected wallet/stock changes before invoking the original atomic save. No second wallet or file. The regression checks actual commit, rejected stale/corrupt projection, refund, consumed item, exact reopen and unwritable destination. Not passed until CI runs.

Source delta from f602286 to 247948c: +234/-9 lines across six files (including CI and tests). Combined unfinished retail-review delivery and this continuation, using the earlier a92e102 baseline and restricting the diff to Batch 03 retail/related source and tests, is +1456/-29; nine newly added Swift source/test files contain 1195 nonblank, non-comment, non-condition lines. This combined number is not a single-turn count. No IPA; no new fixed-world placement or device acceptance claimed.


## Continuation — qualified lodging and recovery commit receipts (2026-12-15)

Current targeted acceptance remains 12/20 (60%). The previous care atomic-receipt fix c855af59 is independently verified by Native Development Checks 49313753137, Swift job 151738010734, marker V15_CITY_PLAY_CARE_ATOMIC_RECEIPT PASS. Previous retail commit workflow 49311464669 ledger job 151729860209 passed, but simulator was cancelled. City activity simulator 49313753181 and retail ledger 49313753104 were cancelled; they do not count as pass evidence. Original walker GPU 49311504222 compiled the Apple app and UI tests, then failed during application launch: XCTest timed out acquiring the background assertion for the target application. This is not proof of a failed or successful pixel/vertex comparison.

Committed a948b7ab2a2a1e0162e139b21921a9b09259f641 (145 additions, 10 deletions, four source/test files). The actual NYCV8Preview lodging callback now checks current journal scope and retirement before sending the completed observation to the original CityPlay model and runtime. The runtime checks receipt age, UUID, epoch and sequence; it publishes a durable rest claim and HP change only after the existing atomic store commits. Regression covers invalid/expired receipts, old epochs, duplicate frames/stays, reopening, failed writes and retry. The original save schema and recovery amount are retained. Candidate commit was rebased without replacing concurrently updated Batch 01/02 files. No claim that this constitutes B4 full status-event integration.

New exact-commit Native checks 49426965005, city activity UI 49426965099, retail 49426965012, walker GPU 49426964981 and Apple SDK 49426964971 were running at observation. No new PASS gate, no full default-world/physical-device acceptance, no IPA. Single-turn +1000 effective LOC and +20 percentage points remain unmet.


## Continuation — qualified native game status and UI (2026-12-15)

Verified lodging on exact source a948b7a: Native Development Checks 49426965005 PASS, Swift job 152141740150, V15_CITY_PLAY_LODGING_RECEIPT_FENCE PASS. Retail workflow 49426965012 passed four review/journal markers but its runtime harness failed to compile because a remaining fixture called the old lodging API; fixed 44e92c0 (+2/-1). New ledger workflow 49427371851 queued at observation.

Implemented c41bd61ab92cf4503926b05c9919eb5bf327cfcc (+248/-2) in the existing NativeV8 qualified completed-world receipt, CityPlay runtime and profile/UI feedback path. The original native road contact flag supplies a discrete fictional game-status event; the state machine rejects unqualified/paused/indoor/passenger samples and repeated frames and commits the original bounded HP profile before publishing. A fixed 5-point game-only status change is a provisional tuning decision, not a physical injury model or new physics implementation. No duplicate store. Added 379bd0e8ef9b513ad9bea938035ad8ec9016f403 (+94/-3), with distinct status feedback and simulator-only actual CityPlay UI regression across pause, missing samples, epoch changes and persistent reopening. No synthetic UI receipt is counted as main-world GPU proof.

Native run 49427814475 Swift job 152144727577 reached V15_CITY_PLAY_QUALIFIED_GAME_STATUS PASS and existing CityPlay regressions passed; the overall Swift job later failed on shared NYCV15JourneyPanel.swift:413 parser error, corrected independently in afca8c8. Exact newer native run 49428041395 is not yet complete; C++ and evidence checks passed. City UI 49426965099, walker GPU 49426964981 still running; newer UI 49428041289 queued. Keep B4 open until actual main-world status and recovery evidence is demonstrated; no claimed new C2/D3 acceptance.

V14 original character intake lock has 13 CC0 skinned source models (416 clip entries) and seven motion-source files. These are candidates, not proven walker-compatible roles; actual cross-rig mappings and live bindings remain open. Joint issue #22 comment 7718559015 requests current Batch 01 world admission, ground and slot evidence and Batch 02 real owner entry/exit evidence. No candidate placement is upgraded to production authority.

Current targeted acceptance remains 12/20 (60%); target 16/20 (80%) not reached. Single-turn code/test changes across three source commits: +344/-6 GitHub lines, not claimed as 1000 effective lines. This documentation commit is excluded from source count. No IPA, no quality changes, no release freeze.


## Continuation — actual original walker GPU acceptance and source-role review (2026-12-15)

**Current targeted implementation acceptance: 13/20 = 65%, +5 percentage points from the prior 60% snapshot.** D3 is newly passed, using the original XCTest acceptance, not a diagnostic substitute. Native simulator workflow 49426964981, job 152141740429, ran the real original GPU skinning/environment case successfully (66.814 seconds, one test, zero failures). The exact source pack before/after the Apple build was verified. Evidence artifact 16827942301 contains the actual test result and contact-sheet attachments. The required case asserts 3 LODs and 30 views, independently verified vertex comparisons, and day/night silhouette and lighting checks. This is not sustained device or default-crowd performance acceptance.

City activity UI workflow 49426965099, job 152141740139, passed four existing cases with zero failures. These reconfirm existing C1/B2/B3 evidence, not additional gates. Native status implementation run 49428041395 passed. B4 remains open: actual main-world status and recovery evidence still required, rather than synthetic input fixtures.

New source commits:
- bbe02f6: simulator-only nonce-bound original raw Metal evidence export, +84/-3.
- 9a91a1a: independent Python replay of actual HDR color, masks, source triangle counts, and complete sample identity, +186.
- db5d35b: independent direct simulator launch CI (without XCTest assertion acquisition or IPA), +84.
- ccc9a36: exact V14 source and original V15 rig audit, +348.
- 1136a68: pinned source-review CI, +50.
Total +752/-3 GitHub lines across five files, including 134 workflow lines; this is not a claim of 1000 effective runtime source lines. No app runtime quality reductions.

Animation source workflow 49429052228, job 152149067454 PASS, repeated byte-identical receipt SHA-256 5928360788e45c355ee1ef793e2caed40a02b7fd5cf2af7b076cad9bb5a96178, artifact 16828615254. Inspected 13 skinned models, all 416 clip entries, seven real motion files; existing four walker roles remain bound. Under conservative explicit source-name and moving-joint checks, turn has candidate motion sources awaiting mapping review; the other unresolved roles have no admitted candidate in this pass. No new runtime bindings; D4 remains open. Direct GPU run 49428862724 was executing. Retail modal, integrated world entry/exit, camera continuity and fixed parking evidence remain unaccepted. No IPA, no freeze. Owner's 80% goal remains unmet (three further gates required).


## Continuation — scoped venue commands and actual world/camera acceptance path (2026-12-15)

Current verified gate count remains **13/20 (65%)**, with the 80% goal still open. Native source 541d57c8ad2697fd689b1e993813bca3eab06219 (+166/-12) binds the actual interior request to its completed-render epoch/frame, bounded age, mobility generation, occupancy, venue identity and displayed contextual action. The simulation owner compares the requested domain to the live interior before executing, revalidates scope and age at commit, and retains the existing original clearance and native state authority. Scope/identity regression marker V15_INTERIOR_ACTION_SCOPE_FENCE PASS in 49429552894 Swift job 152150818258. That overall job later failed in unrelated Batch 01 GameplayHarness immutable test fields (not in the new interaction test); corrected ee599b3 (+11/-9) by constructing separate invalid receipts instead of mutating original let fields.

0b1de95c (+44/-7) adds actual checkpoint readback position, heading and perspective QA fields and extends the existing real pavilion simulator test: touch entry, checkpoint, new owner restoration, real return, same exterior anchor and perspective. 3cda1e8 (+112) adds focused no-IPA CI 49429857292; it reuses only the previously accepted V14 offline NativeWorld resource directory from exact successful artifact 16067270694, discards the old executable, rebuilds V15 venue assets from pinned source and compiles current Swift/C++/Metal. This path is pending, not a claim of C3/C4 acceptance or of an expanded-world parking admission. 0.10 m and 0.10 rad are explicit test tolerances, not measured results.

67e74b9 (+7/-1) shifts portable Swift retail ledger CI to swift:6.2 Linux while retaining the real Apple simulator UI gate. The older ledger/simulator queue remained backlogged; new workflow 49429973072 queued at measurement. Prior direct walker GPU run 49428862724 and new status UI 49428041289 still executing at measurement.

Downloaded and inspected actual source audit artifact 16828615254: each of all 13 stylized rigs has seven joints, versus the original walker target's 55 joints. The 13 sprint clips and 39 ordinary object-interaction/pick-up clips have changing joint rotations; 13 sit and 13 drive clips are held postures, not transitions. 93aa95d (+98/-7) updates the deterministic source audit with exact authored aliases, pose-vs-motion distinction, sign-invariant non-rest rotation test, anatomical pair review proposals and explicit missing target articulation. No new animation runtime binding, no approved axis mapping, and no substitute for missing elbow/knee/hand/foot source motion; D4 remains open.

This continuation's six code/test/workflow commits total +438/-36 GitHub lines, of which 119 additions are workflow configuration. Documentation excluded. Single-turn 1000 effective code lines and +20 percentage-point request not achieved. No IPA or quality reduction; main remained non-force and concurrent changes were preserved.


## Continuation — continuous stationary entrance and movement admission (2026-12-15)

Current verified acceptance remains **13/20 (65%)**. New source f4ac7db and f7b4c76 implement a shared stationary doorway frame, explicit world/revision/source identity, bounded native walking-step crossing, identical world-space player/camera/velocity before and after local-frame transfer, level-aware two-sided contact checks, render/stream readiness and replay/retirement fences. The movement admission distinguishes ordinary walking from a blocked or unavailable doorway and invokes the existing simulation owner only after revalidating the proposed transfer. It does not create an alternative scene or movement owner, remove actual wall collision, register production entrances, or activate existing isolated room paths as continuous content. No production caller yet; physical facade openings, shared interior/exterior render/contact residency and actual uninterrupted walkthrough remain required.

ab68ceb and 4c80bed add portable synthetic regression cases (1460 rotated bidirectional/perspective examples plus explicit hold, stale receipt, ambiguous threshold, owner commit failure/retry and return checks); 8b72790 registers the harness in the existing Native Development Checks. Runs 49430860616 and 49431072217 were executing at observation; no new PASS from them claimed. Earlier CityPlay status UI 49428041289 completed successfully, which reconfirms UI-only behavior, not actual default-world HP and recovery acceptance.

Old-world pavilion diagnostic workflow 49429857292 failed during staging, before compilation: verified artifact 16067270694 contains V8SimulatorApp.tar.gz rather than an expanded .app. Confirmed producer workflow at f7fb598. f141abd now extracts only regular files/directories beneath the exact VeilLinkNYC.app/NativeWorld prefix with bounded extent, no symlinks or traversal and retained SHA-256 inventory; excludes old executable. This workflow remains a legacy interaction diagnostic, not proof of the controlling continuous-world requirement. New direct GPU and retail workflows had not finished at observation.

Six source/test/workflow commits: +621/-7 GitHub lines (587 additions to Swift source/test, 34 workflow additions). No new acceptance gate, no claim of 1000 effective LOC, no IPA, no quality reduction.


## Continuation — actual source apertures, original walker direct GPU, and rigid door motion (2026-12-15)

**13/20 (65%) remains the verified gate count.** The previous stationary entrance contract and movement admission passed Native Development Checks 49431072217, Swift job 152156059153, including V15_CONTINUOUS_ENTRANCE_CONTRACT PASS rotations=1460 commits=4 and V15_CONTINUOUS_ENTRANCE_MOVEMENT_ADMISSION PASS. Domain-frame conflict/retired movement follow-up Native 49431613200 and 49431694100 passed. These are portable fixture checks, not actual continuous main-world traversal.

Source geometry audit 49431513147 and expanded blocker audit 49431694118 PASS against six exact original models (3088 triangles, 108 profile combinations). No original closed-pose profile is locally supported. Independent repeated output SHA 9efd13ff31906f7761b26cfc13bcc6b3f00e626dee2e938923a0fa3c261078c7. Exact separate original primitives are hotel door_wall_leaf_geo (622 triangles) and mall shop_front_shutter_geo (192 triangles); a counterfactual omission exposes an opening but is not an authorized collision removal. Issue #22 coordination comment 7719045267 requests physical facade openings/shared contact and existing player owner integration.

New actual source motion CI 49432714065 PASS, artifact 16828948057, deterministic report SHA 98cb6c6833d116a32ac0f0528bf98a2641c1bd52df038523cecf9797150fc880. Hotel: 184 rigid hypotheses, 68 locally supported, all 68 within original vertical envelope; 1604 triangles preserved at every sampled pose. Mall: 46 translation hypotheses, 31 locally supported, two inside original vertical envelope; 610 triangles preserved. Example diagnostic hotel free center width 0.270052 m after footprint expansion; mall 4.439766 m. These are local conservative clearance candidates, not physical sweep certification or approved authored mechanisms. Original geometry remains unchanged. Candidate pivots and raised shutter positions are engineering hypotheses, not production metadata.

Actual original walker direct Metal run 49428862724 PASS job 152148402688, artifact 16828772712: 30 independent raw HDR files / 15728640 decoded bytes, maximum vertex position error 2.3841858e-7, normal error 1.7881393e-7; original input SHA verified before/after. Report SHA 8852ac6b3a8560412c0ef9225261d2aa71002e002b69896d7fe88e8370320542. Reconfirms already passed D3 only; no new animation-role binding or physical-device acceptance. Retail ledger job 152145531055 PASS, simulator 152148238827 still executing at observation; C2 remains open.

New source commits 2c46744/b7dc24c/9131ad9 add rigid full-triangle source motion audit and regressions. 414c983/d664b61/a7097c6/3eda58b implement pure shared render/contact primitive identity, rigid transforms, a bounded existing-owner door motion proposal/commit controller, lifecycle fences, and 808 planned rigid transform fixtures; Native 49432893815 was executing at observation. No production mechanism is registered; reviewed mechanism is mandatory and current render/contact transform receipt required for passage. c122c3f/a01b3fb/adc6770 recover exact original GLB scene node origin/hierarchy and animation-channel metadata using pinned source archive; CI 49433090968 queued. Authored node metadata alone is not a verified hinge.

Ten code/test/config commits +915/-3 GitHub lines, including 19 configuration additions (896 source/test additions; no claim of 1000 effective runtime lines). No new accepted gate, no IPA, no quality reduction, no second world.
