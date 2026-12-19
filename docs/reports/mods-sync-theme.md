# Folia iOS 模组运行时 / 同步服务 / AI 主题配色 — 交付报告

> 范围：`Folia/Mods/`、`Folia/Sync/`、`Folia/Theme/`、`FoliaTests/Mods*.swift`（及 Sync/Theme 既有测试文件）、本报告。
> 只读约束：`Folia/Core/` 契约未改动；未执行任何 git 操作。
> 部署目标：iOS 16.0 / Swift 5；除系统框架（JavaScriptCore、Compression、CoreImage、CoreGraphics、CoreText、CommonCrypto、AVFoundation）与后续接入的 FFmpeg 静态库外，未引入第三方库。

## 1. 交付文件清单

### 模组运行时 `Folia/Mods/`

| 文件 | 职责 |
| --- | --- |
| `ModManifestValidator.swift` | `mod.json` 清单解析校验：id 正则、入口穿越/绝对路径/盘符拒绝、权限白名单、`sources` 声明、`locales` 侧车；`Any ↔ JSONValue` 桥接 |
| `ZipArchive.swift` | 自写 ZIP 解析：EOCD → 中央目录 → 本地文件头；stored / deflate；路径穿越防护；无 CRC32 校验 |
| `ModStorageStore.swift` | 模组 KV 存储，标准 1 MiB / 音源 16 MiB 限额，持久化 `ApplicationSupport/Mods/<id>/storage.json` |
| `ModRegistry.swift` | 注册表集中登记（visualizer/background/layer/command/source），按 modId 摘除；命令模型导出 |
| `DOMMirror.swift` | DOM 镜像树（节点表 + 父子关系 + 样式/属性/类） |
| `ModRuntimeContext.swift` | 单模组 JSC 上下文：串行队列、模块系统（ESM 子集→CJS）、Promise 兜底、定时器、DOM 桥、i18n、注册表桥、net 桥、rpc 桥、ffmpeg 桥、帧监听、事件总线（类型校验/监听表/卸载 disposer/实验 opt-in）、卸载释放 |
| `ModRenderBridge.swift` | `ModVisualizerRenderer`（`VisualizerRendering` 实现，`styleID`/`styleDisplayName`/声明式设置面板）、`ModStageView`（CADisplayLink 驱动）、`ModMirrorRenderer`（CoreText 绘制镜像树） |
| `FFmpegBridge.swift` | 双路径媒体桥：`#if canImport(CFFmpeg)` 真 FFmpeg C API；`#else` AVFoundation 等效实现（探测 / 转码 / 抽帧） |
| `ModRuntime.swift` | `ModRuntimeProviding` 实现：扫描 / 安装 / 启停 / 卸载 / 注册表查询；状态持久化 `state.json` |
| `ModsBootstrap.swift` | `ModsBootstrap.bootstrap()` 装配 `AppEnvironment.shared.modRuntime` |

### 同步服务 `Folia/Sync/`

| 文件 | 职责 |
| --- | --- |
| `SyncModels.swift` | `SyncedSettingsRecord` / `SyncedDualTheme`（light + dark）/ `SyncedThemeRecord` / `SyncRemoteState` / `SyncThemeBucket` / `SyncThemeManifest` / `SyncLocalState` |
| `SyncClient.swift` | HTTP 端点客户端；Bearer 鉴权；记录编解码桥接 |
| `SyncService.swift` | `SyncServiceProviding` 实现：状态机、LWW 冲突裁决、断线指数退避重试、Keychain 凭据与历史明文迁移、本地状态持久化 |
| `SyncBootstrap.swift` | `SyncBootstrap.bootstrap()` 装配 `AppEnvironment.shared.sync` |

### AI 主题 `Folia/Theme/`

| 文件 | 职责 |
| --- | --- |
| `ColorPalette.swift` | OKLab 空间 k-means 取色（5 簇 / 8 轮）；双端主题兜底生成；`DualTheme` / `LabColor` |
| `ThemeCache.swift` | 主题缓存持久化 `ApplicationSupport/theme-cache.json` |
| `ThemeService.swift` | `ThemeProviding` 实现：缓存 → AI 代理接口 → 封面取色兜底；手动覆盖；日光/暗色按 `daylightTheme` 选端 |
| `ThemeBootstrap.swift` | `ThemeBootstrap.bootstrap()` 装配 `AppEnvironment.shared.themes` |

### 测试 `FoliaTests/`

| 文件 | 覆盖 |
| --- | --- |
| `ModsManifestTests.swift` | 合法清单、缺 id、非法 id、入口穿越、未知权限、folium 缺省与告警 |
| `ZipTestBuilder.swift` | 测试用 ZIP 构造器（stored / deflate，CRC 置 0） |
| `ModsZipTests.swift` | stored/deflate 往返、路径穿越拒绝、绝对路径拒绝、路径归一化 |
| `ModsStorageTests.swift` | 读写/存在/删除/键、标准 1 MiB 超限、音源 16 MiB 限额 |
| `SyncCodingTests.swift` | 设置记录 / 主题记录编解码往返、远端状态解码 |
| `ThemePaletteTests.swift` | 主色提取、兜底主题构造、默认主题字段 |

---

## 2. Folium API 支持矩阵

契约成员对照 `docs/folium/api.md` §FoliumClientApi（api.md:147-175）与注册表一览（api.md:193-209）。
状态含义：**支持**（已桥接真实实现）；**豁免/占位**（桥接存在但为受限或回退实现）；**未实现**（首版不提供，原因见备注）。

### 2.1 顶层成员

| 上游成员 | 状态 | iOS 实现位置 / 说明 |
| --- | --- | --- |
| `folium.modId` | 支持 | `ModRuntimeContext.installFoliaAPI()`，取 `manifest.id` |
| `folium.host` | 支持（静态值） | 宿主版本静态占位：`{ folium: { major: 2, minor: 2 }, folia: "0.1.0" }` |
| `folium.env` | 支持（静态值） | `{ context: "main" }` |
| `folium.log` (`info/warn/error`) | 支持 | 桥接 `__foliumLog` → `FoliaLog.info` |
| `folium.registries.visualizers` | 支持 | `__foliumRegister("visualizer", def)` → `.visualizer` |
| `folium.registries.backgrounds` | 支持 | `__foliumRegister("background", def)` → `.background` |
| `folium.registries.layers` | 支持 | 对应上游 `stageLayers`；`__foliumRegister("layer", def)` → `.layer` |
| `folium.registries.commands` | 支持 | `__foliumRegister("command", def)` → `.command`；命令模型 `id/label/keywords` |
| `folium.registries.sources` | 支持 | 音源类注册；`__foliumRegister("source", def)` → `.source` |
| `folium.registries.tunings` | 未实现 | 内置模式调参注册表，首版无对应宿主模式调参面 |
| `folium.registries.settingsSections` | 豁免/占位 | 模组声明式 `settings` 表单已按 `FoliumSetting` schema 渲染（number/text/boolean/select/color）；独立设置分区容器首版未登记 |
| `folium.registries.playerPanelTabs` | 未实现 | 播放器面板标签页，首版未桥接 |
| `folium.registries.homeTabs` | 未实现 | 首页导航整页，首版未桥接 |
| `folium.registries.progressButtons` | 未实现 | 进度条按钮槽位，首版未桥接 |
| `folium.registries.progressLayers` | 未实现 | 进度条轨道图层，首版未桥接 |
| `folium.registries.styles` | 未实现 | 模组 CSS 注入公开 part，首版未桥接 |
| `folium.storage.get/set/has/delete/keys` | 支持 | `ModStorageStore`；限额对齐上游（见 §3.3） |
| `folium.net.fetch` | 支持（受限） | 仅 http/https；方法白名单；超时/响应体限额对齐上游；需 `net.fetch` 权限（音源模组豁免）；无二进制 base64 响应模式、无会话分区 |
| `folium.rpc.on` | 豁免/占位 | 本地监听表可注册；跨模组/宿主 RPC 首版回退 `rpc-not-found`（iOS 无 Node 主入口进程） |
| `folium.rpc.call` | 豁免/占位 | Promise 直接 resolve `undefined`；无 Node 主入口可调用 |
| `folium.i18n.text/key` | 支持 | 读 `locales/<lang>.json` 侧车，点分段遍历，`{{param}}` 替换；缺键返回空串 |
| `folium.every(ms, fn)` | 支持 | `DispatchSourceTimer`，最低 16 ms；停用随上下文释放 |
| `folium.onDispose(fn)` | 支持 | 卸载时后进先出执行 dispose 函数 |
| `folium.events.on` | 支持（部分广播豁免） | 事件类型表对齐 `eventTypes.ts:32-57`；未知事件抛 `unknown-event:<type>`，实验事件未在 `mod.json` `experimental` 声明抛 `experimental-not-declared:<optin>`；返回 JS 闭包 disposer。已桥接宿主广播的事件与豁免清单见 §2.4 |
| `folium.ffmpeg.probe/transcode/extractFrame` | 支持（双路径真实现） | 平台能力桥（非上游客户端 API）；`canImport(CFFmpeg)` 走完整 FFmpeg C API 链路，`#else` 走 AVFoundation 等效实现；见 §4 |
| `folium.playback` | 未实现 | 播放状态与控制；依赖宿主播放会话，首版未桥接 |
| `folium.ui`（toast/panel/file/embed/icon） | 未实现 | 宿主 UI 服务，首版未桥接 |
| `folium.secrets` | 未实现 | 模组密钥字段；iOS 凭据走 Keychain，首版未开放模组 secret 读写 |
| `folium.lyrics` | 未实现 | 歌词辅助服务，首版未桥接 |
| `folium.theme`（getCurrent/fromColors/apply/release） | 未实现 | 模组覆盖主题写；首版主题服务由宿主 `ThemeService` 提供 |
| `folium.account` | 未实现 | 在线音源账号状态，首版未桥接 |
| `folium.omni` | 未实现 | 只读在线音源检索，首版未桥接 |
| `folium.equalizer` | 未实现 | 均衡器读写，首版未桥接 |
| `folium.visualizer` | 未实现 | 宿主歌词渲染质量/模式/调参/动感设置，首版未桥接 |
| `folium.sources`（Folium 2 音源服务） | 未实现 | 音源适配器能力协商；首版仅保留 manifest `sources` 声明与注册表位 |
| `folium.experimental` | 豁免/占位 | `mod.json` `experimental` 数组已解析并作为事件 opt-in 校验依据；`omni.hooks` 实验钩子管线首版不开放（未声明即抛 `experimental-not-declared`） |

### 2.2 注册表条目字段映射

| 上游条目 | 已读取字段 | 备注 |
| --- | --- | --- |
| VisualizerDef | `id`、`label`、`mount`、`settings`（声明式 schema）；`order`/`settingsPanel`/`hostLayers` 未消费 | 样式 id = `mod:<modId>:<localId>`；`styleDisplayName` 取 `label`（回退 `id`）；`mount` 由宿主在舞台视图装配时回调；`settings` 缺省返回 nil 面板 |
| CommandDef | `id`、`label`、`keywords` | `run` 执行结果首版未回显；命令面板查询注册表 |
| BackgroundDef | `id`、`mount` | 背景注册位保留；渲染经镜像树 |
| StageLayerDef / LayerDef | `id`、`mount` | 图层注册位保留 |
| SourceDef | `id`、`mount` | 音源注册位保留 |

