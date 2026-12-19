# Folia iOS 播放内核模块交付报告

- 范围：`Folia/Playback/`、`FoliaWidget/`、`FoliaTests/Playback*.swift`、本报告；未改动 `Folia/Core/` 与其它目录，未执行任何 git 操作。
- 部署目标：iOS 16.0 / Swift 5 语言模式；除系统框架外未引入第三方库。
- 编译环境说明：本机为 Windows，无法编译 Swift；下列「验证方式」中凡涉及真机/设备行为的条目均标注「待真机验证」并给出步骤。纯逻辑已由单测覆盖。

## 1. 文件清单

| 文件 | 职责 |
| --- | --- |
| `Folia/Playback/PlaybackEngine.swift` | 播放内核：双 AVAudioPlayerNode 架构、crossfade、倍速/音量/循环/shuffle、队列推进、睡眠定时、远程/本地装载、网络恢复、后台会话与远程命令挂接、Activity 触发；实现 `PlaybackHandoffProviding`（crossfade 期间发布交接状态） |
| `Folia/Playback/RecentPlayHistory.swift` | 最近播放历史：`@MainActor` 单例，去重置顶、上限 200，UserDefaults/JSON 持久化 |
| `Folia/Playback/PlaybackExternalRoute.swift` | 外部播放路线纯逻辑：音源驱动选取、状态归属校验、状态映射、曲末判定 |
| `Folia/Playback/PlaybackQueue.swift` | 队列纯逻辑：增删移动跳播；循环 off/all/one 与 shuffle 下的下一曲/上一曲选择 |
| `Folia/Playback/CrossfadeCurve.swift` | 等功率（equal-power）crossfade 增益曲线；过渡时长收敛区间 |
| `Folia/Playback/AudioStreamResolver.swift` | 播放源解析：本地文件直定位；远程流经 `SourceRegistry` 取流；过期重取；AVURLAsset 请求头选项装配 |
| `Folia/Playback/RemoteStreamDecoder.swift` | 远程流解码：AVAssetReader → Float32 非交错 PCM 缓冲，供给播放器节点 |
| `Folia/Playback/PlaybackRemoteControls.swift` | MPNowPlayingInfoCenter 锁屏信息 + MPRemoteCommandCenter 播放/暂停/上下曲/seek/进度条命令 |
| `Folia/Playback/PlaybackSession.swift` | AVAudioSession（.playback）、来电中断、耳机拔出、NWPathMonitor 网络监听 |
| `Folia/Playback/AnalysisBands.swift` | 频段 bin 映射纯逻辑、频段能量/频谱快照；节拍跟踪状态机（onset 检测 + downbeat） |
| `Folia/Playback/AudioAnalysisProvider.swift` | `AudioAnalysisProviding` 实现：vDSP FFT、功率、频段/频谱、beat/downbeat 事件发布 |
| `Folia/Playback/PlaybackActivityManager.swift` | Live Activity 生命周期：request / update / end，切歌重建 |
| `Folia/Playback/PlaybackBootstrap.swift` | `PlaybackBootstrap.bootstrap()`：预热最近播放历史与输出路由，装配 `AppEnvironment.playback` 与 `.analysis` |
| `Folia/Playback/PlaybackSettings.swift` | 模块私有设置键：完整 EQ/效果模型（键 `audio.equalizer`）、缓存上限 MB、自动跳过 |
| `Folia/Playback/TransitionSettings.swift` | 歌曲过渡模型：`TransitionMode`（automix/crossfade）、`TransitionPreference`；过渡开关/样式模块私有键，时长复用 `playback.crossfadeSec` |
| `Folia/Playback/AutomixAnalyzer.swift` | automix 分析与规划：onset/BPM/拍点相位/12 阶 chroma/首尾能量；`AutomixPlanner` 拍点对齐重叠、速率匹配限幅、退回条件 |
| `Folia/Playback/AudioEqualizer.swift` | 完整 EQ/效果链装配：十段 `AVAudioUnitEQ` + 引用效果链与样本级 DSP；按 Core `AudioEqualizerSettings` 即时重配 |
| `Folia/Playback/AudioEffectChain.swift` | 九效果中的 AU 节点部分：混响；滤波/压缩/染色均由 SignalDsp 样本级实现，参数行为对齐上游 graph |
| `Folia/Playback/SignalDsp.swift` | 样本级自定义 DSP：highpass/lowpass 双二阶、drive 饱和曲线、crush 阶梯量化、wow LFO 调制短延迟、noise 底噪混合、width 立体声宽度矩阵、punch 前馈压缩 |
| `Folia/Playback/SpotifyResourceLoaderDelegate.swift` | `folia-spotify://` 自定义 scheme 的 AVAssetResourceLoader 代理：Range 取流、过期重解析、转 `SpotifyAudioLoader` 解密 |
| `Folia/Playback/PlaybackFailurePolicy.swift` | 失败分类与动作纯逻辑：可重试延迟、账号不可播、需停下处理 |
| `Folia/Playback/SongCacheStore.swift` | 歌曲缓存：Caches/Songs 落盘、LRU 修剪、用量发布、`clear()` 清除接口 |
| `Folia/Playback/CacheEvictionPolicy.swift` | LRU 淘汰纯逻辑（最久未用优先，上限内保留） |
| `Folia/Playback/AudioOutputRouter.swift` | 当前音频输出端口暴露；`routeChangeNotification` 监听并刷新 |
| `FoliaWidget/FoliaWidgetBundle.swift` | ActivityConfiguration：锁屏卡片 + 灵动岛 expanded / compact / minimal 三块视图 |
| `Folia/UI/Settings/TransitionSettingsView.swift` | 歌曲过渡子页：总开关、automix/crossfade 单选卡片、crossfade 时长滑杆（1–25s）、生效状态标注 |
| `FoliaTests/PlaybackQueueTests.swift` | 队列变更、循环/shuffle 语义单测 |
| `FoliaTests/PlaybackCurveTests.swift` | crossfade 曲线、时长收敛、频段映射、节拍检测单测 |
| `FoliaTests/RecentHistoryTests.swift` | 历史去重置顶、200 上限、跨实例持久化、删除/清空单测 |
| `FoliaTests/PlaybackExternalRouteTests.swift` | 外部路线选取、归属校验、状态映射、曲末判定单测 |
| `FoliaTests/PlaybackAudioOptionsTests.swift` | EQ 增益归一化/夹紧、LRU 淘汰顺序、失败重试/跳过/停下策略单测 |

## 2. 需求条目 → 代码位置 → 验证方式

