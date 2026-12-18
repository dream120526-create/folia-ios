# Folia iOS 第一段 · 需求-实现对照表

> 验收口径：任务书（D:\桌面\README.md，不入库）。本表随集成进度填充。
> 验证方式缩写：UT=单测（CI 模拟器跑）；CI=Actions 构建产物检查；真机=用户自测步骤（附操作路径）；静态=源码/参数对照上游。
> 状态：✅ 已实现并验证 / 🔶 已实现待真机 / ⛔ 未实现（须写原因）

## A. 基础体验
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| A1 | 仅横屏锁定（iPhone/iPad） | Folia/Info.plist; Folia/App/ | CI+真机 | | |
| A2 | iOS 26+ 液态玻璃 glassEffect，低版本浅色磨砂退化，不砍动效 | Folia/UI/（玻璃组件库） | 静态+真机 | | |
| A3 | 全屏沉浸式播放页 | Folia/UI/ + Folia/Visualizers/Stage/ | 真机 | | |
| A4 | 启动/切页/弹窗动效顺滑 | Folia/UI/ | 真机 | | |
| A5 | 全屏幕比例（刘海/灵动岛/iPad）布局正确 | Folia/UI/ | 真机 | | |
| A6 | 播放页动效 100% 复刻桌面端 | Folia/Visualizers/ | 静态（逐参数对照表）+真机 | | |

## B. 播放内核
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| B1 | AVFoundation/AVAudioEngine 内核 | Folia/Playback/ | UT+真机 | | |
| B2 | 后台播放（UIBackgroundModes audio） | Info.plist; Playback | 真机 | | |
| B3 | 锁屏/控制中心信息与控制 | Playback（MPNowPlaying/RemoteCommand） | 真机 | | |
| B4 | 灵动岛 Live Activity（三处配置齐全） | FoliaWidget/; Playback | CI（PlugIns 检查）+真机 | | |
| B5 | 倍速/音量/循环/shuffle | Playback | UT+真机 | | |
| B6 | 自动过渡 crossfade | Playback | UT（增益曲线）+真机 | | |
| B7 | 音质档位按音源可选 | Sources/* + Playback | 真机 | | |
| B8 | 播放队列/歌单/收藏 | Playback + UI | UT+真机 | | |
| B9 | 断网恢复 2s 内续播 | Playback（NWPathMonitor） | 真机 | | |
| B10 | 睡眠定时 | Playback + UI | UT | | |

## C. 音源（8 个全部可搜可播）
| # | 音源 | 代码位置 | 登录方式 | 验证方式 | 状态 |
|---|---|---|---|---|---|
| C1 | 本地音乐（批量导入/封面/歌词） | Sources/Local/ | — | UT+真机 | |
| C2 | Navidrome（Subsonic） | Sources/Navidrome/ | 地址+账号密码 | UT+真机 | |
| C3 | 酷狗 | Sources/Kugou/ | 扫码 | 真机 | |
| C4 | QQ 音乐 | Sources/QQ/ | 扫码/Cookie | 真机 | |
| C5 | 网易云 | Sources/Netease/ | 手机号/扫码 | 真机 | |
| C6 | 波点 | Sources/Bodian/ | 按上游 | 真机 | |
| C7 | YouTube Music | Sources/YTM/ | Cookie/会话 | 真机 | |
| C8 | Spotify | Sources/Spotify/ | 调研决议 | 真机 | |
| C9 | Apple Music 双通道（MusicKit 可选+网页登录兜底） | Sources/AppleMusic/ | 网页账号密码 | 真机 | |
| C10 | 凭据全 Keychain，无硬编码 | 全部 Sources | 静态扫描 | | |

## D. 歌词
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| D1 | LRC/QRC/KRC/TTML 解析（逐字） | Lyrics/LyricTextParser | UT | | |
| D2 | 六套动画：浮名/流光/心象 | Visualizers/{Fume,Classic,Cadenza}/ | 静态对照+真机 | | |
| D3 | 六套动画：云阶/镜台/时计 | Visualizers/{Partita,Diorama,Pendolo}/ | 静态对照+真机 | | |
| D4 | 歌词偏移/翻译/音译 | Lyrics/ + UI | UT+真机 | | |
| D5 | 切歌转场 songHandoff / 样式转场 | Visualizers/Stage/ | 真机 | | |

## E. 主题与背景
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| E1 | AI 配色对齐上游代理接口与调色 | Theme/ | UT+静态 | | |
| E2 | 播放页视频背景：本地视频循环 | Visualizers/Stage/ | 真机 | | |
| E3 | 手动拖动/双指缩放定位，不自动裁切，无上下大黑边 | Stage/ | UT（变换）+真机 | | |
| E4 | 按歌曲/全局保存，可关闭，歌词叠其上 | Stage/ + Settings | UT+真机 | | |

## F. 模组系统
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| F1 | JavaScriptCore 跑纯 JS 模组（动画/背景/图层/命令/音源） | Mods/ | UT+真机 | | |
| F2 | 文件/ffmpeg 桥接 FFmpeg 静态库 | Mods/ + scripts/build-ffmpeg-ios.sh | CI+UT | | |
| F3 | 模组管理页（安装/开关/删除） | Mods/ + UI | 真机 | | |
| F4 | Node 子进程模组豁免并文档写明 | Mods/ + docs | 静态 | | |

## G. 同步与设置
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| G1 | sync-server 协议外观/主题同步 | Sync/ | UT+真机 | | |
| G2 | 设置页对齐上游（外观/音源/音质/视频背景/模组/同步/关于） | UI/ | 静态清单+真机 | | |

## H. 构建与质量
| # | 需求 | 代码位置 | 验证方式 | 实测结果 | 状态 |
|---|---|---|---|---|---|
| H1 | Actions 无签名 IPA 稳定产出可下载 | .github/workflows/ | CI | | |
| H2 | 核心模块单测覆盖率 ≥70% | FoliaTests/ | CI | | |
| H3 | 除 FFmpeg 外无第三方 UI/网络库 | project.yml | 静态 | | |
| H4 | 仓库无证书/密钥/token/密码 | 全仓库 | 静态扫描 | | |
| H5 | 冷启动<0.5s；点歌出声<1.2s；搜索<200ms@10万首；内存≤150MB；120Hz掉帧<1%；2h无崩溃 | 各模块 | 真机（附测量步骤） | | |

## 豁免与口径差异备案
- 任务书锁定 8 音源；上游另有 fnmusic/lxmusic 桌面专属（NAS/脚本源），不在 iOS 交付范围（HANDOVER §3.2 备案）。
- 网易云上游已 external 化，iOS 按任务书自实现网页协议（决议见 docs/reports/sources-b.md）。
- 时计 pendolo 的 htdemucs 鼓 stem 分析：iOS 以节拍 downbeat 信号等效驱动（决议见 docs/reports/stage-visualizers-b.md）。
- 杜比全景声：上游未验证，不保证（任务书原文）。
- Node 子进程模组：iOS 不支持，管理页与文档明示（任务书豁免条款）。