### 2.3 不支持运行的模组类型（安装即标注豁免，不执行）

| 判定 | `unsupportedReason` | 依据 |
| --- | --- | --- |
| 仅 `main` 入口（无 `client`） | `node-entry-not-supported: 依赖 Node 主入口，iOS 暂不支持` | Node 子进程 / 文件 / 进程能力在 iOS 沙盒不可用 |
| `main` + `client` 并存 | `node-main-unavailable: Node 主入口不可用，仅运行客户端部分` | 仅执行客户端入口，main 能力不可用 |
| 既无 `client` 也无 `main` | `no-entry: 清单缺少 client/main 入口` | 不会运行 |

依赖 WebGL / PIXI / Babylon 等 WebGL 渲染栈的模组（上游样例如 52hz 视觉器）：其视觉层使用浏览器图形栈，JSC 无 DOM 渲染面与 GL 上下文，首版不支持；这类模组即使注册成功，DOM 镜像树绘制也仅覆盖文本/容器子集。

### 2.4 事件总线（`folium.events.on`）对照与豁免表

事件类型表与上游 `src/mods/folium/eventTypes.ts:32-57` 逐项一致；`ModRuntimeContext` 内建 `knownEventTypes`（22 个非实验）与 `experimentalEvents`（2 个 `omni.hooks` 实验事件）。`__foliumEventsOn` 校验通过后登记监听，返回 JS 闭包 disposer（内部回调原生卸载块，可重复调用安全）。

**已由宿主广播（真实现）**

| 事件 | 宿主来源 |
| --- | --- |
| `playback.songChanged` | `playback.snapshotPublisher`，歌曲 `uid` 去重 |
| `playback.stateChanged` | `playback.snapshotPublisher`，`isPlaying` 去重 |
| `lyrics.loaded` | `lyrics.lyricPublisher` |
| `theme.changed` | `themes.themePublisher` |

**豁免清单（类型已注册校验，宿主暂未广播；无空占位代码，原因如下）**

| 事件 | 豁免原因 |
| --- | --- |
| `playback.seeked` | Core 播放契约 `PlaybackControlling` 未暴露 seek 完成回调发布者；待播放引擎补 `seekPublisher` 后接入 |
| `app.viewChanged` | iOS 导航/页面路由状态未经契约暴露；无宿主视图切换发布者 |
| `visualizer.modeChanged` | 宿主模式切换发布者未在 `VisualizerRendering` 契约暴露 |
| `theme.overrideChanged` | 覆盖主题变更当前仅经 `themePublisher` 合并发出，未单独区分 override 来源 |
| `playback.likeChanged` / `volumeChanged` / `loopModeChanged` / `queueChanged` / `failed` | 对应字段/队列变更在 `PlaybackControlling` 契约中无独立发布者；需先补宿主状态流 |
| `account.changed` | 账号服务未桥接（见 §2.1 `folium.account` 未实现），无账号状态源 |
| `equalizer.changed` | 均衡器服务未桥接（`folium.equalizer` 未实现） |
| `visualizer.renderQualityChanged` / `tuningChanged` / `beatEffectsChanged` / `backgroundChanged` / `animationIntensityChanged` | 视觉器设置变更发布者未在契约暴露；调参持久化走 `VisualizerTuningStore.forStyle`，变更回传待接入 |
| `lyrics.transform`（钩子） | 需逐处理器修改同一歌词对象的流水线；当前歌词渲染链路未提供可变事件对象，钩子管线待实现 |
| `playback.beforePlay`（钩子） | 需在播放前拦截并可变修改播放参数；播放控制入口未提供拦截点 |
| `omni.lyricsResolved` / `omni.audioSourceResolved`（实验钩子） | 依赖音源适配器运行时与跨源解析管线；`omni.hooks` 实验通道首版不开放，未在 `mod.json` 声明时监听即抛 `experimental-not-declared` |

> 说明：以上事件在 iOS 侧不保留“空回调占位”；模组 `on` 注册/校验/卸载链路完整，待宿主对应发布者补齐后，只需在 `ModRuntime.subscribeHostEvents()` 增加绑定并 `broadcast`。

---

## 3. 模组运行时决议

### 3.1 模组视觉层形态决议

上游模组视觉层实际形态为 **DOM 语义**（`document.createElement`、`style.cssText`、`textContent`、`appendChild`，样例 `mods/sample-aurora-visualizer/client.mjs`），并非 Canvas 命令式绘制。
- 决议：JS 侧 DOM 操作经桥接同步到原生 `MirrorTree`；`ModMirrorRenderer` 用 CoreText / UIKit 按镜像树绘制。
- 已支持 CSS 子集：文本内容、`color`、`backgroundColor`、`fontSize`、`fontWeight`、`textShadow`、水平居中、纵向堆叠。
- 未支持：完整 flex/流式布局、背景渐变、边框/圆角/阴影盒、绝对定位、图片节点、CSS 动画/WebGL 画布。

### 3.2 ZIP 解析决议

- 结构：自写解析 End of Central Directory → 中央目录条目 → 本地文件头（`ZipArchive.swift`）；未引入第三方压缩库。
- 压缩方法：`0` stored 原样；`8` deflate 走系统 libz（`import CZlib`），裸 deflate `windowBits=-15`，与音源 `SourceCrypto.inflate` 同口径。
- 解码器选型：Compression 框架仅提供 LZ4/LZFSE/LZMA/ZLIB，其 ZLIB 解码器期望 zlib 包装流（2 字节头 + adler32 尾），而 ZIP 条目为裸 deflate（RFC 1951），口径不成立；故解析器改走 zlib `inflateInit2_(-15)`，测试构造器对应 `deflateInit2_(-15)` 产裸 deflate，保证往返一致。仓库内无 `COMPRESSION_DEFLATE`/`DEFLATE_RAW` 常量。
- 安全：条目名归一化后拒绝 `..`、绝对路径、盘符、反斜杠；目录条目过滤。
- 未做：CRC32 校验（解析器不校验，CRC 字段置 0；测试构造器同样置 0）。恶意/损坏归档由解压结果与落盘路径二次约束。
- 限制：不支持 ZIP64、加密归档、数据描述符（data descriptor）写法；注释区扫描上限 64 KB。

### 3.3 存储与网络限额（对齐上游 `foliumShared.json`）

| 项 | 标准模组 | 音源模组 | 上游出处 |
| --- | --- | --- | --- |
| 存储上限 | 1,048,576 字节（1 MiB） | 16,777,216 字节（16 MiB） | `foliumShared.json:25`、`:31` |
| net.fetch 默认超时 | 15,000 ms | 15,000 ms | `foliumShared.json:24`、`:30` |
| net.fetch 超时上限 | 60,000 ms | 不限 | `foliumShared.json:24`、`:30` |
| net.fetch 响应体上限 | 5,242,880 字节（5 MiB） | 不限 | `foliumShared.json:24`、`:30` |

权限白名单（`ModManifestValidator.knownPermissions`）对齐 `foliumShared.json:37-74`：`filesystem.data`、`playback.read/control/queue`、`equalizer.control`、`visualizer.renderQuality/mode/tuning/beatEffects/background/animationIntensity`、`theme.write`、`render.export`、`net.fetch`、`net.embed`、`stageLayers`、`platform.netease.read/write`。

### 3.4 线程与内存决议

- 每模组独占一个 `JSContext` 与一条串行 `DispatchQueue`；JS 执行、定时器回调、网络回调、帧回调全部回到该队列，保证 JSContext 不被并发触碰（JSC 非线程安全）。
- 卸载顺序：disposers（后进先出）→ 定时器取消 → rpc/帧监听清空 → 注册表摘除 → 释放 context。
- 模块系统：ESM 子集正则转 CJS（`import default`、`import {a,b}`、`export default`、`export const/function`、`export {a,b}`）；`__foliumDefine/__foliumRequire` 注入；Promise 兜底 polyfill 注入 JSC。

---

## 4. FFmpeg 桥接决议（双路径）

`FFmpegBridge.swift` 两条路径均为真实现，按 `canImport(CFFmpeg)` 切换：

| 能力 | `#if canImport(CFFmpeg)`（设备 SDK 接入静态库后） | `#else`（模拟器 / 无产物环境） |
| --- | --- | --- |
| 探测 probe | `avformat_open_input` → `avformat_find_stream_info` → `av_find_best_stream` 读流类型/宽高/时长/码率 | `AVAsset.load(.duration/.tracks/.bitrate)`；`AVAssetTrack.naturalSize` |
| 转码 transcode | 解复用 → 解码（`avcodec_alloc_context3`/`avcodec_parameters_to_context`/`avcodec_open2`）→ 音频 `swr` 重采样、视频 `sws` 缩放 → MPEG4 视频 + AAC 音频编码 → `avformat_new_stream`/`avformat_write_header`/`av_interleaved_write_frame`/`av_write_trailer` 复用；含解码器/编码器冲刷循环 | `AVAssetExportSession`，Highest/Medium/Low 预设映射，输出 MP4，`shouldOptimizeForNetworkUse` |
| 抽帧 extractFrame | 定位帧 → `sws_scale` 转 RGB24 → MJPEG 编码器出 JPEG 字节落盘到 `Caches/Frames/` | `AVAssetImageGenerator`，`appliesPreferredTrackTransform`，零容差定位，写 JPEG 到 `Caches/Frames/` |

- 静态库来源：CI `scripts/build-ffmpeg-ios.sh` 构建 FFmpeg 7.1.1 arm64 静态库（LGPL，禁 network/avdevice/securetransport/videotoolbox/audiotoolbox）；`CFFmpeg` modulemap 暴露 `avformat/avcodec/avutil/opt/imgutils/channel_layout/swresample/swscale/avfilter/buffersrc/buffersink` 头。
- 仓库不带二进制；FFmpeg 静态库与 modulemap 由 CI 在设备 SDK 接入（`project.yml` 已预留 `SWIFT_INCLUDE_PATHS` / `HEADER_SEARCH_PATHS` / `LIBRARY_SEARCH_PATHS`，仅 `iphoneos*`）。
- JS 侧暴露 `folium.ffmpeg.probe/transcode/extractFrame`，Promise 回调 `{ ok, result }`；失败回 `{ ok:false, error }`。
- 注意：上游客户端 API 无 `folium.ffmpeg`；该桥是 iOS 平台能力扩展，上游渲染导出（`render.export` 权限、`api.render.exportVideo`）属 main 入口能力，首版未桥接。

### 4.1 FFmpeg 路径编译期待复核风险（静态扫描未编译）

本机 Windows 无 Swift 编译器，以下 FFI 点需首编确认：
- C 宏常量（`AV_TIME_BASE`/`AV_NOPTS_VALUE`/`AVIO_FLAG_WRITE`/`SWS_BILINEAR`/`AVFMT_NOFILE`）不被 Swift 导入，已按 7.1.1 头文件定义替换为数值字面量并在代码内注释；
- `AVChannelLayout`（7.1 新字段，旧 `channel_layout` 废弃）按 `ch_layout` 字段经 `av_channel_layout_default`/`swr_alloc_set_opts2` 操作；音频重采样输出帧的 `ch_layout` 为结构体拷贝，需确认无双重释放；
- AAC 输出 `sample_fmt` 取编码器首选格式，回退 `AV_SAMPLE_FMT_FLTP`；`codec.pointee.sample_fmts` 为可选指针；
- `av_packet_alloc()`/`av_frame_alloc()` 返回可选指针，分配/释放成对；`avcodec_receive_packet` 以返回值非 0 判定 EAGAIN/EOF；
- 编码参数：视频 MPEG4、25 fps、2 Mbps；音频 AAC、128 kbps、双声道；码率/采样率可经 options 覆盖。


