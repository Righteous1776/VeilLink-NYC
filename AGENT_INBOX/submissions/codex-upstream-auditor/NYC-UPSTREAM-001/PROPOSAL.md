# 上游与离线渲染证据提案

## 结论与范围

当前没有证据表明白屏由遗漏大型模型/贴图导致。原作主要是程序化纽约；独立 HTML 已含引擎、TSL、城市 JS、地理数据及程序化纹理。真正的外观差异包括字体被移除，以及 WebGPU/WebGL2 的能力与渲染结果尚未对齐。最值得优先定位的是 renderer.init → 物理天空/PMREM → 城市生成 → MRT/SSR/Bloom → 阻塞式预编译 → warmup/首帧链。没有真机日志，不能裁决根因。

本轮仅提供研究提案，NO_PATCH，不改变任何画质值。精确演示 Three.js 版本和视频对照是原任务允许记录的证据缺口；不得用当前 dev 或“同日版本”猜补。

## A. 附件、源码版本和候选 SHA

三个 ZIP 均实际读取：

|附件|bytes|SHA-256|
|---|---:|---|
|检查包|15442|ce9bec31dfc67660e762959890932428c74735f1a11d3bd62acb417aea81d85b|
|上游资源拉取包|1815|47919b1c775c0885b606267ba11c6d810f76a5ae731e6c9f55e6d528c90a6def|
|原始纽约城市 ZIP|4469704|ef807ea8f65c3bcb0491c4b7dfbf79cd69163e694569b3fb618d799b53716f60|
|内层 slop-newyork-main.zip|4467730|12cc7ff9832a5f0b94262c1e48fdb0146058d4db64fafa5a93ab2e20e8e35422|

检查包 69/69 个长度与 SHA-256 匹配原始内层 ZIP。随后独立读取 GitHub Git tree：原始 69 个文件全部与 `mrdoob/slop-newyork@596fdc4b1b0131164d01c2a9727ab8c3beda1f87` 的 Git blob 匹配（零差异）。原作 LICENSE 为 MIT，GIS 另受原数据条款约束。该提交 API 返回 200，message 为 Match distant fire escapes to detailed stair geometry，时间 2026-10-25T00:28:55Z。

脚本的 `596fdc4b0131164d01c2a9727ab8c3beda1f87` 与真实 ZIP comment `596fdc4b1b0131164d01c2a9727ab8c3beda1f87` 不同，漏掉 `1b`。脚本原值查询 three.js 与 slop-newyork 均 422；GitHub 全局提交搜索 total_count=0。真实 comment 仅在 slop-newyork 验证成功，在 three.js 仍返回 422。负面结果不证明整个 GitHub 不存在同名前缀，但足以否定脚本声称的 three.js 固定提交。未执行附件脚本。

可复核 URL：`https://api.github.com/repos/mrdoob/slop-newyork/commits/596fdc4b1b0131164d01c2a9727ab8c3beda1f87`；Git tree 同 ref 加 `?recursive=1`；错误候选对应上述两个仓库 commits API。

Three.js：npm registry 的 0.187.0 metadata gitHead=`7e89746a687bb88271253698fa108b1dd59825d0`，该 commit API 确认 message=r187；annotated tag r187 的 tag-object SHA=456a78fd22f4ce11d929fd62c8579b83be06008a，peeled commit 正是上述 gitHead。完整 tarball 4,795,351 bytes，SHA-256 `ff540832ded0cfe919764d24a3d88f3e2a05f23303f876423e4f893841e90728`；来源 `https://registry.npmjs.org/three/-/three-0.187.0.tgz`；MIT。

原作 import map 将 three 与 three/webgpu 都映射到 jsDelivr `gh/mrdoob/three.js@dev/build/three.webgpu.js`，TSL 到 build/three.tsl.js，addons 前缀到 examples/jsm/。该浮动分支没有引擎锁文件、浏览器缓存/响应哈希或视频日期对应的可验证 CDN 内容，不能从城市提交倒推出精确引擎提交。

原始 index 已全文读取；现有 main 的 index 也读取并与原始 blob 比较。原始含 31 个 modulepreload、一个 main.js 模块脚本、本地 css/style.css（查询串只作 cache key）、Google Fonts CSS 与 preconnect、data:, favicon，以及一个普通 GitHub 跳转链接；现有 index 新增 native-game-contract preload 和触控 UI 文案/按钮，import map 和字体引用未改。SVG use 的 #symbol 引用为同文档资源。CSS 的 grain 是内联 data: SVG，没有外部图像。

## A2. dev 与 r187：可测量的差异

审计时远端 dev=`f2b6a71bdd088d9da387fcc62802323341099b92`，package.json 仍标 0.187.0，**版本号相同不代表内容相同**。以固定 dev SHA 逐个下载 17 模块并对比 npm r187 SHA-256；结果如下。这是当前 dev 对照，不能称作视频版本对照。

|路径|固定 dev bytes|固定 dev SHA-256|与 npm r187|
|---|---:|---|---|
|build/three.core.js|1476687|619f78b100291b82819c0fac5bc07282d0f4f263afcf8c80b05692c84625d49a|不同|
|build/three.tsl.js|1068050|c444e67504c925c169b888575598de10e2342c161a10c7c8a6b00280be394243|不同|
|build/three.webgpu.js|1345303|e21c0cfd606fbd8e276bda6997c5502e3e1096c87573fe2ff4b346bcbeeefe3b|不同|
|examples/jsm/utils/BufferGeometryUtils.js|39153|7bda2a8ba836b2bcf67cb938d4b9e1bb5d1b1bc616817103ed858c0b58296ce7|相同|
|examples/jsm/tsl/utils/RNoise.js|1499|a235650eba39528ff10f987c497552c65a3affc4633591f34aae24b4ae98a20b|相同|
|examples/jsm/tsl/utils/SpecularHelpers.js|12322|55b5b399aa03e5b384dee384a57e8bcc17372a1c200ccf11634ac3317f9b5bed|相同|
|examples/jsm/tsl/display/boxBlur.js|2748|fa6f4ce3c9b1205fa3cc8a9da7783e57405402b6aa62a4bd984a8b0ac5ded115|相同|
|examples/jsm/tsl/display/ImportanceSampledEnvironment.js|16658|bdc3178097fef93fb5f55e46658e85b3762028964b0b617b10ba58b79cf841d9|相同|
|examples/jsm/tsl/display/SSRNode.js|45883|00af61f6d5257e8f2e5806aad08347f24b7365339fefeaca8390cef91bf9204e|不同|
|examples/jsm/tsl/display/BloomNode.js|17230|e7a39bf41581b5ada6463dfd2e571c6fff27648e459cc0d7fd13d64bbcf0f6ea|相同|
|examples/jsm/tsl/lighting/ClusteredLightsNode.js|30391|b630754af89855a58daf082a3ca677007b1089912de61a3bdeb68c38c3da3c04|相同|
|examples/jsm/lighting/ClusteredLighting.js|4240|28d00d4a745a8927d7e0f0d8664d94d23d98ffea120ff54183b40973be45bf17|相同|
|examples/jsm/objects/SkyMesh.js|13517|f0af86872220ca041c13c303039b6964d620db970612ad4c84c236b543cb3534|不同|
|examples/jsm/lights/SunLightShadow.js|9326|fd3ecd1e7d426813607f2829a1f767c0473ddbf3b3507d1cc9cca888a6839e31|相同|
|examples/jsm/lights/SunLight.js|2225|a823d549b8fc001b5fd41f0e5e690628fcb21f25b96b9627d5ca8feffeda8bf2|不同|
|examples/jsm/lights/SunShadowNode.js|8825|3e5e7f347c49f59b946b6958f2b88863fc7ee38fd6b992917f4a6c2f2190654c|相同|
|examples/jsm/lights/SunLightNode.js|1148|d64be448da7631e35c8382b4b80906326613739f4891301820886bddaaf9c337|相同|

