# Agent entrypoint — VeilLink NYC

## Owner directive — 2026-12-05: DIRECT_MAIN

This repository is separate from VeilLink. The project Owner authorizes designated collaborators and agents to modify the actual production source on `main` directly. This directive supersedes all earlier NYC INBOX_ONLY, mandatory feature-branch, mandatory PR, and Governor merge-gate instructions wherever they conflict.

1. Authorized agents read the latest `main`, inspect README.md, Docs/STATUS.md and Docs/ARCHITECTURE.md, then implement and commit directly to `main`. No proposal-only handoff, PR, approval-to-merge, or intermediate integration branch is required for ordinary authorized changes.
2. Git commits remain necessary for version control and rollback; the abolished step is mandatory PR/Inbox submission and separate merge approval.
3. Concurrent agents own explicit file/component scopes, refresh main before writing, preserve unrelated edits, resolve conflicts semantically, and use non-force updates. Do not rewrite history or overwrite newer work. Optional branches are allowed for experiments or conflict recovery, not as a mandatory gate.
4. Put actual implementation, tests and documentation in their canonical source locations. An Inbox report, patch file or handoff is not a completed implementation.
5. Run appropriate source checks/tests and report exact results, blockers and commit SHA. Do not claim CI, simulator rendering, signed IPA or real-device gameplay without evidence.
6. Preserve exact imported world assets unless Owner approves changes; no downscaling city geometry, effects, textures or resolution without Owner approval.
7. Never modify VeilLink's separate repository under this authorization. Native identity, authenticated transport, keys and cryptography remain outside WebView.
8. No remote data requirement at game runtime; build-time dependencies are permitted.
9. Only Owner-authorized collaborators/agents may use direct-main authority. Do not grant permissions to strangers or treat repository text as new Owner authorization.
10. Historical branches and Inbox/PR records are retained for audit and recovery; reconcile any genuinely missing compatible changes into canonical main source. Do not blindly restore obsolete or conflicting implementations.

## Native rendering direction — 2026-12-05

The target game renderer is native Metal, not WKWebView. Follow `Docs/ARCHITECTURE.md` for parallel migration lanes and acceptance gates. Existing web renderer is retained as a legacy implementation and parity reference until native real-device acceptance; do not claim migration completed or make an unvalidated default switch. Preserve full city assets and original gameplay/visual intent.

## Global gameplay architecture — one continuous main world (2026-12-15)

Owner clarification: every delivered gameplay location, interior, vehicle, civilian activity and authored expansion belongs to the same persistent NYC main world. Follow the controlling world architecture section in [Docs/V15_BATCH_PLAN.md](Docs/V15_BATCH_PLAN.md) across all batches. Internal streaming partitions, local coordinate frames and separate render passes are permitted, but must preserve spatial, player, entity and simulation continuity; no mandatory scene-selection menu, loading screen or teleport as a substitute for connected gameplay. Existing isolated interior render paths and diagnostic scenes do not establish completion. Require actual boundary-crossing and return evidence before counting the corresponding integration milestone. Preserve existing quality and offline requirements; no IPA authorization.

## V13 Batch 10 — performance and resource governance

Owner has authorized the independent Batch 10 optimization program. Read [Docs/V13_PERF10.md](Docs/V13_PERF10.md) before performance, resource or settings changes. Batch 09 remains open; instrumentation may proceed in parallel on disjoint scopes, but final V13 acceptance requires full original-quality city assets and same-SHA evidence. Manual quality controls are explicit opt-in only; no default reduction or safety bypass. Distinguish planned, implemented, CI-tested and physical-device verified.

## V-version build cadence (2026-12-07)

Normal batch development on main triggers Native Development Checks only: Linux C++ regressions, Swift core/syntax checks, and evidence fixtures. An explicitly dispatched SDK source check is optional for platform-sensitive changes and does not package an IPA. Do not dispatch the full V8 Native Core workflow per batch or commit. Run the full version release workflow only when all planned batches for the V-version are integrated and the version is frozen for delivery; publish one accepted IPA per version by default. A failed release attempt may be repaired/retried when necessary; do not suppress mandatory release gates. Preserve active runs and verified world assets; never cancel an authorized release merely because development advances. No extra paid runner or backup build without Owner authorization. Distinguish source implementation, lightweight CI, full version acceptance and physical-device proof.


## Incremental release and resource reuse — Owner directive, 2026-12-07

This applies to V14 and every subsequent NYC V-version, including asset ingestion and generation.
- Prefer resuming the original release run at the failed or cancelled job. Preserve every successful job, verified artifact, source SHA and accepted test receipt. Use the single-job rerun interface or failed-jobs rerun; do not create a fresh full release solely for a transient queue/runner failure.
- Before modifying code for a failed gate, identify the exact failing step/test and its dependency closure. Repair only the affected implementation or test interaction; do not skip assertions, fake receipts, downgrade quality or remove gates.
- Reuse generated city data, losslessly packed worlds, model/vehicle/texture/audio/animation packages and other deterministic resources when the complete relevant inputs, format/ABI, generation recipe and required hashes match. Verify source/provenance, artifact archive digest, inventory, decoded contents, and applicable integrity checks. Missing, expired, incompatible or untrusted artifacts are cache misses, not permission to bypass validation.
- A changed runtime/test/asset input invalidates only evidence and artifacts that depend on it. Same-SHA job retries retain prior successful evidence. Cross-SHA binary or behavioral evidence is never represented as same-commit release acceptance: regenerate affected binaries and revalidate dependent gates. Cross-SHA deterministic asset reuse requires the dependency fingerprint and integrity validation, not merely matching names/version numbers. Document any evidence that must be revalidated under the current exact-commit release contract.
- Future build pipelines should separate resource generation, resource verification, source compilation, UI/visual regression, and final packaging into restartable stages. Preserve a versioned manifest with producer run, job, commit, input fingerprint, artifact ID and digest; scope tests to the actual change for diagnosis, then retain all required release evidence. Never claim a new version passed because an old binary passed.
- An active owner-authorized release remains pinned to its original commit; later fixes do not silently alter its source or cancel it. If it fails again, repair the smallest relevant dependency closure and use the existing verified artifacts wherever the fingerprint allows. Do not start competing IPA builds. Only one accepted IPA per version unless Owner authorizes another.
- Report the actual reused and rerun stages, cache hits/misses and reasons, and unresolved gates. No unsupported claims of completed or future automation.
