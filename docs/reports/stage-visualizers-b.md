# Stage Visualizers B —— 云阶 / 镜台 / 时计 与播放页舞台合成

- 仓库：`F:\Agent_Work\Code\Foila-ios`
- 上游参考（只读）：`F:\Agent_Work\Code\folia-major-upstream`
- 目标平台：iOS 16.0 / Swift 5；不引第三方库；Metal/MetalKit/CoreAnimation 系统框架
- 范围目录：`Folia/Visualizers/Partita/`、`Folia/Visualizers/Diorama/`、`Folia/Visualizers/Pendolo/`、`Folia/Visualizers/Stage/`、`FoliaTests/`；`Folia/Core/` 契约只读，未做 git 操作

---

## 1. 文件清单

### Folia/Visualizers/Partita/（云阶 partita）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `PartitaTuning.swift` | 调参结构、默认值、区间解析、持久化字典 | `partita/tuning.ts`、`types.ts:536-542` |
| `PartitaLayout.swift` | 字形拆分、词级随机偏移、顺序分栏、缓存键、LRU 缓存 | `partita/partitaLayout.ts` |
| `PartitaOverlap.swift` | 词包络 reach、词对间距、行间距消解 | `partita/partitaOverlap.ts`、`glowWordOverlap.ts` |
| `PartitaRenderer.swift` | `VisualizerRendering` 实现、舞台视图、chunk 视图、设置面板 | `partita/VisualizerPartita.tsx`、`PartitaChunk.tsx` |

### Folia/Visualizers/Diorama/（镜台 diorama）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `DioramaTuning.swift` | 调参结构、几何可见性子结构、区间钳制、默认字典 | `diorama/tuning.ts`、`types.ts:1010-1097` |
| `DioramaBeatRipples.swift` | 节拍计数器、编队脉冲、涟漪档位、歌词起跳、包络步进 | `diorama/dioramaBeatRipples.ts` |
| `DioramaSceneConstants.swift` | 挂载窗口、邻行透明度、雾带、生命周期、配色阻尼、跟唱上限、编队音频缩放上限 1.44 | `diorama/dioramaSceneConstants.ts`、`cameraPath.ts:764` |
| `DioramaMoteField.swift` | 帧/三轴结构、确定性伪随机、基数反函数、微尘滑窗写入、编队点生成、家族半径/簇半径 | `diorama/dioramaMoteField.ts`、`dioramaGeometry.ts`、`cameraPath.ts` |
| `DioramaFormation.swift` | 路径帧（turtle 平移 + 朝向）、文本放置、13 镜头权重选型去重、逐镜头编队体素规格与消解 | `diorama/cameraPath.ts:196-262,359-547,870-1010`、`dioramaGeometry.ts:28-34` |
| `DioramaTextMeasure.swift` | CoreText 栅格字号词宽测量、分词前缀推进、px→世界单位换算 | `diorama/dioramaTextRaster.ts`、`fontStacks.ts`、`dioramaSceneLayout.ts:203` |
| `DioramaParticleModel.swift` | 编队点云 + 微尘 + 涟漪顶点模型、配色阻尼、生命周期透明度；编队规格与词宽测量接入 | `diorama/dioramaParticleModel.ts`、`dioramaParticleMaterials.ts` |
| `DioramaMetalView.swift` | MTKView 点精灵渲染管线、视角投影、节拍订阅 | `diorama/VisualizerDiorama.tsx` |
| `dioramaShaders.metal` | 顶点/片元着色器（软圆点精灵） | three.js 粒子材质等价物 |

### Folia/Visualizers/Pendolo/（时计 pendolo）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `PendoloTuning.swift` | 调参结构、区间钳制、装饰枚举校验、默认字典 | `pendolo/tuning.ts`、`types.ts:630-657` |
| `PendoloMotionProfile.swift` | 强度画像表、副歌强调呈现 | `pendoloMotionProfile.ts` |
| `PendoloGeometry.swift` | 轮心位置、擒纵弧布局、邻行透明度/缩放 | `pendoloGeometry.ts` |
| `PendoloClockworkMotion.swift` | 摆轮相位、秒轮/传动轮弹簧仿真、节拍换向 | `pendoloClockworkMotion.ts` |
| `PendoloColorRuns.swift` | 相邻同色字形合并为排版段 | `pendoloColorRuns.ts` |
| `PendoloParallax.swift` | 各部件分层视差高度表 | `pendoloParallax.ts` |
| `PendoloDialProjection.swift` | 倾斜/镜像/轮心视角/分层投影矩阵、点投影、求逆 | `pendoloDialProjection.ts` |
| `PendoloView.swift` | 表盘/齿轮/刻度/歌词标签舞台视图、节拍订阅、封面压表盘图层、摆轮主题图标层、设置面板 | `pendolo/VisualizerPendolo.tsx`、`PendoloClockworkCanvas.tsx`、`pendoloClockworkDraw2d.ts:213-232` |

### Folia/Visualizers/Stage/（舞台合成）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `StageSongHandoff.swift` | 提交闸门决策、纯器乐确认、incoming 交接纯映射、交接进度曲线 | `songHandover.ts`、`useVisualizerSongHandoff.ts`、`services/automix/handoffProgress.ts` |
| `StageStyleTransition.swift` | 软焦点转场关键帧、已显示层状态机 | `styleTransition/softFocus.ts`、`layerTransition.ts` |
| `StageBackgroundView.swift` | 基底色 + 封面流体层 + 对角渐变/径向光晕 + 15 形状/20 微粒/主题图标槽位 + 暗角 | `backgrounds/common/GeometricBackground.tsx`、`FluidBackground.tsx` |
| `StageCoverImage.swift` | 封面加载/缓存；离屏烘焙低分辨率 aspectFill 裁切 + CIGaussianBlur(σ=20) + 320 宽缩放 | `backgrounds/common/FluidBackground.tsx` |
| `StageLucideIcons.swift` | 12 个 lucide-static 0.469.0 图标注册表、按名解析回退 Star；轻量 SVG path 解析（M/L/H/V/C/S/Q/A/Z，椭圆弧采样 24 段折线） | `services/lucideIconResolver.ts`、`lucidePath2d.ts` |
| `StageVideoLayerFrame.swift` | aspectFill 基准、平移/缩放/旋转归一化数学 | `videoLayer/VideoLayer.tsx` |
| `StageVideoLayerView.swift` | AVPlayer 循环、手势定位、独立 opacity 层、按歌/全局持久化 | `videoLayer/VideoLayer.tsx`、`stores/useVideoLayerSettingsStore.ts` |
| `StageInputProvider.swift` | `VisualizerInputProviding` 实现：每帧输入、handoff 订阅、seek、按当前样式 id 调参回写 | `definition.ts` VisualizerSharedProps |
| `StageHostView.swift` | SwiftUI 宿主模型（@Published 图层、惰性建宿主视图、CADisplayLink 刷新）、层叠合成、`renderer(forStyle:)` 解析、视频层装配、真 blur 转场修饰 | `VisualizerRenderer.tsx`、`VisualizerBackdrop.tsx` |
| `PlayerStageView.swift` | 固定契约 `PlayerStageView: View`（UI 模块直接嵌用） | 播放页舞台 |
| `StageVisualizersBootstrap.swift` | 三套渲染器注册入口 | `VisualizersBootstrap` |
| `StageColor.swift` | Color↔UIColor 桥接、Binding 回调扩展 | — |

### FoliaTests/

| 文件 | 覆盖 |
| --- | --- |
| `StagePartitaLayoutTests.swift` | 顺序分栏数量与确定性、错落钳制/有序、防重叠间距非负、词包络随缩放单调 |
| `StageVideoLayerFrameTests.swift` | aspectFill 缩放、基准变换、平移往返、缩放下限、旋转累加 |
| `StageHandoffMappingTests.swift` | progressSince、交接进度边界/单调/crossover 对齐、提交闸门决策、纯器乐确认 |
| `StageVideoLayerPersistenceTests.swift` | VideoLayerConfig / 按歌字典 Codable 往返、全局默认禁用 |
| `StageDioramaFormationTests.swift` | 镜头选型确定性、跨行不重复、13 镜头编队体素非空且合法、路径帧计数推进、文本放置有界 |
| `StageDioramaTextMeasureTests.swift` | 空串为零、拉丁/CJK 宽度为正且单调、前缀宽度不超总量、分词单元前缀推进有序 |
| `StageHandoffIncomingTests.swift` | incoming 标题/艺术家/封面/主题/歌词/进度/行下标映射；同首（repeat-one）返回 nil；进度钳制 0..1 |
| `StageLucideIconTests.swift` | 未命中回退 Star、注册表图标路径非空、circle 元素保留、路径按目标矩形缩放 |

---

## 2. 三套动画逐参数对照

### 2.1 云阶 Partita

| 参数 / 算法 | 上游位置（文件:行） | iOS 位置 |
| --- | --- | --- |
| 引导线开关 `showGuideLines` | `types.ts:537` | `PartitaTuning.swift`、`PartitaRenderer.swift` 设置面板 |
| 语义排版 `useSemanticLayout` | `types.ts:538` | 同上 |
| 错落区间 `staggerMin/Max` | `types.ts:539-540`；钳制 `partitaLayout.ts:83-94` | `PartitaTuningResolver.resolve` |
| 防重叠 `avoidOverlap` | `types.ts:541` | 同上 |
| 错落钳制 0…180、两端交换有序 | `partitaLayout.ts:85-91` | `PartitaTuningResolver.resolve` |
| 字形拆分（Character 字形簇） | `partitaLayout.ts:71-77` | `partitaSplitGraphemes` |
| 词级随机偏移（sin 哈希种子） | `partitaLayout.ts:97-125` | `buildPartitaWordConfigs` |
| 混沌/平静/普通 的散布与旋转基准 | `partitaLayout.ts:103-108` | `buildPartitaWordConfigs` |
| 顺序分栏：行数、chunk 长度不均、钳制 | `partitaLayout.ts:139-192` | `buildPartitaSequentialLayout` |
| chunk 位置错落、缩放、旋转、marginBottom | `partitaLayout.ts:194-249` | `buildPartitaSequentialLayout` |
| 视角透视 720/1000、列距 2rem | `partitaLayout.ts:244-247` | `PartitaSequentialLayout.perspective/columnGapRem` |
| 缓存键构成（语义/字号桶/错落/引导线） | `partitaLayout.ts:278-291` | `buildPartitaLayoutCacheKey` |
| LRU 缓存上限 48 | `partitaLayout.ts:59` | `PartitaLayoutCache` |
| 行高系数 1.22 | `glowWordOverlap.ts:8` | `partitaGlowWordLineHeight` |
| 活动态缩放 1.4 | `glowWordOverlap.ts:14` | `glowWordActiveScale` |
| 包络 reach（活动 + 经过态采样 8 段） | `glowWordOverlap.ts:66-77` | `getGlowWordReach` |
| 词对间距（朝对方伸出量） | `glowWordOverlap.ts:96-109` | `getGlowWordPairGap` |
| 词距 0.8rem / 呼吸 0.05em / 行内填充 0.2rem | `partitaOverlap.ts:11-23` | `PartitaOverlap.swift` 常量 |
| 行包络（turn 分量） | `partitaOverlap.ts:34-69` | `rowReach` |
| 行间距消解（下一行为参照） | `partitaOverlap.ts:71-102` | `getPartitaOverlapSpacing` |
| 容器浮动距离/周期/缓动 | `VisualizerPartita.tsx:157-177` | `partitaFloatConfig` + `applyFloatAnimation` |
| 词着色（wordColors 命中，回退 accent） | `resolveWordColor` | `partitaResolveWordColor` |
| 点击行 seek | `entry.tsx` `seeksOnLineClick` | `StageInputProvider.seekToLyric` |
| 跟随切歌交接 | `entry.tsx` `followsSongHandoff` | `VisualizerMode.followsSongHandoff`（partita=true） |

### 2.2 镜台 Diorama

| 参数 / 算法 | 上游位置（文件:行） | iOS 位置 |
| --- | --- | --- |
| 运镜速度 `cameraSpeed` 0.55…1.85 | `tuning.ts:17` | `DioramaTuningResolver.resolve` |
| 动效幅度 `motionAmount` 0.4…1.6 | `tuning.ts:18` | 同上 |
| 音频响应 `audioReactivity` 0…1.5 | `tuning.ts:19` | 同上 |
| 几何可见性（enabled/mode/strands/blobs/ribbons/rings） | `types.ts:1010-1024` | `DioramaGeometryVisibility` |
| 粒子密度 96…1536 步 24 | `types.ts:1035-1040` | `DioramaLimits.particleDensity*` |
| 粒子缩放 0.65…1.60 步 0.05 | `types.ts:1042-1046` | `DioramaLimits.particleScale*` |
| 粒子辉光开关/强度 0.1…1.5 | `types.ts:1047-1051` | 同上 |
| 显示粒子 `showParticles` | `types.ts:1052` | `DioramaTuning.showParticles` |
| 微尘圆周 4…48 步 2 / 径向 1…4 步 1 | `types.ts:1053-1058` | `DioramaLimits.mote*` |
| 普通辉光 / 灵魂出窍 / 渐变跟唱 / 关键字着色开关与强度 | `types.ts:1060-1097` | `DioramaTuning` 对应字段 |
| 节拍涟漪强度 1.6 / 重拍 2.2 | `dioramaBeatRipples.ts:31-32` | `dioramaBeatRippleStrength` / `dioramaDownbeatRippleStrength` |
| 节拍计数器（轻拍/重拍、同步态） | `dioramaBeatRipples.ts:34-41,55-66` | `DioramaBeatCounter` / `stepDioramaBeatCounter` |
| 编队脉冲（呼吸）上限 1.44 | `cameraPath.ts:764`；`dioramaBeatRipples.ts:74-77` | `dioramaParticleAudioScaleMax` / `resolveDioramaBeatClusterPulse` |
| 涟漪档位（0 低频 / 1 中频） | `dioramaBeatRipples.ts:92-102` | `resolveDioramaBeatRipple` |
| 歌词起跳 0.25 / 重拍 0.4 / 上限 0.8 | `dioramaBeatRipples.ts:110-117` | `resolveDioramaLyricHop` |
| 挂载窗口 前 3 / 后 2；出站 前 1 / 后 2；廊式 前 7 / 后 6 | `dioramaSceneConstants.ts:9-26` | `DioramaSceneConstants.swift` |
| 邻行透明度表 | `dioramaSceneConstants.ts:33-40` | `resolveDioramaNeighborLineOpacity` |
| 出站行透明度 | `dioramaSceneConstants.ts:45-46` | `resolveDioramaOutgoingLineOpacity` |
| 字号 0.62 / 取景宽 0.72 / 最小适配 0.28 / 角度弧度 | `dioramaSceneConstants.ts:50-57` | `DioramaSceneConstants.swift` |
| 雾带 12…30；近距溶解 2.0→0.9；远距生命周期 32→40 | `dioramaSceneConstants.ts:60-75` | 同上 |
| 配色阻尼率 1.2/s | `dioramaSceneConstants.ts:80` | `dioramaColorDampRate` |
| 跟唱不透明度 0.92 / 未唱 0.5 / 辉光上限 0.9 | `dioramaSceneConstants.ts:84-87` | 同上 |
| 灵魂出窍参数（抬升/膨胀/交接 0.5s） | `dioramaSceneConstants.ts:92-100` | 同上 |
| 渐变跟唱 hold 0.35s / trail 1.8s | `dioramaSceneConstants.ts:114-115` | 同上 |
| 微尘壳半径 2.4 / 跨度 5.2 / 垂直压扁 0.64 | `dioramaMoteField.ts:75-77` | `DioramaMoteField.swift` 私有常量 |
| 微尘窗口 后 2 / 前 5 / 共 8 | `dioramaMoteField.ts:36-38` | `dioramaMoteLinesBehind/Ahead/WindowLines` |
| 槽位环取模 | `dioramaMoteField.ts:67-69` | `dioramaMoteSlot` |
| 黄金角铺陈 + 基数反函数 + 确定性种子 | `dioramaMoteField.ts:122-164` | `writeDioramaMoteLine` |
| 编队家族半径 box 0.5 / sphere 0.74 / cone 0.68 / torus 0.9 | `dioramaGeometry.ts:28-34` | `dioramaFamilyRadius` |
| 编队锚点半径（含拉伸与脉冲上限） | `dioramaGeometry.ts:27-38` | `dioramaClusterRadius` |
| 路径帧 buildPath/getFrame（turtle 位置 + 右/上/前三轴 + 偏航俯仰翻滚，越界钳首尾帧） | `cameraPath.ts:196-239` | `buildDioramaPath` / `getDioramaFrame` |
| 文本放置（沿帧右/上轴偏移 + 翻滚 + 偏航，随 weaveScale 收窄） | `cameraPath.ts:243-262` | `getDioramaTextPlacement` |
| 13 镜头枚举：pushIn/pullBack/orbit/track/crane/hold/swell/spiral/pendulum/flyby/arc/float/glide | `cameraPath.ts:359-366` | `DioramaShot`（`CaseIterable` 顺序一致） |
| 镜头权重：副歌/词数/长音/断奏/段落起始 + calm·normal·chaotic 子模式 | `cameraPath.ts:400-504` | `dioramaShotWeights` |
| 加权抽取 + 与前两个镜头去重 | `cameraPath.ts:506-547` | `weightedPick` / `basePick` / `getDioramaShot` |
| 逐镜头编队体素规格（kind/r/u/d/scale/stretchY/upright/colorSlot/layer） | `cameraPath.ts:870-1010` | `buildDioramaFormation` / `DioramaFormationSpec` |
| 消解顺序：分离（六轮推开，深度兜底 ≥1）→ 导轨 → 文本 → 导轨 → 文本 | `cameraPath.ts:793-858,1006-1010` | `separateSpecs` / `enforceRailClearance` / `enforceTextClearance` |
| 文本安全带横向 5.2 / 纵向 1.4；导轨下限 2.8 + 半径 | `cameraPath.ts:830-858` | `textClearLateral` / `textClearVertical` |
| 词宽测量：栅格字号 128、默认字重 700（主题 fontWeight 钳 100..900） | `dioramaTextRaster.ts:22-23` | `dioramaRasterFontPx` / `resolvedFontWeight` |
| 主题字体栈：fontStyle 回落 sans/serif/mono；自定义 fontFamily/fontFamilyStack 前置去重 | `fontStacks.ts:21-25,99-108` | `builtinFontFamilies` / `dioramaThemeFontFamilies` |
| 推进宽度测量（CoreText `CTLineGetTypographicBounds`）+ 分词前缀定位 | `dioramaTextRaster.ts` measureDioramaText / layoutDioramaActiveUnits | `dioramaMeasureTextWidth` / `dioramaMeasureActiveUnits` |
| px → 世界单位 = 行字号 0.62 / 128 | `dioramaSceneLayout.ts:203` | `dioramaWorldPerPx` |
| 确定性 seededUnit / hashSeed | `cameraPath.ts:100-113` | `dioramaSeededUnit` / `dioramaHashSeed` |

### 2.3 时计 Pendolo

| 参数 / 算法 | 上游位置（文件:行） | iOS 位置 |
| --- | --- | --- |
| 弧线半径 0.25…0.80 | `tuning.ts:17`；`types.ts:631` | `PendoloTuningResolver.resolve` |
| 弧线角度 40…160 | `tuning.ts:18`；`types.ts:632` | 同上 |
| 轮心 X -0.30…0.50 / 轮心 Y 0.20…0.80 | `tuning.ts:19-20`；`types.ts:633-634` | 同上 |
| 擒纵弹性 0.5…2.0 | `tuning.ts:21`；`types.ts:635` | 同上 |
| 活动句缩放 1.00…1.60 | `tuning.ts:22`；`types.ts:636` | 同上 |
| 齿轮装饰 none/subtle/full | `tuning.ts:23`；`types.ts:637` | `PendoloGearDecor` |
| 中心渐变 / 封面压表盘 / 线条辉光 / 镜像 | `types.ts:638-641` | `PendoloTuning` 对应字段 |
| 倾斜 ±70° / 倾斜轴向 ±90° | `tuning.ts:24-25`；`types.ts:642-643` | 同上 |
| 分层视差 0…2 | `tuning.ts:26`；`types.ts:644` | 同上 |
| 轮心视角开关 / 高度 0.4…3 / 后退 0.2…3 | `tuning.ts:27-29`；`types.ts:645-647`；`dialProjection.ts:67-71` | 同上 |
| 强度画像（平静/普通/混沌 9 项乘数） | `pendoloMotionProfile.ts:17-51` | `resolvePendoloMotionProfile` |
| 副歌强调呈现（混色/光环/辉光/时长） | `pendoloMotionProfile.ts:70-84` | `resolvePendoloChorusPresentation` |
| 镜像轮心 X | `pendoloGeometry.ts:20-24` | `resolvePendoloWheelCenterX` |
| 擒纵弧布局（活动句角度 0、间距下限、±90° 裁窗、透明度/缩放） | `pendoloGeometry.ts:29-124` | `calculatePendoloWheelLayout` |
| 齿轮齿数 传动 24 / 秒轮 15 | `pendoloClockworkMotion.ts:68-69` | 私有常量 |
| 节拍齿轮刚度 260 / 阻尼 19；摆轮基幅 0.25 / 增益 0.6 / 刚度 140 / 阻尼 9 | `pendoloClockworkMotion.ts:70-81` | 私有常量 |
| 贝斯归一化（0…1 / 0…255） | `pendoloClockworkMotion.ts:84-87` | `normalizePendoloBass` |
| 擒纵步进（相位、秒轮、传动轮、摆轮换向） | `pendoloClockworkMotion.ts:93-168` | `stepPendoloClockworkMotion` |
| 封面压表盘：圆内裁切（半径 baseRadius×0.88），alpha 0.42 ×（full 1.0 / 其余 0.6）；镜像时封面翻回 | `pendoloClockworkDraw2d.ts:213-232` | `updateCoverAndBalance` |
| 摆轮主题图标：取 `theme.lyricsIcons[0]`，未命中回退 Star；位置 center+side×0.2R、y−0.75R，半径 0.28R | `VisualizerPendolo.tsx:510-516` | `updateCoverAndBalance` |
| 配色分段合并 | `pendoloColorRuns.ts:12-29` | `buildPendoloColorRuns` |
| 分层高度表（表盘 0 / 太阳 0.09 / 秒轮 0.1 / 传动 0.14 / 摆轮 0.2 / 歌词层 0.1 / 叠加层 0.02 / 齿厚 0.025） | `pendoloParallax.ts:17-38,57-66` | `PendoloParallax.swift` |
| 倾斜投影 3×3 单应（Rodrigues + 透视） | `pendoloDialProjection.ts:32-64` | `buildPendoloTiltProjection` |
| 轮心视角投影 | `pendoloDialProjection.ts:89-125` | `buildPendoloHubViewProjection` |
| 镜像列取反 | `pendoloDialProjection.ts:128-141` | `buildPendoloDialProjection` |
| 分层视差投影 | `pendoloDialProjection.ts:147-163` | `buildPendoloLayerProjection` |
| 点投影（齐次除法 / 透视缩放） | `pendoloDialProjection.ts:166-179` | `projectPendoloDialPoint` |
| 3×3 求逆（奇异返回单位阵） | `pendoloDialProjection.ts:182-195` | `invertPendoloProjectionMatrix` |

---

## 3. WebGL / three.js → Metal / CoreAnimation 移植决议

1. **渲染后端**：镜台、时计以 MetalKit（`MTKView`）+ 自研点精灵/形状层为主；iOS 侧无 three.js 场景图，编队/齿轮/刻度由 CPU 按上游确定性算法生成顶点与路径，逐帧交给 GPU 合成。
2. **着色器**：`dioramaShaders.metal` 对应上游粒子材质：顶点传入位置/颜色/尺寸/透明度，片元按到精灵中心距离做软圆羽化（上游辉光材质等价 2D 衰减）；未使用纹理采样。
3. **相机与投影**：镜台视角投影在 `DioramaMetalView.dioramaMVP` 内用透视矩阵 + 沿飞行轴平移实现，退避距离 5.2（上游 `DIORAMA_HERO_DISTANCE`）；时计表盘 3×3 单应矩阵逐字投影，倾斜/镜像/轮心视角/分层视差与上游 `dialProjection.ts` 同构。
4. **节拍来源**：上游 `beatImpact/downbeatImpact`（含 htdemucs 鼓 stem 与 beatAccents 低鼓占比）在 iOS 由 Core `BeatEvent`（`timeSec/strength/isDownbeat`）等效喂入；涟漪档位、脉冲、起跳、齿轮换向的算法分支保留，强度取事件 strength。
5. **配色**：上游配色按 1.2/s 指数平滑追目标；iOS 在模型内对 primary/accent/secondary 做同率阻尼后再写入顶点。
6. **性能**：粒子数随密度上限 1536 自适应（编队点云 + 微尘滑窗 + 涟漪环）；MTKView 帧率跟随 `UIScreen.maximumFramesPerSecond`；未砍视觉特征。120Hz 掉帧率 <1% 的目标需在真机测量（本机 Windows 无法编译运行）。
7. **模糊转场（真模糊）**：上游 `filter: blur(8px)`；iOS 走 SwiftUI `.blur(radius:)` GPU 加速实现，不再以透明度/缩放等价。离开层 360ms 缓出（`cubic-bezier(0.4,0,1,1)`）、blur 8px、scale 1.02；进入层延迟 80ms、520ms 缓入（`cubic-bezier(0.16,1,0.3,1)`）、blur 8px、scale 1.02；关键帧数值对齐 `softFocus.ts:6-18`。

---

## 4. 舞台合成实现说明

### 4.1 层叠顺序（`StageHostView`）

1. 背景层 `StageBackgroundView`：主题基底色 → 封面模糊流体层 → 对角主副色 overlay 渐变 → 径向光晕 → 几何形状/主题图标/微粒 → 暗角。
2. 视频背景层 `StageVideoLayerView`：本地视频循环，手势定位，歌词叠在其上。
3. 渲染器容器：当前样式的 `VisualizerRendering` 视图；样式切换走软焦点转场。
4. 转场覆盖：离开层淡出/模糊/缩放，进入层延迟 80ms 模糊落定。

宿主为 SwiftUI `StageHostView` + `StageHostModel`（`@Published` 图层、惰性建宿主视图、`CADisplayLink` 刷新）；`PlayerStageView` 直接嵌入。样式解析用 `AppSettings.visualizerMode`（String）→ `renderer(forStyle:)`：内置按 rawValue 命中，否则查模组注册表（模组 styleID 形如 `"mod:<modId>:<styleId>"`），使模组注册的歌词样式也能被舞台渲染；调参回写走 `forStyle` 字符串键接口。内置六套行为不变。

### 4.2 背景语义（对齐 `backgrounds/definition.ts`）

- 三套动画共用 common 背景：基底 `theme.backgroundColor`；几何形状 15 个、微粒 20 个，由 seed 确定性铺陈。
- 形状类型 circle/square/triangle/cross 分别对应 bass/lowMid/mid/treble 频段；图标槽位已接入 `StageLucideResolver`：主题 `lyricsIcons` 按名解析（kebab 化、空格转连字符），空名或未命中回退 Star；图标按 vocal 频段缩放。
- 频段缩放：iOS 把频段能量 0…1 线性映射到缩放 [0.95, 1.45]（上游 `useTransform` 基准为 [10,200] 同区间）；形状与图标逐帧跟随频段。
- 封面流体层 `StageCoverImageLoader`：远程/本地封面加载缓存；离屏烘焙低分辨率 aspectFill 裁切 + `CIGaussianBlur(σ=40/2=20)` + 320 宽缩放，1.5 放大交显示层完成，避免逐帧跑 CIFilter；背景色兜底 0.8 透明度。
- 暗角：径向渐变透明 40% → 黑 0.6；可由背景配置关闭。
- fume 模式按其 tuning `disableGeometricBackground`（默认 true）关闭几何形状；其他模式保持开启。

### 4.3 视频背景层交互

- **基准铺满**：`StageVideoLayerGeometry.aspectFillScale` 取宽/高铺满比的较大值，保证不出现上下大黑边；不做自动裁切，用户可在铺满基准上手动调整。
- **手势**：单指拖动改中心归一化偏移（-1…1 乘半宽/半高）；双指捏合改缩放（下限 0.2）；双指旋转改弧度。三轴增量独立累加。内部帧字段命名 `videoFrame`（不遮蔽 `UIView.frame`）。
- **独立透明度**：`configure(videoPath:enabled:opacity:persistence:)` 接收 `opacity:`，独立 `layerOpacity` 写入 `playerLayer.opacity`，与开关/帧变换互不影响。
- **持久化**：先查按歌表 `videoLayerPerSong[song.uid]`，命中则写回按歌；否则写全局 `videoLayerGlobal`。配置含 `enabled/videoPath/frame/opacity/muted`，Codable 往返有单测覆盖。
- **播放**：`AVPlayer` 循环（`actionAtItemEnd = .none`，播完回零重播），静音；文件不存在时静默退化为无视频层。
- **关闭**：`VideoLayerConfig.enabled = false` 时整层隐藏。

