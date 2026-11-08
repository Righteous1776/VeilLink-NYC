# NYC-BOOT-001 — iOS 15 白屏／黑屏

agent_id: ios15-render-debugger
task_id: NYC-BOOT-001
type: INBOX_ONLY
status: DROPPED_FOR_REVIEW / LEARNING_BLOCKED
base_main_sha: 09e33f4196b58a999873f237249b6a076d075f59
user_scope: 先把 bug 修进 Inbox，不打包

## 交付范围
标准六文件：MANIFEST.md、PROPOSAL.md、PATCH.diff、TEST_PLAN.md、RISKS.md、STUDY_RECORD.json。

PATCH.diff 包含真实的 **9 个源码／测试文件**修改；基于 main 的每个补丁均已与 PR #9 的文件内容进行重建核验（9/9 匹配）。

## 排除范围
不提交 Assets、workflow、HTML 构建成品、App、IPA、证书，不更新 main，也不启动构建。此前直接实现的 PR #9 将关闭，禁止直接合并。

## 证据与权限
已收到一白一黑两张真机截图：原生驾驶按钮显示，但 3D 场景和小地图均缺失。故障根因未证实。现存 TenGate A/B/C 法源不齐，学习门禁尚不可通过，不声称 STUDY_GATE_PASS、Governor 权限或已经修好真机渲染。
