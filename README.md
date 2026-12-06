# VeilLink NYC

**独立 iOS/iPadOS 纽约城市开放世界游戏**。以完整本地城市模型为基础，规划通过 VeilLink 已认证的蓝牙/局域网通信协议实现多人探索。**游戏与 VeilLink 是两个独立 App。**

> 当前 NativeRC 集成候选：**0.13.0 / V13-RC1**。V13 功能版前一 SHA `57589f538f4b436e5378cf864ba9254e519601de` 已通过 10/10 CI；当前版本身份更新待同 SHA CI。默认旧运行路径，设置可显式选择 V13 候选架构，完全退出并重新启动 App 后生效。Bundle ID、存档目录、schema 与偏好键不变；仅显式允许已验收的上述前一 SHA 检查点升级，其他不兼容构建仍受保护。未签名构建不等同正式发布；A15 真机、AirPods 及完整系统验收仍待验证。以下旧版记录为历史开发说明。

## 已实现并提交

- **Engine/Scene**：从用户原始 `纽约城市.zip` 恢复 69 个文件。每个文件均按 Git blob SHA-1 和原始字节数核对，无降模、降贴图或删减建筑。记录见 [source-manifest.tsv](Scripts/source-manifest.tsv)。
- **Assets/City/index.html**：已直接提交到仓库的完整离线三维渲染资源（约 5.46 MB）；构建时将 Three.js 0.187.0、WebGPU/TSL、城市程序化模型、交通及地理数据内联。iOS 项目从此路径打包到 App，启动无需 CDN。
- **Assets/NYC/Boroughs/**：五大行政区的本地地理边界包与 SHA-256 清单；其中曼哈顿主要区域较为精细，另外四区仍沿用原始程序化建模，并非新增的等精度 3D 实景模型。
- **Apps/NYC-iOS**：原生 SwiftUI 独立横屏游戏。默认完整保留原版 HTML HUD、实时小地图和全部原版交互；只为手机横屏调整排布与触摸区域。此前的原生半透明磨砂玻璃 HUD 保留为开发者显式 opt-in 预览，不再覆盖原版界面。WKWebView 使用离线 Three.js，引导时不打开外部网页。
- **project.yml**：XcodeGen iOS 工程定义。App 直接内置 `Assets/City` 与五区地理包；`Build/City` 只是中间产物。
- **Runtime/bridge.js**：用于后续联机的被动游戏 JS API，**不包含实际网络连接和加密密钥**。
- **Packages/VeilLinkCoreAdapter**：Swift Package，包含 GameSync 玩家状态协议、边界校验、序列号单调检查、重放拒绝和三个单元测试。该包尚未与原生 VeilLink 的安全会话连接。
- **CI**：离线源码导入、打包、测试、模拟器编译和 Swift 包测试。
- **治理**：独立仓库、功能分支与 PR，原始 VeilLink 源库目前只读。

## 构建（联网仅限开发与依赖安装阶段）

前置：Node 22。原生 iOS 构建需要 macOS、Xcode、XcodeGen。

```bash
# 仓库已包含原始源代码，缺失时按用户 ZIP 的固定哈希恢复：
node Scripts/verify-source-integrity.mjs
npm ci --no-audit --no-fund
npm run build:offline
npm run pin:offline     # 将完整 HTML 和五区地理边界保存到 Assets/
npm test
npm run verify:pinned  # 校验提交前的离线包与新构建一致
swift test --package-path Packages/VeilLinkCoreAdapter

# 仅在 macOS/Xcode 环境：
xcodegen generate --spec project.yml
xcodebuild -project VeilLinkNYC.xcodeproj -scheme VeilLinkNYC \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

**离线 HTML**：仓库直接保存 `Assets/City/index.html`，XcodeGen 已将它作为 `City` 目录内置到 App；临时构建中间产物仍位于 `Build/City/`。五区本地包在 `Assets/NYC/Boroughs/`。下载 GitHub Actions 工件也可取得。

**iPhone 安装**：普通设备需要开发者签名、Provisioning Profile 以及设备/发行权限。模拟器编译成功 **≠** 可安装 IPA。

## 验证记录

- [原始源码恢复与离线城市构建：成功](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/42387527247)
- [原生半透明 HUD + iOS 15 兼容模拟器构建：成功](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/42396753233)
- [完整离线城市与新控制协议测试：成功](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/42396747015)
- Swift GameSync Package：本地 Swift 6.2.1 下 3 个测试通过；macOS CI 见 PR #1。

## 五区本地化专项

- [五大行政区离线资源及复现说明](Docs/OFFLINE_FIVE_BOROUGHS.md)
- [离线资源预打包成功的 Actions](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/42393380419)
- 本地数据与代码已经打包；但脱网真机启动、GPU 帧率及蓝牙多人同步仍必须分别进行实际验证。

## iOS 15 起支持（触控方案）

- 最低部署目标：**iOS / iPadOS 15.0**，以横屏为主。原生 SwiftUI 与 GameSync Swift Package 都已下调最低系统版本。
- iOS 15 起，原生 WKWebView 统一选择 Three.js `WebGPURenderer` 的 **WebGL 2 后端**，避免未验证的 iOS WebGPU 路径；保留完整建筑、交通、地理、TSL 材质与光照。若屏幕空间后处理出现黑帧，会自动尝试直接渲染完整城市场景，恢复模式暂时绕过 SSR/MRT/Bloom（效果一致性仍需真机确认）。
- **黑屏诊断（2026-11-14）**：此前 IPA 曾出现加载结束后纯黑。新版在隐藏加载画面前检查实际显示缓冲，并在 WebKit 进程崩溃或 WebGL2 出错时显示错误阶段、兼容渲染重试和复制诊断按钮。此修复已提交，仍须在 iPhone 上实际验证，不能仅凭编译成功认定解决。
- **触控**：默认复用原版网页触控摇杆、动作按钮和相机滑动/双指缩放，不把原交互改造成新的汽车仪表盘；原生左右手控制仅在显式启用原生 HUD 时使用。
- **默认原版 UI**：保留原始 NYC 品牌、地点标牌、动态雷达、顶部工具条、底部交通方式条及镜头菜单，手机横屏只调整位置和安全区域；原生 HUD 仅供开发者选择验证。
- 为 iOS 15 无原生 Popover 功能的 WKWebView 增加兼容层；所有按钮遵守安全区域、触摸释放和后台暂停规则。
- iOS 15 真机图形兼容、后期特效一致性、发热、帧率和独立签名 IPA 尚需实测。**构建通过不代表真机通过。**

[原生 IPA 磨砂 HUD 架构与手势说明](Docs/NATIVE_GAME_HUD.md) · [iOS 15 渲染兼容说明](Docs/IOS15_TOUCH_CONTROLS.md)

## 重要未完成项

1. 将用户后续制作的**手机交互离线增强版 ZIP**的 UI、交互功能与现有源代码合并并回归验证。
2. 在实际 iPhone 13、iPad Air 4 及对应 iOS 上验证 WKWebView 的 WebGPU/TSL 显示、耗电、内存和稳定性。
3. 在遵守源库 `AGENTS.md` 治理的前提下，提取或适配 VeilLink 的 BLE、LAN、会话加密和设备发现，不能自行改变 Wire Protocol v4。
4. 实现房间系统、玩家同步与远端角色可视化，之后进行两台真机脱网联机验收。
5. 设置签名、安全分发、来源与地理数据归属声明，生成真正可安装的独立 IPA。

## 技术文档

- [架构](Docs/ARCHITECTURE.md)
- [当前状态](Docs/STATUS.md)
- [VeilLink 底层复用审计](Docs/VEILLINK_REUSE_AUDIT.md)
- [完整源文件来源与校验](Docs/SOURCE_PROVENANCE.md)
- [下一轮任务](Docs/NEXT.md)
- [Agent 规则](AGENTS.md)

## 许可

原始纽约城市场景基于 Mr.doob 的 Slop New York，使用 MIT License（保留于 `Engine/Scene/LICENSE`）；第三方地理数据包含 NYC Open Data 与 OpenStreetMap（适用条款包括 ODbL）。新项目代码不默认重新授权第三方资源；发布前应完成归属与再分发审计。

**工程原则：世界资源完整保留，运行阶段不依赖外网；无法通过实测的功能必须明确标为未验证。**