---

## 5. 同步协议端点对照

上游服务：`sync-server/src/app.ts`（Hono，Bearer 鉴权，`app.ts:320-323`）。协议 schemaVersion = 1（`app.ts:23`），主题桶数 256（`app.ts:24`）。

| 上游端点（方法 + 路径） | 上游位置 | iOS `SyncClient` 方法 | 说明 |
| --- | --- | --- | --- |
| `GET /health` | `app.ts:316` | `health()` | 连通性探测，返回 `{ ok, schemaVersion, backend }` |
| `GET /state` | `app.ts:326` | `remoteState()` | 远端设置/主题时间戳与主题计数 |
| `GET /settings` | `app.ts:342` | `getSettings()` | 拉取外观设置记录；空返回 `nil` |
| `PUT /settings` | `app.ts:352` | `putSettings(_:)` | 推送设置记录；服务端校验 `schemaVersion` / `updatedAt` / `data` |
| `GET /themes/manifest` | `app.ts:350` | `themeManifest()` | 桶摘要（bucketId/count/hash/updatedAt） |
| `POST /themes/get` | `app.ts:373` | `getThemes(fingerprints:)` | 请求体 `{ fingerprints: [] }`，响应 `{ themes: [] }` |
| `POST /themes/put` | `app.ts:388` | `putThemes(_:)` | 请求体 `{ themes: [] }` |
| `POST /themes/bucket` | `app.ts:476` | `getThemes(bucketIds:)` | 按桶 id 批量拉取；单次上限 32 桶（`MAX_THEME_BUCKET_REQUEST_SIZE=32`），清单桶分 32 一批 |
| `POST /themes/list` | `app.ts:496` | `listThemes(cursor:limit:)` | 游标分页全量拉取；响应 `{ themes, cursor }`，`cursor` 为末条指纹或 `null` |

### 5.1 鉴权与冲突裁决

- 鉴权：`Authorization: Bearer <token>`（上游 `app.ts:322`；客户端 `SyncClient.authenticatedHeaders()`）。
- 凭据：服务器 URL 存 `AppSettings.syncServerURL`；token 存 Keychain（`sync.token`），SettingsStore 不留明文。启动时迁移历史明文 `AppSettings.syncToken` 到 Keychain 并清除明文（`SyncService.migrateLegacyToken()`）。
- 冲突：后写赢（LWW）。服务端仅在 `excluded.updated_at >= settings.updated_at` 时写入（设置 `app.ts:364`；主题 `app.ts:423`）；客户端拉取只接受时间戳更新于本地的记录（`SyncService.isNewer(_:than:)`）。
- 重试：`syncNow()` 最多 3 次，指数退避 1s / 2s；失败后状态置断连并保留最后成功时间戳。
- 本地持久化：`ApplicationSupport/sync-state.json`（设置时间戳、主题记录表）。

### 5.2 已桥接设置字段映射

上游 `SyncedVisualSettings`（`src/services/sync/syncTypes.ts:27-76`、`settingsSnapshot.ts:33-82`）字段集很大；首版桥接子集，本地键 → 远端键：

| 本地设置 | 远端 `data` 键 | 上游出处 |
| --- | --- | --- |
| `visualizerMode` | `visualizerMode` | `settingsSnapshot.ts:35` |
| `showTranslation` | `showSubtitleTranslation` | `settingsSnapshot.ts:42`、`:113` |
| `showRomanization` | `showRomanization`（本地扩展键，上游无对应） | — |
| `lyricsFontScale` | `lyricsFontScale` | `settingsSnapshot.ts:48` |
| `daylightTheme` | 本地扩展键（上游为 `followSystemTheme` 体系，未桥接） | — |
| `reduceMotion` | 本地扩展键（上游无对应） | — |

未桥接的上游字段：背景模式/不透明度、字幕内容模式/布局/背景、字体样式/字重/族系、视觉器调参包、各模式冻结调参、智能动感、URL 背景列表、首页布局等（`settingsSnapshot.ts:36-81` 全量清单）。

### 5.3 同步记录结构对照

| 上游类型 | 上游字段 | iOS 模型 |
| --- | --- | --- |
| `SyncedSettingsRecord`（`syncTypes.ts:78-82`） | `schemaVersion: number`、`updatedAt: string`、`data: SyncedVisualSettings` | `SyncedSettingsRecord`（`data: [String: JSONValue]`） |
| `SyncedThemeRecord`（`syncTypes.ts:84-89`） | `fingerprint`、`theme: DualTheme`（light + dark）、`updatedAt`、`source: manual/auto/fallback/edited` | `SyncedThemeRecord`（`theme: SyncedDualTheme`，双端 `Theme`） |

主题记录 `theme` 为双端 `DualTheme`（light + dark），与上游 `types.ts:147-150` 一致；`SyncService.applyThemes` 按 `updatedAt` LWW 裁决，仅接受时间戳更新于本地的记录。


---

## 6. AI 主题配色接口对照

### 6.1 请求 / 响应字段

上游 Web 路由：`src/services/aiText.ts:41-42`（gemini `/api/generate-theme`、openai `/api/generate-theme_openai`）；请求构造 `aiText.ts:79-85`。

| 上游字段 | 出处 | iOS `ThemeService.fetchAITheme` |
| --- | --- | --- |
| 请求体 `lyricsText` | `api-ts/generate-theme.ts:69` | 取 `AppEnvironment.shared.lyrics?.lyric.lines.map(\.fullText).joined("\n")` 并 trim；纯音乐（`song.pureMusic ?? false`）用 `songTitle` 代替；空文本返回 nil；按服务端 `slice(0,2000)`（`:85`）截断 2000 字符 |
| 请求体 `isPureMusic` | `generate-theme.ts:69` | `song.pureMusic ?? false` |
| 请求体 `songTitle` | `generate-theme.ts:69` | `song.title` |
| 响应 `light` 对象 | `generate-theme.ts:103-131` | `parseTheme(lightDict, fallbackName:)` |
| 响应 `dark` 对象 | `generate-theme.ts:133-160` | `parseTheme(darkDict, fallbackName:)` |
| 主题 `name` | `generate-theme.ts:107`、`:137` | `Theme.name` |
| `backgroundColor` | `:109`、`:139` | `Theme.backgroundColor` |
| `primaryColor` | `:110`、`:140` | `Theme.primaryColor` |
| `accentColor` | `:111`、`:141` | `Theme.accentColor` |
| `secondaryColor` | `:112`、`:142` | `Theme.secondaryColor` |
| `description` | `:108`、`:138` | `Theme.description` |
| `wordColors[{word,color}]` | `:113-124`、`:143-154` | `Theme.WordColor(word:color:)` |
| `lyricsIcons[]` | `:125-129`、`:155-159` | `Theme.lyricsIcons` |
| 固定 `provider` | `generate-theme.ts:177-180` | `parseTheme` 回写 `theme.provider = dict["provider"] ?? "AI"`；Gemini 路由固定 `Google Gemini`，OpenAI 兼容路由固定 `OpenAI Compatible` |

端点解析：`AppSettings.aiThemeEndpoint` 非空则用配置值；缺省回退公开代理 `https://folia-site.cielaniska.top/api/generate-theme`（上游 Web 路由相对路径 `/api/generate-theme`，部署基址 `folia-site.cielaniska.top`，见 `aiText.ts:41` 与站点文档链接）。

### 6.2 主题加载链（缓存 → AI → 封面兜底）

上游加载链见 `src/hooks/useThemeController.ts`：缓存恢复（`:600-649`）→ AI 生成（`:732-747`）→ 封面取色兜底（`:659-660`）。

| 阶段 | 上游出处 | iOS 实现 |
| --- | --- | --- |
| 本地缓存命中 | `themeCache.ts:16`（`dual_theme_<key>`）、`:21`（`theme_<key>` 旧版） | `ThemeCache.entry(for:)`；持久化 `theme-cache.json`；指纹取 `song.uid`，回退 `title|artistNames` 哈希 |
| AI 代理接口 | `useThemeController.ts:744-747`；`aiText.ts:79-85` | `ThemeService.loadTheme(for:)` 第二步；失败回落兜底 |
| 封面取色兜底 | `useThemeController.ts:659`（`extractColors(coverUrl, 5)`）；`colorExtractor.ts:87`（加权 k-means）；`coverPaletteAnalysis.ts:122` | `ColorPalette.extract(from:)`：32×32 采样 → OKLab → 5 簇 / 8 轮 k-means；`ColorPalette.theme(from:name:)` 生成双端主题 |
| 手动覆盖 | 上游主题覆盖体系 | `ThemeService.setOverride(_:)`，覆盖优先于缓存/AI/兜底 |
| 日光/暗色选择 | 上游 `isDaylight` 选端 | `AppSettings.daylightTheme`：`true`=浅色，`false`=暗色；`followSystemTheme` 为独立体系，首版未桥接 |

### 6.3 兜底调色算法

- 色彩空间：sRGB → 线性化 → OKLab（`ColorPalette.okLab` / `oklabToRgb`，矩阵对齐上游 OKLab 实现）。
- 聚类：k-means 初始化取均匀样本，8 轮迭代；簇按人群占比排序；背景取亮度极端簇，强调色取饱和度最高簇，次要色取次大簇。
- 无封面 / 取色失败：返回内置浅色/深色兜底主题（`ColorPalette.theme(from: [], name:)`）。
- 与上游差异：上游封面取色为 50×50 像素 + 分箱加权 k-means++ 播种；iOS 首版为 32×32 像素 + 均匀播种 k-means，簇数 5、轮次 8；色相/人群规则对齐上游 `coverPaletteAnalysis.ts` 的亮度/饱和度/灰簇地板思路。

---

## 7. 验证方式

### 7.1 已执行的静态自查

- 括号/花括号/方括号配平扫描：先剥离 Swift 字符串字面量与注释再计数（`ModRuntimeContext.swift` 正则字面量内括号仍有少量计数噪声，代码本体已逐行核对）；本轮改动文件配平结果：paren/brace/bracket 差值均为 0。
- 契约类型/方法名逐项对照 `Folia/Core/`：`ModRuntimeProviding`、`SyncServiceProviding`、`ThemeProviding`、`InstalledMod`、`ModManifest`、`ModCommand`、`SyncStatus`、`Theme`、`Song`、`VisualizerRendering`、`VisualizerTuningStore.forStyle`、`HTTPSession/HTTPPool`、`AppPaths`、`Keychain`、`AppSettings`、`JSONValue`。
- 发布者均按契约暴露 `AnyPublisher`（内部 `PassthroughSubject` + `eraseToAnyPublisher()`）。

### 7.2 单测覆盖（`FoliaTests/`）