| # | 需求条目 | 代码位置 | 验证方式 |
| --- | --- | --- | --- |
| 1 | `PlaybackEngine` 实现 `PlaybackControlling` 协议 | `PlaybackEngine.swift`（`final class PlaybackEngine: PlaybackControlling`） | 编译期类型检查；待真机验证：调用 `AppEnvironment.shared.playback.play(songs:startAt:)` 后快照随播放更新 |
| 2 | 双 AVAudioPlayerNode 架构，crossfade 自动过渡（秒数可配） | `PlaybackEngine.swift`：`Deck`（node + AVAudioUnitTimePitch）、`crossfade(to:)`；曲线 `CrossfadeCurve.swift`；时长收敛对齐上游 | 单测 `testEqualPowerEndpoints` / `testEqualPowerMidpointUnity` / `testClampCrossfadeSeconds`；待真机验证：切换下一曲时听感无明显顿挫、新旧曲音量过渡平滑 |
| 3 | 倍速 0.25–2、音量 0–1、循环 off/all/one、shuffle | 引擎属性 `rate`/`volume`/`repeatMode`/`shuffleEnabled`；队列选择 `PlaybackQueue.swift` | 单测覆盖队列选择语义；待真机验证：倍率切换音高保持、循环到队尾行为、shuffle 不连续重复当前曲 |
| 4 | 队列增删移动跳播 | `appendToQueue` / `insertNext` / `removeFromQueue` / `moveInQueue` / `clearQueue` / `jump(to:)`；`PlaybackQueue.swift` | 单测 `testAppendAndCurrentIndex`、`testInsertNextInsertsAfterCurrent`、`testRemoveBeforeCurrentShiftsIndex`、`testMoveReorders`、`testClearEmptiesQueue`、`testJumpValidIndex` |
| 5 | 睡眠定时（`AppSettings.sleepTimerMinutes`） | `rescheduleSleepTimer()`；设置变更订阅；到期 `pause()` | 待真机验证：设定 1 分钟，到点自动暂停；设 0 取消；设置页修改时长即时重排 |
| 6 | 远程流 URL + headers（Referer/Cookie/UA）；本地文件直播；流过期重新取 | `AudioStreamResolver.swift`：`resolve` / `assetOptions` / `localFileURL`；过期重取分支 | 单测未覆盖网络路径；待真机验证：带 Referer/Cookie 的音源可起播；过期签名流重新取流；本地文件直接播放 |
| 7 | 弱网断网恢复：NWPathMonitor 监听，恢复 2 秒内自动续播；缓冲状态 `isBuffering` | `PlaybackSession.swift` 监听回调；引擎 `retryAfterNetworkRestore()`；快照 `isBuffering` | 待真机验证：飞行模式 → 恢复网络，约 2 秒内自动续播；断网期间快照 `isBuffering=true` |
| 8 | 后台播放：.playback；NowPlaying（封面/时长/进度/倍速）+ 远程命令；中断与拔线处理 | `PlaybackSession.swift`、`PlaybackRemoteControls.swift`；引擎挂接 | 待真机验证：锁屏/控制中心显示曲目与进度；播放/暂停/上下曲/进度条可用；来电后按 shouldResume 恢复；拔耳机暂停 |
| 9 | Live Activity / 灵动岛：锁屏卡片 + 三块视图；遵守 §6 红线 | `FoliaWidgetBundle.swift`；生命周期 `PlaybackActivityManager.swift` | 待真机验证：锁屏卡片与灵动岛显示标题/艺人/进度；前台起播触发 request；切歌重建；背景 tint 非 clear；胶囊仅 SF Symbol |
| 10 | `AudioAnalysisProviding`：vDSP FFT，五频段归一化、spectrum bins、audioPower、beat/downbeat | `AudioAnalysisProvider.swift`、`AnalysisBands.swift` | 单测 `testBinIndexMapping`、`testSnapshotSpectrumLengthAndBands`、`testBeatTrackerEmitsBeatAndDownbeat`、`testBeatTrackerSuppressesRapidSuccession`；待真机验证：播放音乐时频段/功率/节拍事件随声音起伏 |
| 11 | 60Hz 更新，主线程不阻塞 | `AudioAnalysisProvider.process`：后台队列计算，主线程发布；tap 回调仅拷贝单声道样本 | 待真机验证：播放页滑动/动画不掉帧；分析负载在后台队列 |
| 12 | `enum PlaybackBootstrap { @MainActor static func bootstrap() }` 装配 | `PlaybackBootstrap.swift` | 编译期检查；待真机验证：启动后 `AppEnvironment.shared.playback` / `.analysis` 非空 |
| 13 | `PlaybackHandoffProviding`：crossfade 混合期间发布 `incomingSong`、`progress`（0..1 与增益曲线同步）、`incomingCurrentTime`；结束/取消发 nil | `PlaybackEngine.swift`：`handoffPublisher` / `handoff` / `publishHandoff`；协议 `PlaybackHandoffProviding` | 编译期类型检查；待真机验证：crossfade 期间 Stage 侧订阅到 handoff 进度推进，混合结束或中断后 handoff 为 nil；`incomingLyrics`/`incomingTheme` 暂为 nil（Stage 自行加载） |
| 14 | 最近播放历史持久化：去重上限 200，跨启动保留；`RecentPlayHistory.shared` 供 UI 渲染 | `RecentPlayHistory.swift`；引擎成功出声时 `record(_:)`；`PlaybackBootstrap` 预热 | 单测 `testRecordDedupeMovesToFront`、`testRecordCapsAt200`、`testPersistsAcrossInstances`、`testRemoveAndClear`；待真机验证：杀进程重启后最近列表仍在 |
| 15 | 外部播放路线：音源提供 `externalPlayback` 时不走音频引擎解码，驱动 `ExternalPlaybackDriving`；500ms 轮询 `status()` 映射快照；音量/seek/暂停/继续转发；曲末推进下一首；无 crossfade；切普通音源 `stop()`；handoff 恒 nil | `PlaybackEngine.swift`：`externalPlayer`/`externalPollTask`/`isExternalRoute`/`startExternalRoute`/`stopExternalRoute`；纯逻辑 `PlaybackExternalRoute.swift` | 单测路线选取/归属/映射/曲末；待真机验证：Apple Music 兜底通道起播、锁屏与远程命令跟随、曲末自动切歌、切回普通音源外部播放器已停 |
| 16 | 完整 EQ/效果链：十段 `AVAudioUnitEQ`（31/62/125/250/500/1k/2k/4k/8k/16k、±12dB、低架/峰值/高架）+ 九效果（highpass/lowpass/drive/crush/wow/noise/width/space/punch）；消费 Core `AudioEqualizerSettings`（键 `audio.equalizer`），`changePublisher` 即时重配；external 路线不作用 EQ | `AudioEqualizer.swift`、`AudioEffectChain.swift`、`SignalDsp.swift`、`PlaybackSettings.swift`；引擎 `applyEqualizer()` 订阅 | 单测 `testNormalizeGainsClampAndNonFinite` / `testPresetAppliesGainsAndEffects` / `testCustomSlotWriteBack` / `testEffectClamp` / `testCrushStepsDecreaseWithAmount` / `testSaturationCurveBounds`；待真机验证：开关/预设/拖动推子即时听到音色变化；外部路线不经 EQ 节点 |
| 16b | Spotify 取流接线：`folia-spotify://audio/<id>?quality=<rawValue>` scheme 经 AVAssetResourceLoader 代理拦截，Range/偏移转 `SpotifyAudioLoader` 取流解密，条目过期/换曲/换档位由 `SpotifyAudioResolver` 重解析；其余 scheme 不走代理 | `SpotifyResourceLoaderDelegate.swift`；解析器 `AudioStreamResolver.makeAsset`；引擎 Deck 持有代理保活 | 待真机验证：Spotify 曲目经引擎出声、拖动进度条续播、条目过期后重解析不中断；当前桥未编译环境报 `notAvailable` |
| 17 | 失败自动跳过：取流/解码失败按策略重试（网络 1s→3s）、账号不可播可跳过下一首、需停下处理不静默卡死 | `PlaybackFailurePolicy.swift`；引擎 `handleLoadFailure` | 单测 `testNetworkRetriesThenStops` / `testUnplayableSkipsOnlyWhenEnabled` / `testRegionAndCopyrightCountAsUnplayable` / `testAuthStopsRegardlessOfSkipSetting` / `testInvalidResponseStopsWithoutRetry`；待真机验证：断网后自动重试恢复，受限曲在自动跳过开启时切下一首 |
| 18 | 歌曲缓存：非 DRM 流边播边落盘到 Caches/Songs；完整落盘后同曲再播走本地文件；容量上限可配（`audio.cacheLimitMB`，0=不限）+ LRU 修剪；`clear()` 清除接口；DRM/external 不缓存 | `SongCacheStore.swift`、`CacheEvictionPolicy.swift`；引擎缓存命中优先、远程成功后后台下载 | 单测 LRU 淘汰顺序/上限内保留/不限容量；待真机验证：第二遍播放命中本地缓存、超上限淘汰最旧、清除后用量归零 |
| 19 | 输出设备：暴露当前音频路由信息供 UI 显示；路由切换监听并入中断处理 | `AudioOutputRouter.swift`（`shared`，`currentOutput`）；引擎 bootstrap 预热；会话中断/拔线回调挂接 | 待真机验证：插拔耳机/扬声器切换后 `currentOutput` 刷新；中断与拔线暂停行为正常 |