具体 API：WebGPURenderer 的 WebGPU/WebGL2 后端、TSL Fn/uniform/mrt/pass 节点、RenderPipeline、SSR、Bloom、SkyMesh、SunLight + SunLightNode、ClusteredLighting 均能被当前 r187 离线构建解析。lighting.js 还保留 registerNode（r187）与 renderer.library.addLight（旧 API）兼容分支，这只能说明代码预期，不能证明使用过哪个引擎提交。

当前 dev 的 WebGPU/core/TSL 构建不同；SSR 改用 depthToViewZ，涉及深度重建；SkyMesh vertexNode 新增 renderer.reversedDepthBuffer 分支（原作 lighting.js 自己已有该顶点修正）；SunLight.copy 新增 recursive 参数；Bloom、SunLightNode、SunLightShadow、SunShadowNode、ClusteredLighting/ClusteredLightsNode 等逐字节相同。TSL/WebGPU 构建未逐行证明语义等价；绝不可混用两套版本的 core/TSL/addons。ClusteredLightsNode 明确有 WebGL transform feedback/PBO 路径，不能仅因代码调用 renderer.compute 就断言 WebGL2 不支持全部集群灯光。

## A3. 下载脚本九文件的真实依赖闭包

脚本九文件：three.webgpu.js、three.tsl.js、BufferGeometryUtils.js、SkyMesh.js、SunLight.js、SunLightNode.js、SSRNode.js、BloomNode.js、ClusteredLighting.js（各自完整路径见下表）。已在隔离 npm r187 上通过 esbuild metafile 解析 import/export，按照原始 import map 的 three→webgpu 别名计算，闭包是 **17 文件**。脚本漏掉这 8 项：

- build/three.core.js
- examples/jsm/lights/SunLightShadow.js
- examples/jsm/lights/SunShadowNode.js
- examples/jsm/tsl/lighting/ClusteredLightsNode.js
- examples/jsm/tsl/utils/RNoise.js
- examples/jsm/tsl/utils/SpecularHelpers.js
- examples/jsm/tsl/display/boxBlur.js
- examples/jsm/tsl/display/ImportanceSampledEnvironment.js

完整 npm 构建使用 package exports 中 three→three.module.js，而不是浏览器 import map 中的 three→three.webgpu.js，所以当前实际打包图有 **18 个 Three.js 模块 + 32 个城市模块 = 50 inputs**。three.module.js 与 webgpu 共享 core，不可据此声称有两套独立核心。17 文件是手动 vendor 的浏览器方案；18 文件才是当前 npm 构建依赖。原脚本即使只修正版本仍会漏文件，且缺 LICENSE，没有先验校验和，部分下载失败会留下不完整 vendor；自己生成 SHA256SUMS 只能记录已下载内容，不能证明它正确。

以下每行原始 URL 的前缀 U=`https://cdn.jsdelivr.net/gh/mrdoob/three.js@dev/`（浮动来源），建议固定 URL 前缀 P=`https://raw.githubusercontent.com/mrdoob/three.js/7e89746a687bb88271253698fa108b1dd59825d0/`。URL=前缀+路径。three.module.js 行是 npm 构建来源，不是原始 import map 请求。每行本地实测路径=`node_modules/three/`+路径，建议 vendor 路径=`vendor/three/`+路径。均 MIT；运行代码以内联形式进入 Assets/City/index.html，独立 JS 文件不进入 IPA；改变版本可能影响画质。大小/哈希均实测 npm 0.187.0 原文件。

