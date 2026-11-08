# TEST_PLAN — Inbox 内不执行构建

## 既有事实
- 9 个文本源码补丁在只读核验中均能从 main 原版准确重建原 PR #9 的版本（9/9）。这是补丁一致性检查，不是源码在真实设备上正常运行的证明。
- 旧实施分支曾通过离线构建和编译 CI：42428050793、42428050783、42428099034，但这些结果不属于本 Inbox 提案的新验收。
- 实机只有两张白屏／黑屏截图，缺少设备型号、iOS 版本及明确 JavaScript/GPU 异常。

## 后续审核时才执行
1. 复查 main 完整 SHA，若变化则 STALE_BASE_HOLD；核对可信 Governor 及 B/C 双学习门禁。
2. 在经授权的独立集成分支执行 git apply --check，再应用 PATCH.diff，记录真实 commit 和审查。
3. 运行源码哈希、Node 场景与新增诊断测试、离线 HTML 嵌入顺序、Swift GameSync 测试及 iOS 15 模拟器编译。
4. 在 iOS 15 真机上复现并记录设备型号、系统、失败阶段、错误详情、WebGL2 能力、WebKit 内容进程状态。
5. 验证错误提示、重试、75 秒超时、不泄漏敏感信息、未就绪时按钮禁用、城市渲染成功后状态消失。
6. 如果真实原因是 TSL/WebGL2 后处理不兼容，基于日志再提出新的针对性修复，不擅自降低建模或画质。

## 本次明确不执行
不启动新的 npm、Xcode、GitHub Actions，不生成 HTML/IPA/App 构建产物，不签名，不发布，不合并 main。因当前仓库缺乏正式 TenGate 法源，不声称 C STUDY_GATE_PASS、B ACK 或 Inbox machine gate PASS。