## 3. 技术决议记录

### 3.1 双节点 + 倍速节点选型
- 架构：两个 `AVAudioPlayerNode` 分别接各自的 `AVAudioUnitTimePitch`，再汇入主混音；crossfade 通过节点 `volume` 等功率曲线交替升降。
- 倍速不用 `AVAudioPlayerNode.rate`：节点本身无可用的公开 rate 控制；`AVAudioUnitVarispeed` 变速同时改音高，而 `AVAudioUnitTimePitch` 可独立调速率与音高（`pitch=0` 保持原音高），符合音乐播放场景。
- 依据：
  - AVAudioPlayerNode 文档（volume/pan 来自 AVAudioMixing，无公开 rate）：https://developer.apple.com/documentation/avfaudio/avaudioplayernode
  - AVAudioUnitTimePitch（rate / pitch 独立可调）：https://developer.apple.com/documentation/avfaudio/avaudiounittimepitch
  - AVAudioUnitVarispeed（变速连带变音高）：https://developer.apple.com/documentation/avfaudio/avaudiounitvarispeed

### 3.2 等功率 crossfade 曲线
- 旧曲 `cos(p·π/2)` 淡出、新曲 `sin(p·π/2)` 淡入；中点两路 √2/2，平方和为 1，合成 RMS 不塌。对齐上游 `services/automix/crossfadePlanner.ts` 的 equal-power 策略。
- 时长区间：最小 1s、最大 25s（对齐上游 `CROSSFADE_MIN_SEC=1`、`CROSSFADE_MAX_SEC=AUTOMIX_MAX_OVERLAP_SEC=25`）；0 表示关闭。非有限值按关闭处理（本工程契约：0 = off），与上游默认 5s 的兜底不同。

### 3.3 远程流解码路径
- 本地文件：`AVAudioFile(forReading:)` 直接 `scheduleSegment`。
- 远程流：`AVAssetReader` + `AVAssetReaderTrackOutput`，输出设置固定 Float32 / 非交错 / 44.1kHz / 立体声，逐缓冲 `scheduleBuffer` 到播放器节点。
- 请求头：公开选项仅 `AVURLAssetHTTPUserAgentKey`、`AVURLAssetHTTPCookiesKey`、`AVURLAssetOverrideMIMETypeKey`、`AVURLAssetPreferPreciseDurationAndTimingKey`；`Referer` 等其余头放入未文档化键 `AVURLAssetHTTPHeaderFieldsKey`。
  - 依据：Apple 官方选项列表 https://developer.apple.com/documentation/avfoundation/avurlasset-initialization-options
  - 该键**非公开支持**：Apple 论坛明确「`AVURLAssetHTTPHeaderFieldsKey` is not a supported API, so you should not use it」，自定义头的官方替代是 `AVAssetResourceLoader`（自定义 scheme 委托加载）。https://forums.developer.apple.com/forums/thread/20421
  - 本工程为个人签名安装包，暂用该私有键兜底；App Store 上架前需迁移到 AVAssetResourceLoader（见已知限制）。

### 3.4 音频会话与远程命令
- 会话：`setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])`，长音频路由与系统音乐/播客一致。
- 中断：监听 `interruptionNotification`，`.began` 暂停；`.ended` 且 `shouldResume` 恢复。
- 路由：`routeChangeNotification`，`.oldDeviceUnavailable`（耳机拔出）暂停。
- 远程命令：播放/暂停/切换/上下曲/进度条；快进快退 ±15s。
- 依据：AVAudioSession 路由策略 https://developer.apple.com/documentation/avfaudio/avaudiosession/routesharingpolicy-swift.enum

### 3.5 Live Activity 合规（指南 §6）
- `ContentState` 全字段 Codable+Hashable（`Shared/FoliaActivityAttributes.swift`，只读未改）；后续新增字段一律可选带默认值。
- `request` 仅在前台由引擎触发；数据全走 ContentState，不依赖 App Group；背景 tint 用 `Color.black.opacity(0.12)`，未用 clear；胶囊内只用 SF Symbol，不放产品图。
- API：`Activity.request(attributes:content:pushType:)`，`ActivityContent(state:staleDate:relevanceScore:)`（`staleDate: nil, relevanceScore: 0.0`）；`activity.update(_:)`；`end(_:dismissalPolicy:)`。这些新签名在 iOS 26 SDK 均为 16.2+，`PlaybackActivityManager` 整体 `@available(iOS 16.2, *)` 并以 `#available` 门禁；16.1 设备不启用 Live Activity（功能降级）。引擎侧用 `AnyObject?` 类型擦除持有，避免存储属性标 `@available`。
- 依据：https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities

### 3.6 频段划分与节拍语义
- 频段按 Core 契约：bass 20–150Hz / lowMid 150–400 / mid 400–1200 / vocal 1000–3500 / treble 3500+；bin 频率 `f = i·fs/N`。
- 节拍：能量通量 onset 检测；基线取历史中位数（onset 为离群尖峰，不抬高稳态电平），阈值 = 基线 + 1.5×标准差；强度下限 0.35（对齐上游 `BEAT_FX_WEAK_BEAT_FLOOR`）；最小间隔 0.25s；预热 4 帧基线未稳定前不发拍；4/4 拍每 4 拍首拍为 downbeat。事件字段 `timeSec / strength / isDownbeat` 对齐上游 `beatFx/clock.ts`。
- 分析在后台队列计算，结果经主线程发布，避免阻塞 UI。

### 3.7 装配
- `PlaybackBootstrap.bootstrap()` 创建引擎与分析提供者，互相挂接后写入 `AppEnvironment`；未触碰 `Folia/Core/` 契约定义。

### 3.8 切歌交接（PlaybackHandoff）
- 引擎额外实现 `PlaybackHandoffProviding`：`handoffPublisher` 为 `CurrentValueSubject<PlaybackHandoff?, Never>`，无 crossfade 时恒 nil。
- 混合开始时以 progress=0 发布；crossfade 定时器 0.05s 节拍内随等功率曲线同步刷新 `progress` 与 `incomingCurrentTime`（目标节点 playerTime）；混合结束、加载失败或被新重载打断时发 nil。
- `incomingLyrics` / `incomingTheme` 暂置 nil：歌词与主题由 Stage/主题层按歌曲自行加载，本模块不越界装配；后续可在引擎挂接歌词/主题提供者后回填。
- 协议为可选实现：消费方以 `playback as? PlaybackHandoffProviding` 取用，无 crossfade 路径不产生交接事件。

### 3.9 最近播放历史持久化
- `RecentPlayHistory` 为 `@MainActor final class` 单例（`shared`），`@Published` 暴露 `songs`，首条为最近播放。
- 去重以 `Song.uid`（`source:id`）为准；重复记录置顶；上限 200，超出丢弃最旧；JSON 编码后存 UserDefaults（`playback.recentHistory`），启动时解码回填。
- 持久化用 UserDefaults 而非 Keychain：历史不含凭据/敏感信息，符合 Keychain 仅存凭据的红线。引擎在曲目成功加载出声时记录；重复播放同一首仅置顶不堆积。