|路径|bytes|SHA-256|直接模块依赖（相对包根）|
|---|---:|---|---|
|build/three.core.js|1474799|613e370f76638fdef83926642bf256dc9615684922de1ce1f63a8583e5d78578|无|
|build/three.tsl.js|1065544|d8f3cdb8b85b799a5631bd9a8d77e185d88ce1eb1bb051f48b332728a5423e3f|build/three.core.js|
|build/three.webgpu.js|1350894|eafead3154ec06093f3108bddceab360f048a6fcebd7c085d5aae0ab5404bd25|build/three.core.js, build/three.core.js, build/three.tsl.js, build/three.tsl.js|
|examples/jsm/utils/BufferGeometryUtils.js|39153|7bda2a8ba836b2bcf67cb938d4b9e1bb5d1b1bc616817103ed858c0b58296ce7|build/three.webgpu.js|
|examples/jsm/tsl/utils/RNoise.js|1499|a235650eba39528ff10f987c497552c65a3affc4633591f34aae24b4ae98a20b|build/three.tsl.js|
|examples/jsm/tsl/utils/SpecularHelpers.js|12322|55b5b399aa03e5b384dee384a57e8bcc17372a1c200ccf11634ac3317f9b5bed|build/three.tsl.js|
|examples/jsm/tsl/display/boxBlur.js|2748|fa6f4ce3c9b1205fa3cc8a9da7783e57405402b6aa62a4bd984a8b0ac5ded115|build/three.tsl.js|
|examples/jsm/tsl/display/ImportanceSampledEnvironment.js|16658|bdc3178097fef93fb5f55e46658e85b3762028964b0b617b10ba58b79cf841d9|build/three.tsl.js, build/three.webgpu.js, examples/jsm/tsl/utils/SpecularHelpers.js|
|examples/jsm/tsl/display/SSRNode.js|46020|3f59131d1682a9f0738e7e84060d526286c43566df141239d11401e87a8d2480|build/three.tsl.js, build/three.webgpu.js, examples/jsm/tsl/utils/RNoise.js, examples/jsm/tsl/utils/SpecularHelpers.js, examples/jsm/tsl/display/boxBlur.js, examples/jsm/tsl/display/ImportanceSampledEnvironment.js|
|examples/jsm/tsl/display/BloomNode.js|17230|e7a39bf41581b5ada6463dfd2e571c6fff27648e459cc0d7fd13d64bbcf0f6ea|build/three.webgpu.js, build/three.tsl.js|
|examples/jsm/tsl/lighting/ClusteredLightsNode.js|30391|b630754af89855a58daf082a3ca677007b1089912de61a3bdeb68c38c3da3c04|build/three.webgpu.js, build/three.tsl.js|
|examples/jsm/lighting/ClusteredLighting.js|4240|28d00d4a745a8927d7e0f0d8664d94d23d98ffea120ff54183b40973be45bf17|build/three.webgpu.js, examples/jsm/tsl/lighting/ClusteredLightsNode.js|
|examples/jsm/objects/SkyMesh.js|13456|64804362f468a70d5d0283161241d85ef5c47fa1944ca916542a04217c3ebe64|build/three.webgpu.js, build/three.tsl.js|
|examples/jsm/lights/SunLightShadow.js|9326|fd3ecd1e7d426813607f2829a1f767c0473ddbf3b3507d1cc9cca888a6839e31|build/three.webgpu.js|
|examples/jsm/lights/SunLight.js|2203|580a50687031518ea66e4b0cb85884d657d2f7dc72d38e64e6c874d51f5aa2eb|build/three.webgpu.js, examples/jsm/lights/SunLightShadow.js|
|examples/jsm/lights/SunShadowNode.js|8825|3e5e7f347c49f59b946b6958f2b88863fc7ee38fd6b992917f4a6c2f2190654c|build/three.webgpu.js, build/three.tsl.js|
|examples/jsm/lights/SunLightNode.js|1148|d64be448da7631e35c8382b4b80906326613739f4891301820886bddaaf9c337|build/three.webgpu.js, build/three.tsl.js, examples/jsm/lights/SunShadowNode.js|
|build/three.module.js（仅 npm）|658900|104f56145899722094556490d787aae0617cc2fc3382f31df02d724ea1aee341|build/three.core.js|

### 固定、许可与预下载方案（待集成，不自动实施）

优先继续使用 package-lock.json 的 three=0.187.0、esbuild=0.25.12 和平台 esbuild 包，保留 registry SHA-512 integrity；在有网构建准备阶段预下载完整 npm tarball，按上面 SHA-256 验证，并把 LICENSE 和依赖清单保存在构建缓存/第三方通知中。离线构建从完整 npm 缓存执行 npm ci --offline，随后 bundle；本轮未测试空网 npm ci。开发构建用的 Node/esbuild/平台 binary 不进入 IPA，不能误列为游戏运行缺件。跨平台缓存须包含对应 macOS/Linux 架构的 esbuild 可选包，不能把 Linux 缓存称作 iOS 构建全套缓存。

若采用手动 vendor，仅从一个已验证 commit 拉取整个 17 文件闭包及 LICENSE，先验证预审哈希、保持相对路径，写入临时目录，全部成功后原子发布；用与原作相同的 bare import 映射，不允许静默跳过失败文件。LICENSE 不在 JS 导入闭包但为再分发必需。若日后恢复精确演示引擎，整套重新计算闭包、锁文件和哈希，再做完整 GPU/视觉回归；不把当前 dev 作为未经批准的修复。

## B. 完整离线资产分类和网络行为

1. **编译地理数据所需、游戏运行不读的 GIS 原始数据**：tools/data 的 7 个 JSON 总计 14,775,021 bytes（含查询文件的 tools/data 总计 14,777,547 bytes）；q_*.overpassql 为其查询源。build-geodata.mjs/geo-*.mjs 使用 fs 读取本地 JSON，输出 js/nyc-geodata.js；常规 build:offline 已消费这个输出，无需每次重新运行 GIS 生成。原始数据不进 IPA，不能把这些字节省掉称为缺失世界。城市四个外围区本身就是程序化表现，不等于从高精度原作删掉了模型。
2. **已内联资源**：50 个 bundle inputs、CSS、Runtime/mobile.css、Runtime/bridge.js；图形/广告牌/路牌/树木纹理用 Canvas/DataTexture，环境/天空为程序化 PMREM；音频为 Web Audio 合成，不需外部音频文件。现有 HTML 5,457,644 bytes，SHA-256 `9cd5685b83b517545f84ebbca04563129ea6d64405db76bb9242539f7a12fdc0`，复建与 Assets 完全相同。五区 JSON 是辅助本地边界数据，游戏绘制直接使用内联 nyc-geodata。
3. **原作远程、当前被移除的字体**：Google Fonts CSS/Inter/Overpass 未随当前 Assets 打包；代码仍请求 font-family，系统 fallback 会影响排版、Canvas 广告牌/路牌字形。JetBrains Mono 也在 Canvas 字体列表中，但原作没有该字体下载定义，属于原作已有 fallback，不应虚构成丢失资源。恢复字体前需决定等待 document.fonts.load 的时机并重建相关 Canvas texture；只加字体文件未必能修正首轮生成的广告牌纹理。字体差异不是城市整体白屏证据。
4. **已确认会让当前游戏运行自动访问外网的缺件**：本轮未发现。main 场景/Runtime 无 fetch/XHR/WebSocket/动态 import/Worker 网络调用，无外部图片/音频加载。bundle 中 Loader 基类、文档 URL、XML namespace、data: SVG、GIS 的 website/image 元数据和 GitHub anchor 不等于实际下载。项目源码/依赖图检查覆盖 imports、CSS url/@import、script/link/img/source/iframe 等引用；静态零发现不是网络抓包结论。

WKNavigationDelegate 当前只限制页面导航，不等于阻止 HTTP(S) 子资源。build-offline 的正则检查有覆盖盲区，单个 outfile/metafile 不能证明离线真机通过。完全离线要求 PR #11 的 CSP/native blocker 加真实设备网络取证，不能依赖“资源都打包了”的声明。

### 原作完整来源与本地数据清单

