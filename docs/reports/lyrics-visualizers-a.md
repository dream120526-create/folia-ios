# 歌词系统 + 三套歌词动画（浮名 fume / 流光 classic / 心象 cadenza）+ 动画共享基建

- 仓库：`F:\Agent_Work\Code\Foila-ios`
- 上游参考（只读）：`F:\Agent_Work\Code\folia-major-upstream`
- 目标平台：iOS 16.0 / Swift 5；不引第三方库；渲染走 CoreGraphics / CoreAnimation 系统框架，`CADisplayLink` 自驱动
- 范围目录：`Folia/Lyrics/`、`Folia/Visualizers/Fume/`、`Folia/Visualizers/Classic/`、`Folia/Visualizers/Cadenza/`、`Folia/Visualizers/Shared/`、`FoliaTests/Lyrics*.swift`、本报告；`Folia/Core/` 契约只读，未做 git 操作

---

## 1. 文件清单

### Folia/Lyrics/（歌词系统）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `LyricTextParser.swift` | 固定契约 `public struct LyricTextParser { public init(); public func parse(_ raw: String) -> LyricData? }`；格式识别 + plain LRC / 增强 LRC / AWLRC / KRC / QRC / YRC / VTT / TTML 解析 | `utils/lyrics/parserCore.ts`、`formatDetection.ts` |
| `LyricParseCore.swift` | 时间戳解析、定时词拆分 `buildTimedWords`、行尾估计、间奏占位、交替轨 ±1s 贪心配对、渲染提示 `LineRenderHints` / `buildLineRenderHints` / 行渲染结束时刻 | `parserCore.ts`、`estimatedLineTiming.ts`、`renderHints.ts`、`graphemeTiming.ts` |
| `TtmlLyricParser.swift` | Foundation `XMLParser`(SAX) 抽取 `<p>` 行 / `<span>` 逐字；翻译 / 音译、agentId / songPart / blockIndex、不同 agent 重叠行折叠为背景人声 | `ttmlConversion.ts`、`alternateText.ts` |
| `LyricSegmentation.swift` | 整行分词：`NLTokenizer(.word)` 主路径，`CFStringTokenizer` 兜底，纯 CJK 字形兜底；用户 `wordSegments` 优先，自动结果回填 `autoWordSegments` | `wordSegmentation.ts`、`autoLyricSegmentation.ts`、`cjkSemanticLayout.ts` |
| `LyricService.swift` | 实现 `LyricProviding`：加载链（内嵌 / 侧车 → 音源 `lyrics(for:)` → 跨源 `lyricsCrossSource`）、跨源命中后评分门槛、内存 + `ApplicationSupport/LyricCache` 磁盘缓存、偏移 `offsetSec`、歌词时钟 `lyricTime`、手动指定歌词、分词回填 | `lyricSources.ts`、`cachedLyrics.ts`、`lyricOffsetMemory.ts`、`lyricMatchSources.ts` |
| `LyricMatchScorer.swift` | 跨源匹配评分：歌名规范化（feat 括号 / 标点 / 大小写 / 括号内容剥离）、分片相似度（汉字 / 谚文 / 假名按字、西文二元组 Jaccard + 包含率）、歌手拆分比对、时长分档系数、title/artist/album 权重 45/25/30、未命中身份分封顶 74、自动匹配下限 75 | `matchScore.ts`、`matchSimilarity.ts` |

### Folia/Visualizers/Shared/（动画共享基建）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `SharedMath.swift` | clamp / mix / 二次贝塞尔 / 缓动族、CJK 判定、字形簇拆分、FNV-1a 哈希、mulberry32 PRNG、CSS 颜色混合、`UIColor(css:)` | `fume/fumeMath.ts:16-56`、`visualizerSeedHash.ts`、`graphemeTiming.ts`、`utils/colorMix.ts` |
| `RenderHost.swift` | `VisualizerRendering` 宿主基类：`CADisplayLink` 驱动，`preferredFrameRateRange` 30–120Hz ProMotion，dt 上限 0.05s，`draw(input:dt:)` 钩子 | `runtime.ts` / `VisualizerRenderer.tsx` 帧循环等价物 |
| `WordColoring.swift` | 关键词着色：CJK 包含 / 双向包含 / 精确，西文归一化词元匹配，回退主题色 | `wordColoring.ts` |
| `WordGlow.swift` | 逐字发光三档半径（instant 14/24、fast 18/32、normal 20/40）、normal 逐字 sweep 包络、关键帧峰值、字形级发光、正文混色 | `wordGlow.ts`、`glowWordVariants.ts` |
| `GlowWordTiming.swift` | 逐词 profile：active 结束时刻、显示时长、整行容器入场 / 离场三态 | `glowWordTiming.ts` |
| `SubtitleFontSizes.swift` | 字幕字号唯一来源：1rem = 16pt，translation / upcoming clamp | `subtitleFontSizes.ts` |
| `ParagraphStructure.swift` | 空隙中位数 × 2.5 阈值、元数据变化切段、超限段落在最大空隙切开、副歌 / 桥段 / 呼吸句分类 | `paragraphStructure.ts` |
| `SpringConverter.swift` | framer-motion spring / tween 缓动 → `CASpringAnimation` / `CAMediaTimingFunction` 换算（公式见 §4） | `framer-motion` 弹簧 / ease 体系 |
| `WordPainter.swift` | 主题字体栈、CoreText/NSAttributedString 实测宽度、双环阴影发光绘制、合唱涟漪环 | `GlowWord.tsx`、`fume/fumeCanvasText.ts`、`measureGlowWordWidth` |
| `FontStack.swift` | 主题字体族回退链：自定义 `fontFamily / fontFamilyStack` 在前，按 sans / serif / mono 挂内置栈，逐族 `UIFont(name:)` 尝试，系统族兜底；权重归一化 100–900 按 10 取整 | `utils/fontStacks.ts` `resolveThemeFontStack / resolveThemeFontWeight / normalizeFontFamilyStack` |
| `TextDirection.swift` | 整行书写方向：首个有方向字母判定 RTL（阿拉伯 / 希伯来 / 叙利亚 / 塔阿那 / Nko 等 9 套文字），数字 / 标点 / 空白跳过 | `utils/lyrics/textDirection.ts` |
| `WordOverlap.swift` | 发光词包络：active 放大 ×1.4、passed 慢速旋转 8 点采样取最宽；词对间距 `glowWordPairGap`、四边伸出量 `glowWordOverflow` | `glowWordOverlap.ts`、`glowWordVariants.ts`（`GLOW_WORD_ACTIVE_SCALE = 1.4`） |
| `LyricVisualizersBootstrap.swift` | `@MainActor enum LyricVisualizersBootstrap { static func bootstrap() }`：注册 fume / classic / cadenza，装配 `AppEnvironment.shared.lyrics = LyricService.shared` | `registry.tsx`、`VisualizersBootstrap` |

### Folia/Visualizers/Fume/（浮名 fume）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `FumeTuning.swift` | 默认调参、字段校验与区间钳制、持久化字典 | `fume/tuning.ts:18-22`、`types.ts:557-567` |
| `FumeArticleLayout.swift` | 文章式多栏排版：hero / body 变体选择、字号二分（单行放得下）、`densityScale` 按栏数 ×[0.82,1.42] 二分 8 轮对齐目标文章高度、确定性打乱、栏高落位、CoreText 宽度折行测量 | `fume/fumeArticleLayout.ts:151-168,499-602`、`fumeTextMeasure.ts` `chooseSingleLineFontPx` |
| `FumeCamera.swift` | 相机状态 + 弹簧追踪：焦点块选择、目标缩放、idle 浮动、位置 / 缩放双弹簧积分 | `fume/fumeCamera.ts:11-12`、`fume/fumeCameraStep.ts:57-59,213-222,332-365` |
| `FumeRenderer.swift` | `VisualizerRendering` 实现：文章变换绘制、passed hold、active hero 发光、`songHandoff.progress` 交叉淡化 | `fume/VisualizerFume.tsx`、`fume/fumeReveal.ts` |
| `FumeSettingsPanel.swift` | 滑杆 / 开关 / 追踪模式选择面板 | `fume/entry.tsx:42-60`、`settingsPanels.tsx` |

### Folia/Visualizers/Classic/（流光 classic）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `ClassicTuning.swift` | 默认调参、0–2 区间钳制、持久化字典 | `classic/tuning.ts:13`、`types.ts:500-506` |
| `ClassicRenderer.swift` | 三态 waiting / active / passed：确定性种子词配置、词缩放 / 旋转 / 偏移、包络 reach / 词对间距 / 行高伸出量防重叠、RTL 词序、整行呼吸浮动、合唱涟漪、词发光包络、指数平滑姿态 | `classic/Visualizer.tsx:191-306,321-333`、`GlowWord.tsx`、`glowWordOverlap.ts` |
| `ClassicSettingsPanel.swift` | 开关 / 滑杆面板 | `classic/entry.tsx`、`settingsPanels.tsx` |

### Folia/Visualizers/Cadenza/（心象 cadenza）

| 文件 | 职责 | 上游对照 |
| --- | --- | --- |
| `CadenzaTuning.swift` | 默认调参、区间钳制；`beamIntensity` 按上游强制 0 | `cadenza/tuning.ts:25-26`、`types.ts:518-525` |
| `CadenzaEnvelopes.swift` | 状态 / 进度 / 发光 / 正文混色包络、行入场离场包络、passed 漂移 | `cadenza/cadenzaEnvelopes.ts` |
| `CadenzaPlacements.swift` | 字号选择、换行宽、强调词 hero 评分、确定性 RNG 落点、最小间距推开、passed 漂移方向 / 幅度 | `cadenza/cadenzaPlacements.ts:35-47,163-164,201-203,215,235,331-332` |
| `CadenzaRenderer.swift` | 落点散布、当前词放大发光、已唱词向外漂移、行包络驱动、径向光束（beam 恒 0） | `cadenza/VisualizerCadenza.tsx`、`cadenza/cadenzaPreparedState.ts` |
| `CadenzaSettingsPanel.swift` | 字号 / 宽度占比 / 动效幅度 / 发光面板 | `cadenza/CadenzaSettingsPanel.tsx` |