### 3.10 外部播放路线（ExternalPlaybackDriving）
- 路线选择：`SourceRegistry.activeSource(song.source)?.externalPlayback` 非 nil 即走外部路线；宿主不做音频解码，由音源自带播放器（如 Apple Music WKWebView companion）出声，引擎跟随其时钟。
- 状态同步：每 500ms 轮询 `status()`，经 `PlaybackExternalRoute` 映射为 `positionSec/durationSec/isPlaying`；`songId` 兼容歌曲 id 与 `uid`，未给 id 不校验；归属不符沿用兜底值。
- 转发动作：暂停/继续/seek/音量直接转发给外部播放器；锁屏信息与远程命令照常由 `publishSnapshot` 推送。
- 曲末：`!isPlaying && position ≥ duration − 0.5s` 判定结束，推进队列下一首。
- 路线边界：外部路线不做 crossfade（外部播放不经增益节点，对齐上游）；handoff 恒 nil；切到普通音源时 `stop()` 外部播放器并取消轮询；同一音源连播复用驱动，不重复 stop。
- 协议为可选能力：未实现 `externalPlayback` 的音源走既有本地/远程解码路线，两条路线互不影响。

### 3.11 完整 EQ/效果链（十段 + 九效果）
- 链路：两个 Deck 的 `AVAudioUnitTimePitch` 汇入共享效果链 → 高通 → 低通 → 压缩 → 混响 → 十段 `AVAudioUnitEQ` → 主混音；节点常驻，关闭时整链 `bypass`，不切线。
- 十段：频率 31/62/125/250/500/1k/2k/4k/8k/16k Hz；首段低架、末段高架、其余峰值；Q（带宽）1.4；截止频率不超过奈奎斯特 ×0.475；增益夹紧 ±12dB，非有限值回 0；关闭时各段增益归零。
- 模型与持久化：直接消费 Core `AudioEqualizerSettings`（Codable，键 `audio.equalizer`），含六预设（flat/lofi/radio/hall/vocal/bass）、两自定义槽（custom1/custom2）、九效果控制表；`changePublisher` 监听该键即时重配，无预放大独立键。
- 九效果 DSP 映射（参数行为以上游 `audioEqualizerGraph.ts` / `audioEffects.ts` 为准）：

| 效果 | 实现载体 | 参数/曲线语义 |
| --- | --- | --- |
| highpass | `SignalDsp` 双二阶滤波 | RBJ Cookbook 二阶高通，截止 = 高通值；Q=0.7；中性 20Hz 旁路 |
| lowpass | `SignalDsp` 双二阶滤波 | RBJ Cookbook 二阶低通，截止 = 低通值（限奈奎斯特×0.475）；Q=0.7；中性 20000Hz 旁路 |
| drive | `SignalDsp` 样本级 tanh 曲线 | shape=1+amount×4，scale=tanh(shape)，1024 采样曲线响度补偿后饱和；amount≤0 不处理 |
| crush | `SignalDsp` 样本级阶梯量化 | bits=16−√amount×12，steps=max(2,2^(bits−1))，按阶梯四舍五入 |
| wow | `SignalDsp` LFO 调制短延迟 | 基延迟 0.012s；0.7Hz 深度 amount×0.0045、6.8Hz 颤音 amount×0.0006；amount=0 释放延迟线 |
| noise | `SignalDsp` 底噪混合 | 增益 amount^1.4×0.55；hiss 0.12 随机噪声 |
| width | `SignalDsp` mid/side 矩阵 | direct=(1+width)/2、cross=(1−width)/2 四支路增益 |
| space | `AVAudioUnitReverb` | wet=amount×0.75（wetDryMix 0–100），largeHall 预设；dry=1−amount×0.2 |
| punch | `SignalDsp` 前馈压缩 | 阈值 −6−punch×26 dB；比率 1+punch×7；attack 8ms / release 180ms；补偿增益 punch×3 dB（AVFoundation 无公开 DynamicsProcessor 包装，样本级替代） |

- 近似与限制：AVFoundation 未公开 waveshaper / 调制器 / 独立高/低通滤波包装节点，highpass/lowpass/drive/crush/wow/noise/width 均为 `SignalDsp` 样本级自定义实现；wow 延迟线当前为单缓冲跨声道复用，未做每声道独立延迟线。压缩器 knee（上游 30−punch×18）Swift 包装未公开属性，未映射；其余参数已对齐。
- 外部播放路线不经本引擎增益链，EQ/效果自然不作用于外部播放器（对齐上游：外部播放不走宿主音频图）。

### 3.11b Spotify 自定义 scheme 取流
- scheme：`folia-spotify://audio/<trackId>?quality=<rawValue>`；解析器识别该 scheme 后创建 `SpotifyResourceLoaderDelegate`，挂到 `AVURLAsset.resourceLoader`，并由 Deck 持有代理引用保活。
- 代理流程：解析 trackId/quality → `SpotifyAudioResolver.shared.resolve`（条目过期/换曲/换档位内部重解析，@MainActor 跳转）→ 回填 content information（mime、长度、字节范围可寻址）→ 按 `requestedOffset/requestedLength` 转 `SpotifyAudioLoader.loadRange(entry:start:end:)`，返回 AES-128-CTR 解密明文；加载失败 `finishLoading(with:)`。
- 其余 scheme（普通 HTTP 远程流、本地文件）不经本代理；Ogg 首块 167 字节跳过头由 `SpotifyAudioEntry.skipBytes` 携带，首块剥除在解码层，待真机核对。
- 依据：`AVAssetResourceLoaderDelegate` 文档（shouldWaitForLoadingOfRequestedResource / contentInformationRequest / dataRequest.respond）。

### 3.12 失败处理状态机
- 分类对齐上游 `CASES`：`network`/`unknown` 可重试；`vipRequired`/`regionBlocked`/`copyrightBlocked` 账号不可播；`authRequired`/`notConfigured`/`rateLimited`/`invalidResponse`/`notAvailable` 停下处理。
- 重试延迟：网络问题 1.0s → 3.0s；其余可重试 1.0s；次数耗尽后停下。
- 账号不可播：仅当「无法播放时自动跳过」开启才跳下一首，否则停下；登录/未配置类始终停下，不自动跳（下一首同样放不了）。
- 纯逻辑在 `PlaybackFailurePolicy`，引擎只负责调度重试 Task、跳过下一首或停下；失败不静默卡死。

### 3.13 歌曲缓存与 LRU 修剪
- 目录 `Caches/Songs`；清单 `manifest.json` 记录每条 `lastAccess` 与字节数；缓存键 `Song.uid`。
- 命中优先：重载前先查缓存文件，存在则本地回放；远程流成功起播后后台 `downloadTask` 落盘，失败不留半成品。
- 上限：`audio.cacheLimitMB`（默认 5120MB=5GB），0=不限；写入后按最久未用优先淘汰，直到总用量回到上限内。
- 清除：`SongCacheStore.clear()` 删目录与清单，用量归零；`usedBytes` 发布给设置页。
- DRM / external 路线不进入缓存：外部播放器自带出声，宿主不落盘；判 DRM 依赖音源走 external 路线，当前未对远程流再做 DRM 探测。

### 3.14 输出路由
- `AudioOutputRouter.shared` 暴露 `currentOutput`（端口名 + 端口类型原始值）；监听 `AVAudioSession.routeChangeNotification` 刷新。
- 中断/拔线仍由 `PlaybackSession` 回调挂接暂停；路由信息为只读展示，不在宿主侧强制选设备（iOS 输出设备选择由系统会话管理）。

## 4. 已知限制（待真机验证）