以下 URL 使用不可变源码 blob 取证：Ucity=`https://raw.githubusercontent.com/mrdoob/slop-newyork/596fdc4b1b0131164d01c2a9727ab8c3beda1f87/`，原始 URL=Ucity+相对路径。原始 GIS 的采集服务：DCP `https://data.cityofnewyork.us/resource/gthc-hcne.json`、CSCL `https://data.cityofnewyork.us/resource/inkn-q76z.json`、Parks `https://data.cityofnewyork.us/resource/enfh-gkve.json`；具体历史请求查询参数无完整可验证记录，不能编造。OSM 使用 tools/overpass.sh 的三个 interpreter endpoint（overpass-api.de、lz4.overpass-api.de、z.overpass-api.de）和对应 q_*.overpassql；它们仅用于数据准备。URL 字段里的景点网站/图片不在运行时读取链上。

本地路径为 Engine/Scene/+相对路径。下面哈希是附件原始字节；main 已审核修改的六文件不能沿用原始哈希，当前城市图另见下文。MIT 指源码许可证；GIS 单独标明 NYC 条款/ODbL，最终 attribution 仍需发布审计。

|相对路径|原始 bytes|原始 SHA-256|用途/IPA/画质|
|---|---:|---|---|
|.gitignore|10|cf237c7aff44efbe6e502e645c3e06da03a69d7bdeb43392108ef3348143417e|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|LICENSE|1064|4055bb326062de5f065b294022ebdc54cdcc3954f8499d4f1d19b8c86a4dd7e8|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|README.md|715|e7d855ccc15cbb98ea256aac30cbf13d65e548e73b94b31e7c29b61914ac2542|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|css/style.css|33978|a9e8c9f1bd3969b01fc1636380e2724477891ec9bde531b5dbe06df4508f8546|DOM/CSS；变换后进IPA；影响UI/视觉；MIT|
|index.html|23418|80205634add0a5efdc5bf76dc7932c7ac6a760309c46b7b996bfa0f9d778ea44|DOM/CSS；变换后进IPA；影响UI/视觉；MIT|
|js/actor-models.js|89592|c6c3168c0a9fd3db2e85f1f6885b36ca32ff0d4ce5f2f4e6de816a6f062a74c3|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/audio-acoustics.js|4154|aed776c5ef552c80363df90e3df4464a3406e136caa9f02c10306d883463fe11|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/audio-events.js|22495|9eb034f6a18d97d9b50c842f3e0605a92bf0845e699ddf92d445ed7351d50db8|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/audio-sources.js|10289|38d5ac3886fc41fd44988f483a304355784f61379298716fed06b08efc895ca5|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/audio-synthesis.js|29272|aef4590069c8bc37bcd57e089b909b20f19aa3fdb100b26814cc39d9bb5a9a00|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/audio-system.js|24395|933cc201a7c68caafeabe00daa24cdf226dd89abe9499e0914b4c163e9930f87|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/boroughs.js|167396|819435d55fb3833596b78b8c9d8e88c2c66ed93b2fd82728a2871050484ebfbd|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/buildings.js|113862|b6c19649f6f62a6cf3f83677606f479ca9d0225b9302d097caae736357f13fb3|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/cameras.js|15411|edb0304fe572215d4b7402998089b0da1b7242d55b4b0ad126b199d9e1db579b|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/city-config.js|41112|009bae186d249a383093d68a101f20776b30798169e482ba7f144a73e259cbce|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/city-grid.js|180556|b4a58caa954fb599452d29a306d67be67ee1abb86f06690f51bb07799c94591f|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/controllers.js|49014|24d4fb7cc0a6537200756c37dbceee51b1e7a0fd70013ac99c5705391ef87650|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/fire-escapes.js|10388|6dee3e3f5b9bb707ffcef1172bf6fa5b4ee4381996d7d1644cd4ea215efed82a|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/gamepad-controls.js|6260|ec3d4c39e7f4ba5f2303bebb2750028b4c3532700feb7762880b657081922b45|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/landmarks.js|40087|3639f3fc21b6d79691dd5c99a4cf90fcb9bc9addc7a440e30c93d291089283f0|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/lighting.js|12051|e0780f2010faaf3a87fd1c4fe2d57112ed938c035138f49aad39ac5f1333b3ee|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/main.js|32657|e4b99b45d2116eac96514337c8d243f92250150325f534af4a50da2fe7a4b671|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/nyc-geodata.js|1132360|ab825a1008a7d0bf3dfe4d5bcb731e05347b846a1236fe63e4c3fb0ea028e014|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/nyc-map.js|48762|124799814e709ea3f9c30468977cdd53dfcbc67a21dee14eb21f9cefd0020549|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/pedestrian-routes.js|6667|1fb18c516077a7980080a8bfae0cb863d67ae7e272b3caf149b8356c0c8c6062|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/pedestrians.js|62152|55dbb2c8a0369cda28a010f0b3bebcaa88fa189d5c47b5d161ba47e8a840e6df|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/post-processing.js|3971|ec3c54db502991e8c3bcf47a774d261a3f3ed95deca59edc1d202f22397f06fb|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/road-network.js|54210|796f825866154829dae6fa160b76aab2621262ac2b0a8e236e532fbef1cb3b2e|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/road-paint.js|8961|4d90a7027f6e8c540ba986a4dcff3cf094651c526e47c4bff1bbf3d2184cd17f|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/scene-culling.js|14563|e065afacd9a51596bd300e8e86a2604c4c2d98399ce771cb4f70a37d0525e226|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/street-details.js|53527|e7a638da03b215d45d49b6ff1f0588941fb8b89ad795078439a4de312556ec26|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/touch-controls.js|7244|f67bc7fbb961dfeec2354df60da1ca913c8de164b4f51ecf7acf6ad60acc0f48|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/traffic.js|108040|c9b5e2eec9ac556c3f2b1274bd9db9a062b413fc73dbf0a378b92a125c204bb0|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/trees.js|45089|a9856fa4702d055f4d11c2877c2c68d7a85835f8bd5582f8a88c74e4f4cd23f6|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/tsl-materials.js|140811|07b064b2bb51cb04507027eebbe18c46d4f806fd3efceeb053db3aea4eef6ed7|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|js/vehicle-lights.js|1357|3e495c8700f1bb851e356431f2f5770435cb19e7dd0aeb805280d4ebba5c0d82|场景/合成材质/合成音频/地图；以内联代码进IPA；可能影响画质；MIT|
|tests/boot.test.cjs|2365|a7d9db78e081b588330edb48601c25b62e361fdb785ba2845d03fc848d39870c|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/cameras.test.cjs|9776|ef2b258a79bf87d4765591c36dfd4a28a076a42e65d1a07550e5730e856ea438|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/controllers.test.cjs|23629|04fc52dd1cd3c12b3cbd0ae177d5b17876fcedae11a58c37f3c6a619a8eeb561|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/facade-projection.test.cjs|7336|9adf98c9b4a29a99e3fbc60141cde6762d84656dc5b60a77a6318e48c67a9d0e|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/geodata.test.mjs|1483|1c468d3e7c169b1651929d71177df9250ffe66c4398d8e75cd4ae020d311861a|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/helpers/module.cjs|1983|3bff26cdbf4b238077e069794f7d95a538382e045ea993d7cd52d9a571d81457|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/nyc-map.test.cjs|8523|f47af16cd3fb2fdf9f9df4df4f4b09826fb2a90c41deb8545da9353fc4d9b3fc|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/overpass.test.mjs|3350|19c9e026875197d97c99275a05b2e4b09bf22959ffde6bf496eabd4f92b8d4bd|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/smoke-texture.test.cjs|2370|d5d16eebf6c3fc61f9a0a7212f819ec8b7bebdccbfebebc11ccac7527759af2a|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/teleports.test.cjs|3947|1460f7dbbca74aa9b3d9bab9e14a09c1d1c5c10bdb6738486bce7125bed010c5|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/touch-controls.test.cjs|10218|42db2d1b9659088e3102cdc0b18a64aca31e4605318d8f0d501238fd054cd024|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/traffic-performance.test.cjs|4408|11e48c6b7903da2d40999e25034f1053879ab8ab8cf99fa6e84619fa7ca39788|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/traffic.test.cjs|10386|e3e0a3cee7df74491b0bf5f01856d2c28b9f42f8cedd55225448507570f9f2b9|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tests/vehicle-lights.test.cjs|4451|2fb5e22bcccc3b846274fafa408277ff61437dcc842f0a8f6eee5edd88169a27|许可/文档/测试；非运行输入；不直接影响画质；MIT（数据除外）|
|tools/benchmark-pedestrians.mjs|5325|65adf6e48b5b659dfce993a0464def092c8ca8484cb890cda448b1d90019e79a|数据构建工具；不进IPA；再生成时可能影响几何；MIT|
|tools/build-geodata.mjs|13831|0b66aae0d25c8d737be622caaa6357bc1ba70439a19acae10c762db2ea7cedf2|数据构建工具；不进IPA；再生成时可能影响几何；MIT|
|tools/data/cscl_manhattan.json|6254803|a6fafdfb67edebcf3a0360143987d36c918caf9e4aaa53ced753ddd63f5a7c32|GIS/查询；不进IPA；仅再生成时影响几何；NYC Open Data 条款|
|tools/data/dcp_boroughs.json|3167672|7aa44d9fb611f2f518a226ff994a6516a261a8ce982ccf1e7b37d663687f443c|GIS/查询；不进IPA；仅再生成时影响几何；NYC Open Data 条款|
|tools/data/nycparks_manhattan.json|1377354|869b63ced59f9a8f227885f9ad56b0c6d89d4a6bd7618d8de1cd6b27e1486f34|GIS/查询；不进IPA；仅再生成时影响几何；NYC Open Data 条款|
|tools/data/osm_centralpark.json|2342460|7ffbae522c08a288ac15b75c7abffdb497c8e5461d3b38c71db0733dd7227367|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/data/osm_coastline.json|1111254|c32157a41ecfdc1c2e90fc8b35a3628f68641f8179aec842ea5b6fc3a027ac31|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/data/osm_landmarks.json|86909|23fc23ee9683d448ce2673e1a02486978222879020b6566bee0c82043ef0f0cd|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/data/osm_piers.json|434569|9d30bd7352e916632c4dac53ff15fdd9fcb8c14986896477d0942f864d1721f5|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/data/q_coast.overpassql|97|8d4660e635cd9f009be17053315adab9743ad61996c8c31d14f6cbe04f6995ca|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/data/q_cp.overpassql|597|96ae19ea01f27841477ebadf9b110d93d27e2337b43fbd0e2289a4006ce8b2b2|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/data/q_landmarks.overpassql|1679|5a32a1f731fa007d0240cf29be31ace0cbf4e25abe2b1eabd0dd66001d8422d9|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/data/q_piers.overpassql|153|118b1d0e2d6eef23ccfe947ce5b2616f80db1cc2f2992fed5f2cadf1fbb247f9|GIS/查询；不进IPA；仅再生成时影响几何；ODbL|
|tools/geo-base.mjs|20881|ebe1cd4a172948746c9dc7f60e9cc96f24d187121c98853bc2f8bc81c1f03ab7|数据构建工具；不进IPA；再生成时可能影响几何；MIT|
|tools/geo-blocks.mjs|20222|68886a1e51b598e85b468a85274d987ec46359b11098e14e328bdc0ed761cd0a|数据构建工具；不进IPA；再生成时可能影响几何；MIT|
|tools/geo-extra.mjs|12116|10fe89a35a1bb88752719f695b2d1256ac80af15150f01548c53e738370d242b|数据构建工具；不进IPA；再生成时可能影响几何；MIT|
|tools/geo-roadgraph.mjs|3886|30657a8f3aa64a6fd0216bd9a06aa6f8d7c33c2792addaea38b02dd8c575e4e2|数据构建工具；不进IPA；再生成时可能影响几何；MIT|
|tools/geo-streets.mjs|7716|49bd0434208fd73fb731b4d74fbec98abba58b4102dbbf83a097dadd2beabf55|数据构建工具；不进IPA；再生成时可能影响几何；MIT|
|tools/overpass.sh|1445|e0beeb418ac2807957742d48af0eabc2730cf4b28d07fc1c236303e00b19addb|数据构建工具；不进IPA；再生成时可能影响几何；MIT|

