# NYC V15 — Batch 02 FINAL HANDOFF / 第二批最终工程交接

**Owner 指令：2026-12-15 停止第一至第三批独立开发，第四批统一接管。** 本文仅负责 Batch 02；不是功能发布、版本冻结或正式验收。交接后不再独立修改生产代码，除非 Owner 重新授权。当前记录审计基线 main `4dff3de511e072de985d4ca6e601a4919a7609b2`，第二批最后独立开发记录 `ee83b31689f9591516c3e29aee77c8191a146b21`，其关键源码断点 `fe5854b83dd1d9abe94ca041a4813519f191d814`。所有有效代码此前已经逐次提交 main，没有待上传的本地 patch。仅提交本交接文档及 Issue #22 通知，未取消/重跑/触发 IPA、未回退、未改其他批次源代码或删除工件。并行 main 更新不属于本批次成绩。

## 1. 完成率、计量方法与边界

此前 80% 是六个子系统主观工程进度估算，不能作为最终验收。为交接建立 28 个同权任务包（含后续 Owner 追加、跨批次与独立验证，分母固定）。每包 4 分：4=已有现有主世界生产源码调用路径及原生回归支持（仍不代表正式验收）；3=有已验证的候选/opt-in/独立模块、有限原生或 GPU 证据；2=部分实现，生产接入欠缺；1=需求/接口或明确方案，核心正式功能尚无可验证实现；0=无实现证据。以证据保守评分，不把重复 commit、测试行数或资源清单等同功能。

- **工程交接完成率 71.4%（80/112）**，7/28 包有第 4 级证据；**21 个任务包仍有实现/接入缺口**，所有 **28 包的最终整体验收均未关闭**（在本次可核验材料内，无 exact-head 全功能 A15/A14 生产设备验收，严格最终完成 0/28；并不否定各项已通过的 native/诊断测试）。
- 不再将历史约 80% 与此百分比直接比较，也不随终止独立开发提高完成率。全部 28 个包的后续维护、生产接入、BUG、验收责任移交第四批；第五批仍独立验收。
- 统计不是完整代码行数或按工期权重；没有实际行数/设备验收数据不捏造。资产及 CI 状态为读取时快照，运行中的 CI 可继续；重查原链接。

## 2. 权威任务与 Owner 追加要求

- [V15_BATCH_PLAN.md](V15_BATCH_PLAN.md) Batch02 原始四条：NPC 作息/活动、稳定事件 ID 与 scope、交互和地图及确定性回归、统一原生车辆物理和六类道路/铁路。保存旧 crossing/ownership、默认密度及性能预算。后续真实地形、车速过慢/半径过大、倒车和撞车恢复、直升机触屏/手柄、触屏一键长按与手柄左十字/右摇杆、原始车辆/NPC/同一 family/停车存档、完整视觉/外设/音频/动画要求均在下表。
- 2026-12-14 固定地图车辆指令 `02b3734e4679b8c74514d1dc0fd5068b5640d262`，Issue #22 comment 7702330400：所有第三批当前及未来可驾驶家族，原创地理位置固定刷新，实际走到旁边，不能进旧车轮盘、玩家附近刷车、传送或静态参观。
- 2026-12-15 铁路澄清 `4bad1e2aceb49c5e57ff5159951fd5548688cdd9`、`44f01778aa129f86ef880909e302e09965fa3473`；统一世界 `5bf2ab6346387808a128531a19ccd44ba04511e9`，Issue #22 comment 7718831002：所有内容同一连续主世界，实际可见独立运行、正常移动进/出空间、同一 player/entity/clock/owner。禁止强制加载界面、传送或菜单另起场景，内部流式加载和局部坐标允许。铁路 lab、独立 motion scene、候选展览不得计作主世界完成。
- [AGENTS.md](../AGENTS.md) DIRECT_MAIN、Swift+C++20+Metal、离线、原始质量/规模、iPhone 13 Pro/A15 核心、A14 二级设备。不得擅自切换默认或修改支持范围，A10 单独诊断；No IPA、无冻结、无发布。第四批 charter `3f2ceebf50e83dd58cb353a6ee2355de5fbef82c`（体积低于 500 MB 目标、更多高性能 Apple 设备、发行完整性/IP 保护，必要时向 Owner 提交测量差距/调整建议）；禁止砍原始资产、画质或世界规模换指标；最终签名/打包仍要授权。第四批接管 01–03 全部代码、依赖、修复；第五批验证独立。

## 3. 完整任务台账（状态分数详见 §1）

| ID | 任务包 | 工程分 | 优先级 | 已实现 / 实际边界 |
|---|---|---:|---|---|
| 02-01 | NPC 作息、目的地、路线多样化 | 4/4 | P1 | 真实 actor owner 路径已实现并有原生回归。 |
| 02-02 | 非暴力本地活动、稳定事件 ID、资格、到期、持久化 | 4/4 | P1 | 已实现 owner-committed 活动、有限生命周期及恢复，后续 native PASS。 |
| 02-03 | 行人避让、交叉口租约、同时移动竞争 | 4/4 | P0 | 同 tick 移动预留、确定性轮转、连续间距、容量回归 PASS。 |
| 02-04 | 本地目的地区域、活动反馈、HUD 地图 | 3/4 | P1 | 已接现有 native 完成帧/地图，观察缓存和事件 census；完整设备交互未验。 |
| 02-05 | 离线公交站点、方向、目的地和多线路换乘引导 | 4/4 | P1 | 原始 actor index reciprocal 服务、最多三段/两次换乘、导航及存档，已有原生回归；不是正式 MTA/时刻表。 |
| 02-06 | 步行接驳图及地形剖面 | 3/4 | P1 | 有限图搜索及摘要，校验字节/哈希、方向、NAVD88，合成回归；非物理通行准入。 |
| 02-07 | 公交动态观察与路线投影、历史、地图反馈 | 4/4 | P1 | GPU-qualified 本地观察、方向/进度、12样本/8s窗口、索引对照 15,978 次 PASS。 |
| 02-08 | 公交乘客共享车厢、租约、退出和旅行回执 | 3/4 | P0 | --nyc-v15-passenger-pilot opt-in；native C++/Swift 真实移动公交租约、接触、乘车回执及步行与实际乘车区分，不是默认主世界完整验收。 |
| 02-09 | 公交车厢原生三维框架及轮足接触 | 3/4 | P0 | 共享刚性 pitch/roll/yaw 及车厢锚点；四轮/中心接触合成测试；高残差明确退化，非完整旋转碰撞。 |
| 02-10 | 道路原生六家族物理、质量/惯量/轮胎/悬架/转向/制动 | 3/4 | P0 | sedan+electric GT+muscle+supercar+formula+pickup 六游戏 profile、扫掠/OBB、原生测试；质量归一化与简化悬架，独立惯量张量未完成，不是现实车辆精确仿真。 |
| 02-11 | 道路车辆速度、低速转弯、倒车、地形适配 | 3/4 | P0 | 已有游戏调校和 native restore、坡度/停车测试；用户早期车慢、半径大和倒车/撞车反馈尚无最新真机闭环。 |
| 02-12 | 四款原始道路模型：玩家/NPC/停车渲染、材质、车轮 | 3/4 | P0 | GT/muscle/supercar/formula LOD2 source-qualified opt-in；TEXCOORD_0/1、KHR_texture_transform、sheen 近似、轮转/转向；资源与 native 测试通过，非默认发布。 |
| 02-13 | 皮卡原始全分辨率模型及独立轮组 | 3/4 | P0 | 静态原始车身保留；衍生 donor wheel 与分离审计、真实 simulator Metal 诊断、全四原渲染器 coexistence；family 5 simulator-only trial，不授予 production mask。 |
| 02-14 | 共享车族选择与停车、车主身份、V3 存档/回程 | 4/4 | P0 | 五个原可选家族及第六结构槽；54 OBB 上限，10障碍，原生精确 profile/相同构建 restore；不可用 mask 保护。 |
| 02-15 | 触屏一键长按轮盘、GameSir 选择与紧凑 HUD | 3/4 | P1 | 单一 280ms 长按、release-to-select、右摇杆/D-pad 左键、上下文取消、中立重武装；实际位置需 Owner 设备确认。 |
| 02-16 | 直升机触控及既有双轮载具手感 | 3/4 | P1 | 双独立摇杆、游戏响应/竖直约束、共享输入及中立释放，原生合成；手柄原映射保留。 |
| 02-17 | 车辆实际遥测、帧/车轮/接触证据 | 3/4 | P1 | 六 profile native 车轮力/数据、GPU-qualified owner/输入遥测；实际 Apple SDK/device 性能未全证。 |
| 02-18 | 铁路独立 runtime、层级、停车和诊断场景 | 3/4 | P0 | 原始虚构三站、surface/elevated/tunnel，独立 SceneKit lab、运行器和持久测试。Owner 已明确 lab 不能作正式功能。 |
| 02-19 | 铁路连续世界注册、接触与自主远近模拟 | 3/4 | P0 | 97 spans/29 memberships、873采样，远近 same runtime + 180帧对照，精确 epoch/frame 以及无乘客 rebind，最新 native CI 49432816944 PASS；均为合成证据。 |
| 02-20 | 铁路门槛、车内自由走动、相机及原子 owner | 3/4 | P0 | 1044 坐标、60 帧相机、258 帧 shared owner 回归 PASS；已接 model 锁序，不是 host 实际调用。 |
| 02-21 | 铁路主世界真实可见、轨道/车站/上下车与 Metal | 1/4 | P0 | 有合同和候选注册，未见已准入真实 rail producer 或 Metal train pass；0 个已证实正式线路。 |
| 02-22 | 完整循环列车服务及带乘客跨世代恢复 | 1/4 | P0 | 终点停住，不重生；单独 rebind 拒绝 attached lease；完整循环未实现。 |
| 02-23 | 四固定地图家族及未来扩展：统一控制权、输入、固定刷新 | 3/4 | P0 | baggage tractor/civilian airliner/fictional shuttle/freighter 四 stable ID synthetic contract、输入序列与回程；no production admission。 |
| 02-24 | 固定载具主世界 adapter、地图、HUD、资产来源及回程 | 2/4 | P0 | host wiring 和 qualified UI；候选默认 nil，实际 scene entry/attach/live/returnWitness/present/detach producer 未证实；合成源计划非准入。 |
| 02-25 | 跨载具生命周期、输入与存档 fence | 4/4 | P0 | 共享 owner、输入中立 rearm/expiry、停车-only teardown 不误退休 rail，分域 suspend/global freeze；native CI PASS。 |
| 02-26 | 统一物理接口第三方库评估、真实性和性能 | 1/4 | P1 | 选择复用现有 native 物理；没有完整可追溯第三方许可/SDK/体积/性能比较，不标已完成。 |
| 02-27 | 交通/车厢/道路音频、动画、真实视觉、资源完整性 | 1/4 | P1 | 现有音频/人物与车轮动画基础，新增铁路门叶和材质候选；未验证新增整套声音、车门/车厢/NPC 动画、真实输出路由。 |
| 02-28 | 第四批/第五批整体验收及既有缺陷闭环 | 1/4 | P0 | 无 exact-head 全功能 A15/A14 真机、默认切换、完整视觉/内存/长时验收，iOS SDK 多次失败/取消/排队。 |

## 4. 精确断点与实施方案

除 C++/Tools/CI/Tests 明示路径外，所有 NYCV*.swift 均位于 `Apps/NYC-iOS/NativeV8/`。原始计划、资产锁、CI 附件、历史 issue 与本表配套使用；不要重复建设另一套引擎或第二玩家。

### 02-01 NPC 作息、目的地、路线多样化 — P1, 4/4
- 断点/接口：NYCV12Pedestrians.swift: V15CivilianIntent, V15CivilianRoutePlanner; NYCV12ActorSimulation.advance; b5a9753。
- 实施与验收：扩大实际已准入地块验证；按原有预算检查不同时间/天气、走路/活动/乘车转换，不增加默认密度。

### 02-02 非暴力本地活动、稳定事件 ID、资格、到期、持久化 — P1, 4/4
- 断点/接口：NYCV12Pedestrians.swift: V15CivilianActivity, V15CivilianEventJournal; 1fe0b99, 56ae118。
- 实施与验收：在同一世界验证多天气和长时运行，重复/过期/恢复与乘车互斥；检查活动只由实际提交触发。

### 02-03 行人避让、交叉口租约、同时移动竞争 — P0, 4/4
- 断点/接口：NYCV12Pedestrians.swift: V15PedestrianTickReservations.reserve, V12PedestrianSimulation.advance/step/reserveActiveCrossings; 4c7360d, 0d4d1d8。
- 实施与验收：与 V15_FIELD_BASELINE 及 NYC-1503/1504 合并，实测近处恢复、拥堵、跨格、历史坏租约、持续 60/120 分钟，无全城 reset 或跳跃。

### 02-04 本地目的地区域、活动反馈、HUD 地图 — P1, 3/4
- 断点/接口：V15CivilianDestinationIndex, V15CivilianAreaMailbox, V15CivilianEventFeed; NYCV15TransitMap.swift; NYCV8Preview.swift; ee0d1fd, 56ae118, c675976。
- 实施与验收：复核过期/室内/暂停失效、异步完成帧倒序与 simulation tick floor；同一事件不重复显示，HUD 不遮挡摇杆。

### 02-05 离线公交站点、方向、目的地和多线路换乘引导 — P1, 4/4
- 断点/接口：NYCV15TransitMap.swift, NYCV15JourneyPanel.swift, NYCV10Map.swift, NYCV15JourneyProgress.swift; Docs/V15_TRANSIT_GUIDE.md。
- 实施与验收：确认当前地图覆盖与触控、导引到真实站台；保持直线虚线提示，不把几何长度当 ETA。

### 02-06 步行接驳图及地形剖面 — P1, 3/4
- 断点/接口：13e5367, 795b672; authenticated sidewalk access preview in transit guide; original pedestrian route pack + NativeWorld/Elevation。
- 实施与验收：用第1批实际合并地块重放，核对站台/街道接触与图连续性，记录真实覆盖和内存峰值。