1. **远程流解码链路待真机验证**：AVAssetReader → PCM 缓冲的格式搬移、缓冲喂入节奏、seek 行为需在设备上验证；当前远程 seek 采用整曲重载，未做断点续播。
2. **私有请求头键待真机验证**：`AVURLAssetHTTPHeaderFieldsKey` 在当前 iOS 版本是否透传 Referer/Cookie 需抓包确认；若失效，官方替代为 AVAssetResourceLoader 自定义 scheme 委托。
3. **封面 artwork 暂未接入**：锁屏/活动封面当前传 `nil`；封面 URL 取图与缓存属 UI/主题层后续工作。
4. **节拍检测为 onset 启发式**：未做节拍网格对齐与 BPM 估计；复杂曲风下 downbeat 可能偏移。
5. **缓冲水位**：远程节点未做自适应缓冲深度；弱网下可能出现欠载，需真机压测后调整。
6. **性能目标待真机压测**：切歌无明显顿挫、播放页常驻内存 ≤150MB、连续播放 2 小时无崩溃无泄漏，均需在设备上验证（Instrument：内存 / 泄漏 / 帧率 / 音频 Render 回调）。
7. **Handoff 歌词/主题暂为 nil**：`incomingLyrics`/`incomingTheme` 未回填，Stage 自行加载；待歌词/主题提供者挂接后可由引擎在混合期发布。
8. **历史持久化规模**：单条 Song 含 `data` 私有 JSON，200 条上限下 UserDefaults 体量可控；若后续曲目元数据增大，需评估迁移到独立 JSON 文件。
9. **外部路线轮询粒度**：状态按 500ms 轮询，进度粒度与外部播放器自身时钟绑定；弱网或 companion 页面卡顿下位置/曲末判定可能滞后，需真机压测。外部驱动（Apple Music WKWebView）属后续音源模块实现，本模块仅留驱动接口与转发链路。
10. **EQ/效果为近似实现**：drive/crush/wow/noise/width 为样本级自定义 DSP，听感与上游 WebAudio 实现可能有差异；wow 延迟线跨声道复用、压缩器 knee 未映射；频段带宽固定 1.4 Q，未暴露给 UI。
10b. **Spotify 取流待真机核对**：自定义 scheme 代理、Range 解密、条目过期重解析与 Ogg 首块 167 字节跳头需在带 librespot 桥的真机上验证；桥未编译环境按 `notAvailable` 报错。
11. **缓存落盘时机**：远程流边播边下载，未做播放结束后补全未播片段；若中途切歌，半成品文件被丢弃。缓存未校验内容哈希，仅按 uid 与文件存在性判断命中。
12. **失败重试无冷却清单**：未实现上游按音源的 `retry-later`/5xx 冷却（`onlineRequestCooldown`）；当前重试只针对当前曲目，不跨音源记录退让时长。

### 真机验证步骤建议
1. **编译安装**：XcodeGen 生成工程，连接真机构建并运行；确认启动后 `AppEnvironment.shared.playback`、`.analysis` 非空。
2. **本地播放**：导入本地音乐 → 起播，验证进度/暂停/继续/上下曲/seek/循环/shuffle。
3. **远程播放**：登录已配置音源 → 搜索起播；抓包确认 Referer/Cookie/UA 已带上；记录弱网/断网恢复行为。
4. **后台与远程控制**：锁屏与控制中心核对曲目信息、远程命令；来电、拔耳机各测一次。
5. **Live Activity**：前台起播后查看锁屏卡片与灵动岛三态；切歌、暂停、退出各观察一次。
6. **分析可视化**：播放音乐观察频段/功率/节拍事件；长时间播放观察内存与稳定性。
7. **Spotify 取流**：登录 Spotify 起播一首曲目，确认经引擎出声；拖动进度条续播；等待/触发条目过期后观察重解析不中断；核对 Ogg 首块 167 字节跳头后可正常解码。

## 5. 单测覆盖

| 测试文件 | 覆盖点 |
| --- | --- |
| `PlaybackQueueTests.swift` | 追加/插队/删除/移动/清空/跳播；repeat off 队尾停止、all 循环、one 单曲循环；上一曲边界；shuffle 不重复当前曲 |
| `PlaybackCurveTests.swift` | 等功率曲线端点与中点平方和；余量衰减边部为 1；时长收敛（含非有限值）；bin 频率映射；空幅度能量为 0；频谱长度与频段范围；节拍命中/downbeat/快速连续抑制 |
| `PlaybackAudioOptionsTests.swift` | 十段增益夹紧/非有限回 0；预设增益与效果套用；自定义槽写回；效果值夹紧；crush 步数随 amount 递减；饱和曲线边界；LRU 淘汰最久未用、上限内保留、不限容量；失败网络重试两次后停下、不可播按开关跳过、登录类始终停下、非法响应不重试 |

> 未覆盖：AVFoundation/AVAudioEngine/网络/ActivityKit 等设备相关路径，按「待真机验证」处理。

## 6. CI 记录

- **round7**：`SpotifyResourceLoaderDelegate.swift` 解析条目处 `MainActor.run` 为可抛错调用，原未标 `try`；已补 `try await`，错误路径仍由 `catch` 统一 `finishLoading(with:)` 收尾。行为不变；括号配平自查通过。其余日志报错位于 `Folia/Sources/Shared/SourceCrypto.swift`（分区外，未改动）。
- **round10（run 50369138272）**：
  1. `RemoteStreamDecoder.swift` PCM 输出设置常量误用 `AVLinearPCMIsNonInterleavedKey`，已改为正确无 `Key` 后缀的 `AVLinearPCMIsNonInterleaved`。
  2. `SignalDsp.swift` 区间夹紧处 `min`/`max` 被解析为实例成员，已限定为全局 `Swift.min`/`Swift.max`。
  3. `SignalDsp` 各处理辅助方法外层指针形参原声明为 `UnsafeMutablePointer<UnsafeMutablePointer<Float>>`，而 `buffer.floatChannelData` 外层为 `UnsafePointer<UnsafeMutablePointer<Float>>`；已统一改为 `UnsafePointer` 外层形参（内层通道指针仍可变，样本级 DSP 行为不变）。
  - 配平自查通过；改动仅限 `Folia/Playback/`，未改 `Core/`、`Sources/`，未执行 git 操作。
- **round12（run 50373609889）**：
  1. `PlaybackEngine.swift` 两处 `playerTime(forNodeTime:)` 误引用未声明的 `lastRenderTime`，改为使用已绑定的 `lastTime`。
  2. 睡眠定时 `DispatchSourceTimer.schedule(deadline:)` 误传 `Date`，改为 `DispatchTime.now() + deadline.timeIntervalSinceNow` 统一 DispatchTime 口径。
  3. `PlaybackExternalRoute.driver(for:)` 从 nonisolated 引用 `@MainActor` 隔离的 `externalPlayback`，已给该静态方法补 `@MainActor` 标注。
  4. `PlaybackRemoteControls.swift` 快进/快退事件误用不存在的 `.seekForward/.seekBackward`；按 MediaPlayer 实际枚举 `.beginSeeking`（按压开始）判定，begin 系列语义。
  - 配平自查通过；分区外报错（QQ/SharedMath/SourceCrypto 等）未改动。

### round13（run 50376620826）+ 全仓模式清扫

**本轮 4 处报错修复（`PlaybackEngine.swift`）**：
1. `:506` `scheduleBuffer` 缺 `at:` 实参 → 补 `at: nil`（`scheduleBuffer(_:at:options:completionHandler:)`）。
2. `:533` `driver.play` 缺 `song:` 标签 → 改为 `driver.play(song: song, startSec: position)`，对齐 `ExternalPlaybackDriving.play(song:startSec:)` 签名。
3. `:647` 与 `:696` `playerTime.sampleTime`（`AVAudioFramePosition`/`Int64`）与 `Double` 混算 → 显式 `Double(playerTime.sampleTime)` 转换，采样时间÷采样率口径不变。

