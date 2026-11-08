# Validation checklist; NO new IPA

Actually performed here: loaded PR #10 and #11 inert diffs, checked 5 actual main source blob hashes, reconstructed PR #10 source for those files, generated a conflict-resolved unified patch against exact main 09e33f4196b58a999873f237249b6a076d075f59. The proposed patch includes 11 file sections. It has NOT been git-apply-checked or compiled on macOS, nor run on an iPhone. No B/C machine gate is installed on main.

Before any integration:
1. Confirm trusted Governor, baseline commit and current governance; B/C mandatory-source absence remains BLOCKED.
2. In a separate authorized worktree: run `git apply --check PATCH.diff` and inspect every hunk; never cherry-pick PR #10/#11 over it blindly.
3. Run `node Scripts/verify-source-integrity.mjs`, `npm ci`, `npm run build:offline`, `npm test`, `npm run pin:offline`, `npm run verify:pinned`; confirm diagnostic JS precedes city script and CSP blocks off-device URLs.
4. macOS iOS15 simulator compile for SwiftUI, WKContentRuleListStore and native error/retry handling.
5. On real iOS15 phone in airplane mode, collect stage progress, shader warning, process termination and first frame evidence. Compare night-city, lights, traffic, SSR, helicopter and distant boroughs against user desktop video.
6. Determine true GPU blocker from logs before changing scene/shader concurrency. **Do not produce IPA now**.