### 4.4 样式转场与切歌 handoff

- **转场关键帧**（`softFocus.ts`）：离开层 opacity 0 / blur 8px / scale 1.02，时长 360ms，缓出 `cubic-bezier(0.4,0,1,1)`；进入层同起点，延迟 80ms，时长 520ms，缓入 `cubic-bezier(0.16,1,0.3,1)`；模糊由 SwiftUI `.blur(radius:)` GPU 完成。
- **已显示层状态机**（`layerTransition.ts` `nextShownLayers`）：最多挂两层；离开层压在旧层上、新层压在离开层上；新变更替换等待中的变更；回调掉过后旧层立即移除。
- **incoming 轨道交接**：`StageInputProvider` 把 `playback as? PlaybackHandoffProviding` 订阅 `handoffPublisher`，缓存 `handoff`；纯函数 `stageBuildIncomingHandoff(currentSeed:handoff:theme:)` 组装 `SongHandoff`——incoming 标题/艺术家/封面/主题/歌词/当前时间/行下标/进度（钳制 0..1）。当前歌与 incoming 同一首（repeat-one）按上游语义返回 nil。
- **提交闸门**（`songHandover.ts`）：同一首歌词变了就地提交；新歌词未到先观察；纯器乐以播放进度 ≥2s 或挂钟宽限 8s 确认；空签名不视为内容变化。
- **交接进度**（`handoffProgress.ts`）：`progressSince` 从中途跟随仍走完整曲线；`mapTrackHandoffProgress` 按 crossover 对齐 50%，再经 smoothstep；crossover 落在端点时退回线性。

---

## 5. 豁免项与已知限制

1. **Pendolo 鼓 stem（任务书指定豁免）**：上游 `usePendoloBeatFx.ts` 依赖 htdemucs 鼓 stem 的鼓点/低鼓强度；iOS 无该 stem，改用 Core `BeatEvent` 的 downbeat 等效驱动摆轮换向与齿轮对位。其余参数（齿数、刚度、阻尼、摆轮基幅/增益、画像乘数、投影矩阵）逐一对照上游。
2. **Diorama 节拍附属信号**：上游 `beatAccents` 低鼓占比、`beatImpact/downbeatImpact` 乘算在 iOS 以事件 strength 近似；涟漪档位选择与包络步进算法保留。
3. **Metal 管线待真机校验**：本机 Windows 无法编译；顶点描述符、点精灵尺寸、混合状态、`device.makeDefaultLibrary()` 空安全、`preferredFramesPerSecond` 在 iOS 16 的可用性，在首次真机构建时需按 MTKView 反馈核对（着色器源码与顶点结构已对齐）。
4. **语义分词 helper 不在本目录**：上游 `buildPostLyricLayoutUnits` 的 CJK 语义分词由 Lyrics 模块提供；iOS 以 `LyricWord` 作为排版单位，词边界折叠进闸门签名。
5. **图标覆盖范围**：iOS 只打包 12 个 lucide-static 0.469.0 图标（star/flower/heart/moon/sun/music/sparkles/cloud-rain/umbrella/smile/leaf/store）；主题 `lyricsIcons` 命不中其余 slug 时回退 Star。
6. **Diorama 模型 seed**：当前实现 seed 在模型 init 固定，未按新歌重建（编队确定性由 seed + 行号派生；新歌切换时模型重建路径待真机首构建核对）。
7. **频段缩放基准差异**：上游 `useTransform` 基准 [10,200]，iOS 频段值已归一化 0..1，映射到同区间 [0.95,1.45]；观感等价，数值基准不同。
8. **SVG 解析保真度**：路径解析器支持 M/L/H/V/C/S/Q/A/Z，椭圆弧采样 24 段折线；相对三次贝塞尔/S 命令的控制点按绝对坐标处理，注册表内路径以绝对坐标为主，相对命令的控制点保真度有限。
9. **文件收录**：新增 `.swift`/`.metal` 由 XcodeGen 目录 glob 自动收录（`project.yml` app target sources `- Folia`，测试 target `- FoliaTests`）；首构建需核对目标文件未被遗漏。

---

## 6. 验证方式

### 6.1 自动化单测（`FoliaTests/`）

- `StagePartitaLayoutTests`：分栏数量 ≤ 词数且非空；同输入布局确定；错落越界钳到 0/180 且两端有序；防重叠间距非负；词包络随缩放单调增大。
- `StageVideoLayerFrameTests`：aspectFill 在同比例/宽视口/高视口下取值正确；基准变换中心落在视口中心；平移归一化往返一致；捏合下限 0.2；旋转累加。
- `StageHandoffMappingTests`：`progressSince` 起点 1 返回 1；进度曲线边界 [0,1] 且单调；50% 对齐 crossover；闸门四种决策（就地提交/观察/新歌提交/等待）；纯器乐确认（播放时长 / 宽限两路）。
- `StageVideoLayerPersistenceTests`：配置与按歌字典 Codable 往返一致；全局默认禁用。
- `StageDioramaFormationTests`：同种子同镜头选型确定；跨行镜头不重复；13 镜头编队体素均非空且家族合法；路径帧计数正确、位置逐帧推进；文本放置偏移有界。
- `StageDioramaTextMeasureTests`：空串宽度为零；拉丁/CJK 宽度为正且长串大于短串；前缀宽度不超整行；分词单元前缀推进单调有序。
- `StageHandoffIncomingTests`：incoming 标题/艺术家/封面/主题/歌词/进度/行下标正确映射；同首（repeat-one）交接返回 nil；溢出进度钳到 1。
- `StageLucideIconTests`：未命中图标名回退 Star；12 个注册表图标路径非空；flower/music 的 circle 元素保留；路径按目标矩形等比缩放。

### 6.2 人工验证清单（真机）

1. 启动后调用 `StageVisualizersBootstrap.bootstrap()`，注册表含 partita/diorama/pendolo。
2. 三套模式各切歌、暂停、拖动进度条：歌词时钟、当前行高亮、邻行淡出、颗粒/齿轮节奏与上游观感一致。
3. 视频背景：开启后铺满无黑边；拖动/捏合/旋转生效；按歌调整切歌保留、全局调整同步；关闭后隐藏；透明度随配置独立变化。
4. 模式切换：旧层淡出模糊缩放、新层延迟落定；快速来回切换不残留旧 WebGL/Metal 层；模组注册样式同样可被舞台解析渲染。
5. 切歌交接：crossfade 期间 incoming 标题/封面/主题/歌词跟随；单曲循环不触发双标题；提交闸门在歌词加载间隙不弹空词。
6. 性能：120Hz 下掉帧率 <1%；密度上限内编队/微尘不卡顿；暂停时动画停在当前帧。

### 6.3 编译自查

- 新增 Swift 文件括号/花括号/方括号逐文件配平；`DioramaMoteField.swift` 注释内 `[0,1)` 造成的统计偏差已核对为注释文本，代码结构平衡。
- 仅使用系统框架：Foundation / SwiftUI / UIKit / QuartzCore / Metal / MetalKit / AVFoundation / Combine / simd / CoreGraphics / CoreText。
- 新 API 按 iOS 16.0 门禁；未引入第三方依赖。
- 本机 Windows 无法编译运行；Metal 管线与单测在真机/Xcode 首构建时复核。

---

## 7. CI 修复记录（ci-fail-5）

仅修编译错误，未改动任何动效参数、排版、节奏或行为；除下列文件外未改其他目录，未做 git 操作。

| # | 文件:行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 1 | `Stage/StageLucideIcons.swift:247` | 二元运算符 `*` 不能用于 `Int` 与 `Double`（`coef` 被推断为 Int） | `coef` 显式标注 `CGFloat`，与 `sqrtLambda/ry/rx` 同型；线 246/247 共用该变量 |
| 2 | `Stage/StageSongHandoff.swift:169,171` | `CACurrentMediaTime` 不在作用域（缺框架引入） | 文件顶部补 `import QuartzCore` |
| 3 | `Stage/StageStyleTransition.swift:76,77,81,87` | 调用处缺初始化器参数 `comesIn` | 四处 `StageShownLayer` 构造补齐 `comesIn: false`（在屏层/离开层均非进入态，语义与上游一致） |
| 4 | `Stage/StageVideoLayerView.swift:125` | override 实例方法访问级不小于封闭类型（`public` 类内方法为 internal） | `layoutSubviews()` 改为 `public override`，与类访问级一致 |

- 自查：四个改动文件括号/花括号/方括号配平；`StageShownLayer` 其余构造点（47、61、89 行）原本就带 `comesIn`，无需改动。
- 范围外：日志中 Theme/Lyrics/UI/Shared/Sources 分区的报错属其他子任务，本轮未触碰。
- 遗留：本机仍无法编译；上述四处待下一轮 CI 全量编译复核。

---

## 8. CI 修复记录（ci-fail-6）

仅修编译错误，未改动动效参数、排版、节奏或行为；除下列文件外未改其他目录，未做 git 操作。

| # | 文件:行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 1 | `Stage/StageBackgroundView.swift:190,191,208,223,262` | `String` 类型无成员 `uiColor`（误把 String 当 Color 调扩展） | 改用仓库已有 CSS 串→UIColor API `UIColor(css:)`；未新造重复 helper |
| 2 | `Stage/StageBackgroundView.swift:263,264,268,269,277,290,291,298` | 找不到 `Color` / `type Color`（缺框架引入） | 文件顶部补 `import SwiftUI`；`Color(css:)` 与 `Color.uiColor` 走既有桥接 |
| 3 | `Stage/StageCoverImage.swift:59` | 不能给 `let` 常量赋值（局部 `blurred` 遮蔽属性） | 局部变量改由 `self.blurred = blurred` 写回属性 |
| 4 | `Stage/StageLucideIcons.swift:10` | `StageLucideIcon` 未遵循 `Equatable`（存储属性含标签元组，合成一致性失效） | 手写 `static func ==`，逐字段/逐圆比较（元组分量直接等值比较） |
| 5 | `Stage/StageLucideIcons.swift:31` | 参数标签错误（写成 `scaleX:scaleY:`，预期 `scaleX:y:`） | `CGAffineTransform(scaleX:y:)` 标签改为 `y:` |

- 自查：三个改动文件括号/花括号/方括号配平；日志中 Partita/Diorama/Pendolo 分区无 error。
- 范围外：Theme/Lyrics/UI/Shared/Sources 分区报错属其他子任务，本轮未触碰。
- 遗留：本机仍无法编译，上述五处待下一轮 CI 全量编译复核。

---

## 9. 模式清扫（push 前静态排查，round13 并行）

范围：`Folia/Visualizers/{Partita,Diorama,Pendolo,Stage}/` 与 `FoliaTests/` 舞台/动画 B 相关测试。按已知错误模式清单逐条 grep 全部分区文件；动效参数、编队规格、擒纵齿数（24 齿/15 秒轮）、刚度/阻尼等行为 100% 未动；Core 冻结未触碰；未做 git 操作；脚本仅写 `out\`。

### 9.1 命中并修复（11 处）

| # | 文件:行 | 模式 | 问题 | 修复（行为不变） |
| --- | --- | --- | --- | --- |
| 1 | `Pendolo/PendoloView.swift:103` | I override 可见性 | `public final class PendoloStageView` 内 `override func layoutSubviews()` 为 internal，访问级小于封闭类型（round5 同类错误） | 改为 `public override func layoutSubviews()`，与类访问级一致 |
| 2 | `Pendolo/PendoloView.swift:203-209` | D 强制解包 | 摆轮图标块 `balanceIconLayer!.bounds` 对可选层强制解包 | 包入 `if let balanceIconLayer`，沿用原隐藏/帧/路径/描边流程 |
| 3 | `Partita/PartitaRenderer.swift:167-172` | D 强制解包 | `currentLayout()` 复用 `provider!` 取主题与当前行 | 改为 `guard let resolved = provider, let activeLine = activeLine(from: resolved.currentInput)`，缺省回退 `.empty` |
| 4 | `Diorama/DioramaFormation.swift:147-152` | D 强制解包 | `sectionStart` 分支内 `line!` / `prev!` 取行与上一行 | 改为 `if let line, let prev { ... } else { sectionStart = false }`，段落起始判定语义不变 |
| 5 | `Stage/StageStyleTransition.swift:74-79` | D 强制解包 | 在屏层分支内 `onScreen!` 强制解包 | 改为 `if let onScreen, onScreen.value == value`，返回层组合不变 |
| 6 | `Diorama/DioramaParticleModel.swift:1-3` | I 缺框架引入 | 文件仅 Foundation+simd，却使用 SwiftUI `Color(css:)` / `colorToSIMD(_:)` | 顶部补 `import SwiftUI`；未新增类型或 helper |
| 7 | `Stage/StageHostView.swift:1-5` | I 缺框架引入 | 使用 `CADisplayLink` / `CACurrentMediaTime`，未引入 QuartzCore（round5 同类错误漏网点） | 顶部补 `import QuartzCore` |
| 8 | `Stage/StageBackgroundView.swift:1-6` | I 缺框架引入 | 使用 `CALayer` / `CAShapeLayer`，未显式引入 QuartzCore | 顶部补 `import QuartzCore`（SwiftUI 已有，未重复） |
| 9 | `Diorama/DioramaMetalView.swift:1-8` | I 缺框架引入 | 使用 `CACurrentMediaTime()`，未引入 QuartzCore | 顶部补 `import QuartzCore` |
| 10 | `Stage/StageLucideIcons.swift:208-219` | D 强制解包 | Q/q 分支 `path.addQuadCurve(... control: prevQuad!)`，刚赋值的可选层强制解包 | 改局部常量 `let quad: CGPoint`，`prevQuad = quad`，控制点取值不变 |
| 11 | `Pendolo/PendoloTuning.swift:88-94` | D 强制解包 | 解码装饰枚举 `gearRaw!` 与 `PendoloGearDecor(rawValue:...)!` 双重强制解包 | `if let gearRaw, let resolved = PendoloGearDecor(rawValue: gearRaw) { gear = resolved } else { gear = base.showGearDecor }`，非法值回退默认不变 |

### 9.2 零命中 / 已核对安全（逐模式）

- **F · CGAffineTransform 标签**：分区内 `scaleY:` 作为参数标签 **0 命中**；全部变换均为 `CGAffineTransform(scaleX:y:)` / `translationX:y:` / `rotationAngle:` / `scaledBy(x:y:)`，无 `scaleY` 错误标签。
- **F · String.uiColor**：`String` 调 `.uiColor` **0 命中**；现存 `.uiColor` 接收方全部是 SwiftUI `Color`（`Stage/StageColor.swift:8` `UIColor(self)`）。String→UIColor 统一走 `Shared/SharedMath.swift:155` `UIColor(css:)`（hex/rgb/rgba，兜底白），未新造重复 helper。
- **F · 废弃/错误 API**：`Hasher.finalize()`、`shadowBlurRadius`、`setShadow(offset:blur:color:)`、`setStrokeColor(cgColor)`、`GeneralCategory .spacingMark`、`.segmented`、`AVLinearPCMIsNonInterleaved` 在本分区 **0 命中**（这些集中在 Shared/WordPainter 等其他分区，未触碰）。
- **I · 元组 Equatable**：唯一带标签元组存储属性的类型是 `Stage/StageLucideIcons.swift` `StageLucideIcon.circles`，round6 已手写 `static func ==` 逐字段/逐圆比较；其余 Equatable 结构体/枚举字段均为 scalar/Bool/Enum/String/`SIMD3<Float>`，合成一致性有效。
- **I · StageShownLayer 构造参数**：全部构造点（68、76、77、81、87 行）均已带 `comesIn:`，与 `init(key:value:leaving:comesIn:waits:)` 签名对齐；无缺参调用。
- **I · override 可见性**：`StageBackgroundView` / `StageVideoLayerView` 已是 `public override`；`PendoloView` 本轮补齐；`PartitaRenderer` 内两处 override（`PartitaStageView` / `PartitaChunkView`）所属类为 `private final class`，内部成员默认 private，不构成“override 访问级小于封闭类型”错误，保留。
- **G · availability**：`preferredFramesPerSecond`（iOS 9+）与 `UIScreen.main.maximumFramesPerSecond`（iOS 16.0）对照 `project.yml` 部署目标 iOS 16.0，门禁满足；`isStale`（16.2）、`activityBackgroundTint`（iOS26 View 修饰符）在本分区 **0 命中**。
- **B · 正则字面量**：`PartitaLayout.swift` 正则均用 `#"..."#` 字符串字面量；分区内无裸 `/.../` 正则。
- **C · 闭包 / reduce**：分区内 `reduce` 种子均显式写出（`0` / `0.0` / `CGFloat(0)`），无 `reduce(nil)`；无超长 OR 链与缺类型标注闭包。
- **E · C 互操作指针**：仅 `DioramaMetalView.swift:98` `vertices.withUnsafeBytes { raw in ... }`，`raw.baseAddress` / `raw.count` 形态正确；分区内无 `Unsafe` 手工指针 / `OpaquePointer` 混用。
- **H · 并发隔离**：`MainActor.run` 闭包内补 `try/try await`、`nonisolated` 引 `@MainActor` 补标注——本分区 **0 命中**。
- **J · 空值守卫**：文本/顶点/行集合入口均有 `guard !xxx.isEmpty` 或 `guard !vertices.isEmpty` 空值守卫；`String?` 拼接处已用 `?? ""` 或等值兜底。
- **K · 括号配平**：本轮改动文件逐文件计数 `()` / `{}` / `[]` 配平；`DioramaMoteField.swift` 注释内 `[0,1)` 造成的统计偏差已核对为注释文本，代码结构平衡。