| 测试文件 | 用例 |
| --- | --- |
| `ModsManifestTests.swift` | 合法清单解析、缺 id 抛错、非法 id 抛错、入口穿越拒绝、未知权限拒绝、folium 缺省产生告警 |
| `ModsZipTests.swift` | stored/deflate 往返解压、`../` 穿越拒绝、绝对路径/`a/../../b` 拒绝、`.` 段归一化 |
| `ModsStorageTests.swift` | 读写/存在/删除/键枚举、标准 1 MiB 超限抛错、音源 16 MiB 限额 |
| `SyncCodingTests.swift` | 设置记录 / 双端主题记录（`SyncedDualTheme` light+dark）JSON 编解码往返、远端状态 null 字段解码 |
| `ThemePaletteTests.swift` | 纯色封面主色提取方向、空色板兜底双端主题、默认主题字段非空 |

### 7.3 未执行的验证（环境限制）

- 本机为 Windows，无 Xcode/Swift 编译器，**未做真实编译与单元测试运行**；以上测试需在 macOS + Xcode 环境 `xcodebuild test` 验证。
- 真机/模拟器未跑：模组 JS 执行、DOM 桥渲染、网络桥、媒体桥、同步收发、AI 主题请求均需在 iOS 运行环境联调。
- 编译期需复核的风险点（静态扫描未发现断言错误，留待首编确认）：
  - `JSValue` 各初始化器在当前 SDK 的 Swift 签名（`object:/bool:/int32:/undefinedIn:`）；
  - `JSContext` 内 `undefined`/`null` 取值与 `objectForKeyedSubscript` 行为；
  - `AVAssetImageGenerator.image(at:)` 异步结果字段；
  - FFmpeg C API 桥接：宏常量替换值、`AVChannelLayout` 结构拷贝/释放、编码器 `sample_fmt` 可选指针、packet/frame 分配释放配对（明细见 §4.1）；
  - 测试内 `ModStorageStore` 写入 `AppPaths.mods/<id>/storage.json`，模拟器沙盒可写。

---

## 8. 已知限制与决议摘要

### 8.1 已知限制

1. **视觉器模式占位**：`VisualizerRendering.mode` 契约枚举仅 fume/classic/cadenza/partita/diorama/pendolo，无模组用例位；模组渲染器 `mode` 以 `.classic` 占位，真实身份以 `styleID="mod:<modId>:<localId>"` 与 `styleDisplayName` 为准；声明式 `settings` 表单已渲染，无 `settings` 时面板返回 `nil`。
2. **CSS 渲染子集**：仅文本/颜色/字号/字重/阴影/居中/纵向堆叠；无完整布局引擎、渐变、边框、图片、动画。
3. **渲染栈不兼容**：WebGL/PIXI/Babylon 类模组首版不支持；上游导出窗口不生效的注册表（settingsSections 等）在 iOS 同样不登记。
4. **RPC 回退**：无 Node 主入口进程，跨模组/宿主 RPC 首版回退 not-found；同模组内监听表可注册。
5. **同步字段子集**：外观设置仅桥接 §5.2 字段；主题记录已打包双端 `DualTheme`；`/themes/bucket`、`/themes/list` 已桥接（清单桶批量 + 游标分页）。
6. **AI 入参**：`lyricsText` 取真实歌词行 `fullText` 拼接（纯音乐用标题），2000 字符截断；`provider` 已按响应回写。
7. **FFmpeg**：真 FFmpeg 路径已按完整 avformat/avcodec/swr/sws 链路实现；本机未编译，FFI 风险点见 §4.1，设备外环境走 AVFoundation 等效实现。
8. **模组种类标注**：安装扫描阶段 `kinds` 仅标注 source/other；视觉类条目在激活后由注册表即时查询（`modVisualizerRenderer(id:)` / `modCommands()`）。
9. **未桥接的上游服务**：playback 控制、ui、secrets、lyrics 辅助、theme 写覆盖、account、omni、equalizer、visualizer 设置、音源适配器协商；事件总线仅 §2.4 所列 4 个通知事件已广播，其余按豁免表待宿主发布者补齐；`omni.hooks` 实验通道首版不开放。
10. **ZIP 限制**：不校验 CRC32；不支持 ZIP64 / 加密归档 / data descriptor。

### 8.2 关键决议

- 运行时：单模组 JSC 单队列隔离；卸载 disposer → 定时器 → 监听 → 注册表 → 释放 context；ESM 子集转 CJS，Promise 兜底 polyfill。
- 渲染：上游 DOM 语义 → 原生镜像树 + CoreText 绘制；不引入浏览器内核或 WebView。
- 压缩：自写 ZIP 解析 + 系统 libz 裸 deflate（`windowBits=-15`，CZlib 桥）；不引第三方压缩库。
- 媒体：FFmpeg/AVFoundation 双路径，CI 接入静态库后切换真 FFmpeg。
- 同步：Bearer + Keychain 存 token；LWW 后写赢；本地状态持久化；历史明文 token 自动迁移。
- 主题：缓存 → AI 代理 → 封面 OKLab k-means 兜底；手动覆盖优先；日光/暗色按本地 `daylightTheme` 选端。

## 9. CI 修复记录

### 9.1 ci-fail-5（2026-12-18，Release-iphoneos）

分区内仅 1 条编译错误，行为不变，仅修编译：

| 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| `Folia/Theme/ThemeService.swift` | 169:30 | `value of type 'Hasher' has no member 'hashValue'`（`Hasher` 无 `hashValue` 成员） | 改用 `hasher.finalize()`（返回 `UInt64`），`String(hasher.finalize())`；缓存键语义不变：同一 `title|artistNames` 基础串哈希结果一致 |

- 配平自查：`ThemeService.swift` 剥离字符串/注释后括号/花括号/方括号差值均为 0。
- 同文件 `:72` 冗余 nil 合并非可选告警（`(isPureMusic ? songTitle : allLyrics) ?? allLyrics`，右侧永不使用）已在 §10 模式清扫中删除冗余 `?? allLyrics`，空串 guard 判定保留。
- 日志中其余错误均位于分区外（Visualizers/Stage、Visualizers/Shared、Lyrics、UI、Sources 等），不在本轮修复范围。

---

## 10. 模式清扫（round13 push 前静态扫描）

分区：`Folia/Mods/`、`Folia/Sync/`、`Folia/Theme/`、`FoliaTests/` 中模组/同步/主题相关测试。按已知错误模式清单 A–K 逐条 grep 全分区；命中即修，零命中写明「已查无」。行为不变，仅修编译；`Core/` 冻结，未执行 git 操作。

### 10.1 逐模式命中 / 修复清单

| 模式 | 结论 | 明细 |
| --- | --- | --- |
| **A** 声明唯一 / `?? throw` / `public open` / `: @MainActor` 继承属性 | 已查无 | 分区无 `open class`/`public open` 重写；无 `?? throw` 写法；无类继承标注 `: @MainActor`；@MainActor 类的属性隔离由类级标注承载。 |
| **B** 裸正则 `/.../`（含 `/` 用 `#/.../#`） | 已查无 | 分区正则均为 String 模式；`ModRuntimeContext.transformESM` 6 条 ESM→CJS 转换均传 `.regularExpression` 选项，无裸正则字面量。 |
| **C** 超长 OR 链 / 带类型标注闭包签名加括号 / `reduce(nil)` | 已查无 | 分区无超长 OR 链；闭包签名无需括号；`reduce` 均为初值非可选形式。 |
| **D** 非可选禁 `!` / `String?` 补 `?? ""` / 需变异 `guard var` | 命中并修 | ① `ThemePaletteTests.swift:18` `colors.first!` → `guard let dominant = colors.first else { XCTFail(); return }`。② `ModManifestValidator.swift:87` 静态正则 `try! NSRegularExpression`（强制解包）→ 移除正则，手写字符集判定 `isValidId(_:)`：首字符字母数字，其余字母数字/`.`/`_`/`-`，与原 `^[a-zA-Z0-9][a-zA-Z0-9._-]*$` 等价；调用点同步替换。③ `FFmpegBridge.swift` 4 处 `streams[i]!`（probe、transcode、openBestDecoder）→ `guard let` 跳过 / 返回 -1。④ `SyncClient.swift:70` `records.map { try? recordToAny($0) }` 元素为可选 → 改 `compactMap { try? recordToAny($0) }`，失败记录丢弃而非编码成 NSNull。 |
| **E** `z_stream` / `inflateInit2_` 四参 / `compression_decode_buffer` 解包 / Compression 常量合法性 / `CCCryptorCreateWithMode` / `CC_LONG` | 命中并修 | ① `ZipArchive.swift` 原 `compression_decode_buffer(..., COMPRESSION_ZLIB)`：Compression 框架仅 LZ4/LZFSE/LZMA/ZLIB，ZLIB 解码器期望 zlib 包装流（2 字节头），而 ZIP 条目为裸 deflate，口径不成立。改 `import CZlib`：`inflateInit2_($0, -15, zlibVersion(), Int32(MemoryLayout<z_stream>.size))`，与 `SourceCrypto.inflate` 同口径；`Bytef`/`uInt`/`Z_OK`/`Z_STREAM_END` 沿用音源桥。② `ZipTestBuilder.swift` 原 `compression_encode_buffer(..., COMPRESSION_ZLIB)` 与解析器裸 deflate 口径不一致 → 改 `deflateInit2_($0, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, zlibVersion(), Int32(MemoryLayout<z_stream>.size))` 产裸 deflate，保证 `ModsZipTests` 往返通过。③ `FFmpegBridge.swift` 全部 `avcodec_alloc_context3`/`av_frame_alloc`/`av_packet_alloc` 返回可选指针：分配点补 `guard let`；frame/packet 用可选 `var` + `defer free`，解包后再访问 `pointee`；`avcodec_receive_packet` 以返回值非 0 判定 EAGAIN/EOF。已查无：`CCCryptorCreateWithMode`、`CC_LONG`、LZ4/LZFSE/LZMA 误用；无 `COMPRESSION_DEFLATE`/`DEFLATE_RAW` 常量引用。 |
| **F** `Hasher.finalize()` / `Swift.min/max` / `CGAffineTransform(scaleX:y:)` | 命中并复核 | `ThemeService.swift:169` 已用 `hasher.finalize()`（round12 修复，本轮复核无 `hashValue` 误用）；分区其余 `min/max` 均 Swift 标准库；无 `CGAffineTransform` 缩放误用。 |
| **G** 新 API availability 标注 | 已查无 | 分区未使用需 `@available` 标注的新 API。 |
| **H** `MainActor.run` 闭包补 `try/try await` / `nonisolated` 引 @MainActor 补标注 / JSContext 回调隔离 | 命中并修 | `ModRuntimeContext` 网络/FFmpeg 异步完成回调在 `try await` 之后于非队列线程触碰 JSContext；新增 `hopToQueue(_:)` 跳回模组串行队列，`resolveCall`/`rejectCall` 统一经队列回调；`net.fetch` 与 ffmpeg probe/transcode/extract 三处 resolve 改走 `resolveCall`。定时器块已绑 `self.queue`、帧监听已 `queue.async`，隔离成立。已查无：`MainActor.run` 闭包内缺 `try/try await`；`nonisolated` 方法直引 @MainActor 类型。 |
| **I** 嵌套类型全限定 / 缺 import / 全局函数遮蔽 / 元组 Equatable / `self.` 解遮蔽 / 参数标签 / 默认参数禁引 internal 静态 | 已查无 | 分区无嵌套类型未全限定；`CZlib`/`CFFmpeg` 条件导入齐备；无全局函数遮蔽；无元组手写 `==` 需求；无参数标签/默认参数遮蔽问题。 |
| **J** 嵌套括号配平 / `guard !text.isEmpty` | 命中并修 | `ModManifestValidator` 正则移除后调用点同步改 `isValidId(id)`；`ThemeService.swift:72` 冗余 `?? allLyrics`（两侧均非可选，右侧永不使用）删除，空串 `guard` 判定保留。其余 `guard !isEmpty` 齐备。 |
| **K** 括号配平自查 | 已通过 | 本轮改动 8 文件：`ZipArchive.swift`、`FFmpegBridge.swift`、`ModRuntimeContext.swift`、`ModManifestValidator.swift`、`SyncClient.swift`、`ThemeService.swift`、`ZipTestBuilder.swift`、`ThemePaletteTests.swift`；剥离字符串/注释后 paren/brace/bracket 差值均为 0（脚本 `out/balance.py`、`out/check_paren.py`）。 |

