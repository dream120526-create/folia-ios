# Folia iOS UI 外壳交付报告

> 范围：`Folia/UI/`、`Folia/App/`（重写骨架 `FoliaApp.swift`）、`FoliaTests/UI*.swift`、本报告。
> 未改动 `Folia/Core/` 及其它目录，未执行任何 git 操作。

## 1. 技术约束落实

- 部署目标 iOS 16.0，Swift 5 模式；高于 16 的 API 全部 `@available` / `#available` 门禁。
- 状态容器全部使用 `ObservableObject`，未使用 `Observable` 宏。
- 未引入第三方库；二维码用 `CIFilter(CIQRCodeGenerator)`，封面用 `AsyncImage`。
- 仅横屏：`Info.plist` 已配 Landscape，`AppDelegate.application(_:supportedInterfaceOrientationsFor:)` 兜底返回 `.landscape`。
- UI 只经 `Folia/Core/` 契约消费其它模块（`PlaybackControlling`、`AudioSource`、`SourceRegistry`、`VisualizerRegistry`、`VisualizerTuningStore`、`ModRuntimeProviding`、`SyncServiceProviding`、`SettingsStore`）。

## 2. 文件清单

### App 入口（`Folia/App/`）

| 文件 | 职责 |
| --- | --- |
| `FoliaApp.swift` | `@main` 入口；按固定顺序调用 8 个 Bootstrap；`AppDelegate` 横屏兜底；`RootView` 组装 Tab 导航 + 详情栈 + 覆盖层（播放页 / 设置 / 命令面板 / 队列） |

### UI 外壳（`Folia/UI/`）

| 目录 | 文件 | 职责 |
| --- | --- | --- |
| `Glass/` | `LightBlurMaterial.swift` | 低版本磨砂兜底：四档 `MaterialLight`；`updateUIView` 直接重设 effect，不比较 style |
| `Glass/` | `AdaptiveGlassContainer.swift` | 自适应玻璃容器：iOS 26 `glassEffect` / 低版本磨砂；卡片与列表行背景同一判定；`foliaGlass` 便捷修饰符 |
| `Navigation/` | `NavigationTab.swift` | 顶层 Tab 枚举；二级详情路由 `DetailRoute`（歌单 / 歌手 / 专辑 / 收藏 / 最近） |
| `Navigation/` | `AppNavigationStore.swift` | 导航状态机：Tab、覆盖层、详情栈、面板互斥、chrome 显隐（纯逻辑，单测覆盖） |
| `Bridge/` | `PlaybackBridge.swift` | 播放内核外观桥：订阅 snapshot / queue；控制项读写转发；无控制器时给默认值 |
| `Bridge/` | `LibraryBridge.swift` | 曲库外观桥：本地曲库转发；启用音源聚合 |
| `Components/` | `States.swift` | 空态 / 错误态 / 加载态；音源未启用标记 |
| `Components/` | `CoverArt.swift` | 封面视图（URL 失败渐变占位）；音源记号徽章 |
| `Components/` | `SongRow.swift` | 歌曲行：封面 / 标题 / 歌手专辑 / 时长 / 收藏 / 队列菜单 |
| `Components/` | `ChromeButton.swift` | 玻璃图标按钮（三档尺寸、开关态） |
| `Components/` | `DocumentPicker.swift` | 文件选择器包装：音频 / 视频 / 压缩包 |
| `Components/` | `RoutePicker.swift` | `AVRoutePickerView` 包装；当前路由名读取（`currentRouteDisplayName()`） |
| `Models/` | `Formatters.swift` | 时长、速率、音量、副标题、曲目数等纯逻辑格式化 |
| `Models/` | `Localization.swift` | 全部 UI 文案（对齐上游 `zh-CN.ts`） |
| `Models/` | `AudioSettingsKeys.swift` | UI 私有设置键：`audio.cacheLimitMB`；EQ 走 Core 模型键 `audio.equalizer`（`AudioEQ.settingsKey`） |
| `Pages/` | `HomeView.swift` | 主页：日推 / 推荐 / 最近播放 / 收藏·歌单·曲库入口 |
| `Pages/` | `LibraryView.swift` | 曲库：本地歌曲（搜索过滤）+ 歌单 / 专辑 / 歌手；文件导入与重扫 |
| `Pages/` | `SearchView.swift` | 联邦搜索：单曲 / 专辑 / 歌单分页结果；去重；加载更多 |
| `Pages/` | `PlaylistsView.swift` | 歌单页：各音源用户歌单聚合 |
| `Pages/` | `PlaylistDetailView.swift` | 歌单详情：封面 / 播放全部 / 随机播放 / 曲目列表 |
| `Pages/` | `CatalogDetailViews.swift` | 专辑详情 `AlbumDetailView`、歌手详情 `ArtistDetailView` |
| `Pages/` | `FavoritesView.swift` | 收藏聚合；红心切换 |
| `Pages/` | `RecentView.swift` | 最近播放：消费跨启动最近播放历史 `RecentPlayHistory.shared.songs`（`@ObservedObject`），空态展示历史文案 |
| `Pages/` | `AboutView.swift` | 关于：版本 / 上游致谢 / AGPL |
| `Player/` | `PlayerView.swift` | 播放页：舞台本体 + chrome 覆盖层；自动隐藏；顶栏 |
| `Player/` | `ControlBar.swift` | 底部控制条：播放暂停 / 上下曲 / 进度 / 音量 / 倍速 / 循环 / shuffle / 音质 / 样式 / 定时 / 队列 / 输出设备入口 |
| `Player/` | `QueuePanel.swift` | 队列面板：拖拽排序 / 删除 / 插播 / 跳播 / 清空 |
| `Player/` | `StylePicker.swift` | 歌词样式切换：内置六套 + 注册表模组样式；选中写 `AppSettings.visualizerMode = styleID`；调参行经 `renderer(forStyle:)` 解析 |
| `Player/` | `SleepTimerControl.swift` | 睡眠定时预设 |
| `Settings/` | `SettingsView.swift` | 设置分组；音源行（启用开关 / 登录状态 / 登录入口 / 登出） |
| `Settings/` | `SourceLoginSheet.swift` | 按 `AuthMethod` 驱动：扫码二维码轮询 / 账号密码（含服务器地址）/ Cookie 粘贴 |
| `Settings/` | `QRCodeView.swift` | 二维码生成（`CIFilter`） |
| `Settings/` | `ModsSection.swift` | 模组管理：zip 安装 / 开关 / 删除 / Node 豁免原因 / 社区模组开关 |
| `Settings/` | `SyncSection.swift` | 同步：服务器地址 + Token、状态、立即同步、断开连接 |
| `Settings/` | `VideoLayerSection.swift` | 视频背景：启用 / 本地视频导入 / 不静音开关 / 显示区域调整（偏移·缩放·旋转） |
| `Settings/` | `EqSection.swift` | 均衡器/效果链：总开关 / 六预设 / 两自定义槽 / 十段推子 / 九效果滑杆；持久化 `audio.equalizer`（Core `AudioEqualizerSettings`） |
| `Settings/` | `CacheSection.swift` | 歌曲缓存：上限选择（0=不限制）；已用大小与清除按钮接 `SongCacheStore.shared`（`@ObservedObject`） |
| `Command/` | `CommandPaletteView.swift` | 命令面板：播放控制 / 切样式 / 切音源 / 模组命令 |