### FoliaTests/

| 文件 | 覆盖 |
| --- | --- |
| `LyricParserTests.swift` | plain LRC 时间 / 元数据、增强 LRC 逐字、KRC 毫秒逐字、QRC 括号标签、TTML 翻译 / songPart / 副歌、分词、`lineIndex` 二分定位 |
| `LyricServiceTests.swift` | 偏移时钟 ±2 / −1、手动指定歌词、分词回填 `autoWordSegments` |

---

## 2. 歌词解析格式支持矩阵

时间单位：内部统一秒；KRC / QRC / YRC 行头与字标签为毫秒，解析时 ÷1000；LRC / 增强 LRC / VTT / TTML 为秒（含小数或时分秒）。

| 格式 | 识别规则（上游 `formatDetection.ts` 语义） | 行结构 | 逐字结构 | 翻译 / 音译合并 | iOS 位置 | 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| 普通 LRC | 行头 `[mm:ss.xx]`，无尖括号 / 圆括号字标签 | `[mm:ss.xx]文本`，行尾按下行起点 / 阅读时长估计 | 行内按权重均匀拆分 `buildTimedWords`（CJK 逐字、西文按词，标点权重 0） | 行内 `ti/ar` 元数据写入 title/artist；交替轨由 ±1s 贪心配对 | `LyricTextParser.parseLRC`、`LyricParseCore.buildTimedWords / estimateLrcLineEndTime / findAlternatesForSortedStartTimes` | 未匹配到时间戳的行丢弃；间奏间隙 >3s 补 `......` 占位行 |
| 增强 LRC（逐字） | 行内 `<mm:ss.xx>` 或行内多 `[mm:ss.xx]` 标记 | 行头 `[mm:ss.xx]` 后按字标签切段 | `<起1>字1<起2>字2`，字结束 = 下一字起点；尾字结束由行尾兜底 | 同上 | `LyricTextParser.parseEnhancedLRC / buildPreciseDraft` | 乱序输入先按起点排序；`isWordByWord = true` |
| KRC（酷狗，解密后文本） | 行头 `[ms,ms]` 且含尖括号 `<...>`、无圆括号 | `[起ms,时长ms]<偏移ms,时长ms,0>字...` | 字起点 = 行首 + 偏移；字结束 = 起点 + 时长，毫秒 ÷1000 | `[language:base64]` 解码 JSON：type 0 = 音译、type 1 = 翻译，按行序并入 `translation/romanization` | `LyricTextParser.parseKRC`、`decodeKrcLanguageTag` | 空标签行跳过 |
| QRC（QQ，解密后括号文本） | 行头 `[ms,ms]` 且含圆括号 `(...)`、无尖括号 | `[起ms,时长ms](起ms,时长ms,0)字...` | 括号内为绝对毫秒起点 / 时长；文本按前后 chunk 归属规则（前导 / 尾随优先、长度兜底） | 不内嵌交替轨 | `LyricTextParser.parseQRC / parseBracketWordTrack` | **QRC 解密后是括号文本格式，不是 XML**；XML 仅 TTML |
| YRC | 行头 `[ms,ms]`，圆括号标签且带第三段 `(起,dur,0)` 三段 | `[起,时长](起,dur,0)字...` | 同 QRC，绝对毫秒 | 不内嵌 | `LyricTextParser.parseYRC` | 与 QRC 共用 `parseBracketWordTrack` |
| VTT（WebVTT） | `WEBVTT` 头或 `HH:MM:SS.mmm --> HH:MM:SS.mmm` 时间轴 | cue 块取首行时间轴，文本去标签 / 实体还原 | 行内均匀拆分 | 不内嵌 | `LyricTextParser.parseVTT / parseVttEntries / stripVttCueText` | 去 NOTE / STYLE / REGION 块 |
| TTML（XML） | `<tt>` 根 + TTML 命名空间 / `itunes:timing` / `ttm:agent` / `ttm:role` 任一 | `<p begin end itunes:songPart ttm:agent>` 行；`<span begin end role>` 逐字 | span 逐字；西文可连接词按拉丁 / 数字 / 连字符合并为词 | `role="translation"` / `role="romanization"` 进 `alternateTexts` 并回填 `translation/romanization`；不同 agent 重叠行折叠为 `backgroundVocals` | `TtmlLyricParser.swift` | 保留 `agentId / songPart / blockIndex / id`；`songPart=chorus` 标记 `isChorus` |
| AWLRC（酷狗/LX 容器） | 行头 `[hh:mm:ss.ms]` 且含字标签 `<偏移ms,时长ms[,0]>`，或行头为三段 `[hh:mm:ss.ms]`；`detectFormat` 单列 `.awlrc` 分支（先于增强 LRC 判定） | 行头分数为逐字毫秒（÷1000）；字标签相对行首偏移 | `<offsetMs,durationMs>字`，字起点 = 行首 + 偏移，结束 = 起点 + 时长；尾字结束由下行起点 / 行时长兜底 | 不内嵌交替轨；`ti/ar` 元数据写入 title/artist | `LyricTextParser.parseAwlrc`、`LyricParseCore.parseAwlrcTimestamp` | 空标签行跳过；纯文本无标签的 AWLRC 交替轨按 LRC 路径兜底 |

**解析语义对齐要点**（对照上游 `parserCore.ts` / `renderHints.ts`）：
- 渲染提示按行时长分级：`<0.10s` 为 micro（transition `.none`、reveal `.instant`）；`<0.18s` 为 short（`.fast` / `.fast`）；其余 normal（`.normal` / `.normal`）。入场 / 离场时长、hold、行渲染结束时刻由 `transitionTiming` 推导，与上游阈值一致。
- 交替轨配对窗口 ±1s，按时间差贪心配对，一行 / 一条交替轨只占用一次。
- 间奏占位：首行前 >3s、行间隙 >3s 补 `......` 六字等长占位。

---

## 3. 歌词服务实现要点

- **加载链**（`LyricService.loadLyrics`）：内存缓存 → 磁盘缓存（`ApplicationSupport/LyricCache/<uid>.json`）→ 内嵌 `song.data["lyric"]` → 同名侧车文件（`.lrc/.krc/.qrc/.yrc/.awlrc/.ttml/.vtt`）→ 音源 `lyrics(for:)` → 具备 `crossSourceLyrics` 能力的音源 `lyricsCrossSource(for:)`；命中后回写内存 + 磁盘缓存，记录 `providerSource / providerSongId`。
- **偏移**：`AppSettings.lyricOffsetSec`（`SettingKey<Double>`）。约定**正偏移 = 歌词提前**；`lyricTime(playbackTime) = max(playbackTime + offsetSec, 0)`。
- **手动指定**：`setManualLyrics(_:for:)` 写入缓存、落盘，并把当前显示歌词替换为该副本（`providerSource = "manual"`）。
- **分词回填**：加载完成后 `annotate` 逐行调用 `LyricSegmentation.applyAutoSegments`；用户保存的 `wordSegments`（`joined()` 与 `fullText` 等长）优先，自动结果写入 `autoWordSegments` 供动画排版。
- **跨源评分门槛**：`lyricsCrossSource(for:)` 取回歌词后，用 `LyricMatchScorer` 对目标歌曲（title / artist / album / durationMs）与候选歌词元数据评分；歌名规范化 + 时长分档（≤1s 系数 1.0、≤3s 0.95、≤5s 0.75、≤10s 0.35、其余 0.1，未知 0.9）+ 歌手比对；`accepted = score ≥ 75 && titleMatched && identityMatched`，未达标换下一个来源。候选侧不带专辑 / 时长时对应维度按上游“未知”路径处理；候选元数据整体缺失（title / artist 均空）时不做门槛拦截。
- **发布**：私有 `CurrentValueSubject<LyricData, Never>`，对外 `AnyPublisher<LyricData, Never>`；`lyric` 变更即推送。

---

## 4. 动画共享基建：弹簧 / 缓动换算公式

### 4.1 framer-motion spring → CASpringAnimation

framer-motion 的 spring 参数与 `CASpringAnimation` 物理参数同名同义，**直传**，不做二次换算：

| framer spring | CASpringAnimation | 说明 |
| --- | --- | --- |
| `stiffness` | `stiffness` | 刚度 |
| `damping` | `damping` | 阻尼 |
| `mass` | `mass` | 质量（默认 1） |
| `velocity` | `initialVelocity` | 初速度 |

稳定时间（settle time）按二阶弹簧估计，避免 CA 默认 0.25s 截断慢弹簧：

- 阻尼比 `ζ = damping / (2·√(stiffness·mass))`
- 自然频率 `ωn = √(stiffness / mass)`
- `t_settle ≈ 4 / (ζ·ωn)`，钳制到 `[0.2, 2.0]` 秒；ζ 趋近 0 时回退 0.6s

实现：`SpringConverter.springAnimation(keyPath:stiffness:damping:mass:velocity:)`、`settleTime(stiffness:mass:)`。

### 4.2 framer tween ease → CAMediaTimingFunction

| framer ease | iOS |
| --- | --- |
| `linear` | `CAMediaTimingFunction(name: .linear)` |
| `easeOut` | `.easeOut` |
| `easeIn` | `.easeIn` |
| `easeInOut` | `.easeInEaseOut` |
| `easeInOutCubic` | `controlPoints(0.32, 0.72, 0, 1)` |

### 4.3 逐帧姿态平滑（替代 Web 端 framer-motion useSpring / animate 姿态）

Web 端每帧由 framer-motion 弹簧驱动词位姿；iOS 侧在渲染器内做**指数平滑**，避免每帧创建 CA 动画：

