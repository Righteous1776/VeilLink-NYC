# Validation checklist; NO new IPA

Actually performed here: loaded PR #10 and #11 inert diffs, checked 5 actual main source blob hashes, reconstructed PR #10 source for those files, generated a conflict-resolved unified patch against exact main 09e33f4196b58a999873f237249b6a076d075f59. The proposed patch includes 11 file sections. It has NOT been git-apply-checked or compiled on macOS, nor run on an iPhone. No B/C machine gate is installed on main.

Before any integration:
1. Confirm trusted Governor, baseline commit and current governance; B/C mandatory-source absence remains BLOCKED.
2. In a separate authorized worktree: run `git apply --check PATCH.diff` and inspect every hunk; never cherry-pick PR #10/#11 over it blindly.
3. Run `node Scripts/verify-source-integrity.mjs`, `npm ci`, `npm run build:offline`, `npm test`, `npm run pin:offline`, `npm run verify:pinned`; confirm diagnostic JS precedes city script and CSP blocks off-device URLs.
4. macOS iOS15 simulator compile for SwiftUI, WKContentRuleListStore and native error/retry handling.
5. On real iOS15 phone in airplane mode, collect stage progress, shader warning, process termination and first frame evidence. Compare night-city, lights, traffic, SSR, helicopter and distant boroughs against user desktop video.
6. Determine true GPU blocker from logs before changing scene/shader concurrency. **Do not produce IPA now**.

## 当前接管批次新增实际校验（2026-11-08）
- 把最初 PR #10 与 PR #11 的重叠修改合成一份 11 路径的补丁后，对第一轮补丁执行了 **11/11** 文件的原始 SHA、hunk 上下文与生成 Git blob SHA 只读重放检查：均通过。
- 之后发现本地策略的回调接口与 SwiftUI 调用不一致；已在 Inbox PATCH.diff 内修订 `OfflineCityPolicy.loadCity(into:onError:)`，同步支持第一次加载和失败后的重新加载。
- 修订后的离线策略单文件用 Linux Swift 解析器执行 `swiftc -frontend -parse`，结果 PASS；**这不是 iOS WebKit/Xcode 类型检查或真机执行**。
- PR #13 回读确认六份文件全部仅位于本任务的 `AGENT_INBOX/submissions/chatgpt-ios-recovery/NYC-IOS-RECOVERY-001/`；主分支保持 `09e33f4`。
- 后续必须使用受控 macOS 环境做 `git apply --check`、原始 Node 测试和真正 iOS15 Simulator 编译。B/C 学习 gate 仍不可运行；没有打包 IPA。