### 02-07 公交动态观察与路线投影、历史、地图反馈 — P1, 4/4
- 断点/接口：NYCV15TransitLive.swift: V15TransitLiveState, V15TransitRouteGeometry, V15TransitHistory, V15TransitMovementReport; NYCV10Map.swift/NYCV15JourneyPanel.swift; 1020e9d, d5f0730, 03739d2。
- 实施与验收：复核历史缓存、暂停/室内/TTL 主动失效、同一 route revision 及投影索引预算真正触发；不编造 ETA/服务故障。

### 02-08 公交乘客共享车厢、租约、退出和旅行回执 — P0, 3/4
- 断点/接口：Engine/Native/World/NYCNativeCore.cpp + 交通 native TU; NYCV12SimulationHost.swift; NYCV15PassengerHUD.swift; NYCV8Preview.swift; V15JourneyProgress.observe/V15JourneyReceiptLedger; 2d662cf, bafdc78, 2bcf039, f97c28d, 6feeb5c, eec5e67。
- 实施与验收：保留现有公交人口/租约；使用第1批合格站台和第3批模型，按门槛普通步行进入、车内自由移动和退出；不能强制按钮或座位吸附；旧存档留合法步行断点，补原子恢复。

### 02-09 公交车厢原生三维框架及轮足接触 — P0, 3/4
- 断点/接口：557d7ad, 1a3505d, 003cf68; NYCV15RoadSupport.h; NYCNativeCore.cpp; actor rendering/snapshot; TransitPassengerTests.cpp。
- 实施与验收：同一帧车体、门、地面、NPC、乘客和相机一致；合并地形后实测坡道、斜坡停靠、缺格、真机转场。

### 02-10 道路原生六家族物理、质量/惯量/轮胎/悬架/转向/制动 — P0, 3/4
- 断点/接口：Engine/Native/World/NYCV15RoadFleet.h, NYCV15RoadSupport.h, NYCNativeCore.cpp; Engine/Native/Interop/NYCNativeCore.h; RoadFleetTests.cpp; 961f461, e6a9692。
- 实施与验收：保留原生方案，量化缺失惯量/悬架和统一控制接口；依据游戏体验校准并实测前进倒车、碰撞后脱困、湿路、坡道，不降低质量。

### 02-11 道路车辆速度、低速转弯、倒车、地形适配 — P0, 3/4
- 断点/接口：NYCNativeCore.cpp; NYCV15RoadSupport.h; NYCV10Mobility.swift; Docs/V15_TRANSIT_GUIDE.md; 003cf68, e6a9692。
- 实施与验收：在真实主世界复现 V13/V14 缺陷，测接触、反向、车轮角、帧时间；不可把通过单元测试算真机已修。

### 02-12 四款原始道路模型：玩家/NPC/停车渲染、材质、车轮 — P0, 3/4
- 断点/接口：NYCV15RoadRuntimePack.swift, NYCV15RoadResidency.swift, V14IndexedVehicle/V14VehicleDrawPlan; 5aa97aa, 34c12cf, 4f3b510; source pins。
- 实施与验收：合格资源 headroom、全家族实际 Metal 主世界、玩家/AI/停车模型一致；拒绝错误模型 fallback；验证高 LOD、车内/车顶、玻璃灯光和轮胎不穿模。

### 02-13 皮卡原始全分辨率模型及独立轮组 — P0, 3/4
- 断点/接口：NYCV15PickupReviewPack.swift, NYCV15PickupPixelTest.swift, NYCV15RoadRuntimePack.openPickupTrial, NYCV15RoadResidency; 3389eb5, 2eb33ab, 5cf2884, 933cb63, 97755a3。
- 实施与验收：原始/派生模型 hash、材质及轮体一致性复查；实际 iOS 设备适配预算、完整着地转向/车门/车内、NPC/玩家/停车；失败不得偷换简模。

### 02-14 共享车族选择与停车、车主身份、V3 存档/回程 — P0, 4/4
- 断点/接口：NYCV10Mobility.swift, NYCV12SimulationHost.swift, NYCV8Preview.swift, NYCNativeCore.cpp; f9bbd3b, fa27940, 7a2643e, d2a250e。
- 实施与验收：主世界真实出/入/停车、重复进出，确证不会残留不可移车辆、错 family 或改写旧存档；跨构建迁移单独设计，不能静默 sedan 替代。

### 02-15 触屏一键长按轮盘、GameSir 选择与紧凑 HUD — P1, 3/4
- 断点/接口：NYCV10Mobility.swift, NYCV10HUD.swift, NYCV10HUDLayout.swift, NYCV8Preview.swift; d118b27, bc3fdf3, f9bbd3b。
- 实施与验收：按 Owner 左摇杆右下角/可触达意见、横屏布局和 盖世小鸡超新星/GameSir Nova Pro 真机复验；固定车辆不进轮盘。

### 02-16 直升机触控及既有双轮载具手感 — P1, 3/4
- 断点/接口：NYCNativeCore.cpp, NYCV10Mobility.swift, NYCV10HUDLayout.swift, NYCV8Preview.swift; transit guide 对应章节。
- 实施与验收：真实双指、断开/接入、触控/手柄转换、实际地形起降、复验高低速和碰撞；不提供现实飞行训练。

### 02-17 车辆实际遥测、帧/车轮/接触证据 — P1, 3/4
- 断点/接口：NYCV15RoadTelemetry.swift, NYCV15RoadTelemetryNative.swift, NYCV15RoadTelemetryHUD.swift; 4f3b510, 8e5d7f0。
- 实施与验收：接入 Blackbox 2.0；区分 native 数据、GPU 帧、显示帧和电量；对照路线和设备。

### 02-18 铁路独立 runtime、层级、停车和诊断场景 — P0, 3/4
- 断点/接口：NYCV15RailRuntime.swift: V15RailRuntime.advance/snapshot/restore; NYCV15RailDistrict.swift: V15RailDistrict; NYCV15RailSession/Scene/Panel/ImportedModel.swift; fdd1111, 9ff5b62, 9012040。
- 实施与验收：保留 lab 仅作诊断；不得通过菜单、传送、切换场景代替原生 Metal 主世界。

### 02-19 铁路连续世界注册、接触与自主远近模拟 — P0, 3/4
- 断点/接口：NYCV15RailDistrict.swift: V15RailWorldRegistration/Inventory/Coverage/Residency/Service/RemoteCoverage/ServiceCoverage; cb67254, f604456, 1541fd3, 1365672, df33a20, fe5854b。
- 实施与验收：真实 track/visual/contact 和 observer visibility producer；远距只能明确 offscreen、同源 admission；禁止带乘客抽象走，联合 lease+service epoch migration 未实现。

### 02-20 铁路门槛、车内自由走动、相机及原子 owner — P0, 3/4
- 断点/接口：NYCV15RailDistrict.swift: V15RailWalkThrough, V15RailCabinWalking, V15RailCabinView; NYCV15RailPlayerBridge.swift: board/walk/exit/suspend/retire; NYCV8Preview.claimRailPassenger/moveRailPassenger/returnRailPassenger; 50e2ebf, 6204a90。
- 实施与验收：接实际 C++ player pose/相机/同一移动控制 lane；门槛、停靠、车厢接触、door 动画与渲染证明；原子提交而非另一个玩家；完成恢复/存档。

### 02-21 铁路主世界真实可见、轨道/车站/上下车与 Metal — P0, 1/4
- 断点/接口：Docs/V15_BATCH_PLAN.md seamless railway; 4bad1e2, 5bf2ab6; candidate V15RailWorldInventory; Batch01 world-handoff。
- 实施与验收：第1批合格连续站台/高架/隧道/接触，第3批原车厢与门材质，沿现有 Metal renderer 加同源实体/碰撞；实录从街道走入、随车行驶、走出返回街道。

### 02-22 完整循环列车服务及带乘客跨世代恢复 — P0, 1/4
- 断点/接口：V15RailRuntime.phase == .finished; V15RailWorldService.rebindEpoch; V15RailPlayerBinding。
- 实施与验收：仅用明确原创游戏路线与连续接续，保留身份/时钟/方向/车厢位置；联合迁移玩家 token/pose/rail state；失败保留合法状态，无瞬移。

### 02-23 四固定地图家族及未来扩展：统一控制权、输入、固定刷新 — P0, 3/4
- 断点/接口：NYCV15ParkingMobilityBridge.swift: V15FixedVehicleBinding/Admission/DriveSession/OwnerDriver/RequestGate/ReturnGate/TouchSource; NYCV10MobilityState.claimExternal/releaseExternal/retireExternal; b03aadf, bb1744e, 5cc4409, c68a844。
- 实施与验收：对比第3批所有新增 family IDs，逐个原模型/控制器/固定 slot 验证。只在实际位置步行近距取得，回同固定点刷新，不进轮盘、不传送。

### 02-24 固定载具主世界 adapter、地图、HUD、资产来源及回程 — P0, 2/4
- 断点/接口：NYCV12SimulationHost.configureParkingAuthority/configureFixedVehicleScene(FixedVehicleSceneAdapter)/serviceParking/serviceFixedVehicle; V15FixedVehiclePresentationMailbox/MapMailbox; NYCV8Preview; 5cc4409, a01d41c, e5a5532, 4a19a41。
- 实施与验收：第1批合格 revision/epoch/slot/ground，第三批源模型+碰撞+原生控制器；固定 slot 无法走到/看见不可启用；共享一世界而非独立 motion scene。

### 02-25 跨载具生命周期、输入与存档 fence — P0, 4/4
- 断点/接口：V15ExternalMobilityOwner, V15ExternalInputGate, V15MobilityCheckpointFence; V15ParkingMobilityBridge.invalidate; NYCV8Preview.suspendFixedSceneInput/suspendAllExternalSceneInput; c62a4c5, 1c07f5a, 193c998, 4f01fe4。
- 实施与验收：核对所有 producer 的退场/冻结/过期回调和 checkpoint fence；跨 epoch 附着恢复、停车与铁路同帧互斥、实际 host 调用测试。

### 02-26 统一物理接口第三方库评估、真实性和性能 — P1, 1/4
- 断点/接口：Docs/V15_BATCH_PLAN.md Batch02 + shared mobility; existing native Swift/C++20; no adopted dependency。
- 实施与验收：仅评估离线兼容库、license/体积和精确设备对照；无理由不引入库；补各 family mass/inertia/牵引及性能验证。

### 02-27 交通/车厢/道路音频、动画、真实视觉、资源完整性 — P1, 1/4
- 断点/接口：Docs/V15_ROAD_FLEET.md, Docs/V15_IMPORTED_RAIL_MODELS.md, workstream D/E; original offline asset pipelines。
- 实施与验收：清点第三批及 V14 资产/音效/BGM/实录原始许可+hash；缺许可或接入则 hold；真实播放/空间过渡/触觉、动作连续和双视角验收。

### 02-28 第四批/第五批整体验收及既有缺陷闭环 — P0, 1/4
- 断点/接口：V15_FIELD_BASELINE.md; V15_BATCH_PLAN.md workstreams A–E NYC-1501..1512; Batch04 charter 3f2ceeb。
- 实施与验收：第四批修复并汇总，Batch05 独立验收；500 MB 目标以实际授权后的包为准，保留 A15 画质；离线/无 IPA/不冻结，未达到要求提交差距。

## 5. 资源资产清单、来源与资格

原始锁文件 [Tools/CI/v15-transport-lock.json](../Tools/CI/v15-transport-lock.json) （基线 blob SHA `60033db83c2791f1c9a6d58cc2720f3409a8728b`；staging commit `9687180c5d3c71562059e5bb9ef8c6aff6a208ec`）。以下许可证为仓库锁记录，不是额外核实的品牌/IP 授权；发行前核对来源证明、商标/派生记录。GLB/glTF 中的 meshopt、quantization、BasisU、纹理扩展不得悄悄丢弃。全原始 LOD、源图、材质与哈希留存。压缩 ZIP 大小不等运行内存。

### 5.1 原始归档与每个变体（精确 SHA-256）

#### V15_TRANSPORT_SOURCE_RAIL.zip — 13291324 B, SHA-256 `c1dc81a729768d176c6142cf66c94379ed1b0aa8e8201e06ffa998b8000ccb4a`

| 资产 / LOD | provider / license | GLB bytes | SHA-256 | meshes/materials/images |
|---|---|---:|---|---|
| diesel-locomotive/lod0.glb (LOD0) | tevy / CC0-1.0 | 2718376 | `cce406b8158e43b4d91edf6f1782a65004e3b600bb0588d118b234824312b69e` | 14/7/3 |
| diesel-locomotive/lod1.glb (LOD1) | tevy / CC0-1.0 | 1076932 | `a9012bb956c067a753fd912e80d5d155cbf4af4701ca5d429c48a47f03cd683b` | 14/7/3 |
| diesel-locomotive/lod2.glb (LOD2) | tevy / CC0-1.0 | 220552 | `bb78888dfb3506b51eaafadd2b08cc58acd8694bd46af8349e39e92ccdde79c0` | 14/4/2 |
| passenger-coach/lod0.glb (LOD0) | tevy / CC0-1.0 | 2909872 | `d3d83ade23724e0da562355b82cd28c864cd699384c4b922a82b43e844140565` | 16/4/3 |
| passenger-coach/lod1.glb (LOD1) | tevy / CC0-1.0 | 1153808 | `fe2cffa2265d56197fb77d39b495ccd97f6227f0f13e9650bda206d4910cf0c6` | 16/4/3 |
| passenger-coach/lod2.glb (LOD2) | tevy / CC0-1.0 | 218856 | `b9ad97432e3463c24fcd7f3af12277202c1d935cfa970a7c20fee12225986432` | 16/4/2 |
| metro-train-car/lod0.glb (LOD0) | tevy / CC0-1.0 | 2791688 | `4f35f9bf619b5f4e72743e14d86dc75f72f4e2b0e3614313e30c239b0323c6ab` | 34/7/3 |
| metro-train-car/lod1.glb (LOD1) | tevy / CC0-1.0 | 1133520 | `1f1f057a56cb11a9d1d7953577a40fb6e0c90600a0f37a7b59bb077f47ca3701` | 34/7/3 |
| metro-train-car/lod2.glb (LOD2) | tevy / CC0-1.0 | 245156 | `a3e805c15c7cbefd764e0511d43ac4f69acf7cf7457f51bbb1a43db77ccb79a4` | 34/6/2 |
| rail-track-straight/lod0.glb (LOD0) | tevy / CC0-1.0 | 998460 | `21f1a3025dc722c7463e67c0113cc7fbe1c2254606065e50de91d33d34e412ae` | 1/3/9 |
| rail-track-straight/lod1.glb (LOD1) | tevy / CC0-1.0 | 310928 | `ce4e0ca2b898d553febe65d237f286602a1e672f97bada9482bc4ec090e81a56` | 1/3/9 |
| rail-track-straight/lod2.glb (LOD2) | tevy / CC0-1.0 | 95568 | `eb44bb388731619cebf1c3e977575188977e1b96569633a0b0721d9c13c0b0e1` | 1/3/9 |
| rail-track-curve/lod0.glb (LOD0) | tevy / CC0-1.0 | 1499004 | `2ee8aa1c960769b8c7c14b92d57a260b151fb7d598216ed9602ab3bcab46f20d` | 1/3/9 |
| rail-track-curve/lod1.glb (LOD1) | tevy / CC0-1.0 | 424720 | `a9e0335b0da95c981bf47465e4deb04193c4413a864efc2c9cf94e2492f54a1a` | 1/3/9 |
| rail-track-curve/lod2.glb (LOD2) | tevy / CC0-1.0 | 129124 | `d3c6631613bdc771b8c2d47a63c5af32b64616b6e4b07420c735d6f56ccb2949` | 1/3/9 |