- 变换（位置 / 旋转 / 缩放）：`k = 11`，`state = mix(state, target, 1 − exp(−k·dt))`
- 视觉（透明度 / 混色 / 发光）：`k = 14`，同上
- dt 来自 `CADisplayLink` 帧间隔，宿主已钳制上限 0.05s

fume 相机追踪为弹簧积分：位置 `catchUp = 1 − exp(−dt·11.2)`、缩放 `1 − exp(−dt·5.4)`；位置弹簧 `stiffness 208 / damping 24`，缩放弹簧 `stiffness 54 / damping 13.5`（对齐 `fumeCameraStep.ts:332-365`）。

---

## 5. 三套动画逐参数对照

### 5.1 浮名 fume

| 参数 / 行为 | 上游位置 | iOS 位置 | 取值 / 规则 |
| --- | --- | --- | --- |
| 隐藏标点 `hidePrintSymbols` | `types.ts:559`；`fume/tuning.ts:35` | `FumeTuning.swift`（字段 + `asJSON`） | 默认 `false` |
| 关闭几何背景 `disableGeometricBackground` | `types.ts:560`；`fume/tuning.ts:36`；`fume/backgroundConfig.ts` | `FumeTuning.swift`（字段 + 面板开关） | 默认 `true`；**fume 无专属背景层**：`entry.tsx` 的 `background: fumeBackgroundConfig` 仅继承共享 backdrop 并按该 tuning 关闭几何形状；`FumeBackground.ts` 属共享几何 / 流体背景管线，由 Stage 共享背景承接。本轮不改动 Stage 目录，共享背景几何形状沿用现有 `StageBackgroundView` 行为（依据见 §7.1 决议 9） |
| 背景对象透明度 `backgroundObjectOpacity` | `types.ts:561`；`fume/tuning.ts:20,37` | `FumeTuning.resolve` 钳制 `[0,1]` | 默认 `0.5` |
| 已唱保留 `textHoldRatio` | `types.ts:562`；`fume/tuning.ts:22,38` | `FumeTuning.resolve` 钳制 `[0,1]` | 默认 `1`；passed 透明度 `0.25 + 0.75·ratio` |
| 追踪模式 `cameraTrackingMode` | `types.ts:563`；`fume/tuning.ts:24-28,40` | `FumeTuning.resolve` 校验 `stepped/smooth` | 默认 `smooth` |
| 相机速度 `cameraSpeed` | `fume/tuning.ts:18,39` | `FumeTuning.resolve` 钳制 `[0.55,1.85]` | 默认 `1` |
| 发光强度 `glowIntensity` | `fume/tuning.ts:19,41` | `FumeTuning.resolve` 钳制 `[0,1.8]` | 默认 `1` |
| 主词缩放 `heroScale` | `fume/tuning.ts:21,42` | `FumeTuning.resolve` 钳制 `[0.82,1.32]` | 默认 `1` |
| 相机缩放边界 | `fumeCamera.ts:11-12` | `FumeCameraConst.scaleMin/Max` | `0.22 … 2.24` |
| 初始 / 聚焦缩放 | `fumeCameraStep.ts:57-59,107` | `FumeCameraState` / `step` | 初始 `1.18`；目标缩放按最短边 ×0.115（64…124）/ 块行高 |
| idle 浮动（按强度） | `fumeCameraStep.ts:213-222` | `FumeCamera.step` 浮动分支 | chaotic 24/5.8/0.014；calm 14/8.5/0.008；normal 18/7/0.011 |
| 文章版面宽度 / 栏数 | `fumeArticleLayout.ts:499-517` | `FumeArticleLayoutBuilder.build` | `paperWidth = clamp(max(vw·1.95, vw+520), 920, 2400)`；栏数按宽度 4/3/2/1；栏间距按栏数 0.65%/0.85%/1.15%，钳 6–14 |
| `densityScale` 优化 | `fumeArticleLayout.ts:518-574` | `FumeArticleLayoutBuilder.build` 二分段 | 非固定常量：每个栏数在 `[0.82, 1.42]` 二分 8 轮，目标文章高度 = `max(vh,240)·2.45`；覆盖率惩罚 `|height−target|`，溢出惩罚 `(height−target)·0.14`，取全局最优栏数与密度 |
| 字号 hero / body | `fumeTextMeasure.ts` `chooseSingleLineFontPx` | `chooseFontPx` 字号二分 | 区间 hero 18…58、body 10…30；乘 `lyricsFontScale·densityScale·heroScale`；8 轮二分取“单行放得下”的最大字号，否则落区间下限；折行由 CoreText 实测 |
| hero 选择 | `fumeArticleLayout.ts` 变体选择段 | `chooseVariant` | 副歌且 ≤22 字形；短行（4…28）居中 + 每 6 行或随机 >0.965 |
| 切歌转场 | `songHandover.ts`；`VisualizerFume.tsx` | `FumeRenderer.draw` 交叉淡化 | 透明度 `1 − songHandoff.progress`；`followsSongHandoff` 由 Core `VisualizerMode` 标记 |

### 5.2 流光 classic

| 参数 / 行为 | 上游位置 | iOS 位置 | 取值 / 规则 |
| --- | --- | --- | --- |
| 逐词旋转 `enableWordRotation` | `types.ts:501`；`classic/tuning.ts:22` | `ClassicTuning.swift` | 默认 `true` |
| 呼吸浮动 `breathingFloatMultiplier` | `types.ts:502`；`classic/tuning.ts:13,24` | `ClassicTuning.resolve` 钳制 `[0,2]` | 默认 `1`；`≤0` 关闭浮动 |
| 旧版排版 `useLegacyLayout` | `types.ts:503`；`classic/tuning.ts:23` | `ClassicTuning.swift` | 默认 `false` |
| 词间距 `wordSpacing` | `types.ts:504`；`classic/tuning.ts:13,25,40` | `ClassicTuning.resolve` 钳制 `[0,2]`；间距 `0.05·fontSize·spacing` | 默认 `0.7` |
| 防止重叠 `avoidOverlap` | `types.ts:505`；`classic/tuning.ts:26`；`glowWordOverlap.ts` | `ClassicTuning.swift`；`ClassicRenderer` 间距 / 行高段；`WordOverlap.swift` | 默认 `false`；开启且非 legacy 时：词宽 CoreText 实测，reach 按 active ×1.4 / passed 8 点采样取最宽，词对间距 `pairGap` 兜底 `max(计算间距, pairGap + gap)`，行间距按上下伸出量 `rowGap = ceil(reachTop+reachBottom)` 撑开 |
| 词间距基线 | `classic/Visualizer.tsx:250-285` | `ClassicRenderer` margins 段 | `gap = 0.05·fontSize`；`spacingMultiplier = wordSpacing`；`minMargin` chaotic `0.08·fs` / normal `0.12·fs`，乘 `spacingMultiplier`；放大溢出 `w·(s·1.4−1)/2` + 偏移差并入计算间距 |
| RTL 词序 | `textDirection.ts`；`classic/Visualizer.tsx` 间距方向段 | `ClassicRenderer` 布局段；`TextDirection.swift` | 整行方向按首个有方向字母判定；RTL 下词从右往左排，`xOffsetDiff = second.x − first.x`，光标反向推进 |
| 随机散布 / 旋转基线 | `classic/Visualizer.tsx:191-192` | `ClassicRenderer` 配置段 | chaotic spread 60 / rotate 30；calm 0 / 0；normal 20 / 5 |
| 词位姿 RNG | `classic/Visualizer.tsx:203-215` | `ClassicRenderer` `random(seed:offset:)` | `sin(seed+offset)·10000` 去小数；确定性 |
| 主动词缩放 | `classic/Visualizer.tsx:253` | `ClassicRenderer` active 分支 | `config.scale · 1.4` |
| passed 旋转 | `classic/Visualizer.tsx:213` | `ClassicRenderer` 配置 `passedRotate` | `(rand−0.5)·45` |
| 间奏占位行 | `classic/Visualizer.tsx:230-240` | `ClassicRenderer` `isInterlude` 分支 | y ±15、scale 1.5、旋转 0 |
| 整行呼吸 | `classic/Visualizer.tsx:321-333` | `ClassicRenderer` breath 段 | calm 10/8.5；normal 14/7；chaotic 18/5.8；缩放 `1 ± 0.01·mult` |
| 主字号 | `classic/Visualizer.tsx:181-187` | `ClassicRenderer` 字号段 | `clamp(2.25rem, 6vw, 4.5rem)`，1rem=16pt，乘 `lyricsFontScale` |
| 合唱涟漪 | `GlowWord.tsx` chorus ripple | `WordPainter.drawChorusRipple` + `ClassicRenderer` active 副歌分支 | 半径 `max(词宽,字号)·(0.55+0.45·progress)`，透明度 `0.45·(1−progress)·bodyAlpha` |
| 三态发光 / 混色包络 | `wordGlow.ts`、`glowWordVariants.ts` | `WordGlow.normalGlowEnvelope / bodyMix`、`GlowWordTiming` | instant / fast / normal 三档，与上游包络曲线一致 |

### 5.3 心象 cadenza