### main 当前运行资源 SHA-256

以下只列实际构建图中的 32 个城市 JS 加 wrapper/样式、pinned HTML 和五区文件；URL 为本仓库可信 main 的 `https://raw.githubusercontent.com/Righteous1776/VeilLink-NYC/09e33f4196b58a999873f237249b6a076d075f59/`+路径（原始上游对应关系见上一表）。JS/CSS 以内联形式进 IPA，Assets 作为资源进入；MIT 源码，地理输出含 NYC/OSM 条款。未提供实际 IPA，本轮“进入 IPA”指 project.yml 配置及 PR #11 既有证据，非本轮二进制重新验证。

|路径|bytes|SHA-256|
|---|---:|---|
|Engine/Scene/js/post-processing.js|3971|ec3c54db502991e8c3bcf47a774d261a3f3ed95deca59edc1d202f22397f06fb|
|Engine/Scene/js/nyc-geodata.js|1132360|ab825a1008a7d0bf3dfe4d5bcb731e05347b846a1236fe63e4c3fb0ea028e014|
|Engine/Scene/js/city-config.js|41112|009bae186d249a383093d68a101f20776b30798169e482ba7f144a73e259cbce|
|Engine/Scene/js/tsl-materials.js|140811|07b064b2bb51cb04507027eebbe18c46d4f806fd3efceeb053db3aea4eef6ed7|
|Engine/Scene/js/city-grid.js|180556|b4a58caa954fb599452d29a306d67be67ee1abb86f06690f51bb07799c94591f|
|Engine/Scene/js/boroughs.js|167396|819435d55fb3833596b78b8c9d8e88c2c66ed93b2fd82728a2871050484ebfbd|
|Engine/Scene/js/landmarks.js|40087|3639f3fc21b6d79691dd5c99a4cf90fcb9bc9addc7a440e30c93d291089283f0|
|Engine/Scene/js/fire-escapes.js|10388|6dee3e3f5b9bb707ffcef1172bf6fa5b4ee4381996d7d1644cd4ea215efed82a|
|Engine/Scene/js/buildings.js|113862|b6c19649f6f62a6cf3f83677606f479ca9d0225b9302d097caae736357f13fb3|
|Engine/Scene/js/trees.js|45089|a9856fa4702d055f4d11c2877c2c68d7a85835f8bd5582f8a88c74e4f4cd23f6|
|Engine/Scene/js/street-details.js|53527|e7a638da03b215d45d49b6ff1f0588941fb8b89ad795078439a4de312556ec26|
|Engine/Scene/js/road-network.js|54210|796f825866154829dae6fa160b76aab2621262ac2b0a8e236e532fbef1cb3b2e|
|Engine/Scene/js/pedestrian-routes.js|6667|1fb18c516077a7980080a8bfae0cb863d67ae7e272b3caf149b8356c0c8c6062|
|Engine/Scene/js/vehicle-lights.js|1357|3e495c8700f1bb851e356431f2f5770435cb19e7dd0aeb805280d4ebba5c0d82|
|Engine/Scene/js/actor-models.js|89592|c6c3168c0a9fd3db2e85f1f6885b36ca32ff0d4ce5f2f4e6de816a6f062a74c3|
|Engine/Scene/js/pedestrians.js|62152|55dbb2c8a0369cda28a010f0b3bebcaa88fa189d5c47b5d161ba47e8a840e6df|
|Engine/Scene/js/traffic.js|108040|c9b5e2eec9ac556c3f2b1274bd9db9a062b413fc73dbf0a378b92a125c204bb0|
|Engine/Scene/js/road-paint.js|8961|4d90a7027f6e8c540ba986a4dcff3cf094651c526e47c4bff1bbf3d2184cd17f|
|Engine/Scene/js/controllers.js|49014|24d4fb7cc0a6537200756c37dbceee51b1e7a0fd70013ac99c5705391ef87650|
|Engine/Scene/js/touch-controls.js|8281|d59ef8610d3fab0b3ff6dc763d8959bc16cbf1f3f0f2e00bd8e4c9fc8dcc3f70|
|Engine/Scene/js/native-game-contract.js|3885|3762c0c3c817dafef1a5de5ef422b518725bc7bd207b28369333b9f258ce0a8b|
|Engine/Scene/js/gamepad-controls.js|6260|ec3d4c39e7f4ba5f2303bebb2750028b4c3532700feb7762880b657081922b45|
|Engine/Scene/js/cameras.js|15411|edb0304fe572215d4b7402998089b0da1b7242d55b4b0ad126b199d9e1db579b|
|Engine/Scene/js/lighting.js|12051|e0780f2010faaf3a87fd1c4fe2d57112ed938c035138f49aad39ac5f1333b3ee|
|Engine/Scene/js/nyc-map.js|48762|124799814e709ea3f9c30468977cdd53dfcbc67a21dee14eb21f9cefd0020549|
|Engine/Scene/js/scene-culling.js|14563|e065afacd9a51596bd300e8e86a2604c4c2d98399ce771cb4f70a37d0525e226|
|Engine/Scene/js/audio-synthesis.js|29272|aef4590069c8bc37bcd57e089b909b20f19aa3fdb100b26814cc39d9bb5a9a00|
|Engine/Scene/js/audio-events.js|22495|9eb034f6a18d97d9b50c842f3e0605a92bf0845e699ddf92d445ed7351d50db8|
|Engine/Scene/js/audio-sources.js|10289|38d5ac3886fc41fd44988f483a304355784f61379298716fed06b08efc895ca5|
|Engine/Scene/js/audio-acoustics.js|4154|aed776c5ef552c80363df90e3df4464a3406e136caa9f02c10306d883463fe11|
|Engine/Scene/js/audio-system.js|24395|933cc201a7c68caafeabe00daa24cdf226dd89abe9499e0914b4c163e9930f87|
|Engine/Scene/js/main.js|36738|68a11fc411b0a60af0639a0b71351e52c4a1181773be5008f5947ce58e0cfe95|
|Runtime/mobile.css|4943|354b7eb2159725b0a852af37235b1e9d6ca1367e4789d99d990dd2e1b82958c8|
|Runtime/bridge.js|1329|e07405d2c6a3fb6479df6bd592b61de4f744585f9337c73801e77a720e7c6c7e|
|Engine/Scene/css/style.css|33978|a9e8c9f1bd3969b01fc1636380e2724477891ec9bde531b5dbe06df4508f8546|
|Assets/City/index.html|5457644|9cd5685b83b517545f84ebbca04563129ea6d64405db76bb9242539f7a12fdc0|
|Assets/NYC/Boroughs/bronx.json|66308|e5adc687105e3d80195960d966f17e4cd3d094a69ea6353ee4602223bbd9c7e2|
|Assets/NYC/Boroughs/brooklyn.json|90668|4b3a2bd67ab4c2d7297068ac30dc951e0e2721a80ebc1a45d6d7a28769bf3c75|
|Assets/NYC/Boroughs/manhattan.json|30142|7603e9fd5df898f398ffe2c76c5d21fc332b9634a7523d6bd076bfcf3e6715b9|
|Assets/NYC/Boroughs/manifest.json|2819|f9c163f124153d06fac05d144bb1b30f6133554f69f2f819bb9dc9644511c4d5|
|Assets/NYC/Boroughs/queens.json|105743|ac1efef42e61d1b5488322a89f68c4471fb7c9b110137683fe7fced48641d266|
|Assets/NYC/Boroughs/staten-island.json|38573|8144c74b0f5573aa643cd907fefa26e3886f259830ef6579cc6ab1c307484945|