### 10.2 风险与未决

- FFmpeg C API 路径仅在设备 SDK 接入静态库后编译；本机 Windows 无 Swift 编译器，FFI 风险点（宏常量、`AVChannelLayout` 拷贝/释放、编码器 `sample_fmt` 可选指针、packet/frame 分配释放配对）延续 §4.1，待首编确认。
- `FFmpegBridge.swift` 的 `#if canImport(CFFmpeg)` 双路径静态对齐完成；`#else` AVFoundation 等效实现未改动。
- 分区外 CI 错误（Visualizers/Stage、Visualizers/Shared、Lyrics、UI、Sources 等）不在本轮范围，未越界修改。

---

## 11. CI 修复记录（round14，run 50379848184，日志 `out/ci-fail-14.log`）

### 11.1 分区内编译错误（1 条，行为不变，仅修编译）

| 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| `Folia/Mods/ZipArchive.swift` | 148:43 | `cannot assign UnsafePointer<Bytef> to UnsafeMutablePointer<Bytef>`：`z_stream.next_out` 类型为 `UnsafeMutablePointer<Bytef>!`，原从 `chunk.withUnsafeBytes` 取不可变基址直接赋值，类型不匹配 | 输出缓冲改用 `chunk.withUnsafeMutableBytes({ $0.baseAddress })`，`assumingMemoryBound(to: Bytef.self)` 得到 `UnsafeMutablePointer<Bytef>` 直赋 `next_out`，与音源 `SourceCrypto.inflate:113-114` 同口径；`next_in` 沿用 `UnsafeMutablePointer<Bytef>(mutating: srcBase)`（只读入参，SourceCrypto:107 同形） |

### 11.2 同类模式全分区清扫

- **z_stream 字段赋值点（`next_in`/`next_out`/`avail_in`/`avail_out`）**：分区内仅 `ZipArchive.swift` 一处；`Sync/`、`Theme/` 已查无。
  - `ZipTestBuilder.swift`（模组 ZIP 往返测试）`next_out` 原为 `dst.withUnsafeBytes` 不可变基址直赋，与解析器同口径一并改为 `dst.withUnsafeMutableBytes` 取可变基址；`next_in` 保持 `mutating` 包装。
- **FFmpegBridge `av_*` 指针赋值核对**：全部分配器（`avcodec_alloc_context3`/`av_frame_alloc`/`av_packet_alloc`）返回 `UnsafeMutablePointer<...>?`，分配点 `guard let` 解包；`codec` 为 `UnsafePointer<AVCodec>?`，传入 `avcodec_alloc_context3`/`av_find_best_stream` 参数形态匹配；`&` 传递均为 inout 可选指针；未发现不可变指针赋可变指针的同类错误。
- **模式 P（本地符号遮蔽 C 函数）**：本地方法与 libz C 函数同名会让循环内 `inflate($0)`/`deflate(...)` 被解析成本地方法导致类型错。分区核对结果：
  - `ZipArchive.swift` 本地方法 `inflate(raw:expected:)` 与 C `inflate` 同名 → 改名 `inflateStream(raw:expected:)`，调用点同步；方法体内 `inflate($0)`/`inflateEnd($0)` 解析到 CZlib 符号。
  - `ZipTestBuilder.swift` 本地方法 `deflate(_:)` 与 C `deflate` 同名 → 改名 `deflateStream(_:)`，调用点同步；方法体内 `deflate($0, Z_FINISH)`/`deflateEnd($0)` 解析到 CZlib 符号。
  - 其余分区方法（`ffmpegProbe`/`ffmpegTranscode`/`ffmpegExtractFrame`/`openBestDecoder`/`encodeAndMux`/`encodeMjpeg` 等）与 CFFmpeg `av_*`/`sws_*`/`swr_*` 符号均不同名；Sync/Theme 无 C 函数同名遮蔽。
- **配平自查**：`ZipArchive.swift`、`ZipTestBuilder.swift` 剥离字符串/注释后 paren/brace/bracket 差值均为 0（`out/balance.py`、`out/check_paren.py`）。

### 11.3 分区外同模式待处理（未越界修改）

- `FoliaTests/SourcesACryptoTests.swift:89`：`stream.next_out = outBase.assumingMemoryBound(...)` 同样取自 `withUnsafeBytes` 不可变基址，类型不匹配；属音源 A（SourceCrypto）分区测试，留待该分区轮次按 §11.1 口径改 `withUnsafeMutableBytes`。
- `Folia/Sources/Shared/SourceCrypto.swift` 生产实现已为 `withUnsafeMutableBytes` 口径，无需改动。
- 日志其余失败（`StageVideoLayerView`、`PendoloView` 等 Visualizers/Stage、Lyrics、UI、Sources）均在分区外，不在本轮范围。

---

## 12. CI 修复记录（round15，run 50384506196，日志 `out/ci-fail-15.log`）

### 12.1 分区内编译错误（1 条，行为不变，仅修编译）

| 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| `Folia/Mods/ZipArchive.swift` | 141:103 | `'nil' is not compatible with closure result type 'Data'`：`srcBytes.withUnsafeBytes { srcRaw in ... }` 闭包内多处 `return nil`，结果类型被 `return out`（`Data`）推断为非可选 `Data`，nil 分支冲突（模式 M：闭包结果类型未标注可选） | 闭包显式标注结果类型 `{ srcRaw -> Data? in ... }`，与音源 `SourceCrypto.inflate:105` 同口径；外层 `let output: Data?` 判空逻辑不变 |

### 12.2 同类模式全分区清扫（模式 M：withUnsafe* 闭包 nil 返回 / 结果类型标注）

- **`Folia/Mods/ZipArchive.swift`**：`readU16`/`readU32` 闭包返回标量 `UInt16`/`UInt32`，无 nil 分支；`withUnsafeMutablePointer(to:)` 闭包返回 `Int32`/`Int32!`，无结果类型冲突；已修主闭包标注。
- **`FoliaTests/ZipTestBuilder.swift`**：`src.withUnsafeBytes { srcRaw in ... }` 闭包返回 `Void`（`return` 无值），无 nil 结果类型冲突；`dst.withUnsafeMutableBytes` 闭包返回 `UnsafeMutableRawPointer?`，`guard let` 取基址，类型匹配；无需改动。
- **`Folia/Mods/FFmpegBridge.swift`**：无 `withUnsafe*` 闭包（C 调用经 `&` inout 传参），已查无。
- **`Folia/Sync/`、`Folia/Theme/`**：无 `withUnsafe*` 闭包；方法内 `return nil` 均为显式可选返回类型（`[String: Any]?`/`UIImage?`/`DualTheme?` 等），非闭包结果推断问题，已查无。
- **配平自查**：`ZipArchive.swift`、`ZipTestBuilder.swift` 剥离字符串/注释后 paren/brace/bracket 差值均为 0（`out/balance.py`、`out/check_paren.py`）。

### 12.3 备注

- `ZipArchive.swift:65` 未使用局部值 `crc` 为编译告警（非错误），解析器不校验 CRC，本轮未改动，留待后续轮处理。
- 分区外同模式（`SourcesACryptoTests.swift:89` 不可变基址赋值）延续 §11.3，未越界修改；其余日志失败均在分区外。

---

## 13. CI 修复记录（round16，run 50386849025，日志 `out/ci-fail-16.log`）

### 13.1 分区内编译错误（1 条，行为不变，仅修编译）

| 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| `Folia/Mods/ZipArchive.swift` | 151:80 | `missing argument for parameter #2 in call`：libz C 函数 `inflate(strm, flush)` 为两参；本地方法改名 `inflateStream` 避让后，循环内 `inflate($0)` 漏传 flush 参数 | 补 flush 实参：`inflate($0, Z_NO_FLUSH)`，与音源 `SourceCrypto.inflate:116` 同口径；解压循环语义不变（`Z_NO_FLUSH`=0，流式解压） |

### 13.2 同类模式全分区清扫（zlib C 调用点参数核对）

- **`ZipArchive.swift`**：`inflateInit2_` 四参（strm/windowBits/version/size）、`inflateEnd` 一参、`inflate` 两参（已修），参数形态齐备；无其他单参漏传。
- **`ZipTestBuilder.swift`**：`deflateInit2_` 八参（strm/level/method/windowBits/memLevel/strategy/version/size）、`deflateEnd` 一参、`deflate($0, Z_FINISH)` 两参，参数形态齐备，无需改动。
- **`FFmpegBridge.swift`**：无 `inflate`/`deflate` 调用；`av_*` C 调用参数形态延续 §11.2 核对结论，无缺参。
- **`Folia/Sync/`、`Folia/Theme/`**：无 zlib C 调用，已查无。
- **配平自查**：`ZipArchive.swift`、`ZipTestBuilder.swift` 剥离字符串/注释后 paren/brace/bracket 差值均为 0（`out/balance.py`、`out/check_paren.py`）。

### 13.3 备注

- `ZipArchive.swift:65` 未使用局部值 `crc` 仍为编译告警（非错误），解析器不校验 CRC，本轮未改动。
- 分区外同坑（音源 A 侧）生产实现 `SourceCrypto.swift:116` 已是两参口径；`SourcesACryptoTests.swift` `deflate` 亦两参。其余日志失败均在分区外，未越界修改。

---

## 14. CI 修复记录（round21，run 50399218466，日志 `out/ci-fail-21.log`）

### 14.1 分区内编译错误（1 条，行为不变，仅修编译）

| 文件 | 行 | 错误 | 修复 |
| --- | --- | --- | --- |
| `Folia/Mods/ModRuntimeContext.swift` | 654:18 | `value of type 'JSValue' has no member 'isFunction'`：JavaScriptCore Swift API 无 `isFunction`（仅 `isUndefined/isNull/isBoolean/isNumber/isString/isArray/isDate/isObject` 等） | 新增私有静态判定 `isCallable(_:)`：`value.isObject && value.hasProperty("call") && value.hasProperty("apply")`，以函数对象特征判定可调用；三处 `isFunction` 调用点（`callJS` 守卫、`runEntry` 入口函数守卫、disposer 判定）统一改走该辅助方法，未引 C API `JSObjectIsFunction` |