| 参数 / 行为 | 上游位置 | iOS 位置 | 取值 / 规则 |
| --- | --- | --- | --- |
| 字号 `fontScale` | `types.ts:520` | `CadenzaTuning.resolve` 钳制 `[0.5,2]` | 默认 `1.12` |
| 宽度占比 `widthRatio` | `types.ts:521` | `CadenzaTuning.resolve` 钳制 `[0.3,1]` | 默认 `0.72` |
| 动效幅度 `motionAmount` | `types.ts:522` | `CadenzaTuning.resolve` 钳制 `[0,2]` | 默认 `1`，作用于 passed 漂移量 |
| 发光强度 `glowIntensity` | `types.ts:523` | `CadenzaTuning.resolve` 钳制 `[0,1.6]` | 默认 `1` |
| 光束 `beamIntensity` | `cadenza/tuning.ts:25-26` | `CadenzaTuning.resolve` 强制 `0` | 上游 read/merge 一律归零（光束已从样式移除），面板滑杆不生效 |
| 强调词评分 | `cadenzaPlacements.ts:35-39` | `CadenzaPlacements.score(for:)` | CJK 语义权重 0.18；西文 `min(字形·0.08, 0.36)`；居中偏置 `·0.18` |
| hero 权重 | `cadenzaPlacements.ts:46-47` | `CadenzaPlacements` emphasisMap | `1.46 · (1 + clamp(score−0.48, 0, 0.52))` |
| 词宽 / 缩放下限 | `cadenzaPlacements.ts:163-164` | `CadenzaPlacements.build` | 宽 `max(测量, fontPx·0.18)`；强调词 `baseScale·emphasis` |
| hero 落点度量 | `cadenzaPlacements.ts:201-203` | `heroMetrics` | centerX 半宽、centerY `−height·0.46`、宽 `width·scale` |
| 词种子步长 | `cadenzaPlacements.ts:209` | `CadenzaPlacements` `wordSeed` | `seed + index·17`（上游另含 lineIndex·31 / fragmentIndex·13，iOS 单行落点取 `·17`） |
| passed 旋转 | `cadenzaPlacements.ts:215` | `CadenzaPlacements` | chaotic ±20，其余 ±12 |
| hero 最小间距 | `cadenzaPlacements.ts:235` | `CadenzaPlacements` 推开段 | `heroWidth·0.34 + width·0.52 + baseMargin·2` |
| passed 漂移 | `cadenzaPlacements.ts:331-332` | `CadenzaPlacements` drift 段 | 径向 outward；x 随机 ±2.4，y 随机 ±2、幅度 ×0.72；漂移量按强度 / 强调词 / 间奏分档 |
| 行包络 | `cadenzaEnvelopes.ts` | `CadenzaEnvelopes.lineEnvelope` | fast / normal 入场淡入 + 离场淡出，缩放 / 模糊随包络 |
| 状态 / 进度 / 发光 / 混色 | `cadenzaEnvelopes.ts` | `CadenzaEnvelopes.status / progress / glowEnvelope / bodyMix` | 三态与上游一致 |

### 5.4 共用行为（三套一致）

- **三态判定**：waiting / active / passed；active 窗口按 reveal 模式留 lookahead（normal 0.18、fast 0.045、instant 0），active 结束时刻由 `GlowWordTiming.activeEndTime` / cadenza 包络推导。
- **确定性**：同一行布局几何由行起点 / 种子哈希决定，时间只改状态，不重排几何（对齐上游“time should change the animation state, not the base geometry”）。
- **切歌转场**：`input.songHandoff?.progress` 驱动交叉淡化；`followsSongHandoff` 标记由 Core `VisualizerMode` 提供（fume / classic / cadenza / partita = true）。
- **点击 seek**：上游 fume / classic / cadenza 的 `entry.tsx` 均未置 `seeksOnLineClick`（仅 pendolo / monet 开启）；iOS 侧 Host 未为这三套接点击 seek。
- **字体回退栈**：三套渲染器均经 `WordPainter.font(theme:size:weight:)` 取字体 → `FontStackResolver`：主题 `fontFamily / fontFamilyStack` 在前，内置 sans / serif / mono 栈依次尝试，不可用族跳过，最终系统族兜底；权重归一化 100–900 按 10 取整。
- **书写方向**：`TextDirectionResolver.resolve` 按整行首个有方向字母判定 RTL；RTL 行在 classic 按反向词序排版。行内嵌拉丁串 / 数字的完整 bidi 重排未做（见 §7.2）。

---

## 6. 验证方式

### 6.1 单元测试（`FoliaTests/`）

- `LyricParserTests`
  - `testPlainLRCParse`：两行 LRC，起点 1.0 / 3.5s，ti/ar 元数据，非逐字。
  - `testEnhancedLRCParse`：`<00:00.50>爱<00:01.00>你`，两字逐字起点 0.5 / 1.0s。
  - `testKRCParse`：`[1000,2000]<0,500,0>我<500,500,0>爱<1000,1000,0>你`，三字毫秒逐字，结束 1.5 / 1.5 / 2.0s。
  - `testQRCParse`：`[1000,2000](1000,500,0)我(1500,500,0)你`，两字绝对毫秒。
  - `testTTMLParse`：`<span role="translation">me` 回填翻译，`songPart=chorus` 标记 `isChorus`。
  - `testAutoSegmentation`：分词非空且 `joined() == fullText`。
  - `testLineIndex`：`lineIndex(at:)` 二分定位 −1 / 0 / 1。
  - `testAwlrcParse`：`[00:01.500]<0,500>我<500,500>爱`，行首 1.5s，逐字 1.5→2.0 / 2.0→2.5s，`isWordByWord`。
- `LyricMatchScoreTests`
  - `testExactMatchAccepted`：歌名 / 歌手 / 专辑一致，时长差 1s，`accepted`、score ≥75。
  - `testDurationWithinThreeSecondsStillMatched`：时长差 2s，`durationMatched = true`。
  - `testDifferentTitleRejected` / `testDifferentArtistRejected`：歌名或歌手不符，`accepted = false`。
  - `testTitlePunctuationNormalized`：括号后缀剥离后标题相似度 ≥0.65。
- `LyricServiceTests`（`@MainActor`）
  - `testOffsetClock`：偏移 +2 → 12、−1 → 9、归零。
  - `testManualLyricsAssignment`：手动歌词 `providerSource="manual"`、`providerSongId` 一致。
  - `testLoadedLinesAnnotatedWithSegments`：手动歌词回填 `autoWordSegments` 非空。

### 6.2 静态核对（本机未编译）

- 契约签名逐项对照 `Folia/Core/`：`LyricProviding`、`VisualizerRendering`、`VisualizerInput`、`TuningBinding`、`VisualizerTuningStore`、`VisualizerRegistry`、`Song / LyricData / LyricLine / LyricWord / Theme / JSONValue`，未改 Core。
- 导入自查：仅 Foundation / SwiftUI / UIKit / CoreGraphics / QuartzCore / Combine / NaturalLanguage / CoreFoundation，无第三方库；本轮新增 `TextDirection / FontStack / WordOverlap / LyricMatchScorer` 均只依赖 Foundation / UIKit / CoreGraphics。
- API 门禁：`CAFrameRateRange`（iOS 15+）在 `@available(iOS 15.0, *)` 分支内；部署目标 iOS 16.0。
- 括号 / 大括号配平、强制解包、隐式 `as!` 扫描：未发现 `as!` / `try!`。

### 6.3 未覆盖的验证

- 本机为 Windows，无 Swift 编译器 / Xcode，**未做编译与单元测试实跑**；可能存在未在静态核对中发现的类型 / 签名问题，需在 macOS 工程内 `xcodebuild test` 复核（见 §7）。

---

## 7. 决议记录与已知限制

### 7.1 决议记录

1. **排版测量替代 `@chenglou/pretext`**：上游 Web 端换行 / 测量依赖第三方 `@chenglou/pretext`；iOS 不引第三方库，改用 `UIFont` / `NSAttributedString.size()` 做宽度测量与按词折行，栏数 / 字号 / 间距等几何规则与上游保持一致。
2. **QRC 格式纠正**：任务书所称“QRC XML”按上游 `parserCore.ts` 与实际解密文本核对为**括号文本** `(start,dur,0)`；XML 仅 TTML。矩阵按实际格式记录。
3. **偏移符号约定**：正偏移 = 歌词提前；`lyricTime = playbackTime + offsetSec`，下限 0。与上游歌词偏移设置语义对齐。
4. **cadenza 光束强制 0**：上游 `cadenza/tuning.ts` read/merge 把 `beamIntensity` 一律归零（光束已从样式移除）；iOS `resolve` 同步强制 0，面板滑杆保留但不生效。
5. **弹簧 / 动画体系替代**：framer-motion 的逐帧姿态弹簧由 iOS 指数平滑（`1−exp(−k·dt)`）承担；`CASpringAnimation` 仅用于 CALayer 属性动画。弹簧物理参数（stiffness/damping/mass/velocity）直传，稳定时间按 §4.1 公式估计。
6. **分词后端**：主路径 `NLTokenizer(.word)`（中文按词、西文按词元、日文按词）；`CFStringTokenizer` 兜底；纯 CJK 再按字形簇兜底。用户 `wordSegments` 优先。
7. **字体权重换算**：主题 `fontWeight`（700）→ `UIFont.Weight(rawValue: 700/1000 = 0.7)`（对齐 bold 0.7 / heavy 0.9 档位）。
8. **fume 密度系数（已按上游真实现）**：上游 `densityScale` 不是常量，也不是固定公式，而是每个栏数在 `[0.82, 1.42]` 二分 8 轮、使文章高度对齐 `max(vh,240)·2.45` 的优化结果（`fumeArticleLayout.ts:518-574`）；iOS `FumeArticleLayoutBuilder` 完整移植该二分搜索，字号再按 `chooseSingleLineFontPx` 二分取单行最大字号。
9. **fume 背景归属（无专属背景层）**：`fume/entry.tsx:39` 的 `background: fumeBackgroundConfig` 在 `backgroundConfig.ts` 中只继承 `props.background`，并按 tuning 关闭几何形状；`FumeBackground.ts` 是共享几何 / 流体背景的 fume 样式实现，由 Stage 共享背景管线调用。本轮不改 Stage 目录，共享背景几何形状沿用现有 `StageBackgroundView` 行为；`disableGeometricBackground` 字段与面板开关保留在 `FumeTuning`，不另设 fume 专属粒子层。
10. **渲染技术选型**：三套均用 `UIView` + `CGContext` 自绘，`CADisplayLink` 驱动；未用 Metal（词数有限的歌词场景优先兼容性与实现成本）。120Hz 掉帧率 <1% 为目标，需在真机 profiling 确认。
11. **切歌进度来源**：Core `VisualizerInput` 无 `handoffProgress` 字段，进度走 `input.songHandoff?.progress`；`followsSongHandoff` 由 `VisualizerMode` 标记。
12. **跨源评分范围**：本期移植 title 45 / artist 25 / album 30 评分、时长分档、规范化与相似度；未接入上游 `matchAliases.ts` 歌手别名表与标题括号译名别名（本地无别名数据），`isSameTitleVersion` 的版本标记括号区分也未做（标题规范化统一剥离括号内容）。
13. **RTL 范围**：移植整行首强方向判定与 classic 反向词序；行内嵌拉丁 / 数字的完整 Unicode bidi 双向重排、镜像标点未做（iOS 系统文本布局未在自绘管线内）。