### 9.3 保留项（非本轮修复，记录备查）

- `DioramaFormation.swift:157-160,196-200,206`：编队权重表 `w[.orbit]! += ...` 等字典下标 `!`——键全部在字面量初始化、覆盖 13 个 `DioramaShot` 枚举值，属不变量安全的强制下标；CI 未报错，本轮保留，未改动权重数值。
- `StageVideoLayerView.swift:69-70`：`asset.tracks(withMediaType:)` / `track.naturalSize` 为废弃 API（仅警告，非 error）；现代 `loadTracks` 为异步接口，改造会改变加载流程，本轮按“行为不变”保留。
- `DioramaMetalView.swift` Metal 管线（顶点描述符 / 点精灵尺寸 / 混合状态 / `makeDefaultLibrary()` 空安全）本机 Windows 无法编译，待真机/Xcode 首构建复核。

### 9.4 自查

- 改动文件：`Pendolo/PendoloView.swift`、`Partita/PartitaRenderer.swift`、`Diorama/DioramaFormation.swift`、`Stage/StageStyleTransition.swift`、`Diorama/DioramaParticleModel.swift`、`Stage/StageHostView.swift`、`Stage/StageBackgroundView.swift`、`Diorama/DioramaMetalView.swift`、`Stage/StageLucideIcons.swift`、`Pendolo/PendoloTuning.swift`；未越界改其他目录。
- 测试目录 8 个 Stage 测试文件复核：除 `StageLucideIconTests` 已引 `CoreGraphics` 外，其余仅 `XCTest` + `@testable import Folia`，未使用 Color/UIKit 类型，无缺框架引入。
- 本机仍无法编译运行；本轮清扫结果随 round13 全量构建验证，Metal 管线与单测待真机首构建。

---

## 10. CI 修复记录（ci-fail-14，新模式 O）

新模式 O：UIKit 绘制 API 名 / 颜色类型转换。仅修编译错误，动效参数、编队规格、擒纵齿数与行为 100% 未动；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 10.1 命中并修复（2 处）

| # | 文件:行 | 错误 | 修复（行为不变） |
| --- | --- | --- | --- |
| 1 | `Pendolo/PendoloView.swift:264` | `UIBezierPath.closePath()` 已改名 `close()` | 齿轮路径 `path.closePath()` → `path.close()`；接收者为 `UIBezierPath`，不用 CGPath 的 `closeSubpath()` |
| 2 | `Pendolo/PendoloView.swift:355-359` | `Color` 传给要 `String` 的参数（`buildPendoloColorRuns(fallbackColor:)` 收 CSS 字符串，`UIColor(css:)` 收 String，SwiftUI `Color` 不能直接传） | 回退色直接取 CSS 字符串源：`let fallbackColor = active ? input.theme.accentColor : input.theme.primaryColor`；`fallbackColor:` 传该 String。后续逐段仍按 `run.color`（String）重建 `Color(css:)`，配色语义与上游一致 |

### 10.2 全分区同类清查结果（Partita / Diorama / Pendolo / Stage）

**O-1 · UIBezierPath / CGPath / CGContext API 名逐一核对：**

| 接收者类型 | 正确 API | 分区命中核对 |
| --- | --- | --- |
| `UIBezierPath` | `close()` / `stroke()` / `fill()` | `PendoloView` 内 5 处 `UIBezierPath()`/`ovalIn:` 构造与 `move(to:)`/`addLine(to:)`；除已修的 `close()` 外，无残留 `closePath()`/`strokePath()`/`fillPath()` 调用 |
| `CGMutablePath` | `closeSubpath()` | `StageBackgroundView:243,258`、`StageLucideIcons:234` 均为 `closeSubpath()`，正确；`addArc/addCurve/addQuadCurve/addLine/move(to:)` 接收者均为 CGPath，标签正确 |
| `CGContext` | `closePath()` / `strokePath()` | 本分区无直接 CGContext 绘制（`ctx.strokePath()` 仅在其他分区 `Shared/WordPainter.swift:80`，未触碰） |

- 分区内 `closePath`/`strokePath`/`fillPath` 方法调用 **0 残留**；`scaleY:` 错误标签、`String.uiColor` 沿用 9.2 结论：0 命中。

**O-2 · `UIColor(css:)` / `Color(css:)` 调用点实参类型核对：**

- 已逐一核对分区内 31 处 `Color(css:)` / `UIColor(css:)` 调用点：实参全部是 CSS 字符串源——`Theme` 字段 `backgroundColor/primaryColor/accentColor/secondaryColor`（`Core/Models.swift:234-237` 均为 `String`）、`WordColor.color: String`（`Models.swift:250`）、`PendoloColorRun.color: String`。
- 唯一类型错配即 10.1 #2（`Color` 误传 String 参数），已修；无第二处 Color→String / String→Color 错配。
- 未新造重复 helper；String→UIColor 仍走 `Shared/SharedMath.swift:155` `UIColor(css:)`，Color→UIColor 走 `Stage/StageColor.swift:8` `Color.uiColor`。

### 10.3 保留项（warning，非 error，本轮未改）

- `Stage/StageStyleTransition.swift:36`：`StageShownLayer<T>` 泛型存储属性 `value` 非 Sendable（Swift 6 语言模式下为 error 的提示性 warning）；改 `T: Sendable` 会波及调用点与测试，按“行为不变”保留，待后续轮评估。
- `Stage/StageVideoLayerFrame.swift:11`：`max(...)` 结果未使用 warning。
- `Stage/StageVideoLayerView.swift:65,66,69,70`：`player` 主隔离属性在 Sendable 闭包内引用、`tracks(withMediaType:)`/`naturalSize` 废弃 API 警告；异步改造会改变加载流程，本轮保留。

### 10.4 自查

- 改动文件仅 `Pendolo/PendoloView.swift`；未越界改其他目录。
- `PendoloView.swift` 括号/花括号/方括号配平：`()=202/202 {}=57/57 []=22/22`；分区 34 个 Swift 文件复扫，仅 `DioramaMoteField.swift` 注释内 `[0,1)` 统计偏差（已核对为注释文本）。
- 测试目录 Stage 测试复核：`Color(css:)` 仅出现在 `CoreModelTests.swift:41-45` 字符串字面量入参，类型正确；无 `UIColor(css:)` 错配调用。
- 本机仍无法编译运行；本轮修复随 round14 之后全量构建验证，Metal 管线与单测待真机/Xcode 首构建。

---

## 11. CI 修复记录（ci-fail-15，模式 L）

新模式 L：Int / Double / CGFloat 混算与参数类型转换。仅修编译错误，动效参数、13 镜头编队、擒纵齿数（24 齿/15 秒轮）、刚度/阻尼等规格 100% 未动；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 11.1 命中并修复（3 个文件，5 处）

| # | 文件:行 | 错误 | 修复（行为不变） |
| --- | --- | --- | --- |
| 1 | `Pendolo/PendoloView.swift:192-193` | `side = mirrorLayout ? -1 : 1` 推断为 Int，参与 `side * baseRadius * 0.2` 后传入 Double/CGFloat 参数，`cannot convert Int to Double` | 显式标注 `let side: Double = ...`；乘积整体 `CGFloat(side * baseRadius * 0.2)` 后赋给 `center.x`，几何位置与镜像方向不变 |
| 2 | `Pendolo/PendoloGeometry.swift:51` | `max(0, min(count - 1, floor(...)))` 混合 Int 计数与 Double 浮点，泛型 `min/max` 类型不一致 | `floor(...)` 结果包 `Int(...)`，`centerRef` 保持 Int；后续 `windowStart/windowEnd` 区间、比较、步长均按 Int 计算，窗口行数语义不变 |
| 3 | `Pendolo/PendoloGeometry.swift:62,70` | `(prevH + curH + 24) / (2 * baseRadius)`：整数字面量与 Double 算式混写，整数侧无 Double 上下文推断 | 字面量改 `24.0` / `2.0`，两侧均为 Double；行距计算结果不变 |

### 11.2 全分区同类清查（Partita / Diorama / Pendolo / Stage + Stage 测试）

**Int 变量/常量参与 Double 算式：**
- 已逐文件核对，除 11.1 外，其余 Int 变量均只在 Int 语境（下标、循环区间、计数、哈希、`perCluster` 整数除法、`moteBuffer[i * 3]` 索引）使用；进入 Double 算式前均有 `Double(...)` / `Float(...)` 显式转换。
- 擒纵周期与齿轮步进：`PendoloClockworkMotion.swift` 内 `secondTeeth`/`transTeeth`（15/24）参与角度处均已 `Double(secondTeeth)` / `Double(transTeeth)`；`secondGearStep -= 1`、`exp(-13 * ...)` 等整数字面量在 Double 上下文中由字面量推断，编译通过，未改动。
- 摆长/角度算式：`PendoloDialProjection.swift` `let s = Double(side)` 显式转换；`PendoloGeometry.swift` 半径、角度、alpha/scale 全部 Double，Int 索引单独 `Double(...)` 包裹。

**CGFloat / Double 边界：**
- UIKit/CALayer 参数（`frame`、`position`、`lineWidth`、`transform`、`alpha`、`scale`）调用点已核对：Double 一侧均经 `CGFloat(...)` 显式转换（`PendoloView:311,312`、`StageBackgroundView:123,124,127,198`、`StageVideoLayerFrame:31,32` 等）；`CGFloat` 与 `Double` 在 arm64 下为同类型别名，别名边界混算不报错。
- 像素尺寸：`StageVideoLayerFrame.swift:11,17,22` 先做 CGFloat 除法再 `Double(...)` 包裹，方向与比例不变。

**零命中 / 无需改动：**
- `Partita`：`baseSpread/baseRotate` 三元 Int 已在 `Double(baseSpread)` 包裹后入算式；`reduce(0)` 种子显式 Int；`max/min` 同类型（Int 计数或 Double 尺寸）。
- `Diorama`：粒子密度/圆周/径向为 Int 整数除法；`SIMD3<Float>` 一侧经 `Float(...)`；`float4x4` 投影 `far/near` 为 Float，`2 * far * near` 类型一致；微尘哈希 `hash` 全程 Int。
- `Stage`：`StageSongHandoff.swift:33` 哈希 `&* 16777619` 为 Int；进度/过渡时长全部 Double；`StageCoverImage` 裁切尺寸经 `CGFloat(...)`。
- Stage 测试：`Double(step)/20`、`Double(words.count)` 等入参均显式转换；`dioramaTextOffsetR * 2 + 0.01` 常量 Double，无 Int 混算。

### 11.3 保留项（warning，非 error，本轮未改）

- `StageStyleTransition.swift:36`：`StageShownLayer<T>` 泛型值非 Sendable（Swift 6 提示性 warning）；改 `T: Sendable` 波及调用点与测试，留待后续轮评估。
- `StageVideoLayerFrame.swift:11`：`max(...)` 结果未使用 warning。
- `StageVideoLayerView.swift:65,66,69,70`：主隔离属性在 Sendable 闭包引用、`tracks(withMediaType:)`/`naturalSize` 废弃 API 警告；异步改造会改变加载流程，保留。

### 11.4 自查

- 改动文件：`Pendolo/PendoloView.swift`、`Pendolo/PendoloGeometry.swift`；未越界改其他目录。
- 括号配平：分区 34 个 Swift 文件复扫，`()` / `{}` / `[]` 均配平，仅 `DioramaMoteField.swift` 注释内 `[0,1)` 统计偏差（已核对为注释文本）。
- 本机仍无法编译运行；本轮修复随 round15 之后全量构建验证，Metal 管线与单测待真机/Xcode 首构建。

