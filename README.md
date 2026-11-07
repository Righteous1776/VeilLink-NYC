# VeilLink NYC

独立 iOS / iPadOS 纽约城市探索游戏，目标为安装后完全离线运行，并在后续通过共享 VeilLink Core 实现近距离多人联机。

**版本：0.1.0-bootstrap。状态：城市离线 bundle 已构建；Swift/Xcode 与真机 GPU 尚未验证。当前没有可安装 IPA，也没有已接通的多人网络。**

## 本轮交付
- Engine/Scene：完整迁入上一轮离线工程，82 个源文件逐字节保留；原始包 69 个文件无删除。
- Apps/NYC-iOS：SwiftUI + WKWebView 容器、横屏、多点触控、本地加载、白名单消息桥、前后台输入清理。
- project.yml：XcodeGen App 和 XCTest 工程定义。执行生成命令后得到 .xcodeproj。
- Packages/VeilLinkCoreAdapter：Swift Package 接口契约，尚无通信实现。
- Docs：源码审计、共享 SDK 评估、GameSync 草案、构建记录与验收标准。
- .github/workflows/ci.yml：离线构建、源文件保真、JS 语法检查、113 原测试、4 离线测试、macOS 模拟器构建和 XCTest、未签名设备 App 构建。

## 构建
Node.js 22；Mac 上另需 Xcode、XcodeGen。

```sh
bash Scripts/build-city.sh
python3 Scripts/verify-source.py
node Scripts/check-js.mjs
(cd Engine/Scene && npm run test:offline && npm run test:original)
xcodegen generate --spec project.yml
xcodebuild -project VeilLinkNYC.xcodeproj -scheme VeilLinkNYC -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

离线输出：Engine/Scene/dist/index.html。构建阶段需要 npm，运行阶段无需 CDN。
签名暂未配置；未签名 .app 不能直接在普通 iPhone 安装。
iOS 17 为初始工程部署基线，不代表 WKWebView WebGPU 已获该系统版本兼容认证。

## 文档
- [架构](Docs/ARCHITECTURE.md)
- [源码审计](Docs/SOURCE_AUDIT.md)
- [VeilLink Core 评估](Docs/VEILLINK_CORE_REUSE.md)
- [GameSync 草案](Docs/GAMESYNC_DRAFT.md)
- [构建与验收](Docs/VALIDATION.md)
- [路线图](Docs/ROADMAP.md)
- [下一轮任务](AGENT_INBOX/TASKS/NEXT.md)

## 原则
独立仓库、版本与发布；不削减城市和原始画质；不复制维护两套通信底座；密钥只留在原生侧。
现阶段无后台通信、蓝牙、局域网或双设备实测完成的声明。

## 许可
导入场景保持其 MIT LICENSE（Engine/Scene/LICENSE，2026 Mr.doob）；Three.js 随构建附带 MIT notice。新增项目代码权利由 Owner 保留，仓库保持 Private。
地理数据的原始来源与再分发 notice 仍需发布前逐项核实，详见源码审计。