#### V15_TRANSPORT_SOURCE_ROAD.zip — 14106257 B, SHA-256 `bf26181117ea29ecb6fa0505b4a5265b7974b9e59751a879003d435ff8f398f1`

| 资产 / LOD | provider / license | GLB bytes | SHA-256 | meshes/materials/images |
|---|---|---:|---|---|
| electric-gt/lod0.glb (LOD0) | tevy / CC0-1.0 | 2271860 | `2e436afb1791544717627c2f2a2089292c2c804bacb494bddf5dd86f091533e8` | 17/22/4 |
| electric-gt/lod1.glb (LOD1) | tevy / CC0-1.0 | 827560 | `3cc3e0028fb7fec0fd50f59715550a587cd67e609cb4b4fd9391734377aaec81` | 17/22/4 |
| electric-gt/lod2.glb (LOD2) | tevy / CC0-1.0 | 114892 | `0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837` | 16/17/3 |
| muscle-car/lod0.glb (LOD0) | tevy / CC0-1.0 | 1656504 | `ecf099c15c25ef42f42d5778932b2907307d03468c9abd86776c83db1f69c12d` | 22/29/2 |
| muscle-car/lod1.glb (LOD1) | tevy / CC0-1.0 | 310236 | `51c027d41d8a07be99491784f1157f5f73c18f6a478cb11868c30d47b49e79ed` | 22/25/2 |
| muscle-car/lod2.glb (LOD2) | tevy / CC0-1.0 | 116064 | `b6be8eecc7b9ca2984af4d3393955e74fc2a9ed98f9ac6201a57eab9f2d9da39` | 19/19/1 |
| supercar/lod0.glb (LOD0) | tevy / CC0-1.0 | 6942580 | `60b2270427220e045af1fa8368b9107021c473178045eb8fa2395698b4e183ab` | 23/34/11 |
| supercar/lod1.glb (LOD1) | tevy / CC0-1.0 | 2015316 | `7c43eb11cbd921c9c23b6767c0b0d94f7084dff76680479bec94c7cb0bde5dd9` | 23/34/11 |
| supercar/lod2.glb (LOD2) | tevy / CC0-1.0 | 332728 | `9278523285d0eca3f14025ed2ca4108474803313ff90dfbf7ce63a3c2c8cf5e1` | 19/26/9 |
| formula-car/lod0.glb (LOD0) | tevy / CC0-1.0 | 1206256 | `2ab5f663afa09effe72e049c60f00f3e06d488f0007ba628f53d06c56ea98722` | 9/28/4 |
| formula-car/lod1.glb (LOD1) | tevy / CC0-1.0 | 495816 | `0634fd22f26d8802d657e796e224b2ab6c867e87f21e40ca506f787d734b5846` | 9/28/4 |
| formula-car/lod2.glb (LOD2) | tevy / CC0-1.0 | 164200 | `a5afc0c2888a2a1f9f6b9324448362896157172e1c6f2b9fb3c57e00425818ed` | 9/17/3 |

#### V15_CYBERTRUCK_STYLE_PICKUP.zip — 1448808 B, SHA-256 `973a379eb9cdb890d63f658e6eb6be0da9bfe50720314ccda4b977b5c08e5972`

| 资产 / LOD | provider / license | GLB bytes | SHA-256 | meshes/materials/images |
|---|---|---:|---|---|
| futuristic-electric-pickup.glb (LOD0) | Mint / CC0-1.0 | 1448008 | `304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c` | 1/1/3 |

### 5.2 实际运行包与诊断资源（GitHub artifact 读取快照，均未过期于读取时）

| Run | Artifact ID | 名称 / ZIP 字节数 | artifact SHA-256 | 状态 / 依赖 |
|---|---|---|---|---|
| 48207647807 | 16237734053 | NYC-V15-Transport-Converted / 47087072 | aa5c136e31fefdc0f4f77499515b8719a31d2fefba00feaeb8983d61a83fa3fc | 10 assets/28 variants/102 ETC2；保留索引、meshbin、源纹理、每文件 manifest；全转换不等于主世界加载 |
| 48208399568 | 16240130162 | NYC-V15-Imported-Rail-Runtime / 1428706 | fe56273d38c70413fc99322e4117c4ec8c77ffe11a3964827c3535fe2a5771f5 | metro LOD1 + straight track LOD2；原 SceneKit lab，原车门叶/PNG/源图，非主世界 Metal；Build/V15TransportRuntime staging 以当前 project.yml 和 stage script 为准 |
| 48962103468 | 16611722239 | NYC-V15-Road-Runtime-Expanded / 399239 | 736169e35867cb9df04faae0d8f7ca06a926473bf04f0f1aeee1b390f8c384dc | 四款 LOD2、29文件、解包 2869926 B，现有 runtime 源 pin；默认未获 release 许可 |
| 48962103468 | 16611314173 | NYC-V15-Transport-GPU-Extended / 21028345 | 8d817c7fc9c4368cc75ba54fb46648d4a08d05e76b3d2b19f1c1f7e013c47337 | GPU catalogue，源图 hash、ASTC/ETC2、完整 mip、颜色空间 |
| 48962103468 | 16611308763 | NYC-V15-Road-Binding-Evidence / 21168 | f3684c6710573adc7e91d3a8eb1785a52d20b522dc63153aa8ab20f4d049806e | geometry/pivot/material fit receipts |
| 48329052619 | 16298290181 | 旧两家族运行包 | 未重新读取 | 仅保留历史兼容，非当前四家族权威 |
| 49209508688 | 16716552454 | v15-pickup-pixel-evidence / 70334 | 5c81e29b1290ecb85d208ad362770cedc7f2904261ccaf9c95d6f444ed703576 | 六视角模拟器 Metal 证据 |
| 49213564163 | 16718074879 | v15-pickup-pixel-evidence / 403134 | a28280c7bdf231b855b8320534976e7efd4afbf6341e35e3130bf1bd625b4588 | 八视角原始模型证据 |
| 49285471875 | 16750332491 | NYC-V15-Pickup-Native-Metre-Receipt / 1162 | db531650b4522d01d6abe3e3076482bde21a46b3ef477f8b36c1b0aec28fb59d | native profile metrology |
| 49285471875 | 16750172382 | NYC-V15-Pickup-Intact-Review-Pack / 6948771 | a174a297863a9c9008d4642e8862262e0f82bf95bfe5f8052ca2557cb2097131 | body/donor/derived receipts，原全分辨率，sim trial only |
| 49286229451 | 16753675783 | v15-pickup-pixel-evidence / 476516 | 9b5646708941be90940151a58e862bd559c9580dcb48fdf8cd720d23f19eb123 | 最新已知同一 GPU 审计成功；非实际设备 |
| 49286229336 | 16751017651 | NYC-V15-Road-Runtime / 176621 | bf92a3ca850eff2e03530e81087d44e33b97bc8ec2835c53cbf9a9b2fff70894 | 后续候选，不能直接替代 pinned expanded artifact |
| 49314605698 | 16766286372 | v15-parking-metal-candidate / 5755930 | 31cc65f9d9d6282d548c31ab4b93aae6e6037b4fbccd0217666754c3b9cfcc00 | 四固定家族 source plan 候选，非正式世界 slot/render/contact |
 
Artifact SHA 是 ZIP 摘要，**不能**替代源 GLB/解包文件/geometry/index/texture SHA。各运行包内精确 per-file manifest/receipt 是实际验证入口，交接不逐个解包重算未下载数据；保留原始 artifact、源 lock、生成脚本和 CI。在 artifact 到期前第四批应归档内容寻址副本并复核 manifest，不能以相似模型替换。项目当前原生源仍使用 `V15RoadPackInventory.sourcePins` 与限定 source-run inventory；不得自行把 49286229336 当四家族已授权包。Pickup bodyPin 为 304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c、donorPin 为 0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837；派生 hash、geometry/index 与材质检查以 `V15PickupReviewPack.open` 的实际 receipt 为准。四家族 parking plan 历史合成 197470 original triangles / 64871872 resident B，必须独立审计实际 device upload 与 scene lease，不能把源计划当实际呈现。

### 5.3 未正式接入、缺项或需复核的资源

- 原铁路柴油车、客车、metro 各 LOD、直轨/曲轨及真实门 pivot、车内、平台、楼梯/公共连廊、高架支撑/隧道的原始模型、渲染/接触、材质和动画：所有源在 lock 或第1/3批后续素材中；lab 仅 metro1/straight2，其他未证主世界。没有真实 MTA 运营数据/设施细节承诺；使用原作虚构路线，不虚构实际地理。
- 车族渲染：GT/muscle/supercar/formula opt-in 及 pickup simulator trial，缺 production 车辆可见、轮胎/灯/驾驶位/车顶/玻璃、所有 LOD/材料一致性与设备预算；sheen scalar approximation 与 rail lab packed MR scalar preview 不得算完全材质还原。
- 原始 actor index `actors.index.json`、authenticated pedestrian route pack、NativeWorld/Elevation：既有 build-time compiler、原始 pack manifests、actor route/hash 校验；第1批真实合并地块/道路、接触 revision 是依赖，未在本交接重新获取每个生成文件哈希或源授权；从该批 handoff 及 NativeWorld manifest 取证。无伪造 DEM/缺格。
- 第3批固定地图原始 baggage tractor / civilian airliner / fictional shuttle / fictional freighter 的 source pack、index、geometry、texture、模型/门/入口和 pose/clearance，来自 `V15FixedVehicleSourceIdentity`、`V15ParkingCatalog`、`V15ParkingOwnerSession` 以及该批正式资产交接；目前没有已经获准的实际固定槽位。任何未来 family 必须加入逐项台账。原始模型确证但不等于 playable。
- 音频/动画：保留 V14 原始街景/音效/BGM、既有 V12AudioModel、actor/person rig、车轮转向/门叶动画。新增 train/bus 真实内外音效、地铁实录、站台声、车门、引擎、NPC 车内步行/登降动画等缺完整主世界接入/播放/许可证据。原始资源的精确路径/哈希/许可需从第3批及历史音频 manifest 逐项复核；本批不伪造不存在的 source ID、hash 或 license。无音频播放实测、真机输出路线、动作品质完成声明。

## 6. CI 证据与失败处理

以下关键证据已在本次通过 GitHub connector 查询或在前序真实运行中核验。Actions 原生 C++/Swift 与 iOS SDK、Metal 模拟器、真机是四个不同门槛。所有 Run 均可按 `https://github.com/Righteous1776/VeilLink-NYC/actions/runs/<ID>` 访问。不会取消运行；最新 Apple SDK 排队须由第四批接收原结果。