**模式清扫结果（分区 `Folia/Playback/`、`FoliaWidget/`、播放相关测试）**：

- **E（C 互操作）**：分区内零命中 `z_stream`/`inflateInit2_`/`deflateInit2_`/`CCCryptorCreateWithMode`/`CC_LONG`/`CCPadding`/`Compression`/`DEFLATE`/`_RAW`。vDSP 指针核对：`AudioAnalysisProvider.swift` 操作 `var` 数组（`&window`/`&padded`/`&split`），无 `floatChannelData` 外层可变指针误用；`SignalDsp.swift` 外层形参为 `UnsafePointer<UnsafeMutablePointer<Float>>`（round10 已修）；`RemoteStreamDecoder.swift:85` 内层通道指针写入合法。无新增修复。
- **H（并发/隔离）**：`MainActor.run` 仅 `SpotifyResourceLoaderDelegate.swift:27`，`try await MainActor.run { try … }` 已合规；分区内无 `nonisolated` 声明；`@MainActor` 类型（引擎、`AudioOutputRouter`、`SongCacheStore`、`RecentPlayHistory`、`PlaybackBootstrap`、`AudioAnalysisProvider`、`PlaybackExternalRoute.driver(for:)`）调用链均在 MainActor 域，无越界引用。无新增修复。
- **F（常量名）**：`AVLinearPCMIsNonInterleavedKey` 误用零命中（`RemoteStreamDecoder.swift:38` 为正确无 `Key` 名）；seek 事件用真实成员 `.beginSeeking`，无 `.seekForward/.seekBackward`；`.pickerStyle(.segmented)`、`.spacingMark`、`Properties.generalCategory`、`NSShadow.shadowBlurRadius`、`CGContext.setShadow`、`CGAffineTransform`、`Hasher.finalize()` 在分区内零命中；`min`/`max` 逐文件核对无同名变量遮蔽，`SignalDsp.swift:233` 已限定 `Swift.min/Swift.max`。无新增修复。
- **G（ActivityKit / availability）**：`activityBackgroundTint` 挂在锁屏内容视图（`FoliaWidgetBundle.swift:29`），非 ActivityConfiguration 成员；`isStale` 已 `#available(iOS 16.2)` 守卫（`:25`）；Activity 类型标注 `@available(iOS 16.1)`。无缺失 availability。无新增修复。
- **L（数值类型转换）**：全分区 grep `AVAudioFramePosition`/`sampleTime`/`frameLength`/`frameCount`/`lastRenderTime`/`playerTime`/`Int64`/`UInt32`；Int64↔Double 混算仅上述 647/696 两处，已修；其余为显式 `AVAudioFramePosition(...)`/`Double(file.length)`/`AVAudioFrameCount(...)` 转换，合法。
- **K（括号配平）**：脚本 `out/balance-check.ps1` 扫描 Playback 22 文件 + Widget 1 + 播放相关测试 6；28 个配平 OK。`SpotifyBridgeResolutionTests.swift` 被脚本对三引号/插值字符串误报，手工复核代码括号 13/13 平衡。

**未改动项**：日志中 Sendable 捕获、deprecated API、`var`→`let` 等均为 warning，非本轮 error；样本级 DSP 行为与动效参数未变；`Folia/Core/`、`Folia/Sources/` 未触碰；分区外 `SourceCrypto.swift`/`QQ/*`/`SharedMath.swift` 报错不在本分区，未修；未执行任何 git 操作。

### round14（run 50379848184）— 新模式 N（ActivityKit availability/签名）

**4 处报错修复**：
1. `PlaybackActivityManager.swift:27` `Activity.request` 内 `ActivityContent(state:)` 缺 `staleDate`；按 SDK 签名 `init(state:staleDate:relevanceScore:)` 补 `staleDate: nil, relevanceScore: 0.0`。
2. `PlaybackActivityManager.swift:52` `activity.update(ActivityContent(state:))` 同样缺参，补 `staleDate: nil, relevanceScore: 0.0`。
3. `PlaybackActivityManager.swift:45` `end(_:dismissalPolicy:)` 仅 iOS 16.2+；已包 `if #available(iOS 16.2, *)`，16.1 回退走旧签名 `end(using:dismissalPolicy:)`（deprecated 但 16.1 可用，内容传 nil，立即移除策略不变）。
4. `PlaybackEngine.swift:78` 属性 `activity: PlaybackActivityManager?` 引用 16.1+ 类型未门禁；已给属性补 `@available(iOS 16.1, *)`；两处使用点（初始化 `:108`、`startOrUpdate` `:749`）本就包在 `if #available(iOS 16.1, *)` 内。

**同类清查（全分区 grep ActivityKit 符号）**：
- `Activity.request` / `activity.update` / `activity.end` / `ActivityContent` / `ActivityUIDismissalPolicy` 仅出现在 `PlaybackActivityManager.swift`（类已 `@available(iOS 16.1, *)`）与 `PlaybackEngine.swift`（属性标注 + 使用点 `#available` 门禁）。
- `FoliaWidgetBundle.swift`：无 request/end/update 调用；`ActivityConfiguration`、DynamicIsland 各视图均已标 `@available(iOS 16.1, *)`，`isStale` 有 16.2 守卫（round13 已核）。
- 测试目录无 `PlaybackActivityManager` / ActivityKit 类型引用。
- 配平自查通过；分区外 `PendoloView`/`SourceCrypto`/`ZipArchive`/`QQ/*` 报错未触碰；未执行 git 操作。

### round15（run 50384506196）— 模式 N 修订 + 新模式 Q（存储属性禁 @available）

**5 处报错修复**：
1. `PlaybackActivityManager.swift:25` `request(attributes:content:pushType:)` 与 `:27`、`:58` `ActivityContent`、`:58` `update` 在 iOS 26 SDK 全部仅 16.2+；整个 `PlaybackActivityManager` 类标注改为 `@available(iOS 16.2, *)`，类内统一用新签名（`staleDate: nil, relevanceScore: 0.0`），**放弃 16.1 旧签名回退路径**——16.1 设备不启用 Live Activity/灵动岛，功能降级可接受。
2. `PlaybackActivityManager.swift` `stop()`：删除 round14 加的 16.1 回退分支，直接 `activity.end(nil, dismissalPolicy: .immediate)`。
3. `PlaybackEngine.swift:78` 存储属性禁标 `@available`（报错：stored properties cannot be marked potentially unavailable）；改为类型擦除持有 `private var activityManager: AnyObject?`。
4. 引擎初始化点 `:108`：门禁改为 `if #available(iOS 16.2, *)`，构造 `PlaybackActivityManager()` 赋给 `activityManager`。
5. 引擎使用点 `:749`：门禁改为 16.2，`(activityManager as? PlaybackActivityManager)?.startOrUpdate(song:snapshot:)` 条件转换后调用。

**Q 模式同类清查**：全分区 grep `@available` 存储属性——`Folia/Playback/` 仅此一处（已改）；`FoliaWidget/` 的 `@available` 全部挂在 struct/class/enum/func 上，非存储属性；播放相关测试无 `@available` 与 `PlaybackActivityManager` 引用。无其余同类问题。

**N 修订结论**：ActivityKit 新签名（`request`/`ActivityContent`/`update`/`end(_:dismissalPolicy:)`）按 16.2 门禁；`FoliaWidgetBundle.swift` 的 `ActivityConfiguration`/DynamicIsland 维持 16.1 标注，本轮日志无 widget 报错，未改。

- 配平自查通过；分区外 `PendoloView`/`SourceCrypto`/`ZipArchive`/`QQ/*` 报错未触碰；未执行 git 操作。

### round22（run 50401541799，全量清单 ci-fail-22-full.txt）— 播放分区 5 错