### 单测（`FoliaTests/`）

| 文件 | 覆盖 |
| --- | --- |
| `UIFormattersTests.swift` | 时长 / 时钟 / 毫秒 / 速率 / 音量 / 副标题 / 曲目数 / 循环模式文案 |
| `UINavigationStateMachineTests.swift` | Tab 选择、详情栈 push/pop/popToRoot、面板互斥、关闭播放页清队列、chrome 切换、复位根层 |
| `UISettingsBindingTests.swift` | 设置键 bool / int / double / string 读写往返、Binding 读写、复位默认值 |

## 3. 上游功能 → iOS 页面 / 代码位置对照表

| 上游（`src/components/`、`src/stores/`） | iOS 页面 | 代码位置 | 对齐说明 |
| --- | --- | --- | --- |
| 主页推荐 / 日推 / 最近播放 / 收藏入口 | `HomeView` | `Pages/HomeView.swift` | 日推取首个有内容的启用音源；推荐聚合各音源前 20；最近播放区块预览当前队列，入口直达 `RecentView` 历史页；收藏 / 歌单 / 曲库入口卡片 |
| 曲库（本地 + 音源歌单 / 专辑 / 歌手） | `LibraryView` | `Pages/LibraryView.swift` | 本地歌曲内存索引过滤（<200ms）；歌单来自启用音源 `userPlaylists()`；专辑 / 歌手由本地歌曲去重；`LazyVStack` / `LazyVGrid` 预取 |
| 搜索（多音源联邦、分页、歌手 / 专辑 / 歌单） | `SearchView` | `Pages/SearchView.swift` | 逐音源 `search(keyword:page:pageSize:)` 聚合；按 uid / id 去重；`hasMore` 加载更多；三类结果 tab |
| 歌单详情 | `PlaylistDetailView` | `Pages/PlaylistDetailView.swift` | 封面、标题、创作者、曲目数；播放全部 / 随机播放；曲目行点击播放、加队列、下一首 |
| 专辑详情 | `AlbumDetailView` | `Pages/CatalogDetailViews.swift` | 专辑封面 + 曲目列表；音源顺序尝试（见决议） |
| 歌手详情 | `ArtistDetailView` | `Pages/CatalogDetailViews.swift` | 歌手头像 + 热门曲目 |
| 收藏 | `FavoritesView` | `Pages/FavoritesView.swift` | 各音源红心歌曲聚合；`isLiked` / `setLiked` 切换；取消收藏移出列表 |
| 最近播放 | `RecentView` | `Pages/RecentView.swift` | 消费播放内核 `RecentPlayHistory.shared`（跨启动持久化）；空态展示历史文案；点击曲目直接播放，可加队列 / 下一首 |
| 播放页舞台 | `PlayerStageView()` | 舞台模块交付，`PlayerView` 内引用 | 背景 + 视频背景 + 歌词动画 + 转场，内部自取数据；点击歌词行 seek 由舞台处理 |
| 播放页控制条 | `ControlBar` | `Player/ControlBar.swift` | 播放 / 暂停 / 上下曲 / 可拖进度条 / 音量 / 倍速（0.5–2.0）/ 循环（off→all→one）/ shuffle / 队列 / 样式 / 定时 / 音质 |
| 队列面板 | `QueuePanel` | `Player/QueuePanel.swift` | 拖拽排序（`moveInQueue`）、删除（`removeFromQueue`）、插播（`insertNext`）、跳播（`jump`）、清空（`clearQueue`）；当前项高亮 |
| 歌词样式切换器 | `StylePicker` | `Player/StylePicker.swift` | 内置六套：浮名 / 流光 / 心象 / 云阶 / 镜台 / 时计；追加 `registry.modRenderers` 模组样式（显示 `styleDisplayName`，按 `styleID` 排序）；选中写 `visualizerMode = styleID`；`renderer(forStyle:)` 解析调参面板，`TuningBinding` 读写 |
| 睡眠定时 | `SleepTimerControl` / `SleepTimerSettingsView` | `Player/SleepTimerControl.swift`、`Settings/SettingsView.swift` | 0 / 15 / 30 / 45 / 60 / 90 分钟预设；倒计时执行归播放内核 |
| 命令面板 | `CommandPaletteView` | `Command/CommandPaletteView.swift` | 搜索命令：播放控制、样式切换（`allStyleIDs` + `renderer(forStyle:)`，内置 + 模组，写 `styleID`）、音源切换；`ModRuntime.modCommands()` 列出模组命令 |
| 设置页 | `SettingsView` | `Settings/SettingsView.swift` | 分组：外观主题 / 音源 / 播放音质 / 均衡器 / 缓存 / 输出设备 / 歌词 / 视频背景 / 模组 / 同步 / 关于 |
| 均衡器设置 | `EqSection` | `Settings/EqSection.swift` | 对齐上游 equalizer 组件：十段推子（31…16k Hz，±12 dB）、六预设（flat/lofi/radio/hall/vocal/bass）、两自定义槽（custom1/2）、九效果（highpass/lowpass 对数刻度，crush/noise 噪声标记）；编辑落当前自定义槽，重置仅清自定义槽 |
| 输出设备 | `RoutePickerView` | `Components/RoutePicker.swift` | `AVRoutePickerView` 入口（播放页控制条 + 设置页各一处）；当前路由名取 `AVAudioSession.currentRoute.outputs` |
| 歌曲缓存 | `CacheSection` | `Settings/CacheSection.swift` | 上限选择（不限制 / 1 / 5 / 10 / 20 GB）；已用大小读 `SongCacheStore.usedBytes`，清除调 `clear()` async |
| 音源登录 | `SourceLoginSheet` | `Settings/SourceLoginSheet.swift` | `AuthMethod.qrCode` → 二维码 + `poll()` 轮询；`credentials` / `serverURL` → 账号密码表单（Navidrome 带服务器地址）；`webCookie` → Cookie 粘贴 |
| 模组管理 | `ModsSection` | `Settings/ModsSection.swift` | zip 安装（`install(zipURL:)`）、启用开关（`setEnabled`）、删除（`uninstall`）、`unsupportedReason` 展示、社区模组开关 |
| 同步 | `SyncSection` | `Settings/SyncSection.swift` | 服务器地址 + Token（`configure`）、连接状态（`statusPublisher`）、立即同步（`syncNow`）、断开（`disconnect`） |
| 关于 | `AboutView` | `Pages/AboutView.swift` | 版本号、上游致谢 `chthollyphile/folia-major`、AGPL-3.0 说明 |