---

## 12. CI 修复记录（ci-fail-16）

本轮 9 错、3 文件，归并为四类：跨类型作用域引用、参数标签、`NSNumber` 数组元素、`let` 变异 / `Bool?` 直用（模式 D）。仅修编译错误，动效参数、13 镜头编队、擒纵齿数与刚度/阻尼规格 100% 未动；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 12.1 命中并修复（3 个文件，9 处）

**`Partita/PartitaRenderer.swift`（7 处）**

| # | 行 | 错误 | 修复（行为不变） |
| --- | --- | --- | --- |
| 1 | 93 | `cannot find 'defaultTuning' in scope`：`defaultTuning` 是 `PartitaRenderer` 类的协议属性，调用点在独立类型 `PartitaStageView` 内，作用域不可见 | 改全限定引用 `PartitaTuningResolver.dictionary(.default)`，与属性返回值一致；`.default` 即 `PartitaTuning.default` |
| 2 | 118 | 同上（`currentTuning()` 内） | 同上，改 `PartitaTuningResolver.dictionary(.default)` |
| 3 | 145 | `missing argument label 'rows:'`：`getPartitaOverlapSpacing(rows:)` 形参带标签 | 调用补 `rows: rows` |
| 4 | 180 | `Double` 表达式传入 `[NSNumber]` 数组元素（`-config.distance`、`config.distance * 0.45` 无法作为 NSNumber 字面量推断） | 显式 `NSNumber(value:)` 包裹五个元素；`scaleValues` 全为数字字面量，NSNumber 字面量协议可推断，保留未动 |
| 5 | 186 | `CAMediaTimingFunctionName` 无成员 `.easeInOut` | 改 `.easeInEaseOut`（即原 easeInOut 语义） |
| 6 | 191 | 同上（scale 动画） | 同上，改 `.easeInEaseOut` |

**`Pendolo/PendoloColorRuns.swift:19-21`（1 处）**

| # | 错误 | 修复（行为不变） |
| --- | --- | --- |
| 7 | `left side of mutating operator isn't mutable: 'previous' is a 'let'`：`if let previous = runs.last` 是值拷贝，对 `previous.text` 变异写不回数组 | 改索引回写：`if let last = runs.last, last.color == color { runs[runs.count - 1].text += String(grapheme) }`；同色合并规则不变 |

**`Pendolo/PendoloMotionProfile.swift:53`（1 处）**

| # | 错误 | 修复（行为不变） |
| --- | --- | --- |
| 8 | `value of optional type 'Bool?' must be unwrapped`：`Bool(isChorus)` 不是合法解包写法 | `let isActive = (isChorus ?? false) && isPlaybackActive`；保留播放态闸门，副歌强调只落在被唱行的语义不变 |

### 12.2 全分区同类清查（Partita / Diorama / Pendolo / Stage + Stage 测试）

**跨类型 `defaultTuning` 引用：**
- 全分区 grep `defaultTuning`：`DioramaRenderer:10/18`、`PendoloRenderer:10`、`PartitaRenderer:33` 为 `VisualizerRendering` 协议要求的属性（`Core/Visualizer.swift:115`）；`DioramaRenderer` 调用点在本类 `makeRendererView` 内，属性在作用域内，编译通过；`PendoloRenderer` 未在视图内裸引用；`PartitaRenderer` 两处跨类型引用已修。
- 其他渲染器（Cadenza/Classic/Fume）同类属性在本类内引用，属其他分区，未触碰。

**`CAMediaTimingFunctionName` 成员：**
- 分区内 CAKeyframeAnimation 仅 `PartitaRenderer:182-191` 两处；缓动成员已全部为 `.easeInEaseOut`。`Shared/SpringConverter.swift:39` 字符串 `"easeInOut"` 已正确映射到 `.easeInEaseOut`；`Shared/GlowWordTiming.swift:80/100` 的 `.easeInOut` 是自有 `MotionEase` 枚举 case，与 CAMediaTimingFunctionName 无关，保留。
- 其余 `.default/.linear/.easeIn/.easeOut` 未在本分区出现。

**`NSNumber` / Double 数组：**
- 分区内 `[NSNumber]` 仅 `PartitaRenderer:180,181`；非字面量 Double 表达式已显式 `NSNumber(value:)`；字面量元素经 NSNumber 字面量协议推断，无需包裹。

**`let` 变异 / `Bool?` 直用：**
- 分区内全部 `+=` / `-=` 目标复核：状态结构体属性、`var` 局部、可变数组元素回写；除 12.1 #7 外无 `let` 拷贝变异。
- `Bool?` 入参复核：`resolvePendoloChorusPresentation(isChorus:)` 已解包；`DioramaFormation:146` `line?.isChorus ?? false` 已正确；`StageBackgroundView`/`StageLucideIcons` 等无 `Bool?` 直用点。
- Stage 测试：`StagePartitaLayoutTests:49` 已用 `rows:` 标签；无 `defaultTuning` / `NSNumber` 错配调用。

### 12.3 保留项（warning，非 error，本轮未改）

- `StageStyleTransition.swift:36`：`StageShownLayer<T>` 泛型值非 Sendable（Swift 6 提示性 warning）；改 `T: Sendable` 波及调用点与测试，留待后续轮评估。
- `StageVideoLayerFrame.swift:11`：`max(...)` 结果未使用 warning。
- `StageVideoLayerView.swift:65,66,69,70`：主隔离属性在 Sendable 闭包引用、`tracks(withMediaType:)`/`naturalSize` 废弃 API 警告；异步改造会改变加载流程，保留。

### 12.4 自查

- 改动文件：`Partita/PartitaRenderer.swift`、`Pendolo/PendoloColorRuns.swift`、`Pendolo/PendoloMotionProfile.swift`；未越界改其他目录。
- 括号配平：分区 34 个 Swift 文件复扫，`()` / `{}` / `[]` 均配平，仅 `DioramaMoteField.swift` 注释内 `[0,1)` 统计偏差（已核对为注释文本）。
- 本机仍无法编译运行；本轮修复随 round16 之后全量构建验证，Metal 管线与单测待真机/Xcode 首构建。

---

## 13. CI 修复记录（ci-fail-17）

本轮 7 错、2 文件，归并为两类：局部变量/参数遮蔽全局 `min`/`max` 后把值当函数调用；`if let`/`guard let` 绑定非可选类型。仅修编译错误，动效参数、编队与擒纵规格 100% 未动；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 13.1 命中并修复（2 个文件，7 处）

**`Partita/PartitaLayout.swift`（4 处，遮蔽全局 min/max）**

| # | 行 | 错误 | 修复（行为不变） |
| --- | --- | --- | --- |
| 1 | 77 | `partitaClamp(_ value: _ min: _ max:)` 形参 `min`/`max` 遮蔽全局函数，`max(min, min(max, value))` 把 Double 当函数调，`cannot call value of non-function type 'Double'`（77:5/77:14） | 改全限定 `Swift.max(Swift.min, Swift.min(Swift.max, value))`，钳进 [min, max] 语义不变 |
| 2 | 148-151 | 局部 `let max`/`let min` 遮蔽全局函数，`max(min, min(max, ...))` 把 Int 当函数调，`cannot call value of non-function type 'Int'`（151:27/151:36） | 局部改名 `upper`/`lower`，调用改 `Swift.max(lower, Swift.min(upper, ...))`；分块长度计算结果不变 |

**`Partita/PartitaOverlap.swift`（3 处，非可选条件绑定）**

| # | 行 | 错误 | 修复（行为不变） |
| --- | --- | --- | --- |
| 3 | 112-113 | `row.wordConfigs[index + 1]` 数组下标返回非可选 `PartitaWordConfig`，`guard let next` 报「conditional binding must have Optional type」 | 改越界守卫：`guard index + 1 < row.wordConfigs.count else { return partitaWordGapRem }`，再取 `next`；末词间距回退默认不变 |
| 4 | 124-125 | 同上（gapPx 数组） | 改 `guard index + 1 < row.wordConfigs.count else { return 0 }`，越界行间距回退 0 不变 |
| 5 | 130-132 | `reaches[rowIndex + 1]` 非可选元组 `(topEm: Double, …)`，`if let below` 报错 | 显式可选化：`let below: 元组? = rowIndex + 1 < reaches.count ? reaches[rowIndex + 1] : nil`，`if let below` 分支保留；下一行外边距计算不变 |

### 13.2 全分区同类清查（Partita / Diorama / Pendolo / Stage + Stage 测试）

**遮蔽全局函数 / 值当函数调：**
- 分区内局部 `let sin`/`let cos`（`PartitaOverlap:27-28`、`PendoloDialProjection:37-38`）仅作值使用，后续算式直接引用局部，未再当函数调用，无同类错误；`let random`（`PartitaLayout:93,130`）是可调用闭包，调用形态正确。
- 其余 `min(...)`/`max(...)` 调用点（`StageBackgroundView:133`、`DioramaFormation:71`、`PendoloGeometry:89` 等）无同名局部变量/参数遮蔽，全局函数解析正确；`abs`/`floor`/`ceil`/`round` 无同名遮蔽。
- `PartitaLayout:153` `max(1, min(chunkLength, ...))` 在被遮蔽局部变量的作用域之外，解析到全局，未改动。

**`if let`/`guard let` 绑定非可选：**
- 分区内全部条件绑定逐一点名核对：字典下标 / 可选链 / `as?` / `UIImage(data:)` / `URL(string:)` / `[safe: index]` / 可选属性 / 弱引用 self 均为可选来源；除 13.1 #3-5 外无对非可选类型的条件绑定。
- `PartitaLayout:234` `lastRequest` 为元组可选属性；`PendoloColorRuns:19` `runs.last` 可选；`StageCoverImage:27` 入参 `String?`；其余绑定源类型复核通过。
- Stage 测试：`guard let` 来源全部为可选（`.first`、字典下标、返回可选的 API），无对非可选的条件绑定；无 min/max 遮蔽点。

### 13.3 保留项（warning，非 error，本轮未改）

- `StageStyleTransition.swift:36`：`StageShownLayer<T>` 泛型值非 Sendable（Swift 6 提示性 warning）；改 `T: Sendable` 波及调用点与测试，留待后续轮评估。
- `StageVideoLayerFrame.swift:11`：`max(...)` 结果未使用 warning。
- `StageVideoLayerView.swift:65,66,69,70`：主隔离属性在 Sendable 闭包引用、`tracks(withMediaType:)`/`naturalSize` 废弃 API 警告；异步改造会改变加载流程，保留。

### 13.4 自查

- 改动文件：`Partita/PartitaLayout.swift`、`Partita/PartitaOverlap.swift`；未越界改其他目录。
- 括号配平：分区 34 个 Swift 文件复扫，`()` / `{}` / `[]` 均配平，仅 `DioramaMoteField.swift` 注释内 `[0,1)` 统计偏差（已核对为注释文本）。
- 本机仍无法编译运行；本轮修复随 round17 之后全量构建验证，Metal 管线与单测待真机/Xcode 首构建。

---

## 14. CI 修复记录（ci-fail-18，纠正 §13 一处修法）

round17 对 `PartitaLayout.swift:77` 的遮蔽修复有误：把函数引用 `Swift.min`/`Swift.max`（未跟括号实参）当值传入，CI 报 `generic parameter 'T' could not be inferred`（77:21 / 77:42）。本轮按正确口径重做；动效参数、钳位语义 100% 不变，除该文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 14.1 命中并修复（1 个文件，2 处报错）

**`Partita/PartitaLayout.swift` — `partitaClamp` 形参遮蔽全局函数**

| 项 | 内容 |
| --- | --- |
| 报错 | `:77:21`、`:77:42` `generic parameter 'T' could not be inferred` |
| 错误修法（§13.1 #1） | 函数体写成 `Swift.max(Swift.min, Swift.min(Swift.max, value))`——`Swift.min`/`Swift.max` 是函数引用，未跟实参括号，无法推断泛型 T |
| 正确修法 | 形参 `min`/`max` 改名 `lower`/`upper`（与本文件 :148-151 同口径），函数体改为 `Swift.max(lower, Swift.min(upper, value))`，接收方拿到的都是 Double 值 |
| 签名 | `private func partitaClamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double` |
| 调用点 | 全仓 grep `partitaClamp` 仅命中定义行（私有函数、当前无调用点）；无可选标签 `min:`/`max:` 的调用点需要同步 |

### 14.2 全分区同类清查（函数引用当值传）

- 分区内 `Swift.min`/`Swift.max` 全部使用点逐一核对：`ClassicRenderer:70`、`Shared/FontStack:48`、`Shared/SharedMath:11`、`Shared/SubtitleFontSizes:22`、`PartitaLayout:77`、`PartitaLayout:151`——每一处 `Swift.min`/`Swift.max` 后均跟括号实参，实参为局部 Double/Int 变量或字面量，不存在函数引用当值传。
- `Foundation.sin`/`cos`/`floor`/`ceil`/`round`/`pow`/`abs` 全部为带括号调用；`PartitaOverlap:27-28` 局部 `let cos`/`let sin` 是值绑定，后续算式未再以函数形式调用。
- 未发现闭包/函数引用直接传入 `map`/`reduce` 等高阶函数导致同类泛型推断失败的形态。

### 14.3 自查

- 改动文件：`Partita/PartitaLayout.swift:76-78`；未越界改其他目录。
- 括号配平：`PartitaLayout.swift` 复扫 `()`=111/111、`{}`=41/41、`[]`=24/24，配平。
- 本机仍无法编译运行；本轮纠正随 round18 之后全量构建验证，Metal 管线与单测待真机/Xcode 首构建。

---

## 15. CI 修复记录（ci-fail-22，全量清单 17 错，4 文件）

全量清单 `out/ci-fail-22-full.txt`（原始日志 `out/build-logs-22/build.log`）共 203 错，本分区（Partita/Diorama/Pendolo/Stage + Stage 测试）命中 17 错，全部在 Diorama。动效参数、13 镜头编队规格、擒纵齿数 24/秒轮 15 与刚度/阻尼零改动；Core 冻结；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 15.1 命中并修复（按文件计数）

**`Diorama/DioramaFormation.swift` — 7 错 / 4 处**