| Run | Commit (short) | 状态/证据 |
|---|---|---|
| 49432816944 | fe5854b | Native Development Checks success；C++/Swift/evidence 均成功，ios-source-check skipped；最新 rail epoch/remote 合成回归 |
| 49432817066 | fe5854b | Apple SDK queued（审计时），不等于成功 |
| 49432653224 | 99e359f | Native success；远近服务 |
| 49432653007 | 99e359f | Apple SDK cancelled |
| 49432545825 | 4f01fe4 | Native success；owner suspend scope |
| 49432545800 | 4f01fe4 | Apple SDK cancelled |
| 49431709632 | 6204a90 | Native success；job 152158249404，V15_RAIL_PLAYER_BRIDGE PASS movingFrames=258；1044 pose comparisons、11 swept probes、60 camera frames；syntheticOnly=true |
| 49431413070 | 20700c3 | Native success，实际 mobility 编入 rail bridge harness |
| 49431588938 | 1c07f5a | Shared Mobility Parking Contract success，分域退休 |
| 49431004878 | 50dbbae | Native success job 152155824292：97 spans/29 memberships/873 samples；1044、60 frames |
| 49429053266 | 95593ce | Native success，原注册 |
| 49428277954 | 4646078 | Native success job 152146352627：同 tick 人群 reservation、deterministic replay、history PASS、15,978 projections |
| 49427999221 | d5f0730 / 03739d2 | Native success，空间索引 |
| 49427853682 | 8f02b6b | Native failure：history 已 PASS 后 JourneyPanel Swift 拼接空格语法错误；afca8c8 修，后续成功 |
| 49426318689 / 49426318687 | 66fd19f | Native/shared contract success；迟到 GPU 旧 tick 不能刷新 |
| 49314605490 / 49314605698 / 49314605614 / 49314605443 | c68a844 | shared parking / parking Metal plan / Native / aerospace lab success；不是正式接入 |
| 49314605474 | c68a844 | Apple SDK failure；根因/后续 exact head 复核 |
| 49312103308 / 49312103348 / 49312103411 | 5cc4409 | walker GPU / shared parking / Native success；不同批次混合，非固定槽位准入 |
| 49312103423 | 5cc4409 | SDK cancelled |
| 49310375756 | bb1744e | shared 4 controllers contract pass，isolated |
| 49306411937 | eec5e67 | Native failure；后续 journey parsing 与 native reruns，必须复核具体 log |
| 49306108427 / 49306108377 / 49306108365 | 56ae118 | Native success / Apple SDK cancelled / walker GPU failure |
| 49301351383 / 49306977089 / 49302004642 | Issue 7702199340 / 7701896831 | failure: rail unavailable-span expectation, JourneyPanel missing comma, Batch03 WalkerEvidence ambiguous bytes; f602286/df10e0f/26737d5, b99b955 repairs；不得回退其他批代码 |
| 49288300342 / 49288300107 | 1fe0b99 | Native failure / SDK cancelled；后续 native success |
| 49287498127 | b5a9753 | Native success |
| 49286715919 / 49286716008 | 8e5d7f0 | Native success / SDK cancelled |
| 49286229198 / 49286229336 / 49286229451 / 49286229225 | 4f3b510 | Native / road pack / Metal pixel / binding success |
| 49286229304 | 4f3b510 | SDK cancelled |
| 49285471973 / 49285471875 / 49285472100 / 49285471961 | 97755a3 | Native / pickup full resolution / road pack / binding success；256 portable mask cases |
| 49285472145 / 49285471925 | 97755a3 | pickup pixels failure / SDK cancelled；后续 pixel success，不能视为全部验收 |
| 49278492093 / 49278491977 | 9ed02be | pickup pixels failure / Native success |
| 49277683077 | Issue 7697642302 | SDK failure: parking render scope missing / explicit self closure；Batch03 593914b/dd1bbb7 修正；后续 SDK 仍需 exact-head check |
| 49210440649 | Issue 7687376659 | SDK/Metal failure: Batch03 PlayPanel Swift typecheck；不覆盖他批；后续 pixel pass |
| 49210440604 / 49210956473 | Issue 7687509984 | resource accounting and 20 sample wheel envelope PASS |
| 49209508688 / 49211893495 / 49213564163 / 49214491455 | Issue 7687509984/7687754462/7697642302 | actual Metal six/eight views and coexistence PASS；旧 fixture not whole city |
| 49212674021 / 49207278266 | Issue 7687754462/7686917702 | native road capacity / OBB pass |
| 49115148953 / 49115546346 / 49116204505 | f9bbd3b / e6a9692 / fece09f | native mobility / dynamics / parking registry pass |
| 48208399568 / 48208399440 / 48208399860 | 9012040 | imported rail pack success / SDK failure / Native failure；后续 rail native PASS，SDK不作发布结论 |

**完整 CI 查询方法及可追溯补录**：commit search 与逐 commit push workflow API（仅返回最多 100 个、当前尝试；workflow logs/artifacts 有保留期；手工 dispatch、rerun 及其他 Agent 混合提交需另核）是本次实际可用手段。附录将列出检索到的 Batch02 commit SHA 及对应运行索引，失败/取消/未完成保留，未检索到的标明未知。若已有后续成功，仅证明该运行的 scope，未确认具体 failure log 根因时不宣布修复。不要在交接阶段重跑或取消任何 CI。

### 6.1 重放入口（第四批接管后按授权执行）

- `.github/workflows/native-development.yml`：C++ ASan/UBSan、Swift harness、syntax-only；`Tests/Native/PedestrianHarness/main.swift`, `TransitLiveHarness/main.swift`, `TransitProgressHarness/main.swift`, `TransitPassengerTests.cpp`, `RoadFleetTests.cpp`, `RoadTelemetryHarness/main.swift`, `RoadTelemetryNativeHarness/main.swift`, `MobilityHarness/main.swift`, `RailRuntimeHarness/main.swift`, `RailDistrictHarness/main.swift`, `RailPlayerBridgeHarness/main.swift`, `SharedParkingMobilityHarness/main.swift`, `PickupReviewPackHarness/main.swift`。用 workflow 中实际 swiftc/C++ 命令、同一 commit 与同一 fixture，不另建测试替代。 
- `.github/workflows/v14-nova-controller-sdk.yml` SDK source no IPA；`.github/workflows/v15-rail-models.yml`, `v15-pickup-review-pack.yml`, `v15-pickup-pixels.yml`, `v15-parking-metal.yml`，其余 road/parking contract workflow 以当前 Actions 路径/历史 Run 为准；优先复用精确 retained artifact 而非重建所有世界。原生 CI skipped SDK 不算 SDK pass。
- 记录测试精确 SHA、运行 ID、artifact ID、实际已执行 job、源哈希和 scope。第四批更新实际 evidence ledger；第五批独立 A15/A14 真实设备并检查真实 offline IPA 仅在 Owner 授权后。 

## 7. 全库风险、已知 BUG 与技术债务（本批关联）

P0: main-world rail actual producer/Metal/collision absent；bus opt-in button/seat 仍不符合全局 continuous world；terminal route continuity/attached epoch migration；fixed scene adapter 默认未配置、geometry/contact/GPU/model evidence 不足；高架/隧道与 DEM 独立层级；不正确 input owner 或 save fence/退出 pose 会导致 checkpoint 损坏；原 native 交通卡死、交叉口 lease 持久冲突、actor health/render proof conflation，V14 freeze 的根因尚未确证；原车无法倒车/碰撞后转不了/车顶/停放残留、真实坡道/停车未设备闭环。禁止取消有效 lease 或跳过 collision 伪造成功。

P1: V15CivilianAreaMailbox tick floor 与异步 GPU out-of-order；V15TransitLiveState 仅 view 更新时 TTL stale 及暂停/室内即时清除；历史投影每次 SwiftUI body 重建 geometry/索引的性能，实际未测；15,978 次索引对照的超预算 fixture 要独立证明实际触发；road family fallback 不一致、非默认家族 save mask、实际 inertia tensor 缺、pickup donor derived 视觉/材质、原始 LOD 保真、bus body collision 旋转尚缺；轨道 pitch/heading 与 cabin transform/模型实际 pivot 校准；rail offscreen 依赖可信 local-interest，合成 all sets 不能给 admission；offscreen 固定步进计算量需 profiling；临时 world epoch 变换不能破坏 service/lease/pose；SDK source 取消/失败不等通过；触控 wheel/双杆遮挡、GameSir 真机重连/触觉未闭环；音频、车门动画、乘客步行、相机空间输出、实际性能未闭环。

P0/P1 inherited maintenance: [V15_FIELD_BASELINE.md](V15_FIELD_BASELINE.md) + [V15_BATCH_PLAN.md](V15_BATCH_PLAN.md) NYC-1501..1512。启动 PSO 阻塞/A10 watchdog、compiler memory、Metal pass timing/culling、Borough zero candidates、backpressure、Blackbox 2.0、设备功耗、controller/audio/indoor、legacy vs candidate，均保留；第四批维护权不因 Batch02 停止而消失。A15 100% render scale/2048 shadows，30/60 qualification GPU P95 33.3/16.7ms、presentation P95 41.7/20.8ms，avg 29/58 FPS，1.5/1.3GB footprint 目标、60/120min stress，以控制变量实际测量，不能承诺达标。

## 8. 统一接管后的实施顺序 / 当前可恢复断点

1. **P0 S0**：读取 exact main，冻结任务范围而非版本；保持历史、当前 CI/Artifacts；读 01/03 handoff、Issue #22 和已知 V15 plan/AGENTS；建立统一证据 ledger，不接受 candidate-only `V15ExpandedWorldHandoff`（110-cell candidate, admittedSlots/runtimeQualifiedCells empty in prior schema）作为正式许可。后续 Batch01 新 schema/资源以实际最新 qualified evidence 为准，不覆盖其工作。先处理全局启动/actor P0、SDK blockers，确保一套 world/owner/stream。
2. **P0 S1**：由第1批连续地块 + 独立层级支持 + 准入证据、第3批原始模型/门槛/支撑/动画 + exact geometry/visual 共同建立物理通行生产者；不改原始资产以人为打洞或虚构通过。第4批接管修改权，可同时解决此前跨 Agent file ownership冲突。 
3. **P0 S2**：在现有 `NYCV12SimulationHost` 配置实际 `V15ParkingOwnerSession` 与 `FixedVehicleSceneAdapter`；entry/attach/live/returnWitness/present/detach 使用 exact world/epoch/tick/generation/renderer receipts；原有 `V10MobilityState` 唯一 owner，`V15ParkingMobilityBridge` 与 `V15RailPlayerBridge` 仅在 serialized owner lane 事务；不启动另一个 player 或另一世界。每家族逐步准入。
4. **P0 S3**：把 `V15RailWorldService` 作为同一 simulation clock 的 service，不依赖乘客/按钮；world producer 供应 track local/remote proofs，`V15RailWorldCarFrame` 接同一 Metal draw/collision；使用已有 `claimRailPassenger/moveRailPassenger/returnRailPassenger`，真正写入同一个 C++ player pose、camera、frame/checkpoint fence。无门槛接触不能进入。将公交 opt-in 路径按同一规则完善。再实现连续 terminal/epoch rider migration；任何失效 hold/恢复，不重生。
5. **P0/P1 S4**：道路原生 family/LOD/material/pickup/device 逐项准入；完成 NPC/公交/活动、地图 freshness、控制器、真实坡地、倒车与停车、路轮/车门动画；只保留一个碰撞和 owner 权威；实测 V13/V14 所有相关 BUG。资源复用和 A15 保真，压缩无损/内容寻址，不削弱。
6. **P1 S5**：第四批原定所有 maintenance + 存储目标、设备适配、发行完整性；按 exact version 汇总 per-file/per-asset license/hashes；确认不引入运行时网络，不打 IPA 直到明确授权。 
7. **Batch05 独立**：exact head native/SDK/Metal 正常、真实设备 uninterrupted street->platform->train->platform->street、固定槽位所有家族、真实 NPC 城市、室内/外、所有事件、存档/输入/音频/视觉/热/性能；带可追溯证据。不符合继续修，不用加载屏/传送/候选/诊断掩盖。

## 9. 永久索引与历史记录