## 4. 设置项对齐清单（上游 store 字段 → iOS 设置键）

### 外观与主题

| 上游（store / 字段） | iOS 设置键（`AppSettings`） | UI 位置 | 状态 |
| --- | --- | --- | --- |
| `useThemeSettingsStore` 浅色模式 | `theme.daylight`（`daylightTheme`） | `SettingsView.appearanceSection` | 已接入 Toggle |
| 主题覆盖 | `theme.override`（`themeOverride`，`Theme?`） | 同上「恢复默认主题」按钮 | 已接入复位；主题加载由 Theme 模块 |
| AI 配色端点 | `theme.aiEndpoint`（`aiThemeEndpoint`） | 同上 TextField | 已接入 |
| 减弱动态效果 | `motion.reduce`（`reduceMotion`） | 同上 Toggle | 已接入；动效引用由各舞台/动效层读取 |
| 封面取色背景 | （Core 未提供对应键） | — | 未接入，见已知限制 |

### 音源管理

| 上游 | iOS | UI 位置 | 状态 |
| --- | --- | --- | --- |
| `useOnlineProviderAccountStore.activeProviderId` | `sources.active`（`activeSourceId`） | 命令面板音源切换 | 已接入写入 |
| 音源启用 / 停用 | `SourceRegistry.enabledIds`（持久化在 UserDefaults） | `SettingsView.SourceRow` 开关 | 已接入 |
| 登录状态 `status` / `user` | `AudioSource.currentAccount` / `availability` | 音源行状态文案 | 已接入；未启用显示未启用标记 |
| 扫码登录 | `startQRLogin()` → `QRLoginSession.poll()` | `SourceLoginSheet.qrContent` | 已接入 waiting / scanned / confirmed / expired |
| 账号密码（含 Navidrome 服务器地址） | `login(username:password:serverURL:)`；`navidrome.serverURL` 记忆 | 表单 | 已接入 |
| Cookie 登录 | `login(cookie:)` | 粘贴表单 | 已接入 |
| 登出 | `logout()` | 音源行按钮 | 已接入；清除数据协议未提供，见决议 |

### 播放与音质

| 上游（`useAudioSettingsStore`） | iOS | UI 位置 | 状态 |
| --- | --- | --- | --- |
| `audioQuality` | `PlaybackControlling.preferredQuality`；`audio.quality`（`audioQuality`） | `ControlBar.qualityMenu` / `SettingsView.playbackSection` Picker | 已接入五档 |
| `loopMode` | `repeatMode`（off / all / one） | `ControlBar.transportRow` | 已接入循环切换 |
| `volume` / `isMuted` | `volume`（0…1） | `ControlBar.utilityRow` 音量条 | 已接入；静音开关未单独挂按钮 |
| 倍速 | `rate`（0.25…2.0） | `ControlBar.rateMenu` | 已接入 0.5 / 0.75 / 1 / 1.25 / 1.5 / 2 |
| `playbackFadeEnabled`（crossfade） | `crossfadeDuration`（秒） | `SettingsView.playbackSection` 滑块 0–10s | 已接入 |
| 睡眠定时 | `playback.sleepTimerMin`（`sleepTimerMinutes`） | `SleepTimerControl` / 设置页 | 已接入预设 |
| 均衡器开关 / 增益 / 效果 / 预设 / 自定义槽 | Core 模型 `AudioEqualizerSettings`，键 `audio.equalizer`（`AudioEQ.settingsKey`） | `EqSection` | 已接入：读写同一模型；内核直接消费 `audio.equalizer` 做十段 EQ + 效果链 DSP |
| 缓存上限 / 已用大小 / 清除 | 上限键 `audio.cacheLimitMB`（Int，0=不限制）；统计与清除接 `SongCacheStore.shared`（`usedBytes: Int64`、`clear() async`） | `CacheSection` | 已接入：上限持久化，已用大小随发布刷新，清除走内核 |
| 输出设备 | `AVAudioSession.currentRoute`（只读展示）；`AVRoutePickerView` 入口 | `ControlBar.outputRoute`、`SettingsView.outputSection` | 已接入；路由跟随系统会话，无独立切换协议 |
| 扫码上报 / 转码兜底 / 失败自动跳过 / 轮洗 / 媒体缓存明细 | （Core 未提供契约） | — | 未接入，见已知限制 |

### 歌词

| 上游（`useLyricSettingsStore`） | iOS 设置键 | UI 位置 | 状态 |
| --- | --- | --- | --- |
| 歌词偏移 | `lyric.offsetSec`（`lyricOffsetSec`） | `SettingsView.lyricsSection` 滑块 ±10s | 已接入 |
| 显示翻译 | `lyric.showTranslation`（`showTranslation`） | 同上 Toggle | 已接入 |
| 显示音译 | `lyric.showRomanization`（`showRomanization`） | 同上 Toggle | 已接入 |
| 歌词字号 | `lyric.fontScale`（`lyricsFontScale`） | 同上滑块 0.7–1.5 | 已接入 |

### 视频背景

| 上游（`useVideoLayerSettingsStore`） | iOS 设置键 / 契约 | UI 位置 | 状态 |
| --- | --- | --- | --- |
| 启用开关 | `videoLayer.global`（`VideoLayerConfig.enabled`） | `VideoLayerSection` | 已接入 |
| 本地视频导入 | 复制到 `AppPaths.videoLayers`，`videoPath` 落盘 | 文件选择器 | 已接入 |
| 全局 / 按歌曲 | `videoLayer.global`；`videoLayer.perSong`（`[song.uid: VideoLayerConfig]` 预留） | 全局配置面板 | 全局已接入；按歌曲配置键预留 |
| 显示区域调整 | `VideoLayerFrame`（centerX / centerY / scale / rotation） | `FrameEditor` 滑块 | 已接入；舞台层拖动缩放手势归舞台模块 |
| 不静音 | `VideoLayerConfig.muted` | 开关 | 已接入 |

