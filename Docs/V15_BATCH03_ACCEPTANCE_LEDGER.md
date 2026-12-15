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
| D3 | Actual upgraded character GPU and lighting readback | Open | Open | 49306977089 shared JourneyPanel compile error; latest SDK/GPU checks outstanding |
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