权威文档：[V15_BATCH_PLAN.md](V15_BATCH_PLAN.md), [V15_TRANSIT_GUIDE.md](V15_TRANSIT_GUIDE.md), [V15_ROAD_FLEET.md](V15_ROAD_FLEET.md), [V15_IMPORTED_RAIL_MODELS.md](V15_IMPORTED_RAIL_MODELS.md), [V15_SHARED_MOBILITY_HANDOFF.md](V15_SHARED_MOBILITY_HANDOFF.md), [V15_FIELD_BASELINE.md](V15_FIELD_BASELINE.md), [Issue #22](https://github.com/Righteous1776/VeilLink-NYC/issues/22)。源代码以 exact main baseline 及后续合法提交为准。早期无 Batch02 标记的关键提交包括 2d662cf97c5b306f25760251a8f215b288699ff3, bafdc787f6a76e0586a386a8812a590d2bb642d6, 2bcf0393484c892c8865ff7d80910ffa165d1186, f97c28d2cfd53f85aee27327216749e48b890ef1, 1ff336bc6d84a39dca94faf57b979b384010ab35, 5aa97aace895d2016df788878031a0ce71c061d2, e2f08980411a04d2c6792efca107bdbdd6acdf81, 9012040c682c68173509ff937ac6907c49c59b51；均保留历史，不把第三批/第一批贡献算作本批。

### Batch02 标记提交索引（GitHub 分日期 search，108 distinct；结果限制/未标记提交不保证穷尽）

| SHA | commit message |
|---|---|
| [`ee83b31689f9591516c3e29aee77c8191a146b21`](https://github.com/Righteous1776/VeilLink-NYC/commit/ee83b31689f9591516c3e29aee77c8191a146b21) | V15 Batch 02: record bounded remote service and lifecycle contract without production admission |
| [`fe5854b83dd1d9abe94ca041a4813519f191d814`](https://github.com/Righteous1776/VeilLink-NYC/commit/fe5854b83dd1d9abe94ca041a4813519f191d814) | V15 Batch 02: regress attached-service epoch migration fence |
| [`df33a20cc667a3dcd61f4e80efe6a411fb8e59e9`](https://github.com/Righteous1776/VeilLink-NYC/commit/df33a20cc667a3dcd61f4e80efe6a411fb8e59e9) | V15 Batch 02: forbid standalone service epoch migration while existing passenger lease is attached |
| [`dcee85f18481e42b8bb85b8f3c23fac2e2575c39`](https://github.com/Righteous1776/VeilLink-NYC/commit/dcee85f18481e42b8bb85b8f3c23fac2e2575c39) | V15 Batch 02: verify fresh epoch rebind preserves car pose, service identity and simulation tick |
| [`13656727611f4106224a6dfc17cf724812210749`](https://github.com/Righteous1776/VeilLink-NYC/commit/13656727611f4106224a6dfc17cf724812210749) | V15 Batch 02: rebind existing service across qualified world journal epochs without reset or catch-up |
| [`99e359f2c48d886eda2bc3511433676c7b5accd7`](https://github.com/Righteous1776/VeilLink-NYC/commit/99e359f2c48d886eda2bc3511433676c7b5accd7) | V15 Batch 02: verify exact remote/local service replay, mixed cell handoff and visibility exclusion |
| [`1541fd3b703cdd866b9aee1477206a7542762f43`](https://github.com/Righteous1776/VeilLink-NYC/commit/1541fd3b703cdd866b9aee1477206a7542762f43) | V15 Batch 02: revision-bound offscreen train continuity without fabricated local rendering or contact |
| [`4f01fe4c1adeeb3e59a3ea2e3dcc991a46fa46e8`](https://github.com/Righteous1776/VeilLink-NYC/commit/4f01fe4c1adeeb3e59a3ea2e3dcc991a46fa46e8) | V15 Batch 02: scope parking failure suspension while preserving global pause and epoch input barriers |
| [`193c998101a93992da3355b3774641ef0094bb4f`](https://github.com/Righteous1776/VeilLink-NYC/commit/193c998101a93992da3355b3774641ef0094bb4f) | V15 Batch 02: distinguish domain-specific input suspension from global lifecycle freeze |
| [`c361e403691b7f5866c0b7a174ad141f0c3ab596`](https://github.com/Righteous1776/VeilLink-NYC/commit/c361e403691b7f5866c0b7a174ad141f0c3ab596) | V15 Batch 02: document shared native player ownership transactions and remaining producer gates |
| [`6204a90d1fa433a3bf8f9b4ba185c88625b33119`](https://github.com/Righteous1776/VeilLink-NYC/commit/6204a90d1fa433a3bf8f9b4ba185c88625b33119) | V15 Batch 02: keep rail cabin geometry callbacks outside shared model input lock |
| [`0c3061211f9a31b7efd694889db2384048883ed7`](https://github.com/Righteous1776/VeilLink-NYC/commit/0c3061211f9a31b7efd694889db2384048883ed7) | V15 Batch 02: verify pause preserves attached player and denies walking even with visual proof |
| [`dd5a60761839f6c2e424e0f9ac059ba033225325`](https://github.com/Righteous1776/VeilLink-NYC/commit/dd5a60761839f6c2e424e0f9ac059ba033225325) | V15 Batch 02: explicitly fence cabin walking while shared world is paused |
| [`1c07f5a80cc0d79386481c5ff75b96df440d8843`](https://github.com/Righteous1776/VeilLink-NYC/commit/1c07f5a80cc0d79386481c5ff75b96df440d8843) | V15 Batch 02: regress cross-domain parking retirement against unrelated rail owner |
| [`c62a4c5508631d54f6ed3507909ab4b61a89c9fa`](https://github.com/Righteous1776/VeilLink-NYC/commit/c62a4c5508631d54f6ed3507909ab4b61a89c9fa) | V15 Batch 02: scope parking world retirement to matching lease, preserve unrelated rail owner |
| [`285abec901c76d7ce1aa7e08a165a693f06a64c7`](https://github.com/Righteous1776/VeilLink-NYC/commit/285abec901c76d7ce1aa7e08a165a693f06a64c7) | V15 Batch 02: expose locked main-world rail ownership and pose transaction entrypoints in existing model |
| [`20700c38bfba1895d5315985c736ee9f6517c626`](https://github.com/Righteous1776/VeilLink-NYC/commit/20700c38bfba1895d5315985c736ee9f6517c626) | V15 Batch 02: execute shared rail player bridge with actual native mobility in CI |
| [`b8d8dda6fb2557e54b800ad8edf9b8bf23f0e4b1`](https://github.com/Righteous1776/VeilLink-NYC/commit/b8d8dda6fb2557e54b800ad8edf9b8bf23f0e4b1) | V15 Batch 02: native end-to-end existing-player rail lease and continuous boarding/walking/exit regression |
| [`50e2ebfd38642006f99dd6629992e2628a7d1e89`](https://github.com/Righteous1776/VeilLink-NYC/commit/50e2ebfd38642006f99dd6629992e2628a7d1e89) | V15 Batch 02: atomic rail passenger binding using existing mobility owner and continuous world pose |
| [`49dbe6f325e639410bf4f28a8774e77fe8dee65c`](https://github.com/Righteous1776/VeilLink-NYC/commit/49dbe6f325e639410bf4f28a8774e77fe8dee65c) | V15 Batch 02: record autonomous rail and walk-through implementation boundary |
| [`50dbbae019d21c5962eeb7737129fe8d1e187743`](https://github.com/Righteous1776/VeilLink-NYC/commit/50dbbae019d21c5962eeb7737129fe8d1e187743) | V15 Batch 02: regress continuous moving-cabin walk, obstruction and camera invariance |
| [`69af16df493604e8de976b3a24c616fe1d1db0d7`](https://github.com/Righteous1776/VeilLink-NYC/commit/69af16df493604e8de976b3a24c616fe1d1db0d7) | V15 Batch 02: bounded cabin walking sweep and continuous player view transformation |
| [`93048d58c9d2b2e19dfe1c67fe300bdb1a01f4b8`](https://github.com/Righteous1776/VeilLink-NYC/commit/93048d58c9d2b2e19dfe1c67fe300bdb1a01f4b8) | V15 Batch 02: regress independent rail service, exact door crossing and cabin-relative passenger continuity |
| [`992a96a8cfe4959bc3de226ea32959188409d3dc`](https://github.com/Righteous1776/VeilLink-NYC/commit/992a96a8cfe4959bc3de226ea32959188409d3dc) | V15 Batch 02: gate rail presentation and open doorway on current consist and station coverage |
| [`f60445650c596673139f274f07ff3aed4490241d`](https://github.com/Righteous1776/VeilLink-NYC/commit/f60445650c596673139f274f07ff3aed4490241d) | V15 Batch 02: autonomous frame-owned rail service and continuous cabin doorway coordinate proposals |
| [`44f01778aa129f86ef880909e302e09965fa3473`](https://github.com/Righteous1776/VeilLink-NYC/commit/44f01778aa129f86ef880909e302e09965fa3473) | V15 Batch 02: supersede isolated rail lab with seamless pedestrian passenger acceptance |
| [`f3bf70a70f7249637ed7df82c251d09256196d9d`](https://github.com/Righteous1776/VeilLink-NYC/commit/f3bf70a70f7249637ed7df82c251d09256196d9d) | V15 Batch 02: document exact rail world producer dependencies and integration acceptance boundary |
| [`95593cefcce40bf277b0068b371b6516e462bb86`](https://github.com/Righteous1776/VeilLink-NYC/commit/95593cefcce40bf277b0068b371b6516e462bb86) | V15 Batch 02: binary-search rail span membership and cache immutable frame qualification |
| [`e23a36ba716f430d3051783c1386af54875272ef`](https://github.com/Righteous1776/VeilLink-NYC/commit/e23a36ba716f430d3051783c1386af54875272ef) | V15 Batch 02: test fictional rail world registration, layer seams, exact receipt and native train hold/resume |
| [`cb672548171998d24095a8c14c93338e7ad23760`](https://github.com/Righteous1776/VeilLink-NYC/commit/cb672548171998d24095a8c14c93338e7ad23760) | V15 Batch 02: register fictional rail geometry in shared world frame with layer-aware cell residency contract |
| [`464607882e653336d327b789ece54e2b7130f732`](https://github.com/Righteous1776/VeilLink-NYC/commit/464607882e653336d327b789ece54e2b7130f732) | V15 Batch 02: label pedestrian capacity regression assertion |
| [`0d4d1d8ac32749ce9f5293201a0a9493f00789ba`](https://github.com/Righteous1776/VeilLink-NYC/commit/0d4d1d8ac32749ce9f5293201a0a9493f00789ba) | V15 Batch 02: regress competing sidewalk movement claims and deterministic checkpoint continuation |
| [`7b5d30d4463e80d932c3deb6f4d4229cd7ede87b`](https://github.com/Righteous1776/VeilLink-NYC/commit/7b5d30d4463e80d932c3deb6f4d4229cd7ede87b) | V15 Batch 02: keep crowd reservation diagnostics deterministic and explicit Swift predicates |
| [`4c7360d0b94361848f4ae243f9d287adae5dbe47`](https://github.com/Righteous1776/VeilLink-NYC/commit/4c7360d0b94361848f4ae243f9d287adae5dbe47) | V15 Batch 02: deterministic same-tick civilian movement reservations and route-transfer conflict checks |
| [`03739d2ffae5051d213f51931ad6b7ad18038072`](https://github.com/Righteous1776/VeilLink-NYC/commit/03739d2ffae5051d213f51931ad6b7ad18038072) | V15 Batch 02: validate indexed transit projection against exhaustive reference including signed boundaries and fallback |
| [`d5f0730dbe2942ed208b498699031661b8c77008`](https://github.com/Righteous1776/VeilLink-NYC/commit/d5f0730dbe2942ed208b498699031661b8c77008) | V15 Batch 02: bounded exact spatial indexing for repeated public-transit route projection |
| [`afca8c887b00e8cdaa92b80ac1c5fda4dc805ebc`](https://github.com/Righteous1776/VeilLink-NYC/commit/afca8c887b00e8cdaa92b80ac1c5fda4dc805ebc) | V15 Batch 02: normalize multiline Swift expression for transit observation label |
| [`8f02b6beaddc52d04e6c6f2ac7503d790444be7d`](https://github.com/Righteous1776/VeilLink-NYC/commit/8f02b6beaddc52d04e6c6f2ac7503d790444be7d) | V15 Batch 02: exercise bounded local service history and directed observation continuity |
| [`df15efeaadbf89b31fe0dc8204cacab2eb6d4834`](https://github.com/Righteous1776/VeilLink-NYC/commit/df15efeaadbf89b31fe0dc8204cacab2eb6d4834) | V15 Batch 02: display bounded recent bus movement in existing offline journey card |
| [`eb023738dce00fd86a3786d39af72f848bb80f92`](https://github.com/Righteous1776/VeilLink-NYC/commit/eb023738dce00fd86a3786d39af72f848bb80f92) | V15 Batch 02: feed matched bounded public-transit observation history into offline map |
| [`1020e9d8bd832b9a083c67553fea2da6985d6e76`](https://github.com/Righteous1776/VeilLink-NYC/commit/1020e9d8bd832b9a083c67553fea2da6985d6e76) | V15 Batch 02: bounded observed public-transit movement history with exact directed-route continuity |
| [`66fd19f42d046a8d5c6602c2a816a81f47d81822`](https://github.com/Righteous1776/VeilLink-NYC/commit/66fd19f42d046a8d5c6602c2a816a81f47d81822) | V15 Batch 02: regress delayed GPU receipts, old fixed-slot generation and cross-world map publication |
| [`4a19a416bd99c78a6dc0b15fa0fd80792ff1535a`](https://github.com/Righteous1776/VeilLink-NYC/commit/4a19a416bd99c78a6dc0b15fa0fd80792ff1535a) | V15 Batch 02: fence fixed-vehicle HUD and atlas against regressed simulation snapshots across GPU completions |
| [`c68a8443f76a396335710e5d40a2efabe32914f2`](https://github.com/Righteous1776/VeilLink-NYC/commit/c68a8443f76a396335710e5d40a2efabe32914f2) | V15 Batch 02: retain pinned original vehicle identity through controller leases and cross-batch source-plan lifecycle regression |
| [`e5a5532bb2a7ca340fd4f92c25661496e36ed18a`](https://github.com/Righteous1776/VeilLink-NYC/commit/e5a5532bb2a7ca340fd4f92c25661496e36ed18a) | V15 Batch 02: qualified fixed vehicle atlas by authored map parcel, exact navigation markers and same-slot refresh state |
| [`a01d41c4b0d848fb8e17f623de65745deba2b80f`](https://github.com/Righteous1776/VeilLink-NYC/commit/a01d41c4b0d848fb8e17f623de65745deba2b80f) | V15 Batch 02: separate fixed-vehicle scene and UI input gates, qualify live presentation receipts and reject stale return actions |
| [`77b3575fdbecaa9d246f59568ce745e7241c2ea0`](https://github.com/Righteous1776/VeilLink-NYC/commit/77b3575fdbecaa9d246f59568ce745e7241c2ea0) | V15 Batch 02: expire stale fixed-vehicle touch evidence and reset rejected neutral acquisition |
| [`9bf1ae6a2bf2982a33ea8cb0962990b7ac636806`](https://github.com/Righteous1776/VeilLink-NYC/commit/9bf1ae6a2bf2982a33ea8cb0962990b7ac636806) | V15 Batch 02: exclusive fixed-vehicle touch gestures and legacy wheel suppression |
| [`5cc4409ebea5a8325320db41f3b64543108db041`](https://github.com/Righteous1776/VeilLink-NYC/commit/5cc4409ebea5a8325320db41f3b64543108db041) | V15 Batch 02: wire fixed-map vehicle owner transitions into simulation host with exact scene adapter and contextual requests |
| [`f6022867b9fbeb4e569466455861f348695ed4d4`](https://github.com/Righteous1776/VeilLink-NYC/commit/f6022867b9fbeb4e569466455861f348695ed4d4) | V15 Batch 02: repair journey view parsing and preserve standalone parking owner build boundaries |
| [`bb1744e10352fa1ba132ac210e6d8b808cf958e8`](https://github.com/Righteous1776/VeilLink-NYC/commit/bb1744e10352fa1ba132ac210e6d8b808cf958e8) | V15 Batch 02: fixed-map vehicle family binding, live scene admission contract and shared game-controller lease lifecycle |
| [`02b3734e4679b8c74514d1dc0fd5068b5640d262`](https://github.com/Righteous1776/VeilLink-NYC/commit/02b3734e4679b8c74514d1dc0fd5068b5640d262) | V15 Batch 02/03: record Owner fixed-map vehicle acquisition and shared mobility integration contract |
| [`c67597615259271a2917a857db7311ef091a830c`](https://github.com/Righteous1776/VeilLink-NYC/commit/c67597615259271a2917a857db7311ef091a830c) | V15 Batch 02: cache civilian source observations by actual committed actor state and transfer revision |
| [`eec5e679297fd20c18d25cbe33f6ddddeaa3632b`](https://github.com/Righteous1776/VeilLink-NYC/commit/eec5e679297fd20c18d25cbe33f6ddddeaa3632b) | V15 Batch 02: distinguish committed passenger rides, walking guide confirmations and legacy history with durable journey receipts |
| [`56ae1182e5d08a0fb00518d1d52795caffbaf8c5`](https://github.com/Righteous1776/VeilLink-NYC/commit/56ae1182e5d08a0fb00518d1d52795caffbaf8c5) | V15 Batch 02: main-world committed civilian event feed, stable local area selection, HUD refresh bounds and rail SDK compatibility |
| [`ee0d1fd8555d7eff63eff4f1898c4257ac0dd5db`](https://github.com/Righteous1776/VeilLink-NYC/commit/ee0d1fd8555d7eff63eff4f1898c4257ac0dd5db) | V15 Batch 02: publish qualified local civilian destination areas and native main-world navigation HUD |
| [`26737d50dc4d92aff8d690054fa207f622c6ec8c`](https://github.com/Righteous1776/VeilLink-NYC/commit/26737d50dc4d92aff8d690054fa207f622c6ec8c) | V15 Batch 02: accept exact foreign-route rejection in rail checkpoint regression |
| [`df10e0f93a1770b4f491aaab806bd3bc7c1ee414`](https://github.com/Righteous1776/VeilLink-NYC/commit/df10e0f93a1770b4f491aaab806bd3bc7c1ee414) | V15 Batch 02: rail receipt corruption matrix, two-stop compatibility and exact unavailable-span regression |
| [`0fb0089c5dbd82b415989d7978046942cca6c9f7`](https://github.com/Righteous1776/VeilLink-NYC/commit/0fb0089c5dbd82b415989d7978046942cca6c9f7) | V15 Batch 02: railway passenger interaction scene gates, protected travel saves, journey dashboard and cabin/continuation UI |
| [`43cd37200270e8f8e1b682ca8f123bc4cd4b9ca0`](https://github.com/Righteous1776/VeilLink-NYC/commit/43cd37200270e8f8e1b682ca8f123bc4cd4b9ca0) | V15 Batch 02: continuous fictional rail passenger journeys, exact span residency, cabin selection and persistent ride receipts |
| [`655ba97463687f43063dabd142b23ab9c9ceb4e9`](https://github.com/Righteous1776/VeilLink-NYC/commit/655ba97463687f43063dabd142b23ab9c9ceb4e9) | V15 Batch 02: correct directed bus fixture argument order reported by native CI |
| [`1fe0b99100dbb6aceb99b0348fa45c949ee8b20c`](https://github.com/Righteous1776/VeilLink-NYC/commit/1fe0b99100dbb6aceb99b0348fa45c949ee8b20c) | V15 Batch 02: owner-committed civilian activity receipts with bounded lifecycle, restore and boarding reconciliation |
| [`0d2648cd5ad29be75ddfc2dd043ec8614cbdfe21`](https://github.com/Righteous1776/VeilLink-NYC/commit/0d2648cd5ad29be75ddfc2dd043ec8614cbdfe21) | V15 Batch 02: directed live shuttle route progress, bounded local service report, native map feedback and civilian event census |
| [`b5a9753ebc43f135a1613f893bdedaa00d3e9a45`](https://github.com/Righteous1776/VeilLink-NYC/commit/b5a9753ebc43f135a1613f893bdedaa00d3e9a45) | V15 Batch 02: bounded weighted civilian itinerary search, weather-conditioned intent and committed activity lifecycle |
| [`8e5d7f0ba1ade15ae50fde29801a3bee19bdfcf7`](https://github.com/Righteous1776/VeilLink-NYC/commit/8e5d7f0ba1ade15ae50fde29801a3bee19bdfcf7) | V15 Batch 02: validate live C++ telemetry and exact wheel forces across full driving, restore and parking matrices |
| [`4f3b51049f8f5cba03d75abc0494b72138988d2b`](https://github.com/Righteous1776/VeilLink-NYC/commit/4f3b51049f8f5cba03d75abc0494b72138988d2b) | V15 Batch 02: native six-family road instrumentation, trip ownership and GPU-qualified touch/controller telemetry |
| [`97755a318bc27b0ef09af54cd4492129f68284a7`](https://github.com/Righteous1776/VeilLink-NYC/commit/97755a318bc27b0ef09af54cd4492129f68284a7) | V15 Batch 02: explicit simulator city pickup trial with intact shared loader and exact native restore |
| [`e92c8d11331b30575dac041f50eb829fe43a6b41`](https://github.com/Righteous1776/VeilLink-NYC/commit/e92c8d11331b30575dac041f50eb829fe43a6b41) | V15 Batch 02: preflight exact road bundle inventory and extend native pickup entry and continuation regressions |
| [`9ed02be355ccb8a7bc1ca3c86d13990fc4f98323`](https://github.com/Righteous1776/VeilLink-NYC/commit/9ed02be355ccb8a7bc1ca3c86d13990fc4f98323) | V15 Batch 02: retain four real qualified Metal road renderers throughout intact pickup GPU regression |
| [`c43f4d520bdde9daf2b9806d4dafcfbb337e93fb`](https://github.com/Righteous1776/VeilLink-NYC/commit/c43f4d520bdde9daf2b9806d4dafcfbb337e93fb) | V15 Batch 02: preflight road GPU budget and audit intact pickup coexistence with actual four-family pack |
| [`6f7e13322147c05608ee8bf9cc258cf297008735`](https://github.com/Righteous1776/VeilLink-NYC/commit/6f7e13322147c05608ee8bf9cc258cf297008735) | V15 Batch 02: measure intact pickup against live native profile without a second root fit |
| [`933cb63b67e2f4e8d688a644dbe3467b94275b32`](https://github.com/Righteous1776/VeilLink-NYC/commit/933cb63b67e2f4e8d688a644dbe3467b94275b32) | V15 Batch 02: isolate pickup wheel roll and capture eight focused Metal review views |
| [`0cc03cf739ad6215207e40246d2c76d2720f9e2a`](https://github.com/Righteous1776/VeilLink-NYC/commit/0cc03cf739ad6215207e40246d2c76d2720f9e2a) | V15 Batch 02: exercise tenth traffic obstacle and final oriented parking slot |
| [`d2a250ed547b00cdcc3acc83468b5787714154d4`](https://github.com/Righteous1776/VeilLink-NYC/commit/d2a250ed547b00cdcc3acc83468b5787714154d4) | V15 Batch 02: support sixth road family in checkpoint and collision structure without granting asset admission |
| [`676d6ae699cc998086da300ce968046899eea99b`](https://github.com/Righteous1776/VeilLink-NYC/commit/676d6ae699cc998086da300ce968046899eea99b) | V15 Batch 02: extract exact pickup review pack reader and reserve before candidate decode |
| [`8a1d172f02514b91fac3d1cac727f15059f72e7c`](https://github.com/Righteous1776/VeilLink-NYC/commit/8a1d172f02514b91fac3d1cac727f15059f72e7c) | V15 Batch 02: audit pickup retained body against measured steering wheel envelopes |
| [`e8a9a0c3641547684bf390e1b0e747394f935afb`](https://github.com/Righteous1776/VeilLink-NYC/commit/e8a9a0c3641547684bf390e1b0e747394f935afb) | V15 Batch 02: account for intact pickup upload scratch and Metal frame leases through shared resource authority |
| [`8b55dca5d7ecb630cd3b275cd34c6e081b633e02`](https://github.com/Righteous1776/VeilLink-NYC/commit/8b55dca5d7ecb630cd3b275cd34c6e081b633e02) | V15 Batch 02: correct pickup simulator workflow and validate intact review bundle before Xcode |
| [`5cf2884a557c0890a0855642ea659a5f0ee4842f`](https://github.com/Righteous1776/VeilLink-NYC/commit/5cf2884a557c0890a0855642ea659a5f0ee4842f) | V15 Batch 02: verify intact pickup material and steering via six actual simulator Metal readbacks |
| [`949b7eafa932506bf7ed9ea74c7b3ac726c4b4e4`](https://github.com/Righteous1776/VeilLink-NYC/commit/949b7eafa932506bf7ed9ea74c7b3ac726c4b4e4) | V15 Batch 02: stage intact pickup review pack and verify full-resolution resource threshold |
| [`7a2643ebc0206120d2a9d1a30e0472ed21a38ff8`](https://github.com/Righteous1776/VeilLink-NYC/commit/7a2643ebc0206120d2a9d1a30e0472ed21a38ff8) | V15 Batch 02: unify dense parked fleet validation and continuous oriented transfer clearance |
| [`c218211333372bb1e84a815a2888c4f0fb4c5688`](https://github.com/Righteous1776/VeilLink-NYC/commit/c218211333372bb1e84a815a2888c4f0fb4c5688) | V15 Batch 02: align parked road fleet with native oriented collision snapshot |
| [`a0d8973bb9d941f2e6c413c4bda886efa8f3c77e`](https://github.com/Righteous1776/VeilLink-NYC/commit/a0d8973bb9d941f2e6c413c4bda886efa8f3c77e) | V15 Batch 02: construct immutable checkpoint fixtures for parked elevation regression |
| [`2f2e1ad4962a94164d57ef52bf8931954f04e251`](https://github.com/Righteous1776/VeilLink-NYC/commit/2f2e1ad4962a94164d57ef52bf8931954f04e251) | V15 Batch 02: preserve parked bicycle and motorcycle surveyed elevations in existing checkpoints |
| [`ee924f1afbf13917ee64a0ac3c9438fa0d7beb4f`](https://github.com/Righteous1776/VeilLink-NYC/commit/ee924f1afbf13917ee64a0ac3c9438fa0d7beb4f) | V15 Batch 02/03: route existing calibrated pad poll to external game owner and yield idle source |
| [`bb47cf5fde843b24ff55f78f0da18353e856129f`](https://github.com/Righteous1776/VeilLink-NYC/commit/bb47cf5fde843b24ff55f78f0da18353e856129f) | V15 Batch 02/03: isolate input source release, centralize local sequence and gate background input |
| [`a1ae2511b00839c22fe03b0b84716ebe03103685`](https://github.com/Righteous1776/VeilLink-NYC/commit/a1ae2511b00839c22fe03b0b84716ebe03103685) | V15 Batch 02/03: owner-token game input channel with source arbitration and expiry |
| [`640afebe14bf7608421f67826175d028bbc56c2c`](https://github.com/Righteous1776/VeilLink-NYC/commit/640afebe14bf7608421f67826175d028bbc56c2c) | V15 Batch 02/03: fence legacy input and asynchronous checkpoints at shared vehicle ownership boundary |
| [`b03aadf6f4c6dc9fb031e52c2329e3bc6d0510a2`](https://github.com/Righteous1776/VeilLink-NYC/commit/b03aadf6f4c6dc9fb031e52c2329e3bc6d0510a2) | V15 Batch 02/03: shared atomic parking mobility ownership and input handoff contract |
| [`2eb33ab7943daad57bbb6ee9ba3231d25890be32`](https://github.com/Righteous1776/VeilLink-NYC/commit/2eb33ab7943daad57bbb6ee9ba3231d25890be32) | V15 Batch 02: clip fused pickup wheel boundaries with original attribute interpolation and geometry comparison |
| [`3389eb5cebbf92eed8b2705ad1b6f306f9500f80`](https://github.com/Righteous1776/VeilLink-NYC/commit/3389eb5cebbf92eed8b2705ad1b6f306f9500f80) | V15 Batch 02: derive pickup-specific donor wheel graft with immutable body source and review gates |
| [`34c12cf8f0e8fb53a5fe82d6882ef7b95ea725a1`](https://github.com/Righteous1776/VeilLink-NYC/commit/34c12cf8f0e8fb53a5fe82d6882ef7b95ea725a1) | V15 Batch 02: qualify all four road steering rigs before runtime resource admission |
| [`3251dbe4ab47839bb6c03e8da947cbca9d4da2a7`](https://github.com/Righteous1776/VeilLink-NYC/commit/3251dbe4ab47839bb6c03e8da947cbca9d4da2a7) | V15 Batch 02: source-relative front wheel steering rig and animation regressions |
| [`e6a969206b09bd4f01da40a274e5e6d8173f8965`](https://github.com/Righteous1776/VeilLink-NYC/commit/e6a969206b09bd4f01da40a274e5e6d8173f8965) | V15 Batch 02: tune low-speed road control and bind wheel motion to accepted native displacement |
| [`fa27940fe47631560d12c2111548e7948a017f0a`](https://github.com/Righteous1776/VeilLink-NYC/commit/fa27940fe47631560d12c2111548e7948a017f0a) | V15 Batch 02: preserve five owned road families across parking, rendering, traffic and checkpoint restore |
| [`f9bbd3b2df940a61b7713588b36a057f404defca`](https://github.com/Righteous1776/VeilLink-NYC/commit/f9bbd3b2df940a61b7713588b36a057f404defca) | V15 Batch 02: bind road family to mobility generation and permit checked parked car replacement |
| [`e7fee5b28b13374826db2014c73dee553a70a794`](https://github.com/Righteous1776/VeilLink-NYC/commit/e7fee5b28b13374826db2014c73dee553a70a794) | V15 Batch 02: unify road-family actor collision envelopes for placement, translation and steering |
| [`bc3fdf3eacb3efa8ddd050718fbfec596b4bb7dc`](https://github.com/Righteous1776/VeilLink-NYC/commit/bc3fdf3eacb3efa8ddd050718fbfec596b4bb7dc) | V15 Batch 02: remove top branding and display compact measured FPS HUD |
| [`d118b27db2d42b101cc5a6365081235b0b57ef15`](https://github.com/Righteous1776/VeilLink-NYC/commit/d118b27db2d42b101cc5a6365081235b0b57ef15) | V15 Batch 02: anchor ride wheel beside left stick, stabilize selection and calibrate pad aim |
| [`961f46103cb773f1b80c89ed30587ce2a1eb89a9`](https://github.com/Righteous1776/VeilLink-NYC/commit/961f46103cb773f1b80c89ed30587ce2a1eb89a9) | V15 batch 02: six native road families, footprint admission and shared surface dynamics |
| [`9ff5b625b3ec5515ab523e10eef9dee02545daf1`](https://github.com/Righteous1776/VeilLink-NYC/commit/9ff5b625b3ec5515ab523e10eef9dee02545daf1) | V15 batch 02: offline fictional 3D rail district, passenger journey and playable rail lab |
| [`fdd111171195171691ea8c5c4a425d47c5578791`](https://github.com/Righteous1776/VeilLink-NYC/commit/fdd111171195171691ea8c5c4a425d47c5578791) | V15 batch 02: independent 3D rail runtime and deterministic station service |
| [`003cf683dfa365d8f0b3d35439f9c7a7df7c1385`](https://github.com/Righteous1776/VeilLink-NYC/commit/003cf683dfa365d8f0b3d35439f9c7a7df7c1385) | V15 batch 02: shared native road support and surveyed player mobility dynamics |
| [`557d7ad8557792fb1927ba74b522a0d6ace2cb5c`](https://github.com/Righteous1776/VeilLink-NYC/commit/557d7ad8557792fb1927ba74b522a0d6ace2cb5c) | V15 batch 02: unify surveyed bus cabin frame and native passenger anchors |
| [`1a3505d123da545481d7ce359844ab1e8e6b064e`](https://github.com/Righteous1776/VeilLink-NYC/commit/1a3505d123da545481d7ce359844ab1e8e6b064e) | V15 batch 02: surveyed traffic support and shared render surface transform |
| [`795b6724731d629f9562d30f1e2a47a9625632e0`](https://github.com/Righteous1776/VeilLink-NYC/commit/795b6724731d629f9562d30f1e2a47a9625632e0) | V15 batch 02: synchronize transit observations and journey profiles with surveyed terrain authority |
| [`13e536768b6deec5446faf46dc19ff97a4de33f6`](https://github.com/Righteous1776/VeilLink-NYC/commit/13e536768b6deec5446faf46dc19ff97a4de33f6) | V15 batch 02: authenticated directed sidewalk access and transfer preview |
| [`6feeb5ce4e2b6e01b76674cd85e172fce47f598e`](https://github.com/Righteous1776/VeilLink-NYC/commit/6feeb5ce4e2b6e01b76674cd85e172fce47f598e) | V15 batch 02: connect native passenger exit evidence to station journey progression |

---
**交接结论**：停止独立开发，21 个未达到第4级的实现任务包、28 个正式验收未关闭任务包全部无损交接；保留已完成源码与验证产物。第四批接管所有代码/资源/接口/缺陷和性能职责；第五批保留独立最终验收。本文件是 audit 快照，不是 IPA/版本冻结或 release approval。


## 附录 A — 逐提交 push CI 历史索引（1–16/108）

每次查询均为当前返回的 push run 状态快照，不取消或重新触发。自动取消、失败和未完成均保留；不能据此覆盖 workflow_dispatch、schedule、rerun 的所有历史尝试。最新原生 CI 49432816944 的 job 152162004720 日志已直接核实：V15_RAIL_REMOTE_CONTINUITY PASS equivalentFrames=180 noRemotePresentation=true syntheticOnly=true；V15_RAIL_PLAYER_BRIDGE PASS movingFrames=258 atomicOwner=true syntheticOnly=true。

| Commit | Run / workflow / status |
|---|---|
| ee83b31689f9591516c3e29aee77c8191a146b21 | API 无 push run（非通过） |
| fe5854b83dd1d9abe94ca041a4813519f191d814 | [49432817066](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432817066) V14 Nova Pro Apple SDK source check (no IPA) — queued; [49432816944](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432816944) Native Development Checks — completed/success |
| df33a20cc667a3dcd61f4e80efe6a411fb8e59e9 | [49432770123](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432770123) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49432770051](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432770051) Native Development Checks — completed/success |
| dcee85f18481e42b8bb85b8f3c23fac2e2575c39 | [49432746212](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432746212) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49432746230](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432746230) Native Development Checks — completed/success |
| 13656727611f4106224a6dfc17cf724812210749 | [49432715840](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432715840) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49432715891](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432715891) Native Development Checks — completed/success |
| 99e359f2c48d886eda2bc3511433676c7b5accd7 | [49432653007](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432653007) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49432653224](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432653224) Native Development Checks — completed/success |
| 1541fd3b703cdd866b9aee1477206a7542762f43 | [49432603413](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432603413) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49432603361](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432603361) Native Development Checks — completed/success |
| 4f01fe4c1adeeb3e59a3ea2e3dcc991a46fa46e8 | [49432545800](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432545800) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49432545825](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432545825) Native Development Checks — completed/success |
| 193c998101a93992da3355b3774641ef0094bb4f | [49432526122](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432526122) V15 original walker GPU presentation (no IPA) — queued; [49432526019](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432526019) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49432526090](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49432526090) Native Development Checks — completed/success |
| c361e403691b7f5866c0b7a174ad141f0c3ab596 | API 无 push run（非通过） |
| 6204a90d1fa433a3bf8f9b4ba185c88625b33119 | [49431709632](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431709632) Native Development Checks — completed/success; [49431709628](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431709628) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49431709651](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431709651) V15 original walker GPU presentation (no IPA) — in_progress |
| 0c3061211f9a31b7efd694889db2384048883ed7 | [49431681790](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431681790) Native Development Checks — completed/success |
| dd5a60761839f6c2e424e0f9ac059ba033225325 | [49431658472](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431658472) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49431658291](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431658291) Native Development Checks — completed/success |
| 1c07f5a80cc0d79386481c5ff75b96df440d8843 | [49431588938](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431588938) V15 Shared Mobility Parking Contract — completed/success; [49431589005](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431589005) Native Development Checks — completed/success |
| c62a4c5508631d54f6ed3507909ab4b61a89c9fa | [49431552112](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431552112) V15 Shared Mobility Parking Contract — completed/success; [49431552039](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431552039) Native Development Checks — completed/success; [49431551945](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431551945) V15 parking original Metal asset plan (no IPA) — completed/success |
| 285abec901c76d7ce1aa7e08a165a693f06a64c7 | [49431452004](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431452004) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49431452073](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431452073) Native Development Checks — completed/success; [49431452024](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431452024) V15 original walker GPU presentation (no IPA) — in_progress |


### 附录 A（17–32/108）

| Commit | Run / workflow / status |
|---|---|
| 20700c38bfba1895d5315985c736ee9f6517c626 | [49431413070](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431413070) Native Development Checks — completed/success |
| b8d8dda6fb2557e54b800ad8edf9b8bf23f0e4b1 | [49431398609](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431398609) Native Development Checks — completed/success |
| 50e2ebfd38642006f99dd6629992e2628a7d1e89 | [49431314395](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431314395) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49431314424](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431314424) Native Development Checks — completed/success |
| 49dbe6f325e639410bf4f28a8774e77fe8dee65c | API 无 push run（非通过） |
| 50dbbae019d21c5962eeb7737129fe8d1e187743 | [49431004676](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431004676) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49431004878](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49431004878) Native Development Checks — completed/success |
| 69af16df493604e8de976b3a24c616fe1d1db0d7 | [49430968253](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430968253) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49430968188](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430968188) Native Development Checks — completed/success |
| 93048d58c9d2b2e19dfe1c67fe300bdb1a01f4b8 | [49430902448](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430902448) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49430902012](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430902012) Native Development Checks — completed/success |
| 992a96a8cfe4959bc3de226ea32959188409d3dc | [49430852699](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430852699) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49430852510](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430852510) Native Development Checks — completed/success |
| f60445650c596673139f274f07ff3aed4490241d | [49430830054](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430830054) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49430830008](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49430830008) Native Development Checks — completed/success |
| 44f01778aa129f86ef880909e302e09965fa3473 | API 无 push run（非通过） |
| f3bf70a70f7249637ed7df82c251d09256196d9d | API 无 push run（非通过） |
| 95593cefcce40bf277b0068b371b6516e462bb86 | [49429053266](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49429053266) Native Development Checks — completed/success; [49429053387](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49429053387) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| e23a36ba716f430d3051783c1386af54875272ef | [49429021923](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49429021923) Native Development Checks — completed/success; [49429021819](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49429021819) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| cb672548171998d24095a8c14c93338e7ad23760 | [49428961334](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428961334) Native Development Checks — completed/success; [49428961408](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428961408) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 464607882e653336d327b789ece54e2b7130f732 | [49428277954](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428277954) Native Development Checks — completed/success |
| 0d4d1d8ac32749ce9f5293201a0a9493f00789ba | [49428259657](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428259657) Native Development Checks — completed/failure |


### 附录 A（33–48/108）

| Commit | Run / workflow / status |
|---|---|
| 7b5d30d4463e80d932c3deb6f4d4229cd7ede87b | [49428193224](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428193224) Native Development Checks — completed/success; [49428193064](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428193064) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 4c7360d0b94361848f4ae243f9d287adae5dbe47 | [49428164236](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428164236) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49428164244](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49428164244) Native Development Checks — completed/success |
| 03739d2ffae5051d213f51931ad6b7ad18038072 | [49427999221](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427999221) Native Development Checks — completed/success |
| d5f0730dbe2942ed208b498699031661b8c77008 | [49427970961](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427970961) Native Development Checks — completed/success |
| afca8c887b00e8cdaa92b80ac1c5fda4dc805ebc | [49427922673](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427922673) V15 original walker GPU presentation (no IPA) — queued; [49427922630](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427922630) Native Development Checks — completed/success; [49427922535](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427922535) V15 retail transaction and journal (no IPA) — completed/failure |
| 8f02b6beaddc52d04e6c6f2ac7503d790444be7d | [49427853682](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427853682) Native Development Checks — completed/failure |
| df15efeaadbf89b31fe0dc8204cacab2eb6d4834 | [49427792711](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427792711) V15 retail transaction and journal (no IPA) — queued; [49427792664](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427792664) Native Development Checks — completed/failure; [49427792802](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427792802) V15 original walker GPU presentation (no IPA) — completed/failure |
| eb023738dce00fd86a3786d39af72f848bb80f92 | [49427764775](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427764775) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49427764764](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427764764) Native Development Checks — completed/success |
| 1020e9d8bd832b9a083c67553fea2da6985d6e76 | [49427741692](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49427741692) Native Development Checks — completed/success |
| 66fd19f42d046a8d5c6602c2a816a81f47d81822 | [49426318689](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49426318689) Native Development Checks — completed/success; [49426318687](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49426318687) V15 Shared Mobility Parking Contract — completed/success |
| 4a19a416bd99c78a6dc0b15fa0fd80792ff1535a | [49426271874](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49426271874) V15 Shared Mobility Parking Contract — completed/success; [49426271906](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49426271906) V15 parking original Metal asset plan (no IPA) — completed/success; [49426271842](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49426271842) Native Development Checks — completed/success |
| c68a8443f76a396335710e5d40a2efabe32914f2 | [49314605474](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49314605474) V14 Nova Pro Apple SDK source check (no IPA) — completed/failure; [49314605490](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49314605490) V15 Shared Mobility Parking Contract — completed/success; [49314605443](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49314605443) V15 Aerospace Mobility Lab — completed/success; [49314605698](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49314605698) V15 parking original Metal asset plan (no IPA) — completed/success; [49314605614](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49314605614) Native Development Checks — completed/success |
| e5a5532bb2a7ca340fd4f92c25661496e36ed18a | [49313969718](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313969718) Native Development Checks — completed/success; [49313969406](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313969406) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49313969494](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313969494) V15 original walker GPU presentation (no IPA) — completed/failure; [49313969401](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313969401) V15 Shared Mobility Parking Contract — completed/success |
| a01d41c4b0d848fb8e17f623de65745deba2b80f | [49313285752](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313285752) V15 Shared Mobility Parking Contract — completed/success; [49313285689](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313285689) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49313285563](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313285563) Native Development Checks — completed/success; [49313285603](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49313285603) V15 original walker GPU presentation (no IPA) — completed/failure |
| 77b3575fdbecaa9d246f59568ce745e7241c2ea0 | [49312593182](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312593182) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49312593070](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312593070) Native Development Checks — completed/success; [49312593208](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312593208) V15 original walker GPU presentation (no IPA) — completed/success; [49312593116](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312593116) V15 Shared Mobility Parking Contract — completed/success |
| 9bf1ae6a2bf2982a33ea8cb0962990b7ac636806 | [49312449297](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312449297) V15 original walker GPU presentation (no IPA) — completed/success; [49312449282](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312449282) Native Development Checks — completed/success; [49312449981](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312449981) V15 Shared Mobility Parking Contract — completed/success; [49312449271](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312449271) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |


### 附录 A（49–64/108）

| Commit | Run / workflow / status |
|---|---|
| 5cc4409ebea5a8325320db41f3b64543108db041 | [49312103308](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312103308) V15 original walker GPU presentation (no IPA) — completed/success; [49312103348](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312103348) V15 Shared Mobility Parking Contract — completed/success; [49312103411](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312103411) Native Development Checks — completed/success; [49312103423](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49312103423) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| f6022867b9fbeb4e569466455861f348695ed4d4 | [49310634407](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310634407) V15 parking original Metal asset plan (no IPA) — completed/success; [49310634448](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310634448) V15 Aerospace Mobility Lab — completed/success; [49310634271](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310634271) Native Development Checks — completed/success; [49310634364](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310634364) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| bb1744e10352fa1ba132ac210e6d8b808cf958e8 | [49310375756](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310375756) V15 Shared Mobility Parking Contract — completed/success; [49310375547](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310375547) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49310375645](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310375645) Native Development Checks — completed/failure; [49310375730](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310375730) V15 parking original Metal asset plan (no IPA) — completed/failure; [49310375429](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49310375429) V15 Aerospace Mobility Lab — completed/success |
| 02b3734e4679b8c74514d1dc0fd5068b5640d262 | API 无 push run（非通过） |
| c67597615259271a2917a857db7311ef091a830c | [49306584258](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49306584258) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49306583786](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49306583786) Native Development Checks — completed/failure |
| eec5e679297fd20c18d25cbe33f6ddddeaa3632b | [49306411937](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49306411937) Native Development Checks — completed/failure |
| 56ae1182e5d08a0fb00518d1d52795caffbaf8c5 | [49306108377](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49306108377) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49306108427](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49306108427) Native Development Checks — completed/success; [49306108365](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49306108365) V15 original walker GPU presentation (no IPA) — completed/failure |
| ee0d1fd8555d7eff63eff4f1898c4257ac0dd5db | [49305726810](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49305726810) Native Development Checks — completed/success; [49305726675](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49305726675) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49305726774](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49305726774) V15 original walker GPU presentation (no IPA) — completed/failure |
| 26737d50dc4d92aff8d690054fa207f622c6ec8c | [49302004642](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49302004642) V14 Nova Pro Apple SDK source check (no IPA) — completed/failure; [49302004674](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49302004674) Native Development Checks — completed/success |
| df10e0f93a1770b4f491aaab806bd3bc7c1ee414 | [49301844194](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49301844194) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49301844315](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49301844315) Native Development Checks — completed/failure |
| 0fb0089c5dbd82b415989d7978046942cca6c9f7 | [49301606876](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49301606876) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49301606825](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49301606825) Native Development Checks — completed/failure |
| 43cd37200270e8f8e1b682ca8f123bc4cd4b9ca0 | [49301187598](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49301187598) Native Development Checks — completed/failure; [49301187455](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49301187455) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 655ba97463687f43063dabd142b23ab9c9ceb4e9 | [49288406425](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49288406425) Native Development Checks — completed/success |
| 1fe0b99100dbb6aceb99b0348fa45c949ee8b20c | [49288300107](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49288300107) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49288300342](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49288300342) Native Development Checks — completed/failure |
| 0d2648cd5ad29be75ddfc2dd043ec8614cbdfe21 | [49287927344](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49287927344) Native Development Checks — completed/failure; [49287927217](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49287927217) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| b5a9753ebc43f135a1613f893bdedaa00d3e9a45 | [49287498127](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49287498127) Native Development Checks — completed/success; [49287498131](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49287498131) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |


### 附录 A（65–80/108）

| Commit | Run / workflow / status |
|---|---|
| 8e5d7f0ba1ade15ae50fde29801a3bee19bdfcf7 | [49286715919](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49286715919) Native Development Checks — completed/success; [49286716008](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49286716008) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 4f3b51049f8f5cba03d75abc0494b72138988d2b | [49286229304](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49286229304) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49286229336](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49286229336) V15 Road Runtime Pack — completed/success; [49286229451](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49286229451) V15 intact pickup Metal pixels (no IPA) — completed/success; [49286229198](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49286229198) Native Development Checks — completed/success; [49286229225](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49286229225) V15 Road Source Binding — completed/success |
| 97755a318bc27b0ef09af54cd4492129f68284a7 | [49285472145](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49285472145) V15 intact pickup Metal pixels (no IPA) — completed/failure; [49285471875](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49285471875) V15 Pickup Full Resolution Review Pack — completed/success; [49285471925](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49285471925) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49285472100](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49285472100) V15 Road Runtime Pack — completed/success; [49285471961](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49285471961) V15 Road Source Binding — completed/success; [49285471973](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49285471973) Native Development Checks — completed/success |
| e92c8d11331b30575dac041f50eb829fe43a6b41 | [49284474135](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49284474135) V15 Road Runtime Pack — completed/success; [49284473993](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49284473993) V15 Road Source Binding — completed/success; [49284473930](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49284473930) V15 Pickup Full Resolution Review Pack — completed/success; [49284474123](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49284474123) V15 intact pickup Metal pixels (no IPA) — completed/failure; [49284473999](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49284473999) Native Development Checks — completed/failure; [49284474106](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49284474106) V14 Nova Pro Apple SDK source check (no IPA) — completed/failure |
| 9ed02be355ccb8a7bc1ca3c86d13990fc4f98323 | [49278492093](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49278492093) V15 intact pickup Metal pixels (no IPA) — completed/failure; [49278491977](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49278491977) Native Development Checks — completed/success |
| c43f4d520bdde9daf2b9806d4dafcfbb337e93fb | [49214491525](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214491525) Native Development Checks — completed/success; [49214491704](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214491704) V15 Road Runtime Pack — completed/success; [49214491455](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214491455) V15 Pickup Full Resolution Review Pack — completed/success; [49214491596](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214491596) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49214491622](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214491622) V15 Road Source Binding — completed/success |
| 6f7e13322147c05608ee8bf9cc258cf297008735 | [49214210336](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214210336) V15 Pickup Full Resolution Review Pack — completed/success; [49214210383](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214210383) V15 Road Source Binding — completed/success; [49214210391](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49214210391) Native Development Checks — completed/success |
| 933cb63b67e2f4e8d688a644dbe3467b94275b32 | [49213564163](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49213564163) V15 intact pickup Metal pixels (no IPA) — completed/success; [49213563995](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49213563995) Native Development Checks — completed/success |
| 0cc03cf739ad6215207e40246d2c76d2720f9e2a | [49212674058](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49212674058) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49212674021](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49212674021) Native Development Checks — completed/success |
| d2a250ed547b00cdcc3acc83468b5787714154d4 | [49212532265](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49212532265) V15 Shared Mobility Parking Contract — completed/success; [49212532228](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49212532228) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49212532221](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49212532221) Native Development Checks — completed/failure |
| 676d6ae699cc998086da300ce968046899eea99b | [49211893483](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49211893483) V15 Pickup Full Resolution Review Pack — completed/success; [49211893508](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49211893508) Native Development Checks — completed/success; [49211893495](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49211893495) V15 intact pickup Metal pixels (no IPA) — completed/success |
| 8a1d172f02514b91fac3d1cac727f15059f72e7c | [49210956473](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49210956473) V15 Pickup Wheel Clearance Review — completed/success; [49210956246](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49210956246) Native Development Checks — completed/success |
| e8a9a0c3641547684bf390e1b0e747394f935afb | [49210440651](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49210440651) Native Development Checks — completed/success; [49210440649](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49210440649) V15 intact pickup Metal pixels (no IPA) — completed/failure; [49210440604](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49210440604) V15 Pickup Full Resolution Review Pack — completed/success |
| 8b55dca5d7ecb630cd3b275cd34c6e081b633e02 | [49209508614](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49209508614) Native Development Checks — completed/success; [49209508688](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49209508688) V15 intact pickup Metal pixels (no IPA) — completed/success |
| 5cf2884a557c0890a0855642ea659a5f0ee4842f | [49209202967](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49209202967) V15 intact pickup Metal pixels (no IPA) — completed/failure; [49209203026](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49209203026) Native Development Checks — completed/success |
| 949b7eafa932506bf7ed9ea74c7b3ac726c4b4e4 | [49208782548](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49208782548) V15 Pickup Full Resolution Review Pack — completed/success; [49208782607](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49208782607) Native Development Checks — completed/success |


### 附录 A（81–96/108）

| Commit | Run / workflow / status |
|---|---|
| 7a2643ebc0206120d2a9d1a30e0472ed21a38ff8 | [49207841547](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49207841547) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49207841497](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49207841497) Native Development Checks — completed/success |
| c218211333372bb1e84a815a2888c4f0fb4c5688 | [49207278266](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49207278266) Native Development Checks — completed/success; [49207278290](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49207278290) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| a0d8973bb9d941f2e6c413c4bda886efa8f3c77e | [49197250237](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49197250237) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49197250239](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49197250239) Native Development Checks — completed/success |
| 2f2e1ad4962a94164d57ef52bf8931954f04e251 | [49197158304](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49197158304) Native Development Checks — completed/success; [49197158323](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49197158323) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| ee924f1afbf13917ee64a0ac3c9438fa0d7beb4f | [49196693311](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49196693311) Native Development Checks — completed/success; [49196693210](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49196693210) V15 Shared Mobility Parking Contract — completed/success; [49196693273](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49196693273) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| bb47cf5fde843b24ff55f78f0da18353e856129f | [49195351719](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49195351719) Native Development Checks — completed/success; [49195351723](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49195351723) V15 Shared Mobility Parking Contract — completed/success; [49195351678](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49195351678) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| a1ae2511b00839c22fe03b0b84716ebe03103685 | [49118850344](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49118850344) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49118850396](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49118850396) V15 Shared Mobility Parking Contract — completed/success; [49118850440](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49118850440) Native Development Checks — completed/success |
| 640afebe14bf7608421f67826175d028bbc56c2c | [49118363558](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49118363558) V15 Shared Mobility Parking Contract — completed/success; [49118363557](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49118363557) Native Development Checks — completed/success; [49118363539](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49118363539) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| b03aadf6f4c6dc9fb031e52c2329e3bc6d0510a2 | [49117517351](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49117517351) V15 Shared Mobility Parking Contract — completed/success; [49117517307](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49117517307) Native Development Checks — completed/success; [49117517247](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49117517247) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 2eb33ab7943daad57bbb6ee9ba3231d25890be32 | [49116991649](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49116991649) V15 Pickup Donor Wheel Graft — completed/success; [49116991490](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49116991490) Native Development Checks — completed/success |
| 3389eb5cebbf92eed8b2705ad1b6f306f9500f80 | [49116375126](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49116375126) Native Development Checks — completed/success; [49116375129](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49116375129) V15 Pickup Donor Wheel Graft — completed/success |
| 34c12cf8f0e8fb53a5fe82d6882ef7b95ea725a1 | [49115942435](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115942435) V15 Road Runtime Pack — completed/success; [49115942310](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115942310) V15 Road Source Binding — completed/success; [49115942436](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115942436) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49115942320](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115942320) Native Development Checks — completed/success |
| 3251dbe4ab47839bb6c03e8da947cbca9d4da2a7 | [49115886035](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115886035) V15 Road Source Binding — completed/success; [49115886078](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115886078) Native Development Checks — completed/success; [49115886022](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115886022) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49115885987](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115885987) V14 Unified Offline Vehicle Packs — completed/success |
| e6a969206b09bd4f01da40a274e5e6d8173f8965 | [49115546346](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115546346) Native Development Checks — completed/success; [49115546381](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115546381) V15 Road Source Binding — completed/success; [49115546388](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115546388) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| fa27940fe47631560d12c2111548e7948a017f0a | [49115148953](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115148953) Native Development Checks — completed/success; [49115148844](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49115148844) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| f9bbd3b2df940a61b7713588b36a057f404defca | [49114727482](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49114727482) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49114727494](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49114727494) Native Development Checks — completed/success |


### 附录 A（97–108/108）

| Commit | Run / workflow / status |
|---|---|
| e7fee5b28b13374826db2014c73dee553a70a794 | [49114480741](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49114480741) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49114480758](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49114480758) V15 Road Source Binding — completed/success; [49114480742](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49114480742) Native Development Checks — completed/success |
| bc3fdf3eacb3efa8ddd050718fbfec596b4bb7dc | [49113526301](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49113526301) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [49113526300](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49113526300) Native Development Checks — completed/success |
| d118b27db2d42b101cc5a6365081235b0b57ef15 | [49113113073](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49113113073) Native Development Checks — completed/success; [49113112908](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/49113112908) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 961f46103cb773f1b80c89ed30587ce2a1eb89a9 | [48208979433](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48208979433) Native Development Checks — completed/success; [48208979556](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48208979556) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 9ff5b625b3ec5515ab523e10eef9dee02545daf1 | [48203573119](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48203573119) V14 Nova Pro Apple SDK source check (no IPA) — completed/failure; [48203573217](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48203573217) Native Development Checks — completed/failure |
| fdd111171195171691ea8c5c4a425d47c5578791 | [48202327555](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48202327555) Native Development Checks — completed/success |
| 003cf683dfa365d8f0b3d35439f9c7a7df7c1385 | [48199907925](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48199907925) Native Development Checks — completed/failure; [48199908020](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48199908020) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled |
| 557d7ad8557792fb1927ba74b522a0d6ace2cb5c | [48199293667](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48199293667) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [48199293656](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48199293656) Native Development Checks — completed/failure |
| 1a3505d123da545481d7ce359844ab1e8e6b064e | [48198217749](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48198217749) Native Development Checks — completed/success |
| 795b6724731d629f9562d30f1e2a47a9625632e0 | [48197576766](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48197576766) Native Development Checks — completed/success |
| 13e536768b6deec5446faf46dc19ff97a4de33f6 | [48196899582](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48196899582) V14 Nova Pro Apple SDK source check (no IPA) — completed/success; [48196899630](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48196899630) Native Development Checks — completed/success |
| 6feeb5ce4e2b6e01b76674cd85e172fce47f598e | [48195544835](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48195544835) Native Development Checks — completed/success; [48195544829](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48195544829) V14 Nova Pro Apple SDK source check (no IPA) — completed/success |


### 附录 B — 8 个已定位的未标记早期关键提交

| Commit | Run / workflow / status |
|---|---|
| 2d662cf97c5b306f25760251a8f215b288699ff3 | [48078055980](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48078055980) Native Development Checks — completed/success |
| bafdc787f6a76e0586a386a8812a590d2bb642d6 | [48079341470](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48079341470) Native Development Checks — completed/success |
| 2bcf0393484c892c8865ff7d80910ffa165d1186 | [48079690624](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48079690624) Native Development Checks — completed/success; [48079690520](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48079690520) V14 Nova Pro Apple SDK source check (no IPA) — completed/failure |
| f97c28d2cfd53f85aee27327216749e48b890ef1 | [48080224115](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48080224115) Native Development Checks — completed/success |
| 1ff336bc6d84a39dca94faf57b979b384010ab35 | [48209277485](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48209277485) Native Development Checks — completed/success; [48209277644](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48209277644) V15 Road Source Binding — completed/success |
| 5aa97aace895d2016df788878031a0ce71c061d2 | [48329052619](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48329052619) V15 Road Runtime Pack — completed/success; [48329052774](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48329052774) Native Development Checks — completed/success; [48329052914](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48329052914) V14 Nova Pro Apple SDK source check (no IPA) — completed/cancelled; [48329052717](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48329052717) V15 Road Source Binding — completed/success |
| e2f08980411a04d2c6792efca107bdbdd6acdf81 | [48619980676](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48619980676) Native Development Checks — completed/success; [48619978285](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48619978285) .github/workflows/v15-road-asset-binding.yml — completed/failure |
| 9012040c682c68173509ff937ac6907c49c59b51 | [48208399568](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48208399568) V15 Imported Rail Runtime Pack — completed/success; [48208399440](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48208399440) V14 Nova Pro Apple SDK source check (no IPA) — completed/failure; [48208399860](https://github.com/Righteous1776/VeilLink-NYC/actions/runs/48208399860) Native Development Checks — completed/failure |


### 附录 C — 审计范围与核验结论

逐提交查询已覆盖 108 个带批次标记及 8 个早期关键提交（116 个查询入口）；查询失败 0 个。按附录 A/B 可解析的唯一 run ID 数：262，状态分布 queued=4；success=155；cancelled=65；in_progress=2；failure=36。状态快照取各查询时点，排队/运行中保留，后续结果归第四批跟踪。GitHub API 不提供通过本连接器穷尽所有历史触发、每个 rerun attempt 或所有无批次标记的混合提交；不可将此限制解释为无其他失败。原始 issue、commit、Actions 与 artifact 均保留。最新 49432816944 已明确核实真实 native log。该交接仅文档改动，无生产代码、取消 CI 或 IPA 操作。