### 可固定字体候选（不是精确演示字体响应复原）

审计时实际下载原始 Google CSS URL（&amp; 解码为 &），无浏览器 User-Agent 的响应为 7 个 TTF（Inter 400/500/600/700/800、Overpass 600/700）。其他 UA/日期可能返回 WOFF2/子集/可变字体，因此这些候选不能冒充视频缓存。CSS 保存于隔离目录 fonts.css，SHA-256 `b0255b038233d721f6aff217acf6808dbe7a1f2201f2c9ef6c1a59721a6cab71`；所有 URL 已实际下载并测量。建议路径 Assets/City/fonts/+文件名；现有仓库与 IPA 配置未包含它们；会影响文字外观，不是黑屏修复。Inter 和 Overpass 官方 OFL.txt 本轮读取，均 SIL OFL 1.1，保留各自 copyright 和许可证；发布前核对具体文件来源及字体保留名称要求。

|原始 URL|候选本地文件名|bytes|SHA-256|
|---|---|---:|---|
|https://fonts.gstatic.com/s/inter/v20/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuLyfMZg.ttf|UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuLyfMZg.ttf|324820|1b08e7fc267a5c7e1d614100f604b83e7e8a0be241f0f288faa2b3ac93a683ba|
|https://fonts.gstatic.com/s/inter/v20/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuI6fMZg.ttf|UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuI6fMZg.ttf|325304|8c883f63b2c4157d997319f2c8bc6995ed4357ef371940d31ca159004a4aae63|
|https://fonts.gstatic.com/s/inter/v20/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuGKYMZg.ttf|UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuGKYMZg.ttf|326048|e7a1aaf7eda9f2fad4131725fa556265ec75ca7b2d756260173a040363e8d4f7|
|https://fonts.gstatic.com/s/inter/v20/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuFuYMZg.ttf|UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuFuYMZg.ttf|326468|b37284b5701b6b168dfc770aa1a4ac492106422fd3ba76bc7641e37434e8019c|
|https://fonts.gstatic.com/s/inter/v20/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuDyYMZg.ttf|UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuDyYMZg.ttf|327324|eec66af7f2337bd34fe6e801cf92ededcb57a20c0d7bc40a61d4eefcbe3dd40c|
|https://fonts.gstatic.com/s/overpass/v19/qFda35WCmI96Ajtm83upeyoaX6QPnlo6IvTrOQ.ttf|qFda35WCmI96Ajtm83upeyoaX6QPnlo6IvTrOQ.ttf|164012|da55b4868f78018727b87cd3668bb6fd52b62dd28813a47a53d856568347039d|
|https://fonts.gstatic.com/s/overpass/v19/qFda35WCmI96Ajtm83upeyoaX6QPnlo6G_TrOQ.ttf|qFda35WCmI96Ajtm83upeyoaX6QPnlo6G_TrOQ.ttf|164488|601f5c9bfabd52718bd1c6da7364514978e5bdea78be6ffbc53f4968e9cddeb4|

