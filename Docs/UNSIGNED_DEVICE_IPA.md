# 第一版 iPhone IPA（未签名）

**产物**：`VeilLinkNYC-unsigned-ios15-arm64.ipa`。这是 Apple iPhoneOS ARM64 Release 设备二进制，不是 iOS 模拟器 .app 改扩展名。

游戏仍是独立的 SwiftUI iOS/iPadOS App，最低版本 iOS 15.0。原生半透明触控 HUD 覆盖本地 WKWebView 城市渲染层，五个行政区地图/渲染源码离线打包。

## 获取文件
在 GitHub Actions 中打开 `Build unsigned iOS 15 device IPA` 的成功运行记录，下载 `VeilLinkNYC-iOS15-unsigned-device-IPA` 工件。GitHub 会先下载一个包裹 ZIP，解开后即有 `.ipa` 和 `verification.json`。

## 已验证内容
工作流执行原始源码哈希校验、完整离线城市构建和 JS/Swift 单元测试；使用 `xcodebuild -sdk iphoneos -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` 编译；打包 `Payload/VeilLinkNYC.app`；验证 Mach-O ARM64、Info.plist iOS 15、五区数据及城市 HTML 字节/SHA-256，检查无签名/Provisioning Profile。

## 限制
**未签名 IPA 不能直接安装到普通 iPhone。** 这一阶段不处理 `.p12`、Team ID、Provisioning Profile 或钥匙串，不申请任何证书权限。也没有宣称 iOS 15 真机上的 WebGL2/TSL 着色、帧率或多人联机已经通过。

在工作流合并至 `main` 后，可以从 Actions 的 `Run workflow` 手动构建最新源码。