**逐文件修复**：
1. `AudioAnalysisProvider.swift:101` — `vDSP_fft_zrip` 方向常量 `kFFTDirection_Forward` 导入为 `Int`，需 `FFTDirection`（Int32）；显式 `FFTDirection(kFFTDirection_Forward)` 转换。
2. `AudioEffectChain.swift:9/16` — `AVAudioUnitDynamicsProcessor` 在 AVFoundation 无此类型包装（公开子类仅 EQ/Distortion/Delay/Reverb/TimePitch/Varispeed/Filter）；系统 AU 又只支持异步实例化，无法接入同步引擎图。决议：**压缩器改样本级实现**，`AudioEffectChain` 只保留混响节点；`dynamics` 属性及其 threshold/ratio/attack/release/masterGain 配置移除。
3. `SignalDsp.swift`（配套样本级 punch 压缩器）— 新增前馈压缩：阈值 `−6−punch×26 dB`、比率 `1+punch×7`、attack 8ms / release 180ms（指数包络跟随）、补偿增益 `punch×3 dB`；包络状态跨缓冲保持；`punch=0` 清空状态。处理顺序在其余 DSP 之后，对齐上游「滤波 → drive/crush/wow/width/noise → punch → space」。
4. `PlaybackEngine.swift` 图接线 — 移除 `chain.dynamics` 的 attach/连接；双 pitch 节点直接接混响 → EQ → 主混音。
5. `AudioStreamResolver.swift:94` — `resourceLoader.setDelegate` 参数标签误写 `delegateQueue:`，改为实际标签 `queue:`。
6. `AudioStreamResolver.swift:131` — `AVURLAssetOverrideMIMETypeKey` 仅 iOS 17+；包 `if #available(iOS 17.0, *)`，16.x 不写该选项（mime 不再经此键传递）。

**同类清查（HANDOVER §7 A–Q）**：
- E（C/vDSP）：分区内其余 vDSP 调用（hann_window/vmul/fft_zrip stride/log2n）形参类型已核；无 z_stream/CCCryptor/Compression 误用。
- F（常量名）：`AVLinearPCMIsNonInterleaved`、seek 事件成员、`NSShadow`/`CGAffineTransform`/`Hasher` 等清单项复核零命中；`min/max` 无遮蔽。
- G/N（availability）：`AudioStreamResolver` 内无其余 17+ 键；ActivityKit 引用维持 round15 的 16.2 门禁；Widget 无 request/end/update。
- D（可选）：改动文件无新增强制解包；`headers ?? [:]`、`mimeType` 判空保留。
- 测试目录无 `dynamics`/`AudioEffectChain` 直接引用。
- 配平自查通过；分区外 `PendoloView`/`SourceCrypto`/`ZipArchive`/`QQ/*` 报错未触碰；未执行 git 操作。

**待真机验证**：压缩器听感与阈值/比率/释放时间对齐上游；混响 wet 比例；样本级链路在缓冲边界的包络连续性。

### round25（全量清单 ci-fail-25-full.txt）— 播放分区 1 错

1. `AudioAnalysisProvider.swift:91` — `vDSP_vmul(&padded, …, &padded, …)` 同一数组同时作源与目的 inout 实参，触发 overlapping access（独占访问冲突）。拆出独立目的数组 `windowed`：`padded × window → windowed`，后续 packedRe/packedIm 读取改用 `windowed`；`padded` 仅作源。行为（加窗后样本）不变。

**同类清查**：分区内其余 vDSP 调用（`vDSP_hann_window` 单数组原地、`DSPSplitComplex` 持指针后 `vDSP_fft_zrip`）无 inout 别名；`withUnsafe*` 闭包内无对原变量的二次读写；Widget 无 vDSP/unsafe 指针调用；播放相关测试无同类形态（crypto/zip 测试属其他分区，未触碰）。配平自查通过；未执行 git 操作。

### 测试 target 静态全审（播放/Widget 相关测试）— 零命中

对照 `Folia/Playback/`、`FoliaWidget/` 与 `Folia/Core/` 真实签名逐文件核查 6 个分区测试：`PlaybackQueueTests`、`PlaybackCurveTests`（含 `AnalysisBandTests`/`BeatTracker`）、`PlaybackExternalRouteTests`、`RecentHistoryTests`、`PlaybackAudioOptionsTests`（已修的 crushSteps/curve 两处保持现状）、`SpotifyBridgeResolutionTests`；Widget 无对应测试文件。

核查项与结论：
- **参数标签**：`PlaybackQueue(songs:startAt:repeatMode:shuffleEnabled:randomIndex:)`、`insertNext/remove(at:)/move(from:to:)/jump(to:)`、`nextIndex()/previousIndex()`；`CrossfadeCurve.outGain/inGain/headroomAttenuation/clampCrossfade`；`AnalysisBands.binIndex(for:sampleRate:fftSize:)/bandEnergy/snapshot`；`PlaybackExternalRoute.driver(for:)/matches(status:song:)/snapshotFields(status:song:fallbackPosition:fallbackDuration:)/isEnded(status:duration:)`；`CacheEvictionPolicy.evictedUids(entries:limitBytes:)`；`PlaybackFailurePolicy.decision(error:attempt:autoSkipUnplayable:)`；`AudioEQ.normalizeGains`、`AudioEffects.clamp(_:_:)`、`SignalDsp.crushSteps/saturationCurve`——标签与签名全部一致。
- **可选/解包**：`XCTAssertEqual` 两侧类型一致（Double/Float 字面量正确推断）；`BeatEvent?` 经 `??`/`== true` 比较；`ExternalPlaybackStatus` 可选 songId 处理与源码契约一致；无 `as!` 强转。
- **隔离域**：`RecentHistoryTests`、`PlaybackExternalRouteTests` 标 `@MainActor`，与 `RecentPlayHistory`/`ExternalPlaybackDriving`/`externalPlayback` 隔离域一致；纯逻辑测试无隔离标注。
- **import/API 名**：无缺失 `@testable import Folia`；无 UIBezierPath/CGPath/Unicode 成员名误用；`properties.isHexDigit` 为合法 API。
- **未改动项**：`RecentHistoryTests` 两处 `UserDefaults(suiteName:)!` 为既有测试骨架（suiteName 合法），非编译错误，未改；未做推测性重构；未引入假数据。配平自查通过；未执行 git 操作。

### round33（测试全跑 94 执行 / 15 失败 / 0 崩溃）— 播放分区 1 例

**失败用例**：`AnalysisBandTests.testBeatTrackerEmitsBeatAndDownbeat`（`PlaybackCurveTests.swift:78–100`）三条断言：`:86` 首拍非 downbeat；`:98` 拍点数 2≠4；`:99` downbeat 0≠1。

**根因判定**：错在 `BeatTracker` 检测逻辑；测试信号与期望构造正确（稳态基线 0.2 + 5 个等间隔强 onset，首拍 downbeat、第 5 拍再 downbeat）。两处缺陷：
1. **空历史预热误触发**：首帧 `history` 为空时 avg=0、std=0、阈值=0，基线 0.2 的通量直接过门被记成第 1 拍，`lastBeatTime` 落到基线时刻；3.0s 那拍退化为第 2 拍（`2%4==2`，非 downbeat），与 `:86` 失败吻合。
2. **稳态节拍被自身累积历史阈值压制**：基线用历史均值，onset 离群尖峰进入历史后抬高均值与标准差，阈值随之升高，后续等间隔强拍通量不够阈值而漏检（`:98`）。

**上游语义核对**：上游 `deckAnalyser.ts` / `signalAnalysis.ts` 节拍表来自 Beat This / htdemucs 神经模型；本地路径仅把 onset envelope 送自相关估 tempo，不做逐帧均值门限。本工程 `BeatTracker` 为本地回退启发式，修复保留既有 onset/downbeat 契约（强度下限 0.35、最小间隔 0.25s、4/4 首拍 downbeat）。

