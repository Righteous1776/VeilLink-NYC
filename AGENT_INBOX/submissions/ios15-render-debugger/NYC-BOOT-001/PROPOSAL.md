# PROPOSAL — iOS 15 离线纽约城市启动故障

## 真机现象
首版 IPA 在设备上出现全白或全黑的背景，上层 SwiftUI 半透明按钮已显示，但没有纽约 3D 城市，也没有左上角实时小地图。此现象不能证明是哪一个 GPU 或 WebView API 失败；根因目前标记为 UNKNOWN。

## 拟修复内容（均在 PATCH.diff，尚未应用）
1. NYCWebView.swift：固定黑色底层，处理本地文件导航失败、WebKit 渲染进程终止、接收本地启动状态和错误。
2. NYCGameBridge.swift：维护启动阶段、错误消息、重载动作和 75 秒超时提示，未完成首帧不解锁驾驶按钮。
3. NYCGameScreen.swift：新增原生加载／错误面板、重试、复制诊断；保持四角半透明 HUD。
4. Runtime/startup-diagnostics.js：在大体积城市 JS 之前监听 error 和 unhandledrejection，仅通过本机 WKScriptMessageHandler 汇报。
5. Scripts/build-offline.mjs：将诊断代码嵌入已有离线 HTML；不联网、不下载资源。
6. Engine/Scene/js/main.js：明确检查 WebGL 2，报告渲染器、城市构建、着色器编译与首帧阶段，捕获启动异常。
7. Runtime/mobile.css：避免浅色模式时的纯白背景。
8. Scripts/verify-source-integrity.mjs：单独登记已审查的 main.js SHA，而不关闭原始城市保护。
9. Tests/startup-diagnostics.test.mjs：新增启动状态和离线嵌入测试。

## 接纳规则
本提案只是待审补丁，不能当作“已经修好”。应先明确 iOS 15 真机实际失败阶段，必要时另行修改 WebGL2/TSL 材质管线。后续由合法 Governor 单独审核补丁，在另一集成分支应用；本次不运行打包、不生成 IPA、不合并 main。

## 与直接开发 PR 的冲突
原 PR #9 除源码外还改了生成的城市 HTML 和构建流程，超出用户新指令。此 Inbox 补丁排除这些生成资产和 workflow 变更；PR #9 不应合并。