| # | 行 | 错误 | 修复（数值与语义不变） |
| --- | --- | --- | --- |
| 1 | 47 | `*` 不可用于 Double×Double（47:38）、Double×Float（47:42）；`side` 为 Double，链路 `(side-0.5)*2*Float(maxYaw)` 两侧类型不一致 | `Float(side - 0.5) * 2 * Float(dioramaMaxYaw)`，整条链统一为 Float |
| 2 | 48 | 同类 Double/Double（48:41）、Double/Float（48:45） | `Float(ahead - 0.5) * 2 * Float(dioramaMaxPitch)` |
| 3 | 53 | Double→Float（53:73 / 53:80）；roll 是 Float， seeded unit 差值为 Double | `roll = Float(dioramaSeededUnit(...) - 0.5) * 2 * Float(dioramaTextRoll)` |
| 4 | 60 | 参数顺序错误：`forward` 必须先于 `right` | 按 `DioramaFrame` 初始化器签名（position, forward, right, up, …）改为 `forward: forward, right: right, up: up` |

**`Diorama/DioramaMetalView.swift` — 2 错 / 2 处**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 5 | 97 | `cannot find 'renderPassDescriptor' in scope`；MTKView 上当前绘制体的渲染描述符属性名是 `currentRenderPassDescriptor` | 改 `buffer.makeRenderCommandEncoder(descriptor: currentRenderPassDescriptor)` |
| 6 | 104 | `cannot infer contextual base in reference to member 'point'`；`drawPrimitives(type:)` 的参数类型未推断出来 | 显式 `MTLPrimitiveType.point` |

**`Diorama/DioramaParticleModel.swift` — 6 错 / 2 处**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 7 | 93 / 94 / 95 | 类型推断超时（type-check in reasonable time）；阻尼式 `SIMD3<Float> + (SIMD - SIMD) * (1 - exp(...))` 右端乘子是 Double，SIMD3<Float> 未定义乘 Double，重载歧义 | 先提标量 `let k = Float(1 - Foundation.exp(-rate * dt))`，三行改写为 `dampPrimary = dampPrimary + (primary - dampPrimary) * k`（accent/secondary 同形） |
| 8 | 132 | 类型推断超时；世界坐标链 `frame.right * spec.r …` 右轴 SIMD3<Float> 乘 Double（spec.r/u/d），类型不一致 | 先提 `localR/localU/localD = Float(spec.r/u/d)`，世界坐标链全程 SIMD3<Float> 运算；连带消除 151:48 / 152:48 的 `SIMD3<Float>` 与 `simd_double3` 不匹配（`simd_distance` 两端同型） |

**`Diorama/DioramaTextMeasure.swift` — 2 错 / 2 处**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 9 | 15 | Int→CGFloat：`UIFont.Weight(raw / 100)` 初始化器收 CGFloat | `UIFont.Weight(CGFloat(raw) / 100)` |
| 10 | 58 | `UIFont(descriptor:size:)` 返回非可选 UIFont，`if let` 条件绑定非可选 | descriptor 保留 `guard let … withSymbolicTraits` 守卫，font 改直接 `let font = UIFont(descriptor:size:)` 返回 |

### 15.2 全分区同类清查（Partita / Diorama / Pendolo / Stage）

**SIMD / Metal / 数值类型（模式 L、E 补充）**
- 分区内全部 `SIMD3<Float>` 使用点逐一核对：`DioramaMoteField`（帧三轴、锚点位置、编队点）与 `DioramaParticleModel`（颜色阻尼、编队世界坐标、涟漪环、微尘）乘子均为 Float 或已显式 `Float(...)`；`dioramaComposeLocal` 入参 Double 已在函数体内包 `Float(r/u/d)`；`StageBackgroundView` 颜色阻尼乘子已包 `Float(blend)`。除 15.1 #8 外无 SIMD×Double 混算。
- Metal 调用点全分区仅 `DioramaMetalView` 一处：渲染描述符改用 `currentRenderPassDescriptor`；`drawPrimitives` 显式 `MTLPrimitiveType.point`；未再发现裸 `.point` / `.line` 推断基址不明的形态。
- 其余 `UIFont.Weight(...)` / `systemFont(ofSize:)` 调用点：Int 字面量由编译器推断为 CGFloat，`CGFloat(reference)` / `CGFloat(1.2 * …)` 显式转换到位，无 Int 直传 CGFloat。

**可选绑定（模式 D 再补）**
- 分区内 83 处 `if let` / `guard let` 逐一过目：字典下标、可选链、`as?`、`UIImage(data:)`、`URL(string:)`、`[safe:]`、可选属性、弱引用 self、可选结构体/元组均为可选来源；`DioramaTextMeasure:58` 的非可选绑定已修。`StageBackgroundView:202` `spec.iconSlot` 为 `Double?`、`PendoloClockworkMotion:86` `beat` 为 `PendoloClockworkBeatInput?`、`DioramaFormation:148` `line/prev` 为 `LyricLine?`，复核通过。

**import / 成员名（模式 I、F 再补）**
- 分区内 SwiftUI / UIKit / QuartzCore / Metal / simd / CoreText 引入与符号使用核对一致；`CAMediaTimingFunctionName` 仅见 `.easeInEaseOut`（`SpringConverter:39`），无残留 `.easeInOut`；`GlowWordTiming:80` 的 `.easeInOut` 是自定义 `MotionEase` 枚举成员，非 CoreAnimation 类型，有效。
- Partita/Pendolo/Stage 在全量清单中 0 命中错误。

### 15.3 自查

- 改动文件：`DioramaFormation.swift`、`DioramaMetalView.swift`、`DioramaParticleModel.swift`、`DioramaTextMeasure.swift`；未越界改其他目录。
- 括号配平：分区 33 个 Swift 文件复扫，`()` / `{}` / `[]` 除 `DioramaMoteField.swift` 注释内 `[0,1)` 文本（`[]` 16/15、`()` 92/93，已核对为注释 artifact，非代码失衡）外全部配平。
- 本机仍无法编译运行；本轮修复待全量构建 + 真机/Xcode 首构建验证。Metal 管线（顶点描述符/点精灵/混合状态/`makeDefaultLibrary()` 空安全）、单测与既有保留 warning（`StageStyleTransition` Sendable、`StageVideoLayerView` 废弃 API 与主隔离闭包引用）一并待后续轮评估。

---

## 16. CI 修复记录（ci-fail-23，全量清单 4 错，2 文件）

全量清单 `out/ci-fail-23-full.txt`，本分区（Partita/Diorama/Pendolo/Stage + Stage 测试）命中 4 错，全部在 Diorama。动效参数、13 镜头编队规格与擒纵规格零改动；Core 冻结；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 16.1 命中并修复（按文件计数）

**`Diorama/DioramaMetalView.swift` — 1 错 / 1 处**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 1 | 97:73 | `currentRenderPassDescriptor` 是 `MTLRenderPassDescriptor?`，可选值未解包即传入 `makeRenderCommandEncoder(descriptor:)` | 链式 `guard let` 增加 `let renderDescriptor = currentRenderPassDescriptor`，descriptor 解包后再交给编码器；无 descriptor 的帧跳过本帧（`return` 分支不变） |

**`Diorama/DioramaParticleModel.swift` — 3 错 / 1 处**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 2 | 136:21 | 世界坐标链 `frame.position + frame.right*spec.r + …` 表达式过长，类型检查超时（模式 C） | 先提 `localR/localU/localD = Float(spec.r/u/d)`，世界坐标拆成显式中间变量：`var world: SIMD3<Float> = frame.position + frame.right*localR + frame.up*localU`，再分两次 `world = world + …` 追加 forward 与文本偏移；`world` 显式标注 `SIMD3<Float>` 固定 Scalar |
| 3 | 155:48 / 156:48 | `simd_distance(other.position, world)` 两端 Scalar 不一致：`other.position` 是 `SIMD3<Float>`，`world` 被推断成 `simd_double3`（`SIMD3<Double>`） | 沿 round22 的 Float 口径：世界坐标全程 SIMD3<Float> 运算（见 #2），`simd_distance` 两端同型；未把粒子链路改 Double |

### 16.2 全分区同类清查

- **SIMD 混型**：分区内全部 `SIMD3<Float>` 运算点（帧三轴、锚点位置、编队点、颜色阻尼、涟漪环、微尘）逐一核对乘子/加项类型；`simd_distance`/`simd_length`/`simd_dot`/`simd_cross` 调用仅本轮这两处 `simd_distance`，两端已统一 Float；`dioramaComposeLocal` 入参 Double 在体内包 `Float(...)`。无第二处 SIMD3<Float> 与 simd_double3 混传。
- **可选 descriptor / Metal API**：分区内 `makeRenderCommandEncoder` 调用仅 `DioramaMetalView` 一处；渲染描述符已 `guard let` 解包；未发现把可选 MTLDrawable/MTLCommandBuffer/MTLRenderPassDescriptor 当非可选传参的形态。
- **类型检查超时表达式**：分区内长乘法/加法链与带类型标注闭包复核，除 #2 外无 `unable to type-check` 形态；Partita/Pendolo/Stage 在全量清单中 0 命中。

### 16.3 自查

- 改动文件：`DioramaMetalView.swift`、`DioramaParticleModel.swift`；未越界改其他目录。
- 括号配平：两文件复扫 `()`=60/60、`{}`=20/20、`[]`=19/19；`DioramaParticleModel` `()`=117/117、`{}`=41/41、`[]`=27/27，均配平。
- 本机仍无法编译运行；本轮修复待全量构建 + 真机/Xcode 首构建验证，Metal 管线与既有保留 warning 一并待后续轮评估。

---

## 17. CI 修复记录（ci-fail-24，全量清单 5 错，2 文件）

全量清单 `out/ci-fail-24-full.txt`，本分区（Partita/Diorama/Pendolo/Stage + Stage 测试）命中 5 错，全部在 Diorama。上一轮 `simd_distance` 混型修法未生效（行号由 155/156 移到 153/154，仍报同型错），本轮先读实参变量声明再改。动效参数、13 镜头编队规格与擒纵规格零改动；Core 冻结；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 17.1 实参声明核对（先于修复）

- `DioramaFrame.position/right/up/forward`（`DioramaMoteField.swift:12-15`）、`DioramaClusterAnchor.position`（`:139`）、`accepted` 元组 `position`（`DioramaParticleModel.swift:115`）声明均为 `SIMD3<Float>`；分区内无 `SIMD3<Double>` / `simd_double3` 声明（全仓 grep 0 命中）。
- 混型源头：世界坐标链走 SIMD3<Float> 的 `*`/`+` 重载长链，标量乘子 `spec.r/u/d`、`placement.offsetR/U` 原为 Double，重载解析把链上 Scalar 推成 Double，导致 `world` 被推断成 `simd_double3`，与 `other.position`（Float）在 `simd_distance` 两端 Scalar 不一致；比较右端阈值 `clearanceFloor` / `(other.radius + radius) * clearanceFactor` 为 Double，与 Float 距离再次混型。

### 17.2 命中并修复（按文件计数）

**`Diorama/DioramaMetalView.swift` — 1 错 / 1 处**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 1 | 101:40 | `raw.baseAddress` 是 `UnsafeRawPointer?`，未解包即传入 `setVertexBytes` | `withUnsafeBytes` 闭包内 `guard let baseAddress = raw.baseAddress else { return }` 解包后再传；无指针跳过本帧 |

**`Diorama/DioramaParticleModel.swift` — 4 错 / 1 处**

| # | 行 | 错误 | 修复（Float 口径不变） |
| --- | --- | --- | --- |
| 2 | 153:48 / 154:48 | `simd_distance(other.position, world)` 两端 Scalar 不一致：Float vs `simd_double3` | 世界坐标不再走 SIMD `*`/`+` 长链：先提 `localR/U/D = Float(spec.r/u/d)`、`offsetR/U = Float(placement.offsetR/U)`，再按 x/y/z 分量逐轴构造 `SIMD3<Float>(…)`，分量级全 Float 运算，`world` 类型固定 SIMD3<Float>；`simd_distance` 两端同型。未把粒子链路改 Double |
| 3 | 153:65 / 154:65 | 距离（Float）与阈值（Double）`<` 不可用 | 先提 `let dist = simd_distance(other.position, world)`，比较右端显式转 Float：`dist < Float(clearanceFloor)`、`dist < Float((other.radius + radius) * clearanceFactor)`；两个条件复用同一 `dist`，不重复测距 |

### 17.3 全分区同类清查

- **SIMD 声明与混型**：分区内全部 `SIMD3<Float>` 字段/变量声明逐一核对，无第二处 `SIMD3<Double>`；`simd_distance`/`simd_length`/`simd_dot`/`simd_cross` 调用仅本轮两处测距，两端已统一 Float；编队点生成（`dioramaFormationPoints`）、锚点位置回加、颜色阻尼、涟漪环、微尘缓冲的乘子/加项类型复核通过。
- **可选指针 / Metal API**：分区内 `withUnsafeBytes`/`setVertexBytes`/`baseAddress`/`contents()` 仅 `DioramaMetalView` 一处；指针已 `guard let` 解包；未发现把可选 MTLDrawable/MTLCommandBuffer/MTLRenderPassDescriptor/UnsafeRawPointer 当非可选传参的形态。
- **Float×Double 比较**：分区内距离/尺寸/比例比较点复核，除 #3 外无 Float 与 Double 直接比较；Partita/Pendolo/Stage 在全量清单中 0 命中。

### 17.4 自查

- 改动文件：`DioramaMetalView.swift`、`DioramaParticleModel.swift`；未越界改其他目录。
- 括号配平：两文件复扫 `()`=60/60、`{}`=21/21、`[]`=19/19；`DioramaParticleModel` `()`=119/119、`{}`=41/41、`[]`=27/27，均配平。
- 本机仍无法编译运行；本轮修复待全量构建 + 真机/Xcode 首构建验证，Metal 管线与既有保留 warning 一并待后续轮评估。

---

## 18. CI 修复记录（ci-fail-25，全量清单 1 错，1 文件）

全量清单 `out/ci-fail-25-full.txt`，本分区（Partita/Diorama/Pendolo/Stage + Stage 测试）命中 1 错，在 Stage。动效参数、13 镜头编队规格与擒纵规格零改动；Core 冻结；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 18.1 命中并修复

**`Stage/StageVideoLayerFrame.swift` — 1 错 / 1 处**

| # | 行 | 错误 | 修复（语义不变） |
| --- | --- | --- | --- |
| 1 | 11:9 | `missing return in static method expected to return 'Double'`：`aspectFillScale` 守卫之后的主体是一条 `max(Double(view.width / video.width), Double(view.height / video.height))` 表达式，漏写 `return`，结果被丢弃 | 补 `return`：`return max(Double(view.width / video.width), Double(view.height / video.height))`；aspectFill 铺满缩放口径不变，无占位/假数据 |

### 18.2 全分区同类清查（多分支返回方法）

