# Risks
- Exact iOS 15 WebGL2 MRT/SSR/PMREM compatibility unknown; build success not device success.
- Added WebKit content-blocker may fail to compile; fail-closed display error must be tested.
- No visual fidelity changes; the same 16-worker compile may still stall. New progress reveals last completed work but not every in-flight shader.
- JS ready messages are not proof of displayed pixels. Physical screenshot required.
- PR #10/#11 overlap resolved only in proposed patch; Governor must choose single canonical integration source.
- Current main lacks active governance B/C read and machine gates; LEARNING_BLOCKED.
- No workflow, main, Assets/City, separate VeilLink app, IPA or signing changes permitted.