**修复**（`Folia/Playback/AnalysisBands.swift` `BeatTracker`）：
1. 预热：`warmUpFrames=4`，基线未稳定前只累积、不发拍，杜绝空历史首帧误触发。
2. 基线由历史均值改为历史中位数：onset 是离群尖峰，不应抬高稳态电平；阈值维持 `baseline + 1.5·std`（保守度不变）；强度 impact 仍按 avg/std 计算，事件字段与 downbeat 规则不变。

**回归核对**：
- `testBeatTrackerSuppressesRapidSuccession`：0.1s 内第二次冲击仍被 0.25s 最小间隔抑制（仿真复跑通过）。
- 分区内同类节拍测试仅此两个；`AudioAnalysisProvider` 的 `recentBeatTimes / estimatedBpm / reset` 只消费 tracker 事件、无反向回调，本轮改动不影响其口径。
- 数值仿真（`out/beat_sim.py`）：基线 0.2，3.0s 能量 1.0、3.3/3.6/3.9/4.2s 能量 0.9 → 共 5 拍，循环内 4 拍、1 个 downbeat（第 5 拍），与测试期望一致。
- 配平自查通过；未碰登录流 / `SettingsView` / `TransitionSettingsView`；`Folia/Core/` 未改；未执行 git 操作。

**遗留**：本机无 Xcode，未编译；待真机验证节拍事件随真实音乐起伏、downbeat 相位稳定。`AutomixAnalyzer.detectOnsets` 为离线分析路径（mean + 1.5·std 前置窗口门限，证据不足退回 crossfade），本轮无对应失败测试，未做推测性重构，留待真机听感校准后再评估是否同口径调整。

### 3.12 歌曲过渡设置页 + 真 automix DSP（P0 功能 B）

**改动文件**
- `Folia/Playback/TransitionSettings.swift`（新增）：过渡模型与模块私有设置键。
- `Folia/Playback/AutomixAnalyzer.swift`（新增）：离线/头段节拍、调性、能量分析 + 过渡规划器。
- `Folia/Playback/AudioAnalysisProvider.swift`：暴露最近拍点时刻 `recentBeatTimes` 与估计 BPM `estimatedBpm`；新增 `reset()` 切歌清空历史。
- `Folia/Playback/PlaybackEngine.swift`：过渡开关/样式/时长透传；`advance()` 三分支（直切 / 等功率 crossfade / automix）；automix 规划、拍点对齐等待、速率匹配、退回 crossfade；混合完成恢复新曲速率；交接进度沿用 `PlaybackHandoff`。
- `Folia/UI/Bridge/PlaybackBridge.swift`：透传 `transitionEnabled/transitionMode/transitionDuration/transitionState` 与入口摘要 `transitionSummary`。
- `Folia/UI/Settings/TransitionSettingsView.swift`（新增）：总开关、样式单选卡片、crossfade 时长滑杆（1–25s）、生效状态标注与退回说明。
- `Folia/UI/Settings/SettingsView.swift`：原「自动过渡」0–10s 单滑杆改为「歌曲过渡」导航入口。
- `Folia/UI/Models/Localization.swift`：过渡页文案条目。

**设置键契约**
| 键 | 类型 | 默认 | 说明 |
| --- | --- | --- | --- |
| `playback.transitionEnabled` | Bool | false | 总开关；关 = 不重叠直接切 |
| `playback.transitionMode` | TransitionMode（`automix` / `crossfade`，String Codable Sendable） | `.crossfade` | 过渡样式 |
| `playback.crossfadeSec`（复用旧键 `AppSettings.crossfadeSec`） | Double | 0 | 交叉渐入渐出时长；UI 收敛 1–25s（对齐 `CROSSFADE_MIN_SEC=1` / `AUTOMIX_MAX_OVERLAP_SEC=25`） |

Core `Settings.swift` 未改；过渡键按模块私有键约定放在 `Folia/Playback/TransitionSettings.swift`，全 Folia 同模块可见。

**行为分支**
1. 总开关关：不重叠，直接切到下一首（直切）。
2. 交叉渐入渐出：沿用既有 equal-power crossfade（旧曲 `cos(p·π/2)` 淡出、新曲 `sin(p·π/2)` 淡入），时长取 `crossfadeSec`。
3. 自动过渡：对当前曲（实时 tap 拍点）与新曲（头段 ≤12s 样本）做分析，拍点对齐后按拍/小节时长重叠，双 deck `AVAudioUnitTimePitch` 做速率匹配；分析失败/不可得自动退回交叉渐入渐出。

**automix DSP 口径（自研，Accelerate/vDSP）**
- **帧能量通量 onset**：窗 1024 / 跳 512；逐帧低中频能量差为通量；自适应阈值（近 20 帧均值 + 1.5×标准差）；相邻 onset 间隔下限 0.25s。
- **BPM 估计**：onset 间隔中位数 → 60/interval；归一化到 70–170 BPM（超界倍频/分频）。
- **拍点相位**：当前曲 `positionSec` 对节拍间隔取模，距下一拍 `nextBeatOffset`；重叠从该拍点起算。
- **重叠时长**：用户设定时长与当前曲剩余时长取小；向上取整到拍；再受剩余时长约束，不越过曲尾。
- **速率匹配限幅**：倍率 `bpmA/bpmB` 夹紧到 `[0.92, 1.08]`（±8%，听感安全区；超出限幅边界不再外推）；混合结束后新曲 deck 速率恢复为 `_rate`。
- **调性轮廓**：中段 FFT 映射 55–1760Hz 到 12 阶 chroma；`keyMatch` 为轮廓余弦相似度（0...1），仅作接近度参考，不做调性切换决策。
- **能量**：头/尾各 ≤2s 段 RMS，记录在 `SongTempoAnalysis`。

**退回条件（任一不满足即退回 crossfade，UI 标「已退回淡化」并带原因）**
- 新曲分析缺失或证据等级 `unavailable`（onset ≤1）；
- 当前曲拍点不足（<2 拍）；
- 节拍间隔异常（∉0.2–2.0s）；
- 当前曲剩余时长不足一个节拍；
- 装载/解析失败：回退直切并重载，状态置 `.inactive`。

**与 StageHandoff 联动**：automix 重叠期间复用 `startCrossfadeMix` 发布 `PlaybackHandoff`（`incomingSong`、`progress` 0...1 与等功率曲线同步、`incomingCurrentTime` 取目标节点 playerTime）；混合结束/失败/被新重载打断发 nil。Stage 侧订阅 `handoffPublisher` 的既有链路不变。

**与上游差异备案**
- 不移植上游 Beat This / htdemucs 神经模型（iOS 体积/算力不现实）；节拍/调性为 vDSP 自研轻量估计，精度弱于神经分离，待真机听感校准。
- 上游默认 5s 兜底；本工程契约 0 = 关闭，时长区间 1–25s，非有限值按关闭处理。
- 远程流头段分析在解码前 12s 样本上完成；若头段静默/前奏过长，新曲证据等级可能为 weak 或 unavailable，按规则退回 crossfade。
- `keyMatch` 为松散调性接近度，未做和声匹配/混调决策；后续可接入更稳的 chroma 或参考上游调式检测。

**遗留 / 待真机验证**
- 本机无 Xcode，未编译；静态核对覆盖：设置键读写、协议透传、分析→规划→混合调用链、括号配平、可选解包与隔离域。
- 待真机：automix 拍点对齐听感、±8% 速率匹配平滑度、远程头段分析命中率、退回淡化时机、与 Stage 交棒进度同步；16.1 设备 Live Activity 降级结论不变。