- 分区内返回非 Void 的方法逐一过目：switch/guard/if 多分支点（`StageSongHandoff.evaluate` 三态 switch、`isStageInstrumentalConfirmed`、`stageProgressSince`、`mapStageTrackHandoffProgress`；`PendoloParallax.resolvePendoloPartHeight` 递归+前缀匹配；`StageBackgroundView.bandScale`；`DioramaSceneConstants` 邻行/出淡透明度 switch；`PartitaRenderer.guidePosition`；`PendoloView.dialCenter`；`DioramaFormation.chorusMatch`/`familyRadius`/`specClearanceRadius`；`StageInputProvider.resolveStageLineIndex`；`DioramaParticleModel.colorForSlot`；`StageVideoLayerFrame` 其余 5 个几何方法）所有分支均有返回值，无第二处漏 `return`。
- 表达式主体单行方法（三元/switch 结果直接返回）语法有效；未发现多语句主体末条裸表达式漏返回的形态。
- Partita/Diorama/Pendolo 在全量清单中 0 命中；本轮顺带消除此前记录的 `StageVideoLayerFrame:11` “max 结果未使用” warning（结果现已返回）。

### 18.3 自查

- 改动文件：`Stage/StageVideoLayerFrame.swift`；未越界改其他目录。
- 括号配平：`()`=32/32、`{}`=10/10、`[]`=1/1，配平。
- 本机仍无法编译运行；本轮修复待全量构建 + 真机/Xcode 首构建验证，既有保留 warning（`StageStyleTransition` Sendable、`StageVideoLayerView` 废弃 API 与主隔离闭包引用）一并待后续轮评估。

---

## 19. CI 修复记录（ci-fail-27，测试 target 1 错，1 文件）

App 主 target 已全绿，仅 FoliaTests 编译失败；清单 `out/ci-fail-27-tests.txt`。本分区测试（Stage/Diorama 相关 7 个测试文件）命中 1 错。Core 冻结；除下列文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 19.1 命中并修复

**`FoliaTests/StageDioramaFormationTests.swift` — 1 错 / 1 处**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 1 | 53:34 | `cannot find 'simd_length' in scope`：`testPathFramesCountAndAdvance` 用 `simd_length(step)` 求帧位移长度，测试文件未引入 simd 模块 | 顶部补 `import simd`（`XCTest` 之后、`@testable import Folia` 之前）；核对该文件未另用 `simd_distance`/`SIMD3`/`float4x4` 等其他 simd 符号，无需额外引入 |

### 19.2 全分区测试文件同类核对

- 7 个 Stage/Diorama 测试文件逐一对 import 与符号使用：`simd_length`/`simd_distance`/`SIMD3`/`float4x4` 仅 `StageDioramaFormationTests` 一处使用，已补 simd；其余测试文件无 simd 符号。
- `StageVideoLayerFrameTests` 用 `CGSize/CGPoint/CGAffineTransform` 字段（CoreGraphics），`StageLucideIconTests` 已显式 `import CoreGraphics`；其余 5 个测试文件仅依赖 `@testable import Folia` 暴露的业务类型，无 UIKit/CoreGraphics/simd/SwiftUI 直接符号使用。
- 清单中其余 11 错属音源/桥测试分区（SourcesACrypto/SourcesBRequest/SourcesBSession/SpotifyBridgeResolution），不在本分区处理范围。

### 19.3 自查

- 改动文件：`FoliaTests/StageDioramaFormationTests.swift`；未越界改其他目录。
- 括号配平：`()`=39/39、`{}`=13/13、`[]`=5/5，配平。
- 本机仍无法编译运行；本轮测试修复待 CI 测试 target 全绿验证，既有保留 warning 一并待后续轮评估。

---

## 20. CI 修复记录（ci-fail-29，测试 target 7 错，3 文件，全属舞台B）