### 7.2 已知限制

- **未编译实跑**：Windows 环境无 Swift 工具链，类型检查 / 警告 / 测试结果未经编译器确认；首次在 macOS 打开工程后需跑一次 `xcodebuild test`，重点关注分词器 API、`CGGradient` 颜色数组、SwiftUI `Binding` 闭包签名、`NSRegularExpression` 脚本属性字符类。
- **alternate 轨匹配**：±1s 贪心配对为子集；KRC `[language:]` base64 JSON 仅解析 type 0/1 与 `lyricContent` 行数组；其他编码 / 嵌套结构未覆盖。
- **RTL 内嵌双向重排**：整行首强方向判定与 classic 反向词序已移植；RTL 行内嵌拉丁串 / 数字的完整 bidi 重排、镜像标点未做。
- **跨源评分未覆盖部分**：歌手别名表（`matchAliases.ts`）、标题括号译名别名、版本标记括号区分（`isSameTitleVersion`）未接入；候选侧不回传专辑 / 时长时，对应维度按上游“未知”路径打分。
- **模组样式**：`mod:<modId>:<styleId>` 非本三动画范围，本期未覆盖。
- **fume 相机未移植分支（详见 §8.8 B1–B6）**：概览机位、retarget 桥接飞行状态机与二次贝塞尔航路、逐字进度焦点点（含跨行混合）、背景视差层、逐字形 reveal 计数；iOS 相机保留弹簧物理与固定参数，桥接按直飞简化。本机无编译器，未半实现状态机，留待 macOS CI 后按上游基准补齐。
- **classic/cadenza 未移植分支（详见 §8.8 B7–B15）**：classic 超区 fit 收缩、CJK 语义排版单元、容器 perspective、本地化空态文案；cadenza active 主角 1.3 倍率与主动脉冲、逐词 localFloat 漂移、逐字形 glow 拆分、音频能量耦合、focusY 基准。均为对照上游 Visualizer.tsx / VisualizerCadenza.tsx 确认的缩减，未改动既有动效参数。
- **渲染质量覆盖 `render`（归属全局管线/Stage）**：上游三套 tuning 经 `normalizeLyricRenderOverride` 携带 `{scale, antialias}` 覆盖（`utils/lyricRenderQuality.ts`），由全局渲染挡位叠合后驱动画布像素比；iOS Core/Stage 尚未实现全局渲染挡位与覆盖读取（仅 Mods schema 提及），本分区三套 Tuning 不携带该字段，不在本分区修复范围。

---

## 8. CI 修复记录

> 编译环境：CI（macOS `xcodebuild`）；本轮仅修本分区（`Folia/Lyrics/`、`Folia/Visualizers/{Fume,Classic,Cadenza,Shared}/`）列出的类型 / API 误用错误，未改动效参数与行为。日志：`out/ci-fail-5.log`。

| # | 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- | --- |
| 1 | `Lyrics/TtmlLyricParser.swift` | 182 | 重叠行判定把 agentId 字符串与 `main.endTime` 比较，`cannot convert Double to String` | 改为 `line.endTime < main.endTime`（背景行结束于主线结束之前，起点晚于主线起点），agentId 仅用于 `a != b` 区分 |
| 2 | `Shared/WordGlow.swift` | 26 | `cannot find 'Color' in scope`：文件未导入 SwiftUI，`Color.mixColors/colorWithAlpha` 无法解析 | 补 `import SwiftUI` |
| 3 | `Shared/WordPainter.swift` | 51/58 | `NSShadow` 无 `shadowBlur` 成员（iOS 为 `shadowBlurRadius`） | 改用 `shadowBlurRadius` |
| 4 | `Shared/WordPainter.swift` | 52/59/62 | `CGContext.setShadow` 误传 `NSShadow`；缺 `offset:`/`blur:` 标签，期望 `CGSize` | 改为 `setShadow(offset: .zero, blur: 半径, color: shadowColor?.cgColor)`；关闭阴影传 `blur: 0, color: nil` |
| 5 | `Shared/WordPainter.swift` | 73 | `setStrokeColor` 无精确匹配（传入 `UIColor`，期望 `CGColor`） | 取 `.cgColor` 后传入 |
| 6 | `Shared/WordPainter.swift` | 78 | `ctx.stroke()` 缺参数 #1（解析到 `stroke(_ rect:)`，无参路径应为 `strokePath()`） | 改为 `ctx.strokePath()` |

- 配平自查：上述三文件字符级剥离字符串 / 注释后，`()/[]{}` 计数均为 0 差。
- 本轮未触碰 `Folia/Core/`、Stage、Sources、UI、Theme 等其他分区；其他分区 CI 错误不在本轮范围。

### 8.1 CI round6（日志 `out/ci-fail-6.log`）

| # | 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- | --- |
| 1 | `Lyrics/TtmlLyricParser.swift` | 191/192 | `cannot assign to property: 'main' is a 'let' constant`：round5 修正比较后，对 `main.backgroundVocals` / `main.backgroundVocal` 的赋值作用于 let 绑定 | `guard let main = match` 改为 `guard var main = match`，赋值与回写 `mainLines[idx] = main` 逻辑保持不变；TTML 不同 agent 重叠行折叠为背景人声的语义未改 |
| 2 | `Shared/WordPainter.swift` | 52/59 | `value of type 'Any' has no member 'cgColor'`：`NSShadow.shadowColor` 类型为 `Any?`，非 `UIColor?` | 外发光 / 内发光两处改为 `(shadow.shadowColor as? UIColor)?.cgColor`（`innerShadow` 同理） |

- 配平自查：上述两文件字符级剥离字符串 / 注释后，`()/[]{}` 计数均为 0 差。
- 本轮仍未触碰 `Folia/Core/`、Stage、Sources、UI、Theme 等其他分区；未改动效参数与行为。

### 8.2 CI round10（run 50369138272，日志 `out/ci-fail-10.log`）

| # | 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- | --- |
| 1 | `Shared/SharedMath.swift` | 72 | `Unicode.Scalar.Properties` 无 `isCombiningMark` 成员 | 改用 `generalCategory` 三分类判定：`.nonspacingMark` / `.spacingMark` / `.enclosingMark`，覆盖全部组合记号，语义与原意图一致（注：fail-12 复核确认 stdlib 无 `.spacingCombiningMark`，正确名为 `.spacingMark`） |
| 2 | `Shared/SharedMath.swift` | 109 | `cannot find operator '>>>' in scope`：上游 `>>>` 由 `SourceCrypto.swift` 的私有运算符提供，跨文件不可见；未在本文件重复声明同名运算符（避免冲突） | 对照音源A实现确认其语义为 UInt32 逻辑右移；`UInt32` 上 `>>` 即无符号逻辑右移，与 `>>> 0` 等价，故改写为 `(t ^ (t >> 14)) >> 0`，注释说明等价依据 |
| 3 | `Shared/SharedMath.swift` | 151（4 处） | `use of 'mix' refers to instance method rather than global function 'mix' in module 'Folia'`：`Color` 扩展上下文内实例方法遮蔽全局 `mix` | 四处全局插值调用显式限定为 `Folia.mix(...)`；未改名全局函数，其他分区（Stage 等）调用点零波及 |

- 配平自查：`SharedMath.swift` 字符级剥离字符串 / 注释后，`()/[]{}` 计数均为 0 差；分区内 grep 确认无残留 `>>>` 运算调用与 `isCombiningMark` 引用。
- 本轮未触碰 `Folia/Core/`、Stage、Sources、UI、Theme 等其他分区；未改动效参数与行为；未执行 git；无落盘临时脚本。

### 8.3 模式清扫（CI round13，run 在跑；日志 `out/ci-fail-10/12.log` 复核）

> 范围：`Folia/Lyrics/`、`Folia/Visualizers/{Fume,Classic,Cadenza,Shared}/`、`FoliaTests/` 歌词/动画A 相关测试。按 A–K 错误模式清单逐条 grep 全部文件；动效参数与行为 100% 不变。

**本轮实际修复（4 项）**

| # | 文件 | 问题 | 修复 |
| --- | --- | --- | --- |
| 1 | `Lyrics/TtmlLyricParser.swift` | 104 行 `var line` 从未被变异，CI 警告「consider changing to 'let'」 | 改为 `let line`；栈回写与 TTML 重叠行折叠语义不变 |
| 2 | `Cadenza/CadenzaPlacements.swift` | 使用 `CGFloat/CGSize` 但仅导入 Foundation，缺 CoreGraphics | 补 `import CoreGraphics` |
| 3 | `Shared/SpringConverter.swift` | 使用 `CGFloat` 但仅导入 Foundation/QuartzCore，缺 CoreGraphics | 补 `import CoreGraphics` |
| 4 | `FoliaTests/LyricServiceTests.swift` | `lyricTime(10)` 缺参数标签；协议/服务签名为 `lyricTime(playbackTime:)`，测试 target 编译会报缺标签 | 两处改为 `lyricTime(playbackTime: 10)`，对齐 `LyricProviding` 契约；断言数值不变 |

**逐模式命中 / 清零结论**