## C. 白屏/黑屏：分层证据

**已复现/已验证的事实**：附件脚本 SHA 错误、九文件依赖闭包不全、字体未内置；这些不等于已复现 iOS 黑屏。本轮没有 iPhone/iPad 或 IPA；用户报告及 PR #10 记录的空白截图是既有故障线索。隔离 HTML 复建成功只证明资源链可打包。Chromium 是 Linux 软件 GPU，不能代替 iOS 15 WebKit。浏览器结果见 TEST_PLAN。

**静态代码推断（按优先取证顺序）**：

- `Apps/NYC-iOS/NYCWebView.swift` 用 Bundle.main/City/index.html + loadFileURL，read access 仅 City 目录，适合单 HTML；未实现 didFail/didFailProvisionalNavigation/webViewWebContentProcessDidTerminate，early JS parse error 与进程崩溃没有原生报告。页面失效时 SwiftUI 按钮仍能出现。未观察日志前不能断言是路径错误、语法错误或 GPU crash。
- `main.js:48–71` 在 iOS 15/16 由 document-start flag 明确 forceWebGL，其他情况依据 navigator.gpu 是否存在选择。存在属性不证明 requestAdapter/device 能用；r187 WebGPURenderer 有自己的 init fallback，实际分支仍须日志确认。`await renderer.init()` 有末尾 initApp.catch，不能误称为完全没捕获；但仅写 console 和 DOM 状态，未桥接原生。脚本解析失败发生在 initApp 之前，catch 无法捕获。
- `lighting.js` 在 renderer.init 后构建天空、级联阴影、PMREM；`main.js:196–234` 配置三附件 MRT、half-float 后期与 SSR/Bloom。WebGL2 上要测 MAX_DRAW_BUFFERS/COLOR_ATTACHMENTS、float renderability/filtering、MRT blend、MSAA/resolve、纹理/UBO/TF 上限及 framebuffer complete。GLSL 编译、program link、GL errors 可能只输出日志而不抛 JS exception。不能只检查 getContext('webgl2') 就宣布 TSL/SSR 通过。
- `main.js:642–713` 在注册动画循环前 await precompileShaders。最开始 scene.visible=false 后 renderPipeline.render，虽称“空帧”，仍初始化后期资源/图形管线，失败会早于地图动画和真正首帧。COMPILE_POOL=16 共享 renderer 的 compileAsync 状态，代码自己注明 task/microtask 重入约束；16 路并发可能增加内存或放大状态竞态，但未真机复现。单任务 catch 仅 console.warn，后续 warmup 再编；卡住的 Promise 不会进入 catch，且没有时限。不得直接修改并发数或取消预编译当作已证实修复。
- `main.js:726` 后才 setAnimationLoop，mapSystem.update 在同一循环中；所以城市与小地图同时缺失，可以由同一早期启动阻断解释，无需推断地图资源也漏了。
- 首轮 warmup 临时关闭多对象 frustum culling，再额外 render 两次，可能形成 GPU/内存峰值；循环内 throw 不由 initApp.catch 持续覆盖。WebGL ready 路径使用 Promise.resolve，没有 GPU fence/呈现确认；WebGPU queue rejection 也被吞掉。nativeGameHost.ready/NYCGameBridge.ready 只证明 JS 消息到达，不能证明屏幕像素已呈现。原生 HUD 出现本身更不证明 ready。
- reversedDepthBuffer=true 若缺 EXT_clip_control，r187 WebGLBackend 会警告后转为普通深度；lighting.js 已检查 renderer.reversedDepthBuffer 修正天空。不能把请求参数当作硬件实际状态。
- 现有阴影 tile 通过 WebGPU device.limits 取值，WebGL 没 device 时固定以 4096 判断，走 tile=2048；WebGPU 限额≥6144 时 tile=3072。这是**现有代码的后端视觉差异**，须向 Owner 披露；本轮没有新增该差异，也不批准进一步降低阴影。不能仅凭注释“4096 shadow”作显存预算。高分辨率 MRT/SSR/Bloom、PMREM、几何与 16 编译并发都可能触发 iOS WebContent/GPU 进程异常，需要 jetsam/termination/context-loss 证据。