### 模组

| 上游 | iOS 契约 / 键 | UI 位置 | 状态 |
| --- | --- | --- | --- |
| 模组总开关 | `mods.enabled`（`modsEnabled`） | `ModsSection` | 已接入 |
| 社区模组 | `mods.communityEnabled`（`communityModsEnabled`） | 同上 Toggle | 已接入 |
| zip 安装 | `ModRuntimeProviding.install(zipURL:)` | 文件选择器 | 已接入 |
| 启用 / 删除 | `setEnabled` / `uninstall` | 模组行 | 已接入 |
| Node 豁免原因 | `InstalledMod.unsupportedReason` | 模组行橙色提示 | 已接入 |
| 模组命令 | `modCommands()` | 命令面板 | 已列出；执行入口归模组运行时 |

### 同步

| 上游 | iOS 契约 / 键 | UI 位置 | 状态 |
| --- | --- | --- | --- |
| 服务器地址 | `sync.serverURL`（`syncServerURL`）；`configure(serverURL:token:)` | `SyncSection` | 已接入 |
| Token | `sync.token`（`syncToken`） | 同上 SecureField | 已接入（凭据容身处为 Keychain） |
| 连接状态 | `statusPublisher` / `status` | 状态圆点 + 上次同步时间 | 已接入 |
| 立即同步 | `syncNow()` | 按钮 | 已接入 |
| 断开连接 | `disconnect()` | 按钮 | 已接入并清键 |

### 关于

| 上游 | iOS | 状态 |
| --- | --- | --- |
| 版本 / 上游致谢 / AGPL | `AboutView` | 已接入；版本取 `CFBundleShortVersionString` |

## 5. 玻璃退化策略

### iOS 26+（液态玻璃）

- 容器：`glassEffect(_:in:)` 挂在有内容的视图本体上；不外套 `opacity`，染色只用 `tint`。
- 浓度档位：`ultraThin` / `thin` → `.clear`；`regular` / `thick` → `.regular`。
- 明暗翻转：白玻璃（`lightGlass`）子树 `colorScheme = .light` 取深字；黑玻璃（`darkGlass`）取浅字。环境翻转先于玻璃效果。
- `Glass` 类型不进公共属性签名；26 配置由 `@available(iOS 26.0, *)` 计算属性提供。
- 形状：连续圆角 `RoundedRectangle(style: .continuous)`。

### iOS 16–25（磨砂兜底）

- `LightBlurMaterial` 包装 `UIVisualEffectView` + `UIBlurEffect` 四档固定浅色样式：
  `systemUltraThinMaterialLight` / `systemThinMaterialLight` / `systemMaterialLight` / `systemThickMaterialLight`。
- 外套白色半透明膜（`veilOpacity` 默认 0.12）+ 细描边；`isUserInteractionEnabled = false`，不挡点击。
- `updateUIView` 直接重设 effect，不比较 style（对应指南 §5.6 坑表第 6 条）。
- 卡片与 `listRowBackground` 走同一容器判定（`GlassRowBackground`），避免一页内黑卡白行。

### 动效

- 切页 / 弹窗 / chrome 显隐使用 `easeInOut` 与系统默认动画；低版本不砍动效。
- `reduceMotion` 设置已落盘，是否减弱动画由各舞台 / 动效层读取。

## 6. 验证方式

### 已做

- 括号配平自查：`Folia/UI`、`Folia/App`、`FoliaTests` 全部 Swift 文件大括号 / 圆括号配对一致。
- API 联网核对 Apple 官方文档：`glassEffect(_:in:)` 与 `Glass.tint`；`UTType` 固定常量（`audio` / `mp3` / `wav` / `mpeg4Audio` / `movie` / `video` / `zip`）；`UIDocumentPickerViewController(forOpeningContentTypes:asCopy:)`。
- 单测覆盖纯逻辑：格式化、导航状态机、设置绑定（见第 2 节）。
- 逐文件对照 `Folia/Core/` 7 个契约文件，方法名 / 属性名 / 类型一致。

### 待集成编译验证（本机 Windows 无 Xcode / macOS）

以下符号由并行模块交付，UI 已直接引用，需在统一编译时核对：

- `PlayerStageView()`（`public init()`）
- 8 个 Bootstrap：`PlaybackBootstrap`、`BuiltinSourcesBootstrap`、`OnlineSourcesBootstrap`、`LyricVisualizersBootstrap`、`StageVisualizersBootstrap`、`ModsBootstrap`、`ThemeBootstrap`、`SyncBootstrap`（均 `@MainActor static func bootstrap()`）
- `LocalLibraryStore`（`ObservableObject`：`songs` 发布、`importFiles(urls:) async`、`rescan()`）
- `RecentPlayHistory`（`@MainActor public final class`：`static let shared`、`@Published public private(set) var songs: [Song]`，跨启动持久化）
- `SongCacheStore`（`@MainActor public final class: ObservableObject`：`static let shared`、`@Published public private(set) var usedBytes: Int64`、`func clear() async`）

## 7. 决议记录

1. **本地曲库存储类型**：`LocalLibraryStore` 由本地音源模块提供；`LibraryBridge` 持有其实例并转发。成员按任务书约定（`songs` / `importFiles(urls:)` / `rescan()`）调用；若模块侧 `rescan()` 为异步，桥接层后续改为 `await`。
2. **最近播放**：播放内核提供 `RecentPlayHistory.shared`（`@MainActor ObservableObject`，`@Published songs: [Song]`，跨启动持久化）；`RecentView` 以 `@ObservedObject` 订阅历史，点击曲目直接 `play(song)`，不再用当前队列跳播。主页「最近播放」区块仍预览当前队列，入口直达历史页。
3. **专辑 / 歌手详情音源定位**：`AlbumRef` / `ArtistRef` 未携带音源 id；详情页按启用音源顺序尝试，首个返回曲目即采用。后续 Core 模型补齐 `source` 字段后可改为定向查询。
4. **清除数据**：`AudioSource` 协议未提供 `clearData()`；音源行只做登出（`logout()`），清除缓存 / 会话数据由音源模块扩展方法承担。
5. **模组命令执行**：命令面板先列出 `modRuntime.modCommands()`；命令的实际执行入口由模组运行时提供，UI 不伪造动作。
6. **视频背景按歌曲配置**：`videoLayerPerSong` 字典键已预留；设置页当前落地全局配置，按歌曲绑定与舞台层拖动缩放后续接舞台模块。
7. **错误提示映射**：`SourceError.code` 映射为弱网提示（`network` / `rateLimited`）、登录失效（`authRequired`）、通用失败；空结果与错误态分别展示。
8. **主题与封面取色**：主题加载由 Theme 模块；UI 只读写 `themeOverride` 与 AI 端点。上游「使用封面取色背景」无 Core 键，未接入。
9. **模组歌词样式**：`StylePicker` 经 `VisualizerRegistry.shared.modRenderers` 追加模组样式；样式标识统一为 `styleID`（内置 `mode.rawValue`，模组 `mod:<modId>:<styleId>`），落盘 `AppSettings.visualizerMode`；调参面板用 `renderer(forStyle:)` 解析，调参持久化按 `styleID` 走 `tuning(forStyle:)/patch(_:forStyle:)/reset(styleID:)`。注册表为 `@Published`，模组样式注册后面板自动刷新。命令面板样式命令同一路径：`allStyleIDs` 枚举、`renderer(forStyle:)` 取名、写 `styleID`。
10. **EQ / 缓存 / 输出设备接线状态**：EQ 对齐上游模型 `AudioEqualizerSettings`，键 `audio.equalizer`（`AudioEQ.settingsKey`）；十段增益、九效果、六预设、两自定义槽全部读写同一模型，内核直接消费该键做 DSP。旧版 `audio.eq.enabled` 仅在首启检测到存在时继承开关，其余取默认；旧 `audio.eq.preamp / gains` 键已作废删除。缓存已用大小与清除按钮接播放内核 `SongCacheStore.shared`（`@ObservedObject`，`usedBytes: Int64`，`clear() async`）。输出设备走系统 `AVRoutePickerView` + `AVAudioSession.currentRoute` 只读展示，无独立切换协议。

## 8. 已知限制 / 未对齐项

- 未在 macOS / Xcode 编译验证；类型检查、签名与链接需在统一编译环境完成。
- 均衡器 UI 已对齐上游：十段推子 / 六预设 / 两自定义槽 / 九效果；调音链路随内核 EQ 节点消费 `audio.equalizer` 键生效。旧 `audio.eq.*` 键已作废，仅保留开关首启迁移。
- 听歌扫码上报、转码兜底、失败自动跳过、轮洗随机、媒体缓存明细、输出设备手动切换等：Core 契约未覆盖，本外壳未接入。输出设备当前仅提供系统路线选择器与当前路由名只读展示。
- 视频背景舞台层的拖动 / 双指缩放手势在舞台模块实现；设置页只提供配置与预览滑块。
- 登录扫码轮询、音源刷新、推荐拉取的网络异常已在页面层兜底；具体重试策略与限流退避归音源 / 播放模块。
- 收藏红心状态以音源 `isLiked` 为准；跨源重复歌曲按 uid 去重。
- 命令面板为上游命令系统的简化入口；命令分组、快捷键、上下文命令未复刻。

## 9. CI 修复记录

### ci-fail-5（2026-12-18，Release / iphoneos）

- **`Settings/VideoLayerSection.swift:19:39 / 19:48`**：`Binding` 的 `set` 闭包内嵌套调用 `update { $0.enabled = $1 }`。`update(_:)` 形参为 `(inout VideoLayerConfig) -> Void`（单参），内层闭包引用 `$1` 被 Swift 推断为双参闭包，报「contextual closure type expects 1 argument, but 2 were used」。
  - 修复：把外层 setter 参数显式命名为 `enabled`，内层只写 `$0.enabled = enabled`；同文件「不静音」开关（`$0.muted = !$1`）为同一根因的相同写法，一并改为 `unmuted` 命名参数。行为不变，仅对齐闭包签名。
- 本轮仅修复本分区（`Folia/UI/`）列出的错误；日志中 `Folia/Visualizers/` 等其它模块报错不在本分区范围，留待后续轮次。
- 自查：全 `Folia/UI/` 38 个 Swift 文件括号配平复核 bad=0；未改 `Folia/Core/` 及其它目录，未执行 git 操作。

### CI 第十轮（run 50369138272，Release / iphoneos）

1. **`Pages/RecentView.swift:23:56`**：`playback.play(song)` 缺参数标签。对照 Core `PlaybackControlling.play(song: Song)` 与桥接 `PlaybackBridge.play(song:)`，补为 `playback.play(song: song)`。
2. **`Pages/SearchView.swift:125:27`**：`.pickerStyle(.segmentedControl)` 为非法枚举值；SwiftUI 正确值为 `.segmented`。同根因的相同写法见于 `Pages/LibraryView.swift:116`，一并改为 `.segmented`。
3. **`Player/QueuePanel.swift:28:52`**：`moveInQueue(from:to:)` 形参为 `Int`（Core `PlaybackControlling.moveInQueue(from: Int, to: Int)`），而 List 的 `onMove` 首参是 `IndexSet`；改为取 `from.first` 传入（`guard let source = from.first else { return }`），批量删除语义仍由 `onDelete` 逐个 `removeFromQueue(at:)` 承担。
- 自查：全 `Folia/UI/` 38 个 Swift 文件括号配平复核 bad=0（脚本 `out/check-balance.ps1`）；未改 `Folia/Core/` 及其它目录，未执行 git 操作。本机无 Xcode，编译验证待统一环境。

## 10. 模式清扫（push 前静态自查）

范围：`Folia/UI/`（38 文件）、`Folia/App/FoliaApp.swift`、`FoliaTests/` 三个 UI 测试。按 round1–12 错误模式 A–K 逐条 grep 全分区；临时脚本落 `out/`（`check-balance.ps1`、`check-balance-app-tests.ps1`、`check-localization.ps1`）。