### 14.2 同类模式全分区清扫（JSValue 类型判定成员）

- **`ModRuntimeContext.swift`**：除已修三处外，`anyObject` 取值走 `toBool()/toDouble()/toString()/toArray()/toDictionary()`，`isUndefined/isNull` 判定均为 JSC 存在成员；无其他 `isFunction`/未公开成员调用。
- **`Folia/Mods/` 其余文件**：无 JSValue 类型判定，已查无。
- **`Folia/Sync/`、`Folia/Theme/`、`FoliaTests/`**：无 JavaScriptCore `JSValue` 使用点，已查无。
- **配平自查**：`ModRuntimeContext.swift` 剥离字符串/注释后 paren/brace/bracket 差值均为 0（`out/check_paren.py`；`out/balance.py` 对内嵌 JS 字面量的括号统计存在已知误报，以 `check_paren.py` 为准）。

### 14.3 备注（编译告警，非错误，本轮未改动）

- `ModRuntimeContext.swift:554/561`：`try?` 结果未使用、可选 `JSValue?` 转 `Any` 未解包告警；`ModStorageStore.swift:73`：`??` 结果未使用；`ZipArchive.swift:65`：未使用局部值 `crc`。均不阻断编译，留待后续轮处理。
- 分区外其余日志失败（Visualizers/Stage、Lyrics、UI、Sources 等）不在本轮范围，未越界修改。

---

## 15. CI 修复记录（round22，run 50399218466 批次，清单 `out/ci-fail-22-full.txt`，分区 60 条）

### 15.1 逐文件修复数（行为零改动，仅修编译；Core 冻结；未执行 git）

| 文件 | 错误数 | 涉及行（清单口径） |
| --- | --- | --- |
| `Folia/Mods/FFmpegBridge.swift` | 22 | 80, 111, 137, 175, 199, 200, 202, 203, 270(×2), 271(×2), 385, 432(×2), 439, 447, 478, 484, 485, 498(×2) |
| `Folia/Mods/ModRenderBridge.swift` | 6 | 162(×2), 231, 236, 245, 255 |
| `Folia/Mods/ModRuntime.swift` | 2 | 86, 119 |
| `Folia/Mods/ModRuntimeContext.swift` | 30 | 51, 135, 151, 195, 221, 226, 247, 248, 249, 250, 251, 261, 271, 274, 275, 304, 305, 312, 325, 331, 339, 352, 353, 354, 360, 371, 394, 409, 410, 522 |

### 15.2 FFmpegBridge.swift 明细（22 条）

1. **`presetName` 只读不可赋值（111）**：`AVAssetExportSession.presetName` 为只读，构造时传入；原 `if let preset` 块改为预先映射 `presetMap`，`presetName = (options["preset"] as? String).flatMap { presetMap[$0] } ?? AVAssetExportPresetHighestQuality`，会话构造器使用该值，移除事后赋值。
2. **`CMTime` 非 `BinaryInteger`（137）**：文件名 `Int(time)` 中 `time` 为 `CMTime`，改 `Int(CMTimeGetSeconds(time))`。
3. **`AVMediaType` 歧义（175、447）**：AVFoundation 与 CFFmpeg 同名类型互相遮蔽；本处为 FFmpeg 侧编解码类型，`StreamPair.streamType` 与 `openBestDecoder(type:)` 均全限定 `CFFmpeg.AVMediaType`。
4. **`AVCodecParameters?` 可选指针未解包（199/200/202/203）**：`codecpar` 为可选，`guard let codec = stream.pointee.codecpar else { continue }` 后再访问 `pointee`；转码循环入口同一模式一并解包（`codecpar.pointee.codec_type`）。
5. **`AVFrame.data/linesize` 8 元组无法转连续指针（270×2、271×2、484、485）**：C 固定数组被 Clang 导入为 8 元组；新增 `frameDataConst` / `frameDataMutable` / `frameLinesize` 三个私有静态辅助，把元组元素展开为 `[UnsafePointer<UInt8>?]` / `[UnsafeMutablePointer<UInt8>?]` / `[Int32]`，经 `withUnsafeBufferPointer` 取 `baseAddress` 供 `sws_scale`、`swr_convert` 使用；源平面用 const 指针、目标平面用可变指针，与 C 签名 `const uint8_t *const srcSlice[]` / `uint8_t *const dstSlice[]` 对应。
6. **`AVFormatContext` 无 `path` 成员（385、439）**：解包出的上下文本地名原为 `output`，遮蔽 URL 参数 `output`；改为 `outCtx`，`output.path` 始终解析到 URL；`avformat_new_stream`/`avformat_write_header`/`avio_open`/`av_interleaved_write_frame`/`av_write_trailer` 全部改传 `outCtx`。
7. **`av_packet_free` 实参类型不匹配 + `let` 不可作 inout（432×2、498×2）**：`guard let encPkt` 阴影绑定后类型退化为非可选 `UnsafeMutablePointer<AVPacket>`，`&encPkt` 元素类型不符且阴影为 `let`；改绑 `let packet = encPkt`（非可选）操作 `packet`，释放仍传原可选变量 `&encPkt`，两处编码循环同形修法。
8. **`AVSampleFormat` 赋给 `Int32`（478）**：`outFrame.pointee.format` 为 `Int32`，`sample_fmt` 为 `AVSampleFormat`；改 `Int32(encoder.pointee.sample_fmt.rawValue)`。
9. **`AVAsset` 无 `bitrate` 成员（80）**：`asset.load(.bitrate)` 不存在；探测结果 `bitrateKbps` 保持默认 0，移除该加载分支（AVFoundation 路径不读曲目码率）。

### 15.3 ModRenderBridge.swift 明细（6 条）

1. **局部 `min`/`max` 遮蔽全局函数（162×2）**：number 滑杆 case 内 `let min/max` 与 Swift 标准库 `min/max` 同名，`min(max, max(min, $0))` 被解析成 Double 调用；局部改名 `lo/hi`，钳制式改 `Swift.min(hi, Swift.max(lo, $0))`，滑杆范围同步 `lo...hi`。
2. **缺标签 `frame:`（231、236）**：`visit(_:frame:)` 调用点补 `frame:`。
3. **`String` 无法转 `CFString`（245）**：`CTFontCreateWithName` 首参桥接 `"Helvetica" as CFString`。
4. **`Double` 无成员 `width`（255）**：`CTLineGetTypographicBounds` 返回 `CGFloat`（非 `CGRect`），去掉 `.width`。

### 15.4 ModRuntime.swift 明细（2 条）

1. **`.atomic` 上下文基址无法推断（119）**：`entry.data.write(to:options:)` 选项全限定 `Data.WritingOptions.atomic`。
2. **缺标签 `data:`（86）**：`ZipArchive.parse(data: data)`。

### 15.5 ModRuntimeContext.swift 明细（30 条）

1. **MainActor 隔离构造器在非隔离上下文调用（135）**：`ModVisualizerRenderer` 为 `@MainActor`，`registerHostRenderers()` 非隔离；渲染器构造与注册一并移入 `Task { @MainActor in ... }`，先 `map` 出 `newRenderers` 再挂 `VisualizerRegistry`。
2. **`JSContext?` 可选未解包（151、195）**：`dispatchEvent` 守卫补 `let context = self.context`，`jsValue`/`undefinedIn:` 均用解包后的 `context`；`setupContext` 先赋 `self.context = js` 再挂 `exceptionHandler`，闭包改 `[weak self]` 弱引用。
3. **`setObject(_:forKey:)` 标签应为 `forKeyedSubscript:`（221、247–251、274–275、304–305、312、325、331、339、352–354、360、371、394、409–410，共 22 处）**：编译器解析到 JSValue 键下标写入方法；全部改下标赋值 `context.globalObject["<key>"] = <block>`，与 `objectForKeyedSubscript:` 读取点配套。
4. **`JSONValue?` 可选未解包（226）**：`storage.get(k) ?? .null` 后再传 `jsValue`。
5. **`Double` 无成员 `never`（261）**：`schedule(repeating:)` 形参为 `DispatchTimeInterval`；非重复改 `.never`，重复改 `.milliseconds(Int(interval))`，消除 Double/区间混型。
6. **`Int32` 无法转 `Int`（271）**：定时器字典键 `Int(id.toInt32())`。
7. **空字典字面量写法（51）**：`[Int: DispatchSourceTimer] = []` 改 `= [:]`。
8. **`Int` 无法转 `Double`（522）**：超时钳制 `Swift.min(Double($0), asked)`。

### 15.6 同类模式全分区清扫（对照 §7 A–Q）

- **D 可选解包 / E C 互操作 / F 常量成员 / H 并发 / I 参数标签**：分区 4 文件内逐条复核；`codecpar`/`context`/`JSONValue` 可选均已守卫解包；`av_*`/`sws_*`/`swr_*` 调用参数形态核对一致；`parse(data:)`/`validate(data:)` 标签齐备；无 `open class`/`?? throw`/`: @MainActor` 继承标注。
- **模式 M（withUnsafe* 闭包 nil 返回）**：`ZipArchive.swift` 主闭包上轮已标 `-> Data?`；本轮新增 `withUnsafeBufferPointer` 闭包均返回 Void，无 nil 结果推断冲突。
- **模式 P（本地符号遮蔽 C 函数）**：`inflateStream`/`deflateStream` 避让口径延续 §11.2；本轮 FFmpeg 桥接辅助命名 `frameDataConst/Mutable/Linesize`，与 `av_*`/`sws_*`/`swr_*` C 符号不同名。
- **括号配平**：4 文件经 `out/check_paren.py` paren 差值均为 0；`out/balance.py` 对 `ModRuntimeContext.swift` 内嵌 JS 字面量有已知 paren 误报 +2，以 `check_paren.py` 为准。

### 15.7 风险与未决

- FFmpeg C API 路径仅在设备 SDK 接入静态库后编译；本机 Windows 无 Swift 编译器，以下 FFI 点待 CI/真机首编确认：① `AVFrame.data/linesize` 元组元素下标（`.0`…`.7`）与 `withUnsafeBufferPointer` 基址类型匹配；② `AVChannelLayout` 拷贝/释放配对；③ 编码器 `sample_fmts` 可选指针取值；④ packet/frame 分配释放与 `av_packet_unref`/`av_frame_unref` 生命周期；⑤ `CFFmpeg.AVMediaType` 全限定名在 modulemap `export *` 下可解析。
- 分区外 143 条错误（Lyrics/Playback/Sources/UI/Visualizers）不在本轮范围，未越界修改；`FoliaTests/SourcesACryptoTests.swift:89` 不可变基址赋值延续 §11.3。
- 编译告警（§14.3 清单）本轮未改动，不阻断编译。

---

## 16. CI 修复记录（round23，清单 `out/ci-fail-23-full.txt`，分区 35 条）

### 16.1 逐文件修复数（行为零改动，仅修编译；Core 冻结；未执行 git）

| 文件 | 错误数 | 涉及行（清单口径） |
| --- | --- | --- |
| `Folia/Mods/FFmpegBridge.swift` | 12 | 271(×3), 463, 470, 471, 472, 473, 474, 475, 476, 477 |
| `Folia/Mods/ModRuntimeContext.swift` | 23 | 196, 222, 248, 249, 250, 251, 252, 275, 276, 305, 306, 313, 326, 332, 340, 353, 354, 355, 361, 372, 395, 410, 411 |