| 模式 | 命中情况 | 处置 |
| --- | --- | --- |
| A. `>>>` 运算符 / `?? throw` / `open` 修饰 | `>>>` 仅存于 `SharedMath.swift:113` 注释文本；代码调用 0 处；`?? throw` 0 命中；`open` 仅 `RenderHost` 基类的 `open class/open var/open func`（基类设计，非冗余 `public open`） | 无需改动；未在本分区重复声明 `>>>` 运算符 |
| B. 裸正则 `/`、`split(separator:)` | `split(separator:)` 0 命中；正则全部走 `NSRegularExpression` 字符串 pattern，无 Swift 裸 `/` 正则 | 已查无 |
| C. `reduce(nil)`、闭包类型标注、超长 OR 链 | `reduce(nil)` 0 命中；未发现缺类型标注闭包 | 已查无 |
| D. 非可选 `!`、`String?` 缺 `??`、`flatMap` 层级 | 存在 `Range(...)!`、`matches.last!` 等正则子串取值强制解包（`LyricTextParser`/`LyricParseCore`/`LyricMatchScorer` 等），均为匹配必然存在的 guarded 取值，编译通过；`String?` 已补 `?? ""`；`flatMap` 0 命中 | 强制解包保留不改（避免行为变动）；未构成编译错误 |
| E. C 互操作指针（`z_stream`/`vDSP`/`CCCryptor`/`UnsafePointer`） | 0 命中 | 已查无 |
| F. 遗留 API 名 | `shadowBlur` 0（用 `shadowBlurRadius`）；`isCombiningMark` 属性 0；`spacingCombiningMark` 0（已用 `.spacingMark`）；`scaleY` 0；`hashValue`/`Hasher` 0；`.segmented` 0；`MPSeekCommandEventType`/`AVLinearPCMIsNonInterleaved` 0；`setStrokeColor` 均先取 `.cgColor`；`ctx.stroke()` 0（用 `strokePath()`）；`CGAffineTransform` 未在本分区使用 | 已查无；API 名与 round5/6/10 修复一致 |
| G. 新 API availability | `RenderHost` 内 `#available(iOS 15.0, *)` 为合法分版本判定；无 `activityBackgroundTint`、无 `isStale` 引用 | 已查无 |
| H. `MainActor.run` 内补 `try`、`nonisolated` 标注 | `MainActor.run` 0 命中；`nonisolated` 0 命中；本分区渲染器与 `LyricService` 的 `@MainActor` 标注一致 | 已查无 |
| I. 嵌套类型全限定 / import 缺失 / 全局函数遮蔽 / 元组 Equatable / `IndexSet` | 缺 import 2 处已补（见修复 2、3）；全局函数遮蔽仅 `SharedMath` 的 `Color` 扩展内 `mix`（round10 已 `Folia.mix` 限定）；分区内 grep 无其他 `func clamp/mix` 同名遮蔽；元组未做 `==` 比较；`IndexSet` 0 命中 | 已修复 / 已查无 |
| J. `guard !text.isEmpty`、JSON/嵌套括号 | 各格式解析器空值守卫已具备；嵌套括号经剥离字符串/注释后核对 | 已查无 |
| K. 括号配平 | 分区 32 个源码 + 3 个测试文件，剥离字符串/注释后 `()/{}/[]` 计数均为 0 差 | 已通过 |

- 自查脚本：`out\sweep-partition.ps1`（临时，gitignore 内）。
- 边界：未触碰 `Folia/Core/`、Stage、Sources、UI、Theme；未执行 git；本机无 Swift 工具链，以上结论为静态核对，最终以 CI/macOS `xcodebuild` 编译与测试为准。

### 8.4 CI round17（run 50389390129，日志 `out/ci-fail-17.log`）

**本轮修复（4 项，均在 `Visualizers/Shared/ParagraphStructure.swift`）**

| # | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| 1 | 78 | `missing argument label 'params:' in call`：`splitOversized(current, params)` 第二参数缺标签 | 改为 `splitOversized(current, params: params)`，对齐被调签名 `splitOversized(_ draft:params:)` |
| 2 | 83 | 同上（循环收尾再次调用） | 同上，改为 `splitOversized(current, params: params)` |
| 3 | 103 | 同上（递归分支调用） | 改为 `splitOversized(head, params: params)` |
| 4 | 125 | `cannot convert value of type 'Int' to expected argument type 'Double'`：`segmentCount`（Int）直接参与除法，`max(duration, 1)` 混类型 | 显式 `Double(segmentCount) / max(duration, 1.0)`；分档阈值 2.5 与分类语义不变 |

**同类清扫结论（Lyrics + Visualizers/{Fume,Classic,Cadenza,Shared} + 相关测试）**

