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

## V13 Batch 10 — performance and resource governance

Owner has authorized the independent Batch 10 optimization program. Read [Docs/V13_PERF10.md](Docs/V13_PERF10.md) before performance, resource or settings changes. Batch 09 remains open; instrumentation may proceed in parallel on disjoint scopes, but final V13 acceptance requires full original-quality city assets and same-SHA evidence. Manual quality controls are explicit opt-in only; no default reduction or safety bypass. Distinguish planned, implemented, CI-tested and physical-device verified.

## V-version build cadence (2026-12-07)

Normal batch development on main triggers Native Development Checks only: Linux C++ regressions, Swift core/syntax checks, and evidence fixtures. An explicitly dispatched SDK source check is optional for platform-sensitive changes and does not package an IPA. Do not dispatch the full V8 Native Core workflow per batch or commit. Run the full version release workflow only when all planned batches for the V-version are integrated and the version is frozen for delivery; publish one accepted IPA per version by default. A failed release attempt may be repaired/retried when necessary; do not suppress mandatory release gates. Preserve active runs and verified world assets; never cancel an authorized release merely because development advances. No extra paid runner or backup build without Owner authorization. Distinguish source implementation, lightweight CI, full version acceptance and physical-device proof.