### 16.2 FFmpegBridge.swift 明细（12 条）

1. **`sws_scale` 实参错位 / 缺第 7 参（271×3）**：正确签名 7 参 `(ctx, srcSlice, srcStride, srcSliceY, srcSliceH, dst, dstStride)`；上轮调用只传 6 参，`srcSliceY` 缺位导致指针被误判成 Int32、dst 指针错位。补 `srcSliceY = 0`、`srcSliceH = decoder.pointee.height`，七参按序对齐。
2. **`Int32` 返回给 `Int`（463）**：`av_find_best_stream` 返回 `Int32`，`openBestDecoder` 返回类型 `Int`；`return index` 改 `return Int(index)`。
3. **`UnsafePointer(mutating:)` 多余标签（470–477，八处）**：源平面辅助误用不存在的 `UnsafePointer(mutating:)` 构造器；实际 `AVFrame.data` 元素已是 `UnsafeMutablePointer<UInt8>?`，无需可变→const 包装。合并 `frameDataConst`/`frameDataMutable` 为单一 `frameData` 辅助，元素类型保持 `UnsafeMutablePointer<UInt8>?`，src/dst 同形直传；`withUnsafeBufferPointer` 基址类型与 C 签名对应。

### 16.3 ModRuntimeContext.swift 明细（23 条）

1. **`JSContext?` 未解包取 `exceptionHandler`（196）**：`setupContext` 改 `guard let js = JSContext() else { throw ... }`，非可选局部挂 `exceptionHandler`。
2. **`JSValue?` 无下标（222–411，共 22 处）**：根因是 `context.globalObject` 经可选链再下标，编译器按 `JSValue?` 解析、下标不可用。`installNativeBridge` 顶部一次性绑定 `let context = context, let global = context.globalObject`；22 处 `context.globalObject["<key>"] = <block>` 全部改非可选局部 `global["<key>"] = <block>`，闭包内 `JSValue(in: context)` 与 `evaluateScript` 沿用守卫后的 `context`。
3. **同模式扫尾（非清单条目，按 §7 同类全查补修）**：
   - `runEntry` 取 `folium` 改可选链 `context.globalObject?.objectForKeyedSubscript("folium")`，缺失回退 `JSValue(undefinedIn: context)`；
   - `attachMount` 守卫 `let context = self.context`，移除 `self.context?.evaluateScript` 可选链，`undefinedIn:` 用守卫后局部；
   - `rpcCall` 回调内 `JSValue(undefinedIn: self.context)` 改 `context` 局部，消除可选 `JSContext?` 传参。

### 16.4 同类模式全分区清扫（对照 §7 A–Q）

- **D 可选解包**：分区内 `context`/`globalObject`/`JSONValue`/`codecpar` 可选均已守卫解包；`JSValue?` 下标、`JSContext?` 传参同类错误全文件复核无残留。
- **E C 互操作**：`sws_scale`/`swr_convert` 参数形态按 FFmpeg 7.1.1 签名核对；`frameData`/`frameLinesize` 辅助元素类型与 `baseAddress` 对应；无 `mutating:` 误用构造器。
- **P 本地符号遮蔽**：辅助命名 `frameData`/`frameLinesize` 与 `av_*`/`sws_*`/`swr_*` C 符号不同名，避让口径延续 §11.2。
- **括号配平**：两文件经 `out/check_paren.py` paren 差值均为 0；`out/balance.py` 对 `ModRuntimeContext.swift` 内嵌 JS 字面量有已知 paren 误报 +2，以 `check_paren.py` 为准。

### 16.5 风险与未决

- FFmpeg C API 路径仅在设备 SDK 接入静态库后编译；本机 Windows 无 Swift 编译器，以下 FFI 点待 CI/真机首编确认：① `AVFrame.data/linesize` 元组元素下标（`.0`…`.7`）与 `withUnsafeBufferPointer` 基址元素类型（`UnsafeMutablePointer<UInt8>?` 到 `UnsafePointer<UnsafeMutablePointer<UInt8>?>`）；② `AVChannelLayout` 拷贝/释放配对；③ 编码器 `sample_fmts` 可选指针取值；④ packet/frame 分配释放与 `unref` 生命周期。
- 分区外 37 条错误（Sources/Visualizers 等）不在本轮范围，未越界修改；`FoliaTests/SourcesACryptoTests.swift:89` 延续 §11.3。
- §14.3 编译告警本轮未改动，不阻断编译。

---

## 17. CI 修复记录（round24，清单 `out/ci-fail-24-full.txt`，分区 24 条）

### 17.1 逐文件修复数（行为零改动，仅修编译；Core 冻结；未执行 git）

| 文件 | 错误数 | 涉及行（清单口径） |
| --- | --- | --- |
| `Folia/Mods/FFmpegBridge.swift` | 2 | 270:55, 506:40 |
| `Folia/Mods/ModRuntimeContext.swift` | 22 | 224, 250, 251, 252, 253, 254, 277, 278, 307, 308, 315, 328, 334, 342, 355, 356, 357, 363, 374, 397, 412, 413 |

### 17.2 FFmpegBridge.swift 明细（2 条）

- **src 侧 const 指针数组被误传 mutable（270、506）**：`sws_scale`/`swr_convert` 签名为 src `const uint8_t *const *`、dst `uint8_t *const *`，两侧元素类型不同。上轮合并辅助后两侧都产 `[UnsafeMutablePointer<UInt8>?]`，src 形参要求 `UnsafePointer<UInt8>?` 不匹配。恢复两个辅助：
  - `frameDataConst` → `[UnsafePointer<UInt8>?]`，元素 `UnsafePointer($0)`（mutable→const 隐式转换，无 `mutating:` 标签）；
  - `frameDataMutable` → `[UnsafeMutablePointer<UInt8>?]`，dst 保持可变。
  - `sws_scale` 与 `swr_convert` 调用点 src 取 Const、dst 取 Mutable，各自 `withUnsafeBufferPointer` 传 `baseAddress`。

### 17.3 ModRuntimeContext.swift 明细（22 条）

- **JSValue 下标语法在该 SDK 形态不可用（224–413，共 22 处）**：非可选 `JSValue` 仍报 `has no subscripts`，说明下标语法未桥接。22 处写入全部改显式方法 `global.setObject(<value>, forKeyedSubscript: "<key>")`；读取沿用 `objectForKeyedSubscript(_:)`（返回 `JSValue?`，`runEntry` 的 folium 取值保持可选链 + `undefined` 回退）。全文件已无任何 JSValue `[]` 下标。

### 17.4 同类模式全分区清扫（对照 §7 A–Q）

- **D 可选解包 / E C 互操作**：`context`/`globalObject`/`codecpar` 可选守卫复核无残留；`sws_scale` 七参、`swr_convert` 五参形参 const/mutable 口径对齐 FFmpeg 7.1.1 头文件；指针数组辅助元素类型与 `baseAddress` 对应。
- **JSValue API**：分区内读取均为 `objectForKeyedSubscript`，写入均为 `setObject(_:forKeyedSubscript:)`；`toString/toDouble/toBool/toArray/toDictionary/isObject/isUndefined/isNull` 为 JSC 存在成员，无未公开成员调用。
- **P 本地符号遮蔽**：辅助命名 `frameDataConst/Mutable/Linesize` 与 `av_*`/`sws_*`/`swr_*` C 符号不同名。
- **括号配平**：两文件经 `out/check_paren.py` paren 差值均为 0；`out/balance.py` 对 `ModRuntimeContext.swift` 内嵌 JS 字面量有已知 paren 误报 +2，以 `check_paren.py` 为准。

### 17.5 风险与未决

- FFmpeg C API 路径仅在设备 SDK 接入静态库后编译；本机 Windows 无 Swift 编译器，以下 FFI 点待 CI/真机首编确认：① `AVFrame.data/linesize` 元组元素下标（`.0`…`.7`）与指针数组基址类型；② `AVChannelLayout` 拷贝/释放配对；③ 编码器 `sample_fmts` 可选指针取值；④ packet/frame 分配释放与 `unref` 生命周期。
- 分区外错误（Visualizers/Diorama 等）不在本轮范围，未越界修改；`FoliaTests/SourcesACryptoTests.swift:89` 延续 §11.3。
- §14.3 编译告警本轮未改动，不阻断编译。

---

## 18. CI 修复记录（round25，清单 `out/ci-fail-25-full.txt`，分区 1 条）

### 18.1 逐文件修复数（行为零改动，仅修编译；Core 冻结；未执行 git）

| 文件 | 错误数 | 涉及行（清单口径） |
| --- | --- | --- |
| `Folia/Mods/ModStorageStore.swift` | 1 | 73:9 |

### 18.2 明细

- **`totalBytes()` 多分支缺 return（73:9）**：方法体含 `lock.lock(); defer { lock.unlock() }` 语句，末行 `(try? encode(values))?.count ?? 0` 为裸表达式；Swift 仅对单表达式主体隐式返回，含语句后末行不作为返回值，编译器报 `missing return in instance method expected to return 'Int'`。补显式 `return`，返回值口径不变（编码失败回退 0，不假数据）。

### 18.3 同类 missing-return 形态全分区核对

- 分区内全部返回非 Void 的方法（`ModRuntimeContext`/`ModRuntime`/`ModRenderBridge`/`ModManifestValidator`/`DOMMirror`/`ZipArchive`/`ModStorageStore`）逐条复核：单表达式主体（`isCallable`/`jsValue`/`current` 等）属合法隐式返回；含 `lock`/`defer`/`guard`/`switch` 多语句主体均已显式 `return`，无同类漏报。
- 分区外 `StageVideoLayerFrame.swift:11`（Double 缺 return）、`FoliaApp.swift:19`、`AudioAnalysisProvider`/`NeteaseCrypto`/`SpotifyAudio` 独占访问错误不在本轮范围，未越界修改。
- **括号配平**：`ModStorageStore.swift` 经 `out/check_paren.py` 与 `out/balance.py` 差值均为 0。

---

## 19. FoliaTests 分区静态全审（round25 批次，无编译错误清单，对照源码签名核实）

### 19.1 范围与结论

- 纳入审查的测试文件（Mods/Sync/Theme 相关，共 6 个）：
  - `FoliaTests/ModsManifestTests.swift`
  - `FoliaTests/ModsStorageTests.swift`
  - `FoliaTests/ModsZipTests.swift`
  - `FoliaTests/ZipTestBuilder.swift`
  - `FoliaTests/SyncCodingTests.swift`
  - `FoliaTests/ThemePaletteTests.swift`
- **确认签名/类型错：0；落盘修复：0。** 每个调用点均对照源码签名核实通过，未做推测重构或假数据填充。

### 19.2 对照核实记录

