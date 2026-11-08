# 验证计划与真实执行结果

全部在 Linux 隔离目录执行，未构建或签名 IPA，未启动 Xcode/GitHub workflow。

|检查/命令|实际结果|边界|
|---|---|---|
|git ls-remote main，开始与收到附件后|两次均09e33f4196b58a999873f237249b6a076d075f59|远端基线读取|
|三个ZIP/内层ZIP SHA-256及comment|成功，见PROPOSAL|附件可复核|
|检查包CSV对原始ZIP|69/69 bytes和SHA-256一致|不等于设备验收|
|Slop New York Git tree对原始ZIP|69个Git blob全部匹配|独立确认城市源码归属|
|候选SHA API|脚本值两库422；真实comment在城市库200，在three.js库422|没有有效Three.js演示pin|
|npm ci --no-audit --no-fund|退出0，安装3包|Linux依赖安装|
|node Scripts/build-offline.mjs|退出0，5457644 bytes|只生成隔离HTML|
|node Scripts/pin-five-borough-offline.mjs --verify|退出0，5 regions，hash与Assets一致|字节一致，不是GPU通过|
|npm test|退出0，Tests 18/18、Engine 115/115，0 fail/skip|源码逻辑测试|
|node Scripts/verify-source-integrity.mjs|退出0，63 original+6 reviewed edits|源码清单检查|
|九入口esbuild闭包|17模块，逐文件hash见PROPOSAL|采用原作three到webgpu别名|
|现有main.js正常npm graph|50 inputs=18 Three.js+32 city|含three.module.js默认导出|
|当前固定dev的17模块下载比对|成功，逐项结果见PROPOSAL|不是历史演示版本|
|Google CSS/7 TTF与官方OFL下载|成功，bytes/hash见PROPOSAL|候选自托管，不是历史响应复原|
|附件fetch-upstream.sh|NOT_RUN，未执行|错误pin/不全闭包无需盲跑|
|B/C study_gate、inbox_gate、Epoch ACK|BLOCKED/NOT_RUN|main无这些法源及工具|
|IPA、iOS模拟器、iOS真机、抓包、42秒视频对照|NOT_RUN|无验收结论|

## 实际浏览器尝试

在隔离目录临时安装playwright，使用系统/usr/bin/chromium。file://导航返回ERR_BLOCKED_BY_ADMINISTRATOR，这是受管Linux Chrome限制，不可外推为WKWebView故障。改为本地127.0.0.1:8765 HTTP服务后导航commit成功。

有界probe使用headless Chromium+SwiftShader、844×390 viewport，强制__NYC_FORCE_WEBGL2__，加载未修改的Assets/City/index.html。WebGL2探测成功，MAX_TEXTURE_SIZE=8192、MAX_DRAW_BUFFERS=8，存在EXT_clip_control、EXT_color_buffer_float/half_float、OES_draw_buffers_indexed等。日志显示[renderer] WebGL 2 / Three.js r187，boroughs打印117731 buildings，streetDetails打印70301 trees。12秒观察窗口内未取得firstFrame日志或页面启动错误，随后脚本退出0。

这些仅证明该环境运行到初始化/部分城市生成；不能把限定窗口内无首帧日志称为死锁或iOS黑屏复现。该窗口仅记录到本地HTML request，没有外网事件，但未走完整游戏流程，不是物理断网或iOS抓包。最早长窗口尝试无可用完成结果，不计PASS。原始JSONL位于隔离目录/workspace/scratch/browser-events.jsonl。

## 闭包重做方法

npm ci后，以附件九个路径作esbuild entryPoints，bundle=true、write=false、metafile=true。onResolve精确匹配bare three、three/webgpu、three/tsl，前两者映射build/three.webgpu.js，后者映射build/three.tsl.js。打印metafile.inputs/imports及原文件bytes/SHA-256，应为17模块。再对main.js按正常package exports构建，应为50 inputs。注释中LoftGeometry、SkyscraperGenerator等名称不是实际import。

## 后续验收（本轮未运行）

1. Governor授权集成PR #10/#11；确认错误钩子先于大脚本、离线策略先于HTML load，逐hunk解决冲突。
2. iOS 15真机记录设备/系统版本、IPA来源/commit/City hash、导航错误、JS error/unhandledrejection、WebContent终止、context lost/restored。
3. 记录实际backend、reversedDepthBuffer、扩展/限额、FBO complete、shader compile/link日志、GL errors。分阶段测renderer.init、Lighting/PMREM、城市/地图、后期首次render、compileAsync任务/池进度、warmup、首帧提交/像素呈现/native ready。
4. 若编译超时，报告任务/材质标识与完成数，不自动降低画质。trace证明原因后再提序列化或分帧调度补丁，并对比完整场景、内存峰值、首帧。
5. 飞行模式、网络缓存清理/首次安装、Wi-Fi/蜂窝关闭，完整启动/四模式/地图/时间切换，结合CSP/native blocker/网络日志验零外网需求。
6. 获取42秒视频及来源/日期/机位/FOV/时段，执行PROPOSAL D矩阵。字体恢复另测fonts.ready与Canvas纹理创建，所有变更附原值/新值/视觉差异/回退方式。
7. 发布前分别核对原作MIT、Three.js MIT、NYC条款、OSM ODbL、字体OFL，保留实际许可证文本与attribution。

## 提案交付校验

提交前检查JSON可解析、六文件齐全、NO_PATCH、git diff --check、所有变更仅在独立目录。提交后回读远端branch SHA、Draft状态与changed files。这不是缺失的TenGate机器门禁。

浏览器原始日志：2493 bytes，SHA-256 376f14e309888da87f0c0eecca1685469bc214ca3f6bf957b22606e4e7a723dc。
