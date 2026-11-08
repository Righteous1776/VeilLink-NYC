# NYC-UPSTREAM-001 · 离线上游依赖与 iOS 15 渲染审计

- TASK-ID: NYC-UPSTREAM-001; agent_id: codex-upstream-auditor
- Lane: INBOX_ONLY；授权来源：本次 Owner 工程任务及附件补充。日期：2026-11-08 UTC。
- 可信 main：`09e33f4196b58a999873f237249b6a076d075f59`，开始与附件到达后两次 git ls-remote 确认；本次独立读取仓库，不继承其他 Agent 的测试结论。
- 提案状态：DRAFT / 研究结果可复核；没有 ACCEPTED、APPLIED、VERIFIED_DEVICE、MERGED 或 RELEASED。
- 唯一允许提交路径：`AGENT_INBOX/submissions/codex-upstream-auditor/NYC-UPSTREAM-001/`，恰好六文件。
- PATCH.diff: NO_PATCH。此任务交付证据和后续验证计划，不凭静态分析猜测产品修复。
- 产品源码、生成资源、工作流、其他 Inbox、VeilLink 通讯库、main：零修改。未构建/签名 IPA，未调用工作流，未合并。
- 研究隔离目录：`/workspace/scratch/nyc-lab`；上游下载及 ZIP 展开在 `/workspace/scratch/`，均不提交到产品。
- 实际测试：npm ci；离线 HTML 复建与 pinned verify；npm test（18 + 115，通过）；原始源完整性检查；17 模块导入闭包；当前 dev 对照；Chromium 有界烟测。详见 TEST_PLAN。
- 无当前 IPA、真机、42 秒演示视频：不声称完成其验收。PR #11 的实际 IPA 检查属于第三方既有证据，本轮没有重新读取 IPA。
- 治理：主线仅有 AGENTS.md；B/C Seal/read-set/07 与机器脚本缺失，LEARNING_BLOCKED；PR #3 仍是迁移草案，不能充当已启用法源。本次依据 Owner 明确的 Inbox 六文件/Draft PR 授权交付，不伪造机器门禁。
- Session/Exchange 状态：main 无 agent_sessions、AGENT_EXCHANGE；NOT_INSTALLED，未创建或发送消息，未安装治理体系。
- 下一步：Governor 审阅本证据，先集成 PR #10 诊断与 #11 离线约束，再采集原画质 iOS 15 真机启动日志；详见 PROPOSAL。