| 测试文件 | 绑定源码 | 核实项 |
| --- | --- | --- |
| `ModsManifestTests` | `ModManifestValidator.validate(data:)`、`ModManifest`（`Core/AppEnvironment.swift`）、`ModManifestError` | 参数标签 `data:` 一致；读取字段 `id/folium/client/permissions/sources?.first?.id/localesFolder/warnings` 均存在；错误分支 `missingField/invalidId/invalidEntry/invalidPermission` 与枚举 case 对齐 |
| `ModsStorageTests` | `ModStorageStore`（`Mods/ModStorageStore.swift`）、`ModStorageError` | 构造器 `init(modId:sourceExempt:)` 一致；`set/get/has/delete/keys/maxBytes` 签名匹配；`limitExceeded(_)` case 对齐；`keys()` 排序返回与断言一致 |
| `ModsZipTests` | `ZipArchive`、`ZipEntry`、`ZipArchiveError`、`ZipTestBuilder` | `parse(data:)`/`safePath(_:)` 标签一致；`ZipEntry.name/data` 存在；`pathTraversal(_)` case 对齐；`makeZip(entries:)` 元组字段 `name/data/method` 与构造器一致 |
| `ZipTestBuilder` | CZlib（`Sources/CZlib/shim.h` → `<zlib.h>`） | `z_stream`/`Bytef`/`uInt`/`deflateInit2_`/`deflateEnd`/`deflate`/`zlibVersion` 均由 modulemap `export *` 暴露；本地方法名 `deflateStream` 避让 C `deflate`（模式 P）；`UnsafeMutablePointer<Bytef>(mutating:)` 为合法可变指针构造器，与 `ZipArchive` 同口径 |
| `SyncCodingTests` | `SyncedSettingsRecord`/`SyncedDualTheme`/`SyncedThemeRecord`/`SyncRemoteState`（`Sync/SyncModels.swift`）、`Theme`（`Core/Models.swift`） | 各构造器标签 `schemaVersion:updatedAt:data:`、`light:dark:`、`fingerprint:theme:updatedAt:source:` 一致；`SyncRemoteState` 字段 `schemaVersion/settingsUpdatedAt/themesUpdatedAt/themeCount` 与 CodingKeys 对齐；`Theme` 初始化缺省 `fontStyle/animationIntensity` 可省略 |
| `ThemePaletteTests` | `ColorPalette`/`LabColor`/`DualTheme`（`Theme/ColorPalette.swift`）、`Theme.fallback` | `extract(from:)`/`theme(from:name:)` 签名一致；`LabColor(l:a:b:r:g:bBlue:population:)` 字段与类型匹配（`population` Double，Int 字面量可推断）；`DualTheme.light/dark` 存在；`Theme.fallback` 为静态常量 |

### 19.3 风险类别扫描结果

- **参数标签 / 可选解包 / let-var**：6 文件内无 `as!` 强制转换、无 force-unwrap 下标、无 `accuracy` 类可选精度参数；测试方法未引用 MainActor 隔离类型。
- **JSValue 显式 keyed subscript**：本批测试文件无 JSValue 调用；主程序内写入已统一 `setObject(_:forKeyedSubscript:)`（见 §17.3）。
- **CZlib/z_stream 互操作**：`ZipTestBuilder` 与 `ZipArchive` 口径一致；`deflateStream` 避让本地符号遮蔽。
- **括号配平**：6 文件经 `out/check_paren.py` 与 `out/balance.py` 差值均为 0。
- 分区外测试（Sources/Stage/UI/Playback/Lyrics）不在本轮范围，未越界修改。

---

## 20. 占位 / 吞错 / 半成品入口审计（Mods + Sync + Theme 后端）

### 20.1 范围与方法

- 审计对象（18 个后端源文件）：
  - `Mods/`：`DOMMirror.swift`、`FFmpegBridge.swift`、`ModManifestValidator.swift`、`ModRegistry.swift`、`ModRenderBridge.swift`、`ModRuntime.swift`、`ModRuntimeContext.swift`、`ModsBootstrap.swift`、`ModStorageStore.swift`、`ZipArchive.swift`
  - `Sync/`：`SyncBootstrap.swift`、`SyncClient.swift`、`SyncModels.swift`、`SyncService.swift`
  - `Theme/`：`ColorPalette.swift`、`ThemeBootstrap.swift`、`ThemeCache.swift`、`ThemeService.swift`
- 审计口径：占位 / TODO / 假数据 / 吞错 / 半成品入口 / 只存不读 / 声明未实现能力；只修确证问题，不做推测重构，不填假数据；Core 冻结，未改 Core 协议；未执行 git；临时脚本仅写 `out/`。
- 对照 `docs/requirements-mapping.md` F1–F4 / G1 / E1 复核标注：表内状态均为 🔶（已实现待真机验证），未发现代码与标注夸大不符的确证项。

### 20.2 确证问题与修复（本轮落盘 3 个文件）

| 文件 | 问题 | 修复 |
| --- | --- | --- |
| `Mods/ModRuntime.swift` | 命令执行链路缺运行时入口：Core 契约 `ModRuntimeProviding` 仅承载 `modCommands()` 元数据，运行时无命令 `run` 调用点；UI 面板模组命令闭包为空（UI 文件由 UI 代理改，本轮未触碰）。 | 新增具体类型方法 `func executeCommand(commandID: String)`：命令 id 形态 `modId:localId`（与 `ModCommand.id` 一致），解析已激活模组上下文 → 注册表取回命令注册项 → 调上下文 `invokeCommand`；未注册 / 未激活静默忽略，不假执行。未改动 Core 协议。 |
| `Mods/ModRuntimeContext.swift` | 命令 `run` 回调未被捕获、未被调用。注册表桥此前只取 `def.mount`；上游 `FoliumCommandDef` 的可执行成员键为 `run`（见上游 `docs/folium/api.md` FoliumCommandDef）。 | ① 注册表桥捕获改为 `def.objectForKeyedSubscript("mount") ?? def.objectForKeyedSubscript("run")`；② 新增 `func invokeCommand(registration: ModRegistration, values: [String: Any] = [:])`：在模组串行队列内调用命令 `run`，上下文 `{ values: values }`；`callJS` 抛错经 `FoliaLog.info` 记录（不崩队列）。命令参数表单尚未接线，`values` 先传空对象（等价上游快捷键触发的空 values 口径）。 |
| `Mods/ModRegistry.swift` | 注册表仅有命令元数据导出，无可按 modId + localId 取回注册项的查询口。 | 新增 `func commandRegistration(modId:localId:) -> ModRegistration?`，供执行入口定位命令注册项；`commandModels()` 元数据导出不变。 |

**UI 可调用签名（供 UI 代理接线，本轮未改 UI 文件）**：
- 后端方法在具体类型 `ModRuntime` 上，Core 契约类型为 `ModRuntimeProviding?`，调用需向下转型：
  ```swift
  if let executor = env.modRuntime as? ModRuntime {
      executor.executeCommand(command.id)
  }
  ```
- `executeCommand(commandID: String)` 同步入口；命令 `run` 若返回 Promise，本轮不追踪其异步结果（与首版 net/ffmpeg 桥回调口径一致）。

### 20.3 观察项（记录不改，附理由）

| # | 位置 | 观察 | 定性与处置 |
| --- | --- | --- | --- |
| 1 | `ModRuntimeContext.rpcListeners`（53、403、173） | RPC 监听已登记，但 `rpcCall`（405–411）按首版备案回退为 `rpc-not-found`，监听不会被派发。 | 属 Node 主入口豁免口径（F4 / requirements-mapping F4 ✅ 备案），合法不接线；不改。 |
| 2 | `ModRegistry.backgrounds / layers`（18、19） | 背景 / 图层条目已收集，但 `ModRuntime` 仅暴露 visualizer / command 查询口，无 background / layer 读取方。 | 后端注册表已备，Stage/UI 接线归 UI 代理与 Stage 分区；本轮记录不越界。 |
| 3 | `SyncService.performSync`（104、137） | `remoteState()` 拉取后未消费（`_ = remoteState`）。 | 远端状态为元数据快照（schemaVersion / settingsUpdatedAt / themesUpdatedAt / themeCount）；设置与主题经 `getSettings` / `getThemes` 直拉，LWW 裁决不依赖该快照。非缺陷，留观。 |
| 4 | `SyncClient.putThemes`（70） | 编码失败记录被 `compactMap { try? recordToAny($0) }` 静默丢弃。 | 防御性回退；记录均为本地已持久化的 `SyncedThemeRecord`，编码失败属异常路径。未改为抛错以避免改变同步行为，留观。 |
| 5 | `SyncService.performSync`（115） | `themeManifest()` 以 `try?` 吞错，清单失败时退化为按指纹补缺拉取。 | 设计内降级路径（桶清单不可用仍可按指纹同步）；非占位。 |
| 6 | `SyncService.themesPublisher / pushThemes / testConnection`、`SyncClient.listThemes`（28、195、201、82） | 后端已备，但分区内暂无调用方。 | 供设置页 / 命令面板接线（UI 代理范围）；后端方法签名完整，非半成品。 |
| 7 | `ModRuntimeContext.attachMount`（101–111） | 舞台 shim 内 `getTheme/getSettings/getCoverUrl` 返回 `null`、`audio` 为静态 0 值；`advanceFrame` 帧监听仅回传时间戳，未把 `VisualizerInput` 音频波段前递给 JS。 | 模组视觉层音频输入通路待 Stage/Playback 集成对接；本轮不推测补值。 |
| 8 | `ModRuntimeContext.mountedMount`（60、488、186） | 激活函数被保存但运行期未再读取（disposer 已由 `disposers` 跟踪）。 | 冗余状态，不影响行为；按“禁推测重构”不动。 |
| 9 | `ModRuntimeContext.subscribedEventTypes`（159） | 诊断访问器已暴露，暂无外部读取方。 | 调试/诊断预留；非缺陷。 |
| 10 | `ModRuntimeContext.performNetFetch`（523） | `let defaultTimeout = sourceExempt ? 15_000 : 15_000` 两分支同值，为死条件。 | 代码异味；两分支应有何差异无上游口径可据，不擅自改值，留观。 |
| 11 | `ZipArchive.parse`（65） | 局部 `crc` 未使用；归档 CRC32 未做校验。 | 健壮性备注：解压失败由 zlib 解压结果兜底；未新增 CRC 校验以免越界重构。 |

### 20.4 同类扫描结论

- **占位 / TODO / 假数据**：分区内未发现 `fatalError("not implemented")`、硬编码假结果或空函数返回占位值；`ColorPalette.theme(from: [])` 的默认配色与 `Theme.fallback` 为文档化兜底，非假数据。
- **只存不读**：除 §20.3 #2 / #6 / #8 / #9 已列明的预留口外，存储 / 缓存 / 注册表 / 事件总线 / 定时器 / 帧监听 / 语言表 / 网络与 FFmpeg 桥均为读写闭环。
- **声明未实现能力**：RPC 派发（#1）、背景 / 图层读取（#2）、命令参数表单（§20.2）、舞台音频输入（#7）为已识别的未接线项；其余 F1–F4 / G1 / E1 承诺面与代码实现一致。
- **括号配平**：本轮改动的 `ModRuntime.swift`、`ModRegistry.swift` 经 `out/check_paren.py` 差值均为 0；`ModRuntimeContext.swift` 经 `out/check_paren.py` 差值为 0，`out/balance.py` brace=0 / bracket=0（paren=2 为该文件内嵌 JS 字面量的已知误报，见 §15.6 备注）。
- **未决风险**：本机 Windows 无 Swift 编译器；本轮新增方法与 FFI 点均为静态核实，待 CI macOS runner / 真机首编确认。分区外文件（Sources / Stage / UI / Playback / Lyrics）本轮未越界修改。