**待真机假设**：WebGL2 扩展/TSL 编译失败、PMREM/MRT/SSR framebuffer 问题、compileAsync 停滞/并发状态冲突、首帧 GPU 峰值导致进程终止，均是候选；网络缺失、文件缺失、版本不兼容也必须依日志检验，不能凭截图挑一个宣布根因。优先采集精确失败阶段，再做保质的最小修复提案。

## D. 电脑版画质对照矩阵（视频未提供，全部未验收）

|视觉项|源码核验位置/已知行为|下一步对照证据|
|---|---|---|
|建筑密度/远天际线|buildings、boroughs、landmarks、scene-culling；完整原始源保留|相同坐标/高度/朝向/FOV 与建筑计数，近远景截图|
|时代广场广告牌/霓虹|tsl-materials、street-details、landmarks，Canvas 文案与发光|同机位昼夜录屏；字体加载与纹理生成时序|
|车流/行人|traffic、pedestrians、controllers；程序化实体|固定模式、位置、随机条件，连续片段对比密度和运动|
|夜间窗光|buildings/tsl-materials 与时间 uniform|midnight 同坐标截图和变化片段|
|道路反射|TSL MRT + SSR + mask；resolutionScale=.5、quality=.25|WebGPU 与 iOS WebGL2 同湿润/时间预设录屏、附件输出/GL 错误|
|阴影|SunLight/SunShadowNode 两级联；2048/3072 后端差异|同太阳方向/距离截图，实际 atlas/capabilities/阴影边缘|
|昼夜|LightingSystem 四时间预设；UI/原生控制|golden/midday/twilight/midnight 切换，曝光/灯光/天空一致|
|天气/雾|FogExp2 与程序化云；未证明有独立雨雪天气系统|需视频标出真实天气表现，不捏造已有功能|
|直升机视角|controllers/cameras 与完整地理边界|同高度航线、FOV、速度、远距离可见物和稳定性|

当前保留原值：pixelRatio=1；SSR scale=.5、quality=.25、maxDistance=42、thickness=.85、intensity=.50、blurQuality=1；Bloom scale=.5；ClusteredLighting(256,32,28,48)；COMPILE_POOL=16；以上在原始上传 main/post-processing 中相同，不是本次新增降级。原始值/本次修改值/差异/回退：本次无修改，N/A；现有阴影后端差异已单独说明。未来调度、字体、后端版本或 shader 修正均应附原值/新值/视觉差异/回退 commit，不关闭反射、阴影、材质或缩减建筑掩盖问题。

## PR #10 / #11 集成建议

本提案 NO_PATCH 与两者没有产品代码文本冲突。PR #10 head=9efab9a57de1eb0b149fc356d0b780e1fa9da3e5；#11 head=60e46eb36e369cbebbf8377382a6dcab2c9952cb；均读取了 metadata、六文件提案及 patch，不把提案内的 PATCH.diff 当已应用。

建议由 Governor 单独集成 #10 的 document-start JS 错误/原生 navigation/termination/stage 诊断，再整合 #11 的 CSP/native 网络阻断；两者都动 NYCWebView.swift 和 Scripts/build-offline.mjs，必须逐 hunk 合并，不能互相覆盖 bootstrap 顺序。确保离线策略成功安装后才 loadFileURL；诊断先于大脚本；CSP 允许实际使用的内联脚本/样式和本地 data/blob，保持 connect-src none。CSP 无须为不存在的外网资源放行；如果恢复字体应允许本地字体并测 Canvas，不能意外阻断它。

#10 现有 WebGL2 probe 是能力初筛；需确认临时 context 被释放，不能把探测引入的 context 压力误诊成引擎失败。诊断还需 shader compile/link/GL errors、丢失 context、precompile 每任务/池状态、第一帧提交与实际显示分离。#11 限网不修复 GPU 故障，字体缺失也不会因 CSP 自动恢复。不得先合并 Inbox 就声称源码已修复；只有后续授权的 integration PR 才能应用补丁并再生成资产。

下一步唯一建议：在 Owner/Governor 授权的集成分支整合 #10/#11 的诊断与离线约束，保持完整场景和参数，取得 iOS 15 真机失败阶段及飞行模式网络/像素证据，再决定修复。此轮不申请 IPA 或签名操作。

## 构建工具预下载附表

以下均不进入 IPA、不直接改变场景画质；esbuild 及平台包为 MIT。仅 Linux x64 npm ci 本轮实际安装测试，两个 Darwin 包仅预下载/哈希，不代表 macOS 构建通过。其他平台可选包以 package-lock 为准，不是当前 Linux 或 macOS 构建必需。

|用途/版本|原始 URL|隔离本地路径|bytes|SHA-256|
|---|---|---|---:|---|
|esbuild@0.25.12|https://registry.npmjs.org/esbuild/-/esbuild-0.25.12.tgz|/workspace/scratch/esbuild-0.25.12.tgz|30947|227584145829e5c4782734b3fb7b91b49c6aa12876d6cf070e6a3d9d4de543f9|
|@esbuild/linux-x64@0.25.12|https://registry.npmjs.org/@esbuild/linux-x64/-/linux-x64-0.25.12.tgz|/workspace/scratch/esbuild-linux-x64-0.25.12.tgz|4395720|f7efc127658a108dcda9d4210b01804ee8f5d6b3acbd6d63f20aa51d3b50bd5f|
|@esbuild/darwin-arm64@0.25.12|https://registry.npmjs.org/@esbuild/darwin-arm64/-/darwin-arm64-0.25.12.tgz|/workspace/scratch/esbuild-darwin-arm64-0.25.12.tgz|4191694|2e0d011f852e45046ca5c107db54cfc56338f77aca49d227a063696d958451d7|
|@esbuild/darwin-x64@0.25.12|https://registry.npmjs.org/@esbuild/darwin-x64/-/darwin-x64-0.25.12.tgz|/workspace/scratch/esbuild-darwin-x64-0.25.12.tgz|4469597|bf56cdf7b330a8605395ee13de805c784c7346d0802c7cced8490b4bfac2291a|

Three.js LICENSE 是 npm tarball 的 LICENSE 文件；vendor 或 IPA 的第三方通知应保留完整 MIT 文本，不仅表格里的 MIT 标签。原始项目 LICENSE 与 three.js LICENSE 是不同归属。
