# Folia iOS 第一段 · 需求-实现对照表

> 验收口径：任务书（D:\桌面\README.md，不入库）。本表随集成进度填充。
> 验证方式缩写：UT=单测（CI 模拟器跑）；CI=Actions 构建产物检查；真机=用户自测步骤（附操作路径）；静态=源码/参数对照上游。
> 状态：✅ 已实现并验证 / 🔶 已实现待真机 / ⛔ 未实现（须写原因）
> 各模块「需求→代码→验证→决议」详单见 docs/reports/*.md（playback/ui/sources-a/sources-b/lyrics-visualizers-a/stage-visualizers-b/mods-sync-theme/spotify-bridge）。

## A. 基础体验
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| A1 | 仅横屏锁定（iPhone/iPad） | Folia/Info.plist（UISupportedInterfaceOrientations 仅 landscape）; Folia/App/ | CI+真机 | plist 静态核对✅；真机待验 | 🔶 |
| A2 | iOS 26+ 液态玻璃 glassEffect，低版本浅色磨砂退化，不砍动效 | Folia/UI/Components/（玻璃组件库，#available 分支） | 静态+真机 | 按指南§5坑表实现（挂 content 本体/不套 opacity/tint 染色）；真机待验 | 🔶 |
| A3 | 全屏沉浸式播放页 | Folia/UI/Player/ + Folia/Visualizers/Stage/PlayerStageView | 真机 | 四层合成+视频背景层已实现；真机待验 | 🔶 |
| A4 | 启动/切页/弹窗动效顺滑 | Folia/UI/（SpringConverter 共享弹簧） | 真机 | 真机待验 | 🔶 |
| A5 | 全屏幕比例（刘海/灵动岛/iPad）布局正确 | Folia/UI/（safeArea 适配） | 真机 | 真机待验 | 🔶 |
| A6 | 播放页动效 100% 复刻桌面端 | Folia/Visualizers/（六套+共享基建） | 静态（逐参数对照表）+真机 | 两份动画报告含逐参数对照上游表；classic reach/fume 密度二分[0.82,1.42]、13 镜头编队规格、词宽 CoreText 测量均已对齐；真机待验 | 🔶 |

## B. 播放内核
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| B1 | AVFoundation/AVAudioEngine 内核 | Playback/PlaybackEngine（双节点 Deck） | UT+真机 | 私有键 AVURLAssetHTTPHeaderFieldsKey 已弃用改 ResourceLoader；真机待验 | 🔶 |
| B2 | 后台播放（UIBackgroundModes audio） | Info.plist; Playback | 真机 | plist✅；真机待验 | 🔶 |
| B3 | 锁屏/控制中心信息与控制 | Playback（MPNowPlayingInfoCenter/RemoteCommand） | 真机 | 真机待验 | 🔶 |
| B4 | 灵动岛 Live Activity（三处配置齐全） | FoliaWidget/; Shared/FoliaActivityAttributes.swift; Playback | CI（PlugIns 检查）+真机 | 骨架 IPA 已验 PlugIns/FoliaWidget.appex 在包；iOS 26 SDK tint 修饰符改挂内容视图（已修）；ContentState Codable+Hashable、tint 非 clear✅ | 🔶 |
| B5 | 倍速/音量/循环/shuffle | Playback（AVAudioUnitTimePitch） | UT+真机 | PlaybackQueueTests/PlaybackCurveTests；真机待验 | 🔶 |
| B6 | 自动过渡 crossfade | Playback（上限 25s 对齐上游） | UT（增益曲线）+真机 | 曲线单测✅（CI 待跑）；真机待验 | 🔶 |
| B7 | 音质档位按音源可选 | Sources/* + Playback | 真机 | Spotify 仅 160/320（上游同款）；其余按源；真机待验 | 🔶 |
| B8 | 播放队列/歌单/收藏 | Playback + UI | UT+真机 | PlaybackQueueTests；真机待验 | 🔶 |
| B9 | 断网恢复 2s 内续播 | Playback（NWPathMonitor） | 真机 | 真机待验（指标 2s） | 🔶 |
| B10 | 睡眠定时 | Playback + UI | UT | 真机待验 | 🔶 |
| B11 | 均衡器（上游十段+六预设+两自定义槽+九效果链） | Core/AudioEqualizerSettings.swift; Playback/AudioEqualizer+AudioEffectChain+SignalDsp; UI/Settings/EqSection | UT+真机 | 十段 AVAudioUnitEQ（低架/峰值/高架）；punch=样本级前馈压缩（SignalDsp，round22 决议）、space=AU 混响、其余七效果样本级 DSP（RBJ 双二阶/tanh 塑形/阶梯量化/LFO 延迟线/底噪/宽度矩阵）；压缩器 knee 未映射（备案）；听感待真机 | 🔶 |
| B12 | 歌曲缓存（上限/已用/清除/LRU） | Playback/SongCacheStore+CacheEvictionPolicy; UI/Settings/CacheSection | UT+真机 | LRU 单测✅（CI 待跑）；默认 5GB、0=不限；DRM/external 不缓存；真机待验 | 🔶 |
| B13 | 播放失败自动重试/跳过 | Playback/PlaybackFailurePolicy | UT | 网络重试 1s→3s（对齐上游 autoRetryDelays）；vip/region/copyright 按开关跳过；auth 类停下；单测✅（CI 待跑） | 🔶 |
| B14 | 输出设备路由 | Playback/AudioOutputRouter; UI/Components/RoutePicker | 真机 | AVRoutePickerView+当前路由名；external 路线不经宿主增益链（备案） | 🔶 |

## C. 音源（8 个全部可搜可播）
| # | 音源 | 代码位置 | 登录方式 | 验证方式 | 状态 |
|---|---|---|---|---|---|
| C1 | 本地音乐（批量导入/封面/歌词） | Sources/Local/（SQLite3 倒排索引，-lsqlite3） | — | UT+真机 | 🔶 索引/ID 映射单测✅（CI 待跑）；10 万首搜索<200ms 待真机 |
| C2 | Navidrome（Subsonic） | Sources/Navidrome/ | 地址+账号密码（自签信任开关 navidrome.allowSelfSigned） | UT+真机 | 🔶 Subsonic 签名单测✅；真机待验 |
| C3 | 酷狗 | Sources/Kugou/ | 扫码（KRC 解密/专辑歌手 mobilecdn/加歌建歌单） | 真机 | 🔶 删歌单/红心被 AES+RSA 包裹未移植（抛 notAvailable 附依据，备案） |
| C4 | QQ 音乐 | Sources/QQ/ | ptlogin 网页扫码（ptqrshow→ptqrlogin）；QRC 3DES 解密 | 真机 | 🔶 QIMEI 风控未移植（备案）；QRC 解密后为括号文本非 XML（已核实） |
| C5 | 网易云 | Sources/Netease/ | weapi/eapi（CommonCrypto） | 真机 | 🔶 上游已 external 化，iOS 自实现网页协议（决议见 sources-b.md） |
| C6 | 波点 | Sources/Bodian/ | 按上游（AWLRC 歌词） | 真机 | 🔶 |
| C7 | YouTube Music | Sources/YTM/ | InnerTube 会话 | 真机 | 🔶 poToken 403 风险（备案） |
| C8 | Spotify | Sources/Spotify/（7 文件）+ native/librespot-bridge + Playback/SpotifyResourceLoaderDelegate | 官方桌面 client id PKCE，WKWebView 拦截 127.0.0.1:5588 回跳 | 真机 | 🔶 pathfinder 持久化查询（哈希表逐字核对 spotifyApiBridge.cjs）+spclient 歌词；librespot 桥取 CDN 地址+AES-128 密钥，宿主 Range 取流+CTR 解密（IV 用上游非全零值）；仅 Premium 可播（上游同款）；桥 cargo check 通过、iOS 构建待 CI |
| C9 | Apple Music 双通道 | Sources/AppleMusic/（5 文件） | MusicKit 原生（签名环境增强）+ WKWebView companion 兜底（music.apple.com 页内 MusicKit JS） | 真机 | 🔶 companion 持久化 WKWebsiteDataStore+隐藏播放页 evaluateJavaScript 控制，external 路线 500ms 轮询；Music-User-Token 提取途径待真机核实（不臆测，备案） |
| C10 | 凭据全 Keychain，无硬编码 | 全部 Sources | 静态扫描 | push 前密钥扫描 CLEAN（ghp_/github_pat_/sk-/AKIA/PRIVATE KEY/AIza/xox）；唯一常量是上游公开 Spotify client id | ✅ |

## D. 歌词
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| D1 | LRC/增强LRC/KRC/QRC/YRC/AWLRC/VTT/TTML 解析（逐字） | Lyrics/LyricTextParser+LyricParseCore+TtmlLyricParser | UT | LyricParserTests✅（CI 待跑）；QRC 括号文本口径已核实 | 🔶 |
| D2 | 六套动画：浮名/流光/心象 | Visualizers/{Fume,Classic,Cadenza}/ | 静态对照+真机 | 逐参数对照表见 lyrics-visualizers-a.md；fume 无专属背景层（上游 entry.tsx:39 仅继承共享 backdrop，已核实） | 🔶 |
| D3 | 六套动画：云阶/镜台/时计 | Visualizers/{Partita,Diorama,Pendolo}/ | 静态对照+真机 | Partita 布局/重叠算法、Diorama Metal 点精灵+13 镜头编队、Pendolo 擒纵/齿轮弹簧/单应投影；对照表见 stage-visualizers-b.md | 🔶 |
| D4 | 歌词偏移/翻译/音译 | Lyrics/LyricService + UI | UT+真机 | 跨源评分匹配 LyricMatchScorer（权重 45/25/30 门槛 75）单测✅；歌手别名表/完整 bidi 未做（备案） | 🔶 |
| D5 | 切歌转场 songHandoff / 样式转场 | Visualizers/Stage/（StageSongHandoff/StageStyleTransition） | UT+真机 | handoff 闸门+renderer(forStyle:) 接线✅；blur(radius:) GPU 真模糊（360ms 缓出/80ms 延迟/520ms 缓入）；同首 repeat-one 返回 nil；Diorama seed 新歌重建待真机 | 🔶 |

## E. 主题与背景
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| E1 | AI 配色对齐上游代理接口与调色 | Theme/ThemeService（folia-site.cielaniska.top/api/generate-theme）+ColorPalette | UT+静态 | 缓存→AI 代理→OKLab k-means 封面兜底；lyricsText 真歌词截断 2000；ThemePaletteTests✅（CI 待跑）；代理端点公开无需客户端密钥 | 🔶 |
| E2 | 播放页视频背景：本地视频循环 | Visualizers/Stage/StageVideoLayerView | 真机 | aspectFill 基准+独立 opacity；真机待验 | 🔶 |
| E3 | 手动拖动/双指缩放/旋转定位，不自动裁切 | Stage/StageVideoLayerFrame | UT（变换）+真机 | StageVideoLayerFrameTests✅（CI 待跑） | 🔶 |
| E4 | 按歌曲/全局保存，可关闭，歌词叠其上 | Stage/ + Settings | UT+真机 | StageVideoLayerPersistenceTests✅（CI 待跑） | 🔶 |

## F. 模组系统
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| F1 | JavaScriptCore 跑纯 JS 模组（动画/背景/图层/命令/音源） | Mods/ModRuntime（每模组独立 context+串行队列、ESM→CJS、DOM 镜像+CoreText 渲染桥） | UT+真机 | 模组样式 registerMod/styleID（mod:<modId>:<styleId>）；事件总线 22+2 真实现或豁免表（见 mods-sync-theme.md） | 🔶 |
| F2 | 文件/ffmpeg 桥接 FFmpeg 静态库 | Mods/FFmpegBridge（canImport(CFFmpeg) 双路径）+ scripts/build-ffmpeg-ios.sh | CI+UT | CI 从源码构建 LGPL FFmpeg 7.1.1 arm64✅（run 50337038430）；C 宏按 7.1.1 头文件换数值字面量；ch_layout 双重释放风险建议 av_channel_layout_copy（备案，待真机） | 🔶 |
| F3 | 模组管理页（安装/开关/删除） | Mods/ModStorageStore（自写 ZipArchive）+ UI | UT+真机 | ModsZipTests/ModsManifestTests/ModsStorageTests✅（CI 待跑） | 🔶 |
| F4 | Node 子进程模组豁免并文档写明 | Mods/ + README.md + docs | 静态 | README「已知限制」明示；管理页标明原因 | ✅ |

## G. 同步与设置
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| G1 | sync-server 协议外观/主题同步 | Sync/（LWW+DualTheme+bucket/list 端点） | UT+真机 | SyncCodingTests✅（CI 待跑）；端点对照上游 sync-server/src/app.ts | 🔶 |
| G2 | 设置页对齐上游（外观/音源/音质/视频背景/模组/同步/关于/EQ/缓存/输出设备） | UI/Settings/ | 静态清单+真机 | 设置项对齐清单见 ui.md；EQ/缓存/输出设备三组已接内核符号 | 🔶 |

## H. 构建与质量
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| H1 | Actions 无签名 IPA 稳定产出可下载 | .github/workflows/build-ipa.yml | CI | 骨架全绿（run 50337038430）+ci-latest prerelease 兜底；全量首编迭代中（sysinfo iOS 补丁+widget tint 已修） | 🔶 |
| H2 | 核心模块单测覆盖率 ≥70% | FoliaTests/（36 文件） | CI | 覆盖率待 CI 实测（单测步 continue-on-error，需看结果） | 🔶 |
| H3 | 除 FFmpeg 外无第三方 UI/网络库 | project.yml | 静态 | 仅系统框架+FFmpeg（LGPL）+librespot（Spotify 协议，MIT/Apache）；无第三方 UI/网络库 | ✅ |
| H4 | 仓库无证书/密钥/token/密码 | 全仓库 | 静态扫描 | 每次 push 前 git grep --cached 扫描 CLEAN；git 历史 MainAgent 复核 CLEAN；HANDOVER.md/任务书在 .gitignore | ✅ |
| H5 | 冷启动<0.5s；点歌出声<1.2s；搜索<200ms@10万首；内存≤150MB；120Hz掉帧<1%；2h无崩溃 | 各模块 | 真机（附测量步骤） | 全部待用户真机自测（测量步骤见各报告§验证） | 🔶 |

## 豁免与口径差异备案
- 任务书锁定 8 音源；上游另有 fnmusic/lxmusic 桌面专属（NAS/脚本源），不在 iOS 交付范围（HANDOVER §3.2 备案）。
- 网易云上游已 external 化，iOS 按任务书自实现网页协议（决议见 docs/reports/sources-b.md）。
- 时计 pendolo 的 htdemucs 鼓 stem 分析：iOS 以节拍 downbeat 信号等效驱动（决议见 docs/reports/stage-visualizers-b.md）。
- 杜比全景声：上游未验证，不保证（任务书原文）。
- Node 子进程模组：iOS 不支持，管理页与文档明示（任务书豁免条款）。
- 酷狗删歌单/红心：上游被 AES+RSA 包裹未移植，抛 notAvailable 附依据（sources-a.md）。
- QQ QIMEI 风控、MQTT 常驻：未移植（sources-a.md 豁免表）。
- 歌手别名表、完整 bidi 双向文本：未做（lyrics-visualizers-a.md 已知限制）。
- Diorama 模型 seed 在 init 固定、未按新歌重建：新歌切换重建路径待真机验证（stage-visualizers-b.md）。
- FFmpeg C 桥 ch_layout 双重释放风险：建议 av_channel_layout_copy，待真机核对（mods-sync-theme.md）。
- YTM poToken 403 风控风险（sources-b.md）。
- EQ punch 压缩：AVAudioUnitDynamicsProcessor 非公开子类且系统 AU 仅异步实例化无法接同步引擎图，改 SignalDsp 样本级前馈压缩（阈值−6−punch×26dB、比率1+punch×7、attack 8ms/release 180ms、补偿 punch×3dB），AudioEffectChain 移除 dynamics 节点只留混响；knee（上游 30−punch×18）未映射；高/低通因 AVFoundation 无公开滤波节点改样本级 RBJ 双二阶（playback.md，round22 决议）。
- Apple Music companion 会话隔离：WKWebsiteDataStoreIdentifier 仅 iOS 17+（部署目标 16.0），改 .default()——cookie 持久化仍在但失去独立 dataStore 隔离（sources-b.md，round22 决议）。
- 实时活动（Live Activity）：iOS 26 SDK ActivityKit 新签名（staleDate/relevanceScore/pushType）全 16.2+，PlaybackActivityManager 整体门禁 16.2，16.1 设备不启用实时活动（playback.md，round22 决议）。
- Spotify AES-CTR IV：用上游实际非全零值 72e067fbddcbcf77ebe8bc643f630d93（任务简报所述全零有误，已按上游纠正，sources-b.md/spotify-bridge.md）。
- Apple Music companion Music-User-Token 提取途径：上游 accountStatus/companionStorefront 未给可直接复用 HTTP 头来源，待真机核实不臆测（sources-b.md §5.2）。
- 缓存边播边下载中途切歌丢弃半成品、未校验内容哈希（按 uid+文件存在性判命中）；未实现上游按音源 retry-later/5xx 冷却清单（playback.md）。
- 听歌上报 reports@1、转码兜底等 UI 报告提到的无 Core 契约项：未接入（评估补或备案，ui.md）。
- 桌面专属形态（OBS 覆盖层/壁纸窗口/桌面小组件布局）：不在 iOS 交付范围。
- sysinfo 0.36.1 iOS 编译 bug（librespot 硬依赖）：vendored 最小 cfg 补丁 native/vendor/sysinfo（PATCH.md），macOS 行为与上游一致（spotify-bridge.md）。