| 模式 | 命中 / 修复 |
| --- | --- |
| A `>>>` / `?? throw` / `public open` / `: @MainActor` 继承 | 零命中。 |
| B 裸正则含 `/` | 零命中（`/` 仅出现在算术除法与注释路径）。 |
| C 超长表达式 / 带类型标注闭包 / `reduce(nil)` / Binding 闭包推断 | 零命中；`Binding` 的 `set` 闭包参数均显式命名，无双参推断。 |
| D 非可选强解包 / `String?` 缺兜底 / `guard var` / flatMap 层级 | **命中 1 处**：`Settings/EqSection.swift:177` `AudioPresets.all[.flat]!.gains` 强解包；改为 `AudioEQ.normalizeGains([])`（十段归零，等价 flat 曲线），去掉 `!`。`flatMap` 均为单层可选 `String? → URL?`，无多层嵌套。 |
| E C 互操作指针形态 | 零命中。 |
| F `.pickerStyle` 枚举 / `GeneralCategory` / `NSShadow` / `CGAffineTransform` / `Hasher` / Swift min·max | pickerStyle 全部 `.segmented`（无 `segmentedControl`）；`CGAffineTransform(scaleX:y:)` 为合法初始化；无 `GeneralCategory` / `NSShadow` / `Hasher.finalize()`；`min/max` 走 Swift 全局函数。 |
| G 新 API availability / iOS26 修饰符 | iOS 26 `Glass` / `glassEffect` 均在 `#available(iOS 26.0, *)` 分支与 `@available(iOS 26.0, *)` 门禁内；无越界新 API。 |
| H `MainActor.run` 闭包补 try / `nonisolated` 引 @MainActor | 零命中；`Task` 闭包标 `@MainActor`，内部无 `throw` 调用。 |
| I 嵌套类型限定 / 缺 `import SwiftUI` / 参数标签 / IndexSet→Int / 默认参数引 internal 静态成员 | 外部调用标签逐一对照 Core 契约通过；`onMove` 的 `IndexSet` 已取 `.first`；使用 SwiftUI 类型的文件均有 `import SwiftUI`；无缺标签调用。 |
| J/K 嵌套括号配平 / `guard !isEmpty` | 配平复核 bad=0：UI 38 + App 1 + 测试 3；空集合判断均有 `guard` / `isEmpty` 兜底。 |

**契约符号核对（与 Core / 并行模块一致）**：
- 八个 Bootstrap 齐全且为 `@MainActor static func bootstrap()`：Playback / BuiltinSources / OnlineSources / LyricVisualizers / StageVisualizers / Mods / Theme / Sync。
- 桥接与页面：`PlaybackBridge`、`LibraryBridge`、`SourceRegistry`、`VisualizerRegistry`（`renderer(forStyle:)/allStyleIDs/modRenderers`）、`VisualizerTuningStore`（`tuning(forStyle:)/patch(_:forStyle:)/reset(styleID:)`）、`ModRuntimeProviding`、`SyncServiceProviding`、`SongCacheStore.shared`（`usedBytes: Int64` / `clear() async`）、`RecentPlayHistory.shared`（`songs: [Song]`）、`PlayerStageView()` 引用签名核对通过。
- 文案键：UI 引用的 `FoliaStrings.*` 全部有定义（脚本核对 missing=0）；未使用的文案键保留未删。
- 设置键：UI 引用的 `AppSettings.*` 全部在 Core 声明；EQ 走 `audio.equalizer`（Core 模型），私有键仅 `audio.cacheLimitMB`。

**遗留**：本机 Windows 无 Xcode，未做类型检查 / 链接验证；上述符号在并行模块装配后统一编译核对。

## 11. CI 修复记录 · round22（run 50369138272 之后；全量清单 `out/ci-fail-22-full.txt`，原始日志 `out/build-logs-22/build.log`）

本分区共 12 错，逐条修复；行为零改动，Core 冻结，未执行 git。

| 文件 | 错数 | 根因与修法 |
| --- | --- | --- |
| `Bridge/LibraryBridge.swift` | 1 | 默认参数 `LocalLibraryStore = LocalLibraryStore()` 在非隔离上下文调用 @MainActor 初始化器（模式 I：默认参数禁引隔离成员）。改为 `init(local: LocalLibraryStore? = nil)`，实例化挪进初始化器函数体（类为 @MainActor，体内在隔离域内）。 |
| `Command/CommandPaletteView.swift` | 5 | ① `PaletteCommand` 为 `private` 类型，被内部类 `commands`/`filtered` 属性引用致类型可见性泄漏（2 错）：结构体改为内部可见，属性与类型可见性一致。② 逃逸闭包内引用 `playback`/`env` 隐式缺 `self.`（3 错）：闭包内统一改 `self.playback` / `self.env`。 |
| `Models/Formatters.swift` | 4 | ① `Int(rounded: seconds)` 无此初始化器（1 错）：改 `Int(seconds.rounded())`。② `ByteCountFormatter.Units` 无 `.KB/.MB/.GB`，应为 `.useKB/.useMB/.useGB`（3 错）。 |
| `Pages/FavoritesView.swift` | 2 | `source.isLiked(song)` / `source.setLiked(song, liked:)` 缺参数标签（模式 I）：对照 Core `isLiked(song:)`、`setLiked(song:liked:)` 补为 `isLiked(song: song)`、`setLiked(song: song, liked: …)`。 |

**同类全查结果**：
- 参数标签：全分区 `source.` / `playback.` / 桥接调用逐一对照 Core 契约，除上述 2 处外无缺标签。
- 无效初始化器 / 枚举单元：无残留 `Int(rounded:)`、无残留 `.KB/.MB/.GB`；`GeneralCategory` / `NSShadow` / `Hasher.finalize()` / `serifSystemFont` 零命中。
- 隔离成员默认参数：除 `LibraryBridge` 外无其它默认参数调用 @MainActor 类型。
- 可见性泄漏：其余 `private` 视图/结构均仅在本文件内引用，未跨文件暴露类型。
- 配平复核：UI 38 + App 1 + 测试 3，bad=0（脚本 `out/check-balance.ps1`、`out/check-balance-app-tests.ps1`）。

**遗留**：本机 Windows 无 Xcode，类型检查 / 链接待统一编译环境；日志中 `Folia/Lyrics/`、`Folia/Mods/`、`Folia/Sources/`、`Folia/Visualizers/` 等模块报错不在本分区范围。

## 12. CI 修复记录 · round25（全量清单 `out/ci-fail-25-full.txt`）

本分区共 1 错，行为零改动，Core 冻结，未执行 git。

| 文件 | 错数 | 根因与修法 |
| --- | --- | --- |
| `App/FoliaApp.swift:19:14` | 1 | `struct FoliaApp: App` 的 `init()` 内 `Task { @MainActor in … }` 逃逸闭包直接引用 `playback` / `environment`，等价捕获 mutating 的结构体 `self`，编译器报「escaping closure captures mutating 'self' parameter」。修法：闭包前把两个引用类型实例提为局部 `let`（`playbackBridge` / `appEnv`），闭包只捕获局部引用，不再触达 `self`；Bootstrap 静态调用与装配顺序不变。 |