App 主 target 持续全绿，仅 FoliaTests 编译失败；清单 `out/ci-fail-29-tests.txt`，本轮 7 错全部落在本分区 Stage/Diorama 测试。Core 冻结；除下列测试文件外未改其他目录，未做 git 操作，脚本仅写 `out\`。

### 20.1 命中并修复（逐文件计数）

**`FoliaTests/StageHandoffIncomingTests.swift` — 5 错 / 2 处修法覆盖**

| # | 原始行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 1 | 12:18 | `cannot assign to property: 'incoming' is a 'let' constant`：`makeSong` 返回的 `Song` 被 `var incoming` 声明，随后对 `incoming.coverUrl` 赋值；原写法为 `let` | 改为 `var incoming`（`Song.coverUrl` 在 Core `Models.swift:42` 即 `public var`，可变异；未重新构造实例，保持测试语义） |
| 2 | 26:32 | `cannot convert value of type 'Double?' to expected argument type 'Double'`：`mapped?.currentTime` 为可选，传入 `XCTAssertEqual(_:_:accuracy:)`（accuracy 断言要求非可选 Double） | `guard let mapped = ... else { XCTFail(); return }` 解包后比较 `mapped.currentTime`；不用 `?? 0` 掩盖，缺失即失败 |
| 3 | 28:32 | 同型：`mapped?.progress` 可选 | 同上解包后比较 `mapped.progress` |
| 4 | 41:32 | 同型：`testProgressClamped` 中 `mapped?.progress` 可选 | 同 `guard let mapped` 解包后比较 `mapped.progress` |

**`FoliaTests/StageVideoLayerPersistenceTests.swift` — 1 错 / 1 处**

| # | 原始行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 5 | 28:40 | `cannot convert value of type 'Double?' to expected argument type 'Double'`：`back["qq:DEF"]?.opacity` 为可选 Double，传入 accuracy 断言 | `guard let backEntry = back["qq:DEF"] else { XCTFail(); return }` 先解包字典条目，再比较 `backEntry.opacity`（`VideoLayerConfig.opacity` 在 Core `Visualizer.swift:240` 为非可选 Double）；不用 `?? 0` |

**`FoliaTests/StageLucideIconTests.swift` — 2 错 / 1 处**

| # | 原始行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 6 | 35:15 | `value of type 'CGPath' has no member 'getBoundingRect'`：CGPath 没有 `getBoundingRect(_:)` inout 方法 | 改读属性 `path.boundingBox`（`let smallBounds = small.boundingBox`） |
| 7 | 36:15 | 同型：`large.getBoundingRect(&largeBounds)` | 改 `let largeBounds = large.boundingBox`；断言 `largeBounds.width > smallBounds.width` 不变；移除原 `var smallBounds/largeBounds = CGRect.zero` 占位变量 |

### 20.2 全分区测试静态全审（不止修本轮 7 处）

对照源码真实签名，把本分区 8 个 Stage/Diorama 测试文件逐一过目：参数标签、可选解包、CGPath API、let/var、simd import、断言两侧类型。

- **参数标签核对通过**：
  - `stageBuildIncomingHandoff(currentSeed:handoff:theme:)`（`StageSongHandoff.swift:88`）；`PlaybackHandoff(incomingSong:progress:incomingLyrics:incomingTheme:incomingCurrentTime:)`（`Core/Playback.swift:69`）。
  - `buildPartitaSequentialLayout(line:theme:windowHeight:tuning:)`（`PartitaLayout.swift:112`）；`PartitaOverlapRow(widthsEm:wordConfigs:config:rtl:)`、`PartitaWordConfig(id:x:y:rotate:scale:marginBottomRem:alignSelf:passedRotate:)`、`PartitaGlowPose(scale:rotate:passedRotate:)`（`PartitaOverlap.swift:19,65`、`PartitaLayout.swift:7`）；`getPartitaOverlapSpacing(rows:)`、`getGlowWordReach(width:fontSize:pose:)`（`PartitaOverlap.swift:35,106`）。
  - `StageVideoLayerGeometry.aspectFillScale(video:view:)`、`centerPixels(centerX:centerY:view:)`、`baseTransform(frame:video:view:)`、`applyPan(previous:translationPx:view:)`、`applyPinch(previous:factor:)`、`applyRotation(previous:deltaRadians:)`（`StageVideoLayerFrame.swift:9,21,26,36,45,51`）。
  - `getDioramaShot(lineIndex:lines:seed:subMode:)`、`buildDioramaFormation(lineIndex:lines:seed:shot:volumeScale:)`、`buildDioramaPath(count:seed:)`、`getDioramaTextPlacement(lineIndex:seed:weaveScale:)`（`DioramaFormation.swift:223,351,36,90`）。
- **可选解包核对**：`StageHandoffMappingTests`（`stageProgressSince`/`mapStageTrackHandoffProgress` 返回非可选 Double）、`StageDioramaTextMeasureTests`（`dioramaMeasureTextWidth` 返回非可选 CGFloat）、`StageVideoLayerFrameTests`（transform/frame/center 字段均非可选）、`StageVideoLayerPersistenceTests` 其余两条断言两侧非可选；除本轮修的 4 处 accuracy 可选外，无第二处可选传入 accuracy 断言。
- **CGPath API**：全分区仅 `StageLucideIconTests` 使用 CGPath，已改 `boundingBox`；无残留 `getBoundingRect`/`CGPathGetBoundingBox` 混用。
- **let/var 变异**：`LyricLine.blockIndex/songPart/isChorus`（`Core/Models.swift:171,172,177`）均为 `var`；`Song.coverUrl` 为 `var`；测试内仅本轮 `incoming` 一处 `let` 被赋值，已改 `var`。
- **simd import**：全分区仅 `StageDioramaFormationTests` 使用 `simd_length`，`import simd` 已在（round27 补入）；无其他 simd 符号漏引入。
- **括号配平自查**（本轮改动的 3 个文件）：`StageHandoffIncomingTests.swift` `()`=29/29、`[]`=3/3、`{}`=7/7；`StageVideoLayerPersistenceTests.swift` `()`=26/26、`[]`=4/4、`{}`=5/5；`StageLucideIconTests.swift` `()`=22/22、`[]`=1/1、`{}`=6/6。
- 清单中其余错误属音源/桥/歌词/其他视觉器分区（SourcesACrypto/SourcesBRequest/SourcesBSession/SpotifyBridgeResolution/Classic/Cadenza/Fume/Shared 等），不在本分区处理范围。

### 20.3 自查与保留项

- 改动文件：`FoliaTests/StageHandoffIncomingTests.swift`、`FoliaTests/StageVideoLayerPersistenceTests.swift`、`FoliaTests/StageLucideIconTests.swift`；未越界改 Core 或其他目录。
- 动效参数、13 镜头编队、擒纵齿数 24/秒轮 15、刚度/阻尼规格零改动。
- 本机仍无法编译运行；本轮测试修复待 CI 测试 target 全绿验证。既有保留 warning（`StageStyleTransition` Sendable、`StageVideoLayerView` 废弃 API 与主隔离闭包引用）待后续轮评估；Metal 管线与单测同样待真机/Xcode 首构建核对。

---

## 21. CI 修复记录（ci-fail-32，单测运行期崩溃 1 处，1 文件，真实源码 bug）

App 编译全绿、单测已编译安装运行且多套通过；崩溃在本分区 Stage Lucide 图标测试 `StageLucideIconTests.testAllRegisteredIconsProduceNonEmptyPath`：

```
Swift/Character.swift:177: Fatal error: Can't form a Character from a String containing more than one extended grapheme cluster
```

重启 3 次超限，TEST FAILED。Core 冻结；除下列源码文件外未改其他目录，未做 git，脚本仅写 `out\`。

### 21.1 根因定位（`Stage/StageLucideIcons.swift` 轻量 SVG path 解析器 `SVGPathParser`）

- `tokenize(_:)` 把 SVG `d` 串切成两类 token：命令字母（单字符）与数字串（如 `12.5`、`-0.6`、`4.5e-3`，多字符）。
- `build()` 命令判定原写法：
  - `"MmLlHhVvCcSsQqAaZz".contains(Character(token))`
  - `command = Character(token)`
- `Character(_ string:)` 初始化器在字符串含 **多于一个字素簇** 时直接 trap（正是本次崩溃信息）。数字 token 必然多字符 → 命令检查一构造 `Character(token)` 即崩；测试循环内每个带数字的路径都会复现，重启 3 次超限。
- 崩溃点共 3 处：`StageLucideIcons.swift` 原 :129（`Character(scalar)`，scalar 为 UnicodeScalar，虽不崩但一并去 Character 化）、:154、:155（`Character(token)`，真正根因）。

### 21.2 逐文件修复

**`Folia/Visualizers/Stage/StageLucideIcons.swift` — 1 文件，3 处构造点 + 1 处健壮性**

| # | 位置 | 问题 | 修复 |
| --- | --- | --- | --- |
| 1 | `tokenize(_:)` | 按 UnicodeScalar 分类；数字标量 `0...9`、`.`、`-`、`+`、`e`、`E`，命令标量 18 个字母；数字串用 `String(scalar)` 追加，不经过 `Character` | 新增 `commandScalars: Set<UnicodeScalar>` 与 `isNumberScalar(_:)`；消除原 `Character(scalar)` 构造 |
| 2 | `build()` 命令判定 | `Character(token)` 对多字符数字串 trap | 改 `guard let first = token.first, commandCharacters.contains(first)`；新增 `commandCharacters: Set<Character>`；命令取 `first`，不再从 String 构造 Character；空 token `first == nil` 直接跳过 |
| 3 | `nextNumber(_:)` | 原 guard 失败（非法/垃圾 token）时返回 0 且**不推进 index**，存在同 token 死循环风险 | guard 改为 `index < tokens.count` 后 `Double(tokens[index]) ?? 0`，失败也 `index += 1` 跳过；不改变任何几何/动效参数 |

- 负数（`-` 附着数字）、小数（`.`）、指数（`e/E` 与 `+/-`）在 tokenizer 内已按标量收集；空命令、多字符数字、非法标量均有兜底分支，不构造 Character、不崩。
- 解析器弧线采样步数、视口映射、图标几何参数零改动。

### 21.3 全分区同类清查（Character 构造 / 路径解析边界）

- 全 `Folia/Visualizers/` 分区 grep `Character(`：改动前 3 处（全部在 `StageLucideIcons.swift`），改动后 **0 处**；无第二处从 String/标量构造 Character 的 trap 点。
- 其余标量/Character 用法逐一核对安全：
  - `Shared/TextDirection.swift:21` 入参 `Character` 由 `for char in text` 迭代得到，无 String→Character 构造；
  - `Shared/SharedMath.swift:68,93`、`Diorama/DioramaMoteField.swift:48`、`Partita/PartitaLayout.swift:64` 均按 `unicodeScalars` 哈希/区间判断，不构造 Character；
  - `Diorama/DioramaTextMeasure.swift:109` 用 `unicodeScalars.count` 量宽，无构造点。
- 测试侧：8 个 Stage/Diorama 测试文件无 `Character(`、无 SVG 串手拼；`StageLucideIconTests` 调用的 `StageLucideResolver.cgPath(_:in:)` 返回 `CGPath`、`resolve(name: String?)` 签名未变，测试源码无需改动。
- 已知保留项：`DioramaFormation.swift` 编队权重字典下标 `!`（键字面量初始化覆盖 13 个 DioramaShot，不变量安全，CI 未报错）；`StageVideoLayerView` 废弃 API 与主隔离闭包引用为既有 warning，本轮不动。

### 21.4 自查与保留项

- 改动文件：`Folia/Visualizers/Stage/StageLucideIcons.swift`；未越界改 Core 或其他目录。
- 括号配平：`()`=145/145、`[]`=32/32、`{}`=49/49。
- 动效参数、13 镜头编队、擒纵齿数 24/秒轮 15、刚度/阻尼、图标几何零改动。
- 本机仍无法编译运行；本轮崩溃修复待 CI 测试 target 实跑全绿验证。Metal 管线与其余单测同样待真机/Xcode 首构建核对；既有保留 warning 待后续轮评估。

---

## 22. C 空壳/占位审计（round32 追加）

对 `Folia/Visualizers/{Partita,Diorama,Pendolo,Stage}` 31 个 Swift 文件做静态+逻辑审计：占位渲染 / TODO·FIXME / 被简化动效 / 假数据 / 吞错 / 半成品 / 只存不读。对照上游 `folia-major-upstream`（GeometricBackground.tsx/.css、pendoloClockworkMotion.ts、pendoloColorRuns.ts 等）逐条核实；只修确证问题，未做推测重构。Core 冻结；禁 git；临时脚本仅落 `out\`。

### 22.1 发现清单与处置

| # | 文件 | 类型 | 证据 | 处置 |
| --- | --- | --- | --- | --- |
| 1 | `Stage/StageBackgroundView.swift` | 被简化动效（缺失循环） | 上游 GeometricBackground.css 有三组无限循环：`.geometric-drift`（漂移 ±15/∓30px + 旋转 initialRotation→+360°，线性，周期 spec.duration，延迟 spec.delay）、`.geometric-pulse`（图标透明度 0→peak(=opacity·3)→0，ease-in-out，周期 duration·0.5）、`.geometric-rise`（粒子 translateY 0→-100px，透明度 0→peak(=opacity)→0，线性）；iOS 只做了频段缩放，三个循环全部未挂 | 补三组 `CAKeyframeAnimation`：外层 driftLayer 承载漂移/旋转，内层 face 只做频段缩放（对齐上游嵌套 div）；图标 pulse、粒子 rise+fade 按上游曲线/周期/延迟/峰值复刻；`paused` 时各层 `speed=0` 挂起、播放续走（对齐上游 `geometric-paused`）。spec 计数 15/20、尺寸/时长/延迟/透明度区间零改动 |
| 2 | `Stage/StageBackgroundView.swift` | 只存不读 | `overlayPrimary`/`overlaySecondary` 每帧阻尼混合后从不回写渐变层；`diagonalGradient.colors` 一直用未混合的纯色，主题色切换不过渡（上游 `useBlendedColors` 渐变颜色跟随 1s 阻尼混合值） | `dampOverlayColors` 每帧把混合后的 SIMD3<Float> 经新增 `uiColor(_:)` 转 UIColor 回写 `diagonalGradient` 四个 stops；新增 SIMD→UIColor 辅助，未改配色阻尼率 1.2 |
| 3 | `Stage/StageBackgroundView.swift` | 半成品（粒子未挂载） | 原 `addParticleLayer` 只 `append` 到数组，`layer.superlayer?.insertSublayer(...)` 因 superlayer 为 nil 是空操作，粒子层从未加入图层树（不可见） | 改为 `layer.addSublayer(particle)` 后 `layer.insertSublayer(particle, above: glowGradient)`，与图层层级一致 |
| 4 | `Stage/StageBackgroundView.swift` | 视觉偏离上游 | 上游 icon 槽位存在时盘面藏起（GeometricBackground.tsx:168 `icon !== null ? { opacity: 0 } : {}`），图标在上层淡入；iOS 盘面按 spec.opacity 常显 | face 层 `opacity = spec.iconSlot != nil ? 0 : Float(spec.opacity)` |

### 22.2 备案未修（确证偏离但本轮不动，附依据）

- **`Pendolo/PendoloView.swift` 词着色索引/键不匹配**：`buildPendoloColorRuns` 按字素索引查 `tokenColors[String(index)]`（上游 pendoloColorRuns.ts:20），而 iOS 调用处把 `theme.wordColors` 建成「词文本→颜色」字典，索引 lookup 永不命中，全部回退 fallback 色。上游经 `prepareWordColorMatchers` + `buildWordColorRangesFromMatchers` 把词范围铺到字符索引（PendoloActiveLyricSweep.tsx:147-168）；该 matcher/范围层在 iOS 尚未移植。现有行为无崩溃、无错色（仅回退）；正确修复需先移植 matcher 语义，避免手搓字符偏移造成误着色，本轮备案待后续轮。
- **`Diorama/DioramaParticleModel.swift` `lastLineWidthWorld`**：`public private(set)` 写后无消费者（预留属性，非渲染缺陷）。
- **`Stage/StageStyleTransition.swift` `startedStageLayers` / `stageLeaveFallbackMarginMs`**：对外暴露但 iOS 侧尚无调用点（上游 API 面保留，非半成品渲染路径）。
- **`Diorama/DioramaMetalView.swift` 管线构建失败**：`catch` 经 `FoliaLog.info` 记录，`pipeline` 为 nil 时 `draw` 提前返回；Metal 管线正确性待真机/Xcode 首构建核对（既有保留项）。

### 22.3 已核对无问题的分区

- Partita：`PartitaLayout`（分词/列缓存 48/预热窗）、`PartitaOverlap`（词距/包络采样 8）、`PartitaRenderer`（分片/状态/词着色/设置）、`PartitaTuning`（区间钳制）——排版与重叠算法真实，无占位。
- Diorama：`DioramaParticleModel`（阻尼弹簧/世界坐标链）、`DioramaFormation`（13 镜头编队/家族半径）、`DioramaSceneConstants`（邻行/雾带/生命周期常量）、`DioramaTuning`（密度/辉光/灵魂出窍区间）、`DioramaBeatRipples`（节拍/重拍/起跳包络）、`DioramaMoteField`（环形缓冲/低差异序列/体素）、`DioramaTextMeasure`（CoreText 推进宽度/字体栈）——公式与上游对照一致，空返回均为合法 guard。
- Pendolo：`PendoloClockworkMotion`（传动 24 齿/秒轮 15 齿，刚度 260/阻尼 19、摆轮 140/9，与上游 clockworkMotion.ts:68-81 逐项一致）、`PendoloGeometry`（弧形排布/可见窗）、`PendoloDialProjection`（倾斜/枢纽/分层/求逆）、`PendoloParallax`（部件高度表）、`PendoloColorRuns`（同色合并）——弹簧仿真真实，无死路。
- 全分区 grep：无 TODO/FIXME/XXX/HACK/stub/mock/fake/dummy/占位/假数据/吞错空 catch；`fatalError` 仅出现在程序化视图的 `init(coder:)`（既有约定）。

### 22.4 自查与保留项

- 改动文件：`Folia/Visualizers/Stage/StageBackgroundView.swift`；未越界改 Core 或其他目录。
- 括号配平（Stage 目录 12 文件）：`StageBackgroundView.swift` `()`=240/240、`[]`=40/40、`{}`=40/40；其余 Stage 文件全部配平（详见 §20.3 口径）。
- 动效参数、13 镜头编队、擒纵齿数 24/秒轮 15、刚度/阻尼、图标几何、背景 spec 计数与区间零改动。
- 本机仍无法编译运行；本轮背景循环/挂载修复待 CI 与真机实跑验证。Metal 管线、Pendolo 词着色 matcher 移植、既有保留 warning 待后续轮评估。

---

## 23. 单测断言失败修复（round33 追加）

round33 测试全跑：94 执行 / 15 失败 / 0 崩溃；本分区 2 例，均已逐例对照源码实现、上游语义与视图接线判定归属。Core 冻结；禁 git；脚本仅落 `out\`；动效/编队/擒纵规格零改动。

### 23.1 例 1：`StagePartitaLayoutTests.testOverlapSpacingNonNegative`（:52）

- **失败现象**：`XCTAssertGreaterThanOrEqual failed: ("-11.25") < 0`，`spacing[0].wordGapEm[0]` 算出负值。
- **取证**：
  - 测试 fixture：一行两词，`widthsEm [2, 1.5]`，`x: 0 vs 12`，`rotate 0`，`scale 1`，`passedRotate 3/-3`，ltr；断言 `wordGapEm[0] >= 0`。输入构造与断言口径无误。
  - 源码 `Partita/PartitaOverlap.swift:111-123`：`gapEm = getGlowWordPairGap(...)`（两词朝对方伸出量之和减 px 偏移），直接 `gapEm + breathEm` 返回，未做非负下限钳制。
  - 上游 `partitaOverlap.ts:86`：`marginInlineEnd: max(WORD_GAP, lengthOf(gapEm + BREATH_EM, gapPx))`；`glowWordOverlap.ts:96-109` 注明 `pairGap` 本身可为负（"Negative when they would clear each other with less than no gap"），**非负下限来自 CSS `max(WORD_GAP, …)`**，`WORD_GAP=0.8rem`（iOS 常量 `partitaWordGapRem=0.8`）。
- **判定：源码缺陷**。iOS 移植漏掉了上游的 `max(WORD_GAP, …)` 下限；`gapEm` 随 px 偏移变负时词距未被兜住。测试输入/断言不改。
- **修复**：`PartitaOverlap.swift` 词距由 `gapEm + breathEm` 改为 `max(partitaWordGapRem, gapEm + breathEm)`，对齐上游 `max(WORD_GAP, gapEm + BREATH_EM)`；`gapPx` 保留带符号原值（与上游 `gapPx` 同口径，iOS 侧当前无合并 `lengthOf` 消费点，未额外钳 0）。
- 该 fixture 原始 `gapEm + breathEm ≈ -11.25`，钳制后 `wordGapEm = 0.8 ≥ 0`，断言通过；WORD_GAP/BREATH_EM 规格值未动。

### 23.2 例 2：`StageVideoLayerFrameTests.testBaseTransformIdentityCentered`（:27/28）

- **失败现象**：identity frame（`centerX/centerY=0, scale=1, rotation=0`），video 1600×960、view 1000×600；断言 `tx == view.width/2 = 500`、`ty == view.height/2 = 300`，实际 `tx/ty = 0` 失败。
- **取证**：
  - 源码 `Stage/StageVideoLayerFrame.swift:26-33`：`center = centerPixels(centerX:centerY:view:)`（归一化偏移 × 半宽/半高，identity 时为 `(0,0)`），返回 `CGAffineTransform(translationX:center.x,y:center.y).rotated(by:).scaledBy(x:y:)`。
  - 视图接线 `Stage/StageVideoLayerView.swift:127,136-139`：`playerLayer.frame = bounds`，`anchorPoint` 未设（默认 `0.5`），`setAffineTransform(transform)`；即 layer 位置本身就是视口中心，变换平移只应携带 `centerX/Y` 的相对偏移。
  - Core 契约 `Core/Visualizer.swift:218-233`：`centerX/Y` 是"视频画面中心**相对屏幕中心**的归一化偏移（-1…1 乘半宽/半高）"，不是视口绝对坐标。
  - 上游 `videoLayer/VideoLayer.tsx` 无任何手动变换（仅 objectFit），不存在第二口径；`testPanNormalizationRoundTrip`（已通过）建立在 offset-only 口径上：`centerPixels` 往返即偏移 px，不含视口中心。
- **判定：测试期望错**。在本仓 `frame=bounds + anchor 0.5` 接线模型下，identity 已居中，平移量应为 `0/0`；原断言 `tx/ty = 视口中心` 对应 anchor 0.0 + 视频原始尺寸 frame 的模型，与实际视图接线不一致。源码居中平移逻辑（offset-only）与 Core 契约、往返测试一致，不改。
- **修复**：`StageVideoLayerFrameTests.swift` 该用例断言由 `view.width/2`、`view.height/2` 改为 `0`（`accuracy 1e-6`），并补注释说明接线模型；`a=d=0.625`（aspectFill 基准铺满）断言保留不变。
- 注：视图层 anchor/frame 接线在真机/Xcode 首构建前无法实跑核对；若后续真机发现图层应按 anchor 0.0 模型定位，需同步调整接线与本断言，本轮不凭推测重构。

### 23.3 全分区测试静态+逻辑复审

- 复审范围：`FoliaTests/` 本分区 8 个 Stage/Diorama 测试文件（Partita 布局、Diorama 文本测量/编队、Stage 交接映射/入站、视频层持久化/帧几何、Lucide 图标）；Pendolo 无专属测试文件。
- 复查模式：参数标签与源码签名、可选解包（无 `Double?/CGPoint?` 直传 accuracy 断言）、`let/var` 变异、CGPath API（`boundingBox`）、`simd` import、断言口径（非负/单调/边界/往返）。
- 结论：除上述 2 例外无第二类同类问题；`Character(` 构造全分区 0 命中（round32 清扫后保持）。图标 path 解析边界（空命令/多字符/负数/小数/指数/非法标量）在 round32 已按标量分类兜底，本轮复核无回退。
- 保留项（既有，未改）：`StageStyleTransition.swift:36` 泛型非 Sendable 提示；`StageVideoLayerView.swift` 主隔离闭包引用 + `tracks(withMediaType:)`/`naturalSize` 废弃 API；`DioramaFormation.swift` 编队权重字典下标 `!`（不变量安全）；Pendolo 词着色 matcher 移植待后续轮；Metal 管线待真机核对。

### 23.4 自查与保留项

- 改动文件：`Folia/Visualizers/Partita/PartitaOverlap.swift`（源码 1 处钳制）；`FoliaTests/StageVideoLayerFrameTests.swift`（测试断言 2 处）；未越界改 Core 或其他目录。
- 括号配平：`PartitaOverlap.swift` `()`=51/51、`[]`=15/15、`{}`=17/17；`StageVideoLayerFrameTests.swift` `()`=38/38、`[]`=0/0、`{}`=6/6。
- 动效参数、13 镜头编队、擒纵齿数 24/秒轮 15、刚度/阻尼、图标几何、背景 spec 计数与区间零改动。
- 本机仍无法编译运行；本轮 2 例修复待 CI 测试 target 实跑全绿验证。