- 标签一致性：枚举/静态命名空间下的共享 API（`WordPainter`/`WordGlow`/`WordColoring`/`GlowWordTiming`/`FontStackResolver` 等）全部调用点已逐一核对，首参数按 Swift 规则省略外部标签、其后参数标签齐备；除上述 `splitOversized` 三处外无缺标签调用。
- Int/Double 混算：全分区除法与 `max/min` 表达式已 grep 复核；`LyricMatchScorer`、`FumeArticleLayout`、`FumeCamera`、`CadenzaPlacements`、`WordGlow`、`WordOverlap` 等均为同型运算或已显式 `Double(...)` 包裹；唯一混类型点即 125 行，已修。
- 括号配平：`ParagraphStructure.swift` 剥离字符串/注释后 `()/{}/[]` 均 0 差；分区其余文件前轮已过配平核对。
- 边界：未触碰 `Folia/Core/`、Stage、Sources、UI、Theme；未执行 git；未改动效参数与行为；临时脚本仅在 `out\`。日志中 NeteaseCrypto、Partita 等其他分区错误不在本轮范围。

### 8.5 CI round22（全量清单 `out/ci-fail-22-full.txt`，共 203 错；本分区 57 错）

> 范围：`Folia/Lyrics/`、`Folia/Visualizers/{Fume,Classic,Cadenza,Shared}/`、`FoliaTests/Lyric*.swift`。逐条对照清单修复，并按 HANDOVER §7（A–Q）模式做同类全查；动效参数 / 行为零改动，Core 契约只读。

**逐文件修复数（合计 57）**

| # | 文件 | 错误数 | 命中模式 | 修复要点 |
| --- | --- | --- | --- | --- |
| 1 | `Lyrics/LyricMatchScorer.swift` | 7 | Set 无 `add`（A）；Int→Double（L）；`NSRange` 误用为 `String.Index`（I） | 101/103/106 `Set<String>.add` → `insert`；217 `min(identityScore, componentMissCap)` 常量显式 `Double(...)`；244/246 正则拆分扩展先 `Range(match.range, in: string)` 取 `String.Index` 上下界，消除初始化器失配与 `Range<String.Index>` 误赋 `String.Index` |
| 2 | `Lyrics/LyricParseCore.swift` | 3 | 构造器 / 函数参数标签缺失（I） | 76 `transitionTiming(rawDuration:mode:reveal:)` 补标签；191/198 `makeInterlude(start:end:)` 补标签，对照被调签名 |
| 3 | `Lyrics/LyricSegmentation.swift` | 2 | 不存在 API（F）；类型上下文基缺失（I） | 删除不存在的 `CFStringCreateSubstringWithRange`，按 `String.Index(utf16Offset:in:)` 由 `CFRange` 切片取 `String`；`whitespaces` 推断基随类型修正一并消除 |
| 4 | `Lyrics/LyricTextParser.swift` | 9 | 参数标签缺失；`Substring` 无 `upperBound`；`Double?` 未解包（D）；`PartialRangeFrom<Int>` 下标错（I） | 110 `estimateLrcLineEndTime(text:startTime:nextStartTime:)` 补标签；146 先取匹配 `Range` 再 `.upperBound...` 切片；318/319、459/460 两处 `DraftWord.endTime` / `DraftLine.endTime` 的 `Double?` 补 `?? line.endTime ?? line.startTime`；496 VTT 切片 `lines[timingIndex + 1...]` 改为 `Array(lines[(timingIndex + 1)...])` |
| 5 | `Visualizers/Cadenza/CadenzaPlacements.swift` | 15 | 参数标签缺失；Int/Double/CGFloat 混型（L）；歧义乘法（I） | 82/91 `WordPainter.measure(_:font:)` 补 `font:`；134 `resolveWordColor(_:wordColors:fallbackColor:)` 补标签；整文件统一为 CGFloat/Double 同型运算：`chooseFontPx` 内部 Double、返回 CGFloat，计数类 Int（graphemeCount/wordCount/graphemes/primary.count）参与运算处显式 `Double(...)`，漂移量 `driftAmount` 参与 CGFloat 运算处显式 `CGFloat(...)`；201 歧义乘法改 `* 2.0` |
| 6 | `Visualizers/Cadenza/CadenzaRenderer.swift` | 1 | 子类未声明 `required init?(coder:)`（I） | 补 `public required init?(coder: NSCoder) { super.init(coder: coder) }` |
| 7 | `Visualizers/Classic/ClassicRenderer.swift` | 7 | required coder init；参数标签缺失；Double→Int（L） | 30 补 required coder init；61 `resolveProfile(line:)`；103 `Double(baseRotate)`；112/311 `measure(_:font:)` 补 `font:`；198 `containerMotion(profile:)`；274 `resolveWordColor(_:wordColors:fallbackColor:)` 补标签 |
| 8 | `Visualizers/Fume/FumeArticleLayout.swift` | 7 | `Range` 误判 `String` 需 `Strideable`（I）；`measure` 缺 `font:`；歧义乘法；本地函数标签缺失 | 120 区间先算 `endCol` 再 `start..<endCol`（消除迭代器 / Sequence 三条连带报错）；156/250 `measure(_:font:)` 补 `font:`；203 歧义乘法改 `* 2.0`；86 `chooseVariant(_:index:total:)` 补 `index:total:` |
| 9 | `Visualizers/Fume/FumeCamera.swift` | 1 | 参数标签缺失 | 65 `entryFocusPoint(block:)` 补 `block:` |
| 10 | `Visualizers/Fume/FumeRenderer.swift` | 2 | required coder init；参数标签缺失 | 20 补 required coder init；84 `resolveWordColor(_:wordColors:fallbackColor:)` 补标签 |
| 11 | `Visualizers/Shared/FontStack.swift` | 2 | 不存在 API（F）；参数标签缺失 | 56 `UIFont.serifSystemFont(ofSize:weight:)` 改为 `UIFont.systemFont(ofSize:weight:design:.serif)`；68 `familyList(theme:)` 补 `theme:` |
| 12 | `Visualizers/Shared/GlowWordTiming.swift` | 1 | 参数标签缺失 | 56 `activeEndTime(word:profile:)` 补 `word:profile:` |

**同类全查结论**

- 标签一致性：枚举 / 静态命名空间共享 API（`WordPainter`、`WordGlow`、`WordColoring`、`GlowWordTiming`、`FontStackResolver`、`FumeCamera`、`FumeArticleLayoutBuilder`、`CadenzaEnvelopes`、`CadenzaPlacements`）全部调用点逐一核对；首参数按 Swift 规则省略外部标签，其后参数标签齐备。`LyricWord(text:startTime:endTime:syllables:)`、`LyricLine(words:startTime:endTime:fullText:translation:romanization:id:)` 构造器标签与 Core 实际签名一致，未改 Core。
- Int/Double/CGFloat 混型：全分区除法、`max/min`、`*`、区间运算 grep 复核；64 位平台 `CGFloat` 为 `Double` 别名，同型乘法可直接编译；计数 Int 参与 Double/CGFloat 运算处均已显式包裹。
- 不存在 API / 遗留名：`serifSystemFont`、`CFStringCreateSubstringWithRange`、`isCombiningMark` 属性、`spacingCombiningMark`、`shadowBlur` 属性、`>>>` 运算符、`Substring.upperBound` 在分区代码内 0 残留。
- 下标与切片：`PartialRangeFrom<Int>` 下标已改 `Array(...)`；`Range<String.Index>` 仅用于 `String` 切片，未再赋给 `String.Index`。
- 括号配平：分区 32 个源码 + 3 个测试文件，字符级剥离字符串 / 注释后 `()/{}/[]` 计数均为 0 差（自查脚本 `out\sweep-partition.ps1`，临时 gitignore 内）。
- 复核过的未报错文件：`LyricService.swift`、`FumeTuning.swift`、`ClassicTuning.swift`、`CadenzaTuning.swift`、`TtmlLyricParser.swift`、`SharedMath.swift`、`WordOverlap.swift`、`WordGlow.swift`、`WordColoring.swift`、`WordPainter.swift`、`RenderHost.swift`、`SpringConverter.swift`、`SubtitleFontSizes.swift`、`TextDirection.swift`、`LyricVisualizersBootstrap.swift` 及三套 `*SettingsPanel.swift`，内部签名与调用标签一致。

**边界与未决**

- 未触碰 `Folia/Core/`、Stage、Sources、UI、Theme、Mods、Playback、Diorama、Partita；清单中 `LocalMetadataReader`、`Diorama*` 等错误属其他分区，本轮未改。
- 未执行 git；临时脚本仅落 `out\`；本机 Windows 无 Swift 工具链，以上为静态核对，最终以 CI / macOS `xcodebuild` 编译与测试为准。

### 8.6 CI round23（全量清单 `out/ci-fail-23-full.txt`；本分区 6 错）

> 范围同 §8.5。动效参数 / 行为零改动，Core 契约只读。

**逐文件修复（合计 6）**

| # | 文件 | 错误数 | 命中模式 | 修复要点 |
| --- | --- | --- | --- | --- |
| 1 | `Visualizers/Classic/ClassicRenderer.swift` | 4 | Int/Double 混型（L）；CGFloat 误当 CGSize 读 `.width/.height`（I） | 106/107：`baseSpread` 标注为 `Double`，`(r1/r2 - 0.5) * baseSpread * 2` 为同型 Double 运算，不再把 Double 强转 Int；`baseRotate` 沿用 `Double(baseRotate)` 包裹。318：空态兜底原本把 `WordPainter.measure` 仅返回的 CGFloat 宽度当 CGSize 读 `.width/.height`；改为先构造 `NSAttributedString` 取 `.size()`（CGSize），再按 `size.width/size.height` 居中平移，字形位置与视觉行为不变 |
| 2 | `Visualizers/Shared/FontStack.swift` | 2 | 不存在 API：`UIFont.systemFont(ofSize:weight:design:)` 在 iOS 16 无 `design:` 参数（`.serif` 推断失败 + extra argument） | 保留 `weight:`：先 `UIFont.systemFont(ofSize:weight:)` 取基字体，经 `base.fontDescriptor.withDesign(.serif)` 重建 `UIFont(descriptor:size:)`；`withDesign` 失败回退基字体。serif 兜底语义与原意图一致 |

**同类全查结论**

- UIFont 设计族调用：全分区 grep `design:` / `withDesign` / `systemFont` / `serifSystemFont` / `monospaced`；除 `FontStack` serif 分支外，其余 `systemFont(ofSize:weight:)`、`monospacedSystemFont(ofSize:weight:)` 均为 iOS 16 合法签名，未改；`Partita` / `Pendolo` / `Diorama` / `UI` 内调用点一并核对，无 `design:` 误用。
- CGFloat 误当 CGSize：`WordPainter.measure` 返回 CGFloat（宽度）的全部调用点（Classic 113、Fume 156/250、Cadenza 83/92）逐一复核，均作为标量宽度使用，未再访问 `.width/.height`；仅空态兜底一处误用，已修。
- Int/Double/CGFloat 混型：`baseSpread` 标注 Double 后，106/107 乘法同型；`scale`/`rotate`/`passedRotate` 为 Double，入 `WordConfig` 的 CGFloat 处经 `CGFloat(...)` 包裹。
- 括号配平：改动两文件剥离字符串 / 注释后 `()/{}/[]` 计数均 0 差。

**边界与未决**

- 未触碰 `Folia/Core/`、Stage、Sources、UI、Theme、Mods、Playback、Diorama、Partita；清单中 `FFmpegBridge`、`ModRuntimeContext`、`AppleMusicKitAdapter`、`Local*`、`Diorama*` 等错误属其他分区，本轮未改。
- 未执行 git；临时脚本仅落 `out\`；本机 Windows 无 Swift 工具链，以上为静态核对，最终以 CI / macOS `xcodebuild` 编译与测试为准。

### 8.7 测试 target 静态全审（歌词 / 视觉分区测试）

> 范围：`FoliaTests` 中歌词 / 视觉相关测试，对照 `Folia/Lyrics` 与 `Folia/Visualizers/{Fume,Classic,Cadenza,Shared}` 源码真实签名逐条核对；只修确证签名 / 类型错，不做推测重构、不加假数据、不动效参数。

**本分区测试文件（3 个）及核对结论**

| 测试文件 | 调用 API | 源码签名（已核实） | 结论 |
| --- | --- | --- | --- |
| `LyricMatchScoreTests.swift` | `LyricMatchTarget(title:artist:album:durationMs:)`、`LyricMatchCandidate(title:artist:album:durationMs:)`、`LyricMatchScorer.score(target:candidate:)`；结果字段 `titleMatched/artistMatched/durationMatched/accepted/score/titleSimilarity` | 构造器 `album: String? = nil, durationMs: Int? = nil`；`score(target:candidate:) -> LyricMatchScoreResult`；字段与 `LyricMatchScoreResult` 定义一致 | 标签 / 类型一致，0 错 |
| `LyricParserTests.swift` | `LyricTextParser().parse(_:)`；`LyricWord(text:startTime:endTime:)`、`LyricLine(words:startTime:endTime:fullText:)`；`LyricSegmentation.segments(for:)`；`LyricData(lines:)`、`lineIndex(at:)`；字段 `title/artist/isWordByWord/words/text/startTime/endTime/translation/songPart/isChorus` | `parse(_ raw: String) -> LyricData?`；`LyricWord`/`LyricLine` 构造器标签与 Core Models 一致；`segments(for:)`、`lineIndex(at:)` 签名一致；所用字段均存在 | 标签 / 类型一致，0 错；`accuracy:` 均传非可选 Double，`Bool?` 比较已用 `??` 兜底 |
| `LyricServiceTests.swift` | `LyricService.shared`、`offsetSec`、`lyricTime(playbackTime:)`、`setManualLyrics(_:for:)`、`lyric.lines.first`；`Song(source:id:title:artists:)`；字段 `providerSource/providerSongId/autoWordSegments` | `LyricProviding` 协议：`offsetSec: Double { get set }`、`lyricTime(playbackTime: Double) -> Double`、`setManualLyrics(_:for:)`；`Song.init(source:id:title:artists:...)`；`LyricData`/`LyricLine` 字段存在 | 标签 / 类型一致，0 错；`@MainActor` 标注与服务隔离一致 |

**全量扫描结论**

- 对 `FoliaTests` 全部 36 个文件 grep 本分区源码符号（Fume / Classic / Cadenza / Shared / WordPainter / WordGlow / WordColoring / GlowWordTiming / FontStack / ParagraphStructure / LyricSegmentation / LyricTextParser / LyricMatchScorer / LyricService 等）：除上述 3 个 Lyric 测试外，无其他测试引用本分区 API。
- `StagePartitaLayoutTests` 调用的 `getGlowWordReach(pose: PartitaGlowPose)`、`PartitaTuning`、`PartitaWordConfig`、`PartitaOverlapRow`、`getPartitaOverlapSpacing` 均属 Partita 分区自有实现（`Visualizers/Partita/PartitaOverlap.swift`），与本分区 Shared 的 `glowWordReach(pose: GlowWordPose)` 是两套签名，未混入。
- `StageDioramaFormationTests`、`StageHandoffIncomingTests`、`CoreModelTests` 仅构造 Core 冻结模型（`LyricLine`/`LyricWord`/`LyricData`/`Song`），写入的 `blockIndex/songPart/isChorus/coverUrl` 等字段均在 Core Models 中存在，构造器标签核对一致；这些测试归 Core/Diorama/Stage 对应分区，本轮未改。`ThemePaletteTests`、`Playback*`、`Sources*`、`Mods*` 不引用本分区符号。
- 导入审计：3 个 Lyric 测试仅 `import XCTest` + `@testable import Folia`，未直接使用 UIKit/CoreGraphics/SwiftUI/simd 类型，无缺 import；未发现 `UIBezierPath`/`CGPath`/`NSRange` 误用。
- 本轮未改动任何源码或测试文件；修复数 **0**（零命中）。

**边界与未决**

- 未触碰 `Folia/Core/`、Stage、Sources、UI、Theme、Mods、Playback、Diorama、Partita；未执行 git；临时脚本仅落 `out\`。
- 本机 Windows 无 Swift 工具链，以上为静态核对；测试 target 能否编译通过、断言是否通过，最终以 CI / macOS `xcodebuild` 与 `xcodebuild test` 为准。

### 8.8 C 空壳 / 占位审计（歌词 + 视觉 A：Fume / Classic / Cadenza / Shared）

> 范围：`Folia/Lyrics/`、`Folia/Visualizers/{Fume,Classic,Cadenza,Shared}/`。排查占位渲染、TODO、被简化动效（红线：动效 100% 复刻禁简化）、假数据、吞错、半成品、只存不读；对照上游 `F:\Agent_Work\Code\folia-major-upstream`（v0.8.4）核实。只修确证问题，不做推测重构、不加假数据、不动既有动效参数；修不了的备案。Core 冻结；禁 git；脚本只写 `out\`。

**A. 本分区自有代码排查结论：0 桩、0 假数据、0 静默吞错**

- `TODO / FIXME / 占位 / 未实现 / 待补 / 简化` 注释在 Lyrics 与四套 Visualizers 源码内 0 命中；`return .empty / return [] / return nil / return false` 均为 guard 空输入、空文本或格式不匹配的合法分支，非空壳渲染。
- 空函数体仅 `Shared/RenderHost.swift:68` 的 `open func draw(input:dt:)` 基类钩子（子类覆写）；各 `init() {}` 为纯数据 / 视图占位，非半成品。
- `try?` 集中在正则构造、目录与文件读写；网络与解析 `catch` 全部经 `FoliaLog.info` 记录（`LyricService.swift:82/102/108`），无静默吞错。
- Tuning 字段消费核对：classic 五个开关 / 数值、cadenza 四个数值全部被对应 renderer 读取；fume 的 `hidePrintSymbols / disableGeometricBackground / backgroundObjectOpacity` 面板可写、Tuning 持久化，但当前渲染管线无消费方（背景归属 Stage，见 §7.1 #9；上游打印印章 / 背景对象层未移植）。
- 观察项（非渲染桩，未删）：`LyricService.currentSongUID` 私有字段两处写入、分区内从未读取；属跟踪 / 身份字段，留作 reload-guard 候选，不影响渲染。

**B. 对照上游确认的未移植 / 缩减分支（备案，附上游位置）**

> 以下逐项与上游源码行号核对；本机无 Swift 编译器，未半实现相机状态机、未改既有动效参数。分类：`已接受替代`＝前轮已在 §7.1 记录的技术选型替代；`未移植待复核`＝iOS 端确证缺少上游分支，需 macOS CI 后按上游基准补齐。

| # | 分区 | 上游位置 | 上游行为 | iOS 现状 | 分类 |
| --- | --- | --- | --- | --- | --- |
| B1 | fume | `fumeCamera.ts:263-306 resolveArticleOverviewCamera`；`fumeCameraStep.ts:104/111-131 shouldShowOverview / overviewRetarget` | 概览机位按块边界 + padding 求 fit 缩放；概览到达时刻由 `lastRenderableLine.startTime + max(renderEnd-start,0)*0.5` 推；机位非空且时间到达即切入概览 | 无概览机位状态；初始硬编码版面中心、scale 1.18（`FumeCamera.swift:52-58`） | 未移植待复核 |
| B2 | fume | `fumeCameraStep.ts:157-188` retarget 建立；`235-272` bridge 判定（direct/none/overview）；`280-327` 二次贝塞尔 loft 航路 + bridgeCatchUp；`151-180` retarget 时长 | 新目标建 retarget 状态（sourceLineIndex/startedAt/duration/from 点/fromScale/bridgeMode/waypoint）；远距离触发 `resolveOverviewFlightBridge` 二次贝塞尔航路；direct/none 模式 easeInOutCubic 混合；retargetBoost 动态抬升弹簧强度与速度钳 | 注释自述「桥接飞行按直飞简化」；无 retarget / 航路 / retargetBoost 动态弹簧；固定 spring 208/24、scale 54/13.5、速度钳 ±1320/±1.6（`FumeCamera.swift:95-113`） | 未移植待复核 |
| B3 | fume | `fumeCamera.ts:17-45 resolveSteppedBlockFocusPoint`；`47-120 resolveSmoothBlockFocusPoint`（含跨行 0.7 窗口 easeInOutCubic 混合） | 按已打印字形进度在渲染行内定位焦点（stepped 整数偏移 / smooth 分数偏移 + 字形 advance）；跨行前后 0.7 窗口内与相邻行焦点混合 | 仅取首渲染行 left 作入场偏置（`entryFocusPoint`），逐字轨迹焦点与跨行混合未移植 | 未移植待复核 |
| B4 | fume | `fumeCameraStep.ts:377-413 resolveFumeBackgroundView`（X 视差 0.9 / Y 0.74、下移 0.22 视口高、缩 0.94） | 背景层尾随相机视差、下移、缩放衰减 | iOS 无 fume 专属背景视差层；几何背景由 Stage 共享管线承担（§7.1 #9） | 已接受替代（Stage 归属） |
| B5 | fume | `fumeReveal.ts resolvePrintedGraphemeCount / resolvePrintedGraphemeProgress` | 逐字形打印计数 / 进度驱动焦点与发光 | iOS fume 状态为行级（`FumeRenderer.status`），未做逐字形 reveal 计数 | 未移植待复核 |
| B6 | fume | `fume/tuning.ts:67/82 normalizeLyricRenderOverride` | 样式 tuning 携带 `{scale, antialias}` 覆盖，随全局挡位叠合 | 三套 Tuning 不携带 `render` 字段；归属全局渲染管线 / Stage（见 §7.2 末条） | 归属 Stage/Core |
| B7 | classic | `classic/Visualizer.tsx:137-144 useOverlapFit` | 超区后整行按实测内容收缩到 fit（overlapFit 系数） | iOS 无 fit 收缩，仅 avoidOverlap 行间距 / 伸出量撑开（`ClassicRenderer.swift:127-170`） | 未移植待复核 |
| B8 | classic | `classic/Visualizer.tsx:132-133 buildPostLyricLayoutUnits / buildDisplayWordsFromLayoutUnits` | CJK 语义排版单元切分后再排词 | iOS 直接用 `LyricLine.words`；语义分词在 `LyricSegmentation` 承担（NLTokenizer → CFStringTokenizer → 纯 CJK 逐字兜底） | 已接受替代（分词承担） |
| B9 | classic | `classic/Visualizer.tsx:171-175` 容器 perspective | chaotic 500 + seed%500，其余 1000 | iOS 未应用透视变换（自绘 CGContext 2D 管线） | 未移植待复核 |
| B10 | classic | `classic/Visualizer.tsx:407-421` 空态文案 | 本地化 `t('ui.waitingForMusic')`，字号 clamp(1.5rem, 3.5vw, 2.25rem) | iOS 画静态 `♪`、24pt（`ClassicRenderer.swift:309-321`） | 未移植待复核（文案 / 字号对齐） |
| B11 | cadenza | `VisualizerCadenza.tsx:329-331` 主动脉冲；`341` active 缩放 | pulse = 1 + sin(time·10 + word.startTime·5)·0.04·motionAmount；active = placement.scale·1.3·pulse（非 instant） | iOS active 仅 `placement.scale`（`CadenzaRenderer.swift:140`），1.3 倍率与主动脉冲未移植 | 未移植待复核 |
| B12 | cadenza | `VisualizerCadenza.tsx:352-353` 逐词 localFloat | localFloatX/Y = sin/cos(time·1.2/1.5 + idx·0.6/0.4)·motionEnergy·4/2.5 | iOS 无本地浮动，仅 passed 漂移（`CadenzaRenderer.swift:148-149`） | 未移植待复核 |
| B13 | cadenza | `VisualizerCadenza.tsx:428/456-474` shouldSplitGlow + `getClassicCharGlow` | 非 CJK 多字形词按字形拆分发光（逐字形 keyframed glow） | iOS 整词发光（`CadenzaRenderer.swift:170-175`，整词 glowIntensity） | 未移植待复核 |
| B14 | cadenza | `VisualizerCadenza.tsx:295-297` 音频能量耦合；`352-353` | energy = audioPower/255；motionEnergy = energy·motionAmount；verticalLift = sin(time·2.3)·(3 + motionEnergy·8) | iOS motionAmount 常量，未接 audioPower，无 energy 驱动浮动 / 抬升 | 未移植待复核 |
| B15 | cadenza | `VisualizerCadenza.tsx:298` focusY 基准 | focusY = height·0.42 + verticalLift | iOS 行内垂直居中（cursor flow，`CadenzaRenderer.swift:108-111`） | 未移植待复核 |

**C. 本轮修复数与边界**

- 本轮源码 / 测试改动：**0**（静态核对，无编译器；B 表未移植分支按备案处理，未半实现状态机、未改既有动效参数与常量）。
- 未触碰 `Folia/Core/`、Stage、Sources、UI、Theme、Mods、Playback、Diorama、Partita；未执行 git；临时脚本仅落 `out\`。
- 本机 Windows 无 Swift 工具链，以上为静态核对；B 表各项能否按上游基准补齐、补齐后视觉是否对齐，最终以 macOS `xcodebuild` 编译与 `xcodebuild test` + 真机 profiling 为准。