**同类全查**：
- 全分区 grep `mutating`：App 0 处、UI 0 处；其余 `Task` 闭包均位于 @MainActor 模型类或 View 非 mutating 的 body/回调上下文，不存在结构体 init 逃逸捕获 self。
- 配平复核：UI 38 + App 1 + 测试 3，bad=0（脚本 `out/check-balance.ps1`、`out/check-balance-app-tests.ps1`）。

**遗留**：本机 Windows 无 Xcode，类型检查 / 链接待统一编译环境；日志中 `Folia/Mods/`、`Folia/Playback/`、`Folia/Sources/`、`Folia/Visualizers/` 等模块报错不在本分区范围。

## 13. 测试 target 静态全审（UI / App 相关测试）

范围：`FoliaTests/UIFormattersTests.swift`、`UINavigationStateMachineTests.swift`、`UISettingsBindingTests.swift`；逐条对照 `Folia/UI`、`Folia/App`、`Folia/Core` 真实签名核实。

**审核结果：确认签名 / 类型错误 0 处，未改测试。**

- **参数标签**：`Song(source:id:title:artists:album:)`、`AppNavigationStore.select(_:)/push(_:)/pop()/popToRoot()/presentSettings()/toggleQueuePanel()/togglePalette()/openPlayer()/closePlayer()/hideChrome()/revealChrome()/toggleChrome()/resetToRoot()`、`SettingsStore.set(_:_:)/value(_:)/binding(_:)/reset(_:)` 标签与源码一致。
- **可选解包**：三文件无 `!` / `as!` / `try!`；`accuracy: 0.001` 入参为非可选 `Double`（`crossfadeSec` 键值类型 `Double`），无需兜底。
- **let/var**：测试内局部变量均为 `let`，无 var 误用。
- **import**：仅 `import XCTest` + `@testable import Folia`；不直接构造 SwiftUI View，无需 SwiftUI import。
- **MainActor 隔离**：`AppNavigationStore`、`SettingsStore` 为 @MainActor，两个对应测试类均标 `@MainActor`；无跨隔离域直接调用。
- **Binding 闭包签名**：`store.binding(AppSettings.reduceMotion)` 取 `Binding<Bool>`，`wrappedValue = true` 类型匹配；无闭包参数个数错配。
- **枚举成员**：`RepeatMode.off/.all/.one`、`DetailRoute.favorites/.recent`、`NavigationTab.search` 均存在；`AppSettings.showTranslation/sleepTimerMinutes/crossfadeSec/aiThemeEndpoint/reduceMotion/daylightTheme` 键均在 Core 声明。
- **配平复核**：测试目录 bad=0（脚本 `out/check-balance-app-tests.ps1`）。

**遗留**：本机 Windows 无 Xcode，测试执行与断言行为待统一编译环境；其它模块测试（Lyrics/Mods/Sources/Stage/Playback/Sync/Theme）不在本分区审核范围。

## 14. 应用图标硬验收（round32 IPA，2026-12-19）

回应真机反馈「图标不显示、资源库无法安装 Folia」。根因：旧包 `AppIcon.appiconset` 仅空槽位（无 filename/PNG），`Assets.car` 只有 AccentColor/LaunchBackground，Info.plist 无 CFBundleIcons。修复（commit 0efc95a）：补真 1024×1024 三态 PNG（AppIcon/AppIcon-Dark/AppIcon-Tinted）+ Contents.json 三 universal 槽。

round32（run 50418117989）出包解包硬验收（sha256 `ded718cb009bc7a58defa3c5c92dbf641af5f4d20245b482b3d64591e7116ca7`）：

| 验收项 | 结果 |
| --- | --- |
| Info.plist `CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName` | `AppIcon`✅（CFBundleIconFiles=[AppIcon60x60]） |
| Info.plist `CFBundleIcons~ipad.CFBundlePrimaryIcon.CFBundleIconName` | `AppIcon`✅（[AppIcon60x60,AppIcon76x76]） |
| Assets.car strings | 含 `AppIcon`/`AppIcon-Dark`/`AppIcon-Tinted` 三态✅ |
| Assets.car 体积 | 18536→54840 字节（图标已嵌入）✅ |
| 三张 PNG 尺寸 | 均 1024×1024（System.Drawing 实测）✅ |

注入机制：project.yml `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`，actool 编译资产目录时自动向二进制 Info.plist 注入 CFBundleIcons（源 Info.plist 无需手写）。ci-latest Release 已覆盖为该包。结论：图标资源与声明齐备，真机安装后图标应正常显示。

## 15. C 空壳 / 占位 UI 审计（2026-12-19）

范围：`Folia/UI/`、`Folia/App/`（登录流代理独占的 `SourceLoginSheet.swift` / `QRCodeView.swift` / `SourceRow` 所在文件、`SettingsView.swift` / `TransitionSettingsView.swift` 未触碰）。审计维度：未接线会话、占位 TextEditor、空按钮回调、TODO、只存不读设置、按钮无动作、半成品入口、错误被吞、夸大能力声明。

### 15.1 已修复（确证问题，行为零改动）

| # | 文件 | 问题 | 处置 |
| --- | --- | --- | --- |
| 1 | `Pages/PlaylistsView.swift` | 各音源 `userPlaylists()` 用 `try?` 吞错；全部失败时只显示「探索为空」空态，误导为无歌单。 | 模型改 `do/catch` 聚合 `anyError`；歌单为空且出错时切错误态（`HomeViewModel.message(for:)` 文案 + 重试按钮），与收藏页口径一致。 |
| 2 | `Pages/LibraryView.swift` | 歌单分段同样 `try?` 吞错；`errorMessage` 状态已声明但从不赋值。 | 模型聚合 `anyError` 并赋值 `errorMessage`；歌单空态前插错误态分支（重试 `load()`）。本地歌曲 / 专辑 / 歌手分段为本地数据，无远程错误。 |
| 3 | `Settings/VideoLayerSection.swift` | 视频 `copyItem` 失败被 `try?` 吞掉，仍把目标路径写进 `videoPath`（坏路径）。 | 改 `do/catch`：复制成功才写路径；失败置本地化错误提示（新增 `videoLayerImportFailed`），在按钮行下方橙色 caption 展示。 |
| 4 | `Settings/SyncSection.swift` | `SyncStatus.message` 已由同步服务下发，但 UI 只看 `connected/lastSyncAt`，错误消息被吞。 | 状态行下方补 `status.message` 展示（橙色 caption），非空才显示。 |

### 15.2 备案缺口（需他分区 / 后端补契约，UI 未越界改）

| # | 缺口 | 现状 | 归属 |
| --- | --- | --- | --- |
| A | ~~命令面板模组命令无执行入口~~ **已接线（2026-12-19）** | 原 `run` 闭包为空；Mods 代理补 `ModRuntime.executeCommand(commandID:)` 后，`CommandPaletteView` 闭包内将 `env.modRuntime` 向下转型为 `ModRuntime` 并按 `command.id`（`modId:localId`）执行；未注册/未激活由运行时静默忽略，参数表单暂未接线（空参执行）。 | 已归属 UI；后续命令参数表单待补。 |
| B | 搜索结果未上屏歌手 | `SearchPage.artists` 有数据，搜索 `Kind` 仅 song/album/playlist，无歌手结果分段。 | UI 半成品入口；待需求确认后补分段（未推测新增）。 |
| C | `LibraryBridge` 三个薄包装未被调用 | `userPlaylists(for:)` / `favoriteSongs(for:)` / `dailyRecommendations(for:)` 页面直连 `source`，包装方法死代码。 | UI 死代码，后续可清理，非用户面问题。 |
| D | 无 Core 契约的能力项未接入 | 扫码上报、转码兜底、播放失败自动跳过、轮洗随机、媒体缓存明细、输出设备手动切换、音源 clearData 等：UI 无对应入口，亦无后端契约。 | 维持现状，评估补或备案。 |

### 15.3 核查通过项（零命中）

- 空按钮回调：除 15.2-A 模组命令外，全分区无空 `{ }` 动作闭包（其余空闭包均为 `init` / `UIViewRepresentable.update`）。
- TODO / FIXME / 占位 TextEditor：零命中。
- 只存不读设置：`visualizerMode/audioQuality/crossfadeSec/videoLayerGlobal/syncServerURL/syncToken/activeSourceId/sleepTimerMinutes` 等均在对应页面有读取绑定；`modsEnabled/communityModsEnabled` 由模组运行时消费（后端）。
- 夸大 🔶 标注：对照 `docs/requirements-mapping.md`，UI 侧 G2 设置项对齐、B11 EQ、B12 缓存、B14 输出设备描述与实现一致，无 UI 夸大声明；模块级 🔶 待真机验证。
- 配平复核：UI 38 + App 1 + 测试 3，bad=0（脚本 `out/check-balance.ps1`、`out/check-balance-app-tests.ps1`）；文案键 missing=0（`out/check-localization.ps1`）。

**遗留**：本机 Windows 无 Xcode，类型检查 / 链接待统一编译环境；15.2 缺口 B/C/D 仍需对应分区补契约。

### 15.4 后续接线记录（缺口 A）

- **改动文件**：`Folia/UI/Command/CommandPaletteView.swift`（唯一）。
- **改动**：模组命令 `run` 空闭包 → `if let executor = self.env.modRuntime as? ModRuntime { executor.executeCommand(commandID: commandID) }`；`commandID` 取 `command.id`（`modId:localId`），循环内显式局部常量避免闭包捕获问题。
- **后端契约核对**：`ModRuntime`（`@MainActor final class ModRuntime: ModRuntimeProviding`）实现 `executeCommand(commandID: String)`：解析 `modId:localId`、定位已激活上下文、模组串行队列内调命令 run；未注册/未激活静默忽略。命令参数表单未接线，先空参执行。
- 配平复核 bad=0；未碰登录流 / `SettingsView` / 过渡代理独占文件，未改 Core，未执行 git。

## 16. round33 单测断言失败修复（2026-12-19）

### 16.1 失败用例

- `UIFormattersTests.testRateLabel`（`FoliaTests/UIFormattersTests.swift:27-32`）：源码 `rateLabel` 实际输出 `"1x"` / `"0.5x"` / `"2x"`，测试期望 `"1.00x"` / `"0.50x"` / `"2.00x"`（固定两位小数），另含 `rateLabel(99)` clamp 到 2.0 → `"2.00x"`。

### 16.2 根因判定（对照上游与需求文档核实，非推测）

- 源码 `Folia/UI/Models/Formatters.swift:40` 用 `String(format: "%.2gx", ...)`：`g` 为**有效数字**格式，尾随零被省略（1.0→"1"、0.5→"0.5"、2.0→"2"）；而同函数注释写明「保留两位小数」，格式符与注释自相矛盾。
- 测试期望为固定两位小数（含 clamp 用例），与源码注释口径一致；全分区仅 `ControlBar` 速率菜单与该测试调用 `rateLabel`，无其它口径冲突。
- 上游 `folia-major-upstream/src/` 检索（stores/components/player 相关目录）：无播放倍速/速率菜单与标签格式化实现，`"speed": "{{times}} 倍速"` 为 perfCheck 分析实时倍数文案，非播放速率 UI；`requirements-mapping.md` B5 仅列倍速能力项，未规定小数位。
- **结论**：错误一方是源码格式符（`%.2g` 误用），测试期望保持不变；修源码，不调整测试、不加假数据。

### 16.3 处置

- **改动文件**：`Folia/UI/Models/Formatters.swift`（唯一）。
- **改动**：`"%.2gx"` → `"%.2fx"`（固定两位小数，尾随零不省略）；注释补「固定两位，尾随零不省略」。
- **结果值核对**：`1→"1.00x"`、`0.5→"0.50x"`、`2→"2.00x"`、`99`（clamp 2.0）→`"2.00x"`；菜单预设 `0.5/0.75/1.0/1.25/1.5/2.0` 标签为 `0.50x/0.75x/1.00x/1.25x/1.50x/2.00x`，口径一致。
- 配平复核：UI 39 + App 1 + 测试 3，bad=0（`out/check-balance.ps1`、`out/check-balance-app-tests.ps1`）；无新增文案键（`out/check-localization.ps1`）。
- 约束遵守：未碰登录流 / `SettingsView` / `TransitionSettingsView` 等独占文件；Core 冻结未改；未执行 git；临时脚本仅落 `out\`。
- **遗留**：本机 Windows 无 Xcode，断言执行以 CI 为准；本轮未发现其它本分区失败用例。
