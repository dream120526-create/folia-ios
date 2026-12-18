# Folia iOS

 SwiftUI 原生重写的 [Folia](https://github.com/chthollyphile/folia-major) 音乐播放器 iOS 版。横屏、沉浸式播放页、六套全屏歌词动画、八家音源、纯 JS 模组运行时。**不是 WebView 壳**。

> 状态：第一段（完整版 App，不含投屏）开发中。投屏（系统镜像引导 + 自研局域网推流 + 电视端接收器）为第二段。

## 功能

- **播放页动效 100% 对照上游**：浮名 / 流光 / 心象 / 云阶 / 镜台 / 时计六套全屏歌词动画，排版、节奏、缓动、参数逐一对齐上游源码；切歌交接与样式转场；播放页背景动效。
- **播放页视频背景**：本地视频循环，手动拖动 / 双指缩放 / 旋转定位显示区域，不自动裁切，按歌曲或全局保存。
- **播放内核**：AVAudioEngine 双节点 crossfade 自动过渡、倍速、音量、循环 / 随机、队列、睡眠定时、均衡器、后台播放、锁屏 / 控制中心 / 灵动岛（Live Activity）、断网自动续播。
- **音源**：本地音乐（批量导入、封面、内嵌歌词）、Navidrome（Subsonic）、酷狗、QQ 音乐、网易云、波点、YouTube Music、Spotify、Apple Music（MusicKit 可选 + 网页会话兜底）。凭据一律存 Keychain。
- **歌词**：LRC / 增强 LRC / KRC / QRC / YRC / AWLRC / VTT / TTML 解析，逐字歌词、翻译 / 音译、偏移、跨源自动匹配。
- **AI 主题配色**：对齐上游代理接口；无网络时封面取色兜底。
- **模组系统**：JavaScriptCore 运行纯 JS 模组（歌词动画 / 背景 / 图层 / 命令 / 音源），文件与 ffmpeg 能力经桥接层接 FFmpeg 静态库（CI 从源码构建 LGPL 版）。依赖 Node 子进程的模组不支持（见下方豁免）。
- **同步**：兼容上游 sync-server 的外观 / 主题同步。
- **外观**：iOS 26+ 系统液态玻璃（`glassEffect`），低版本浅色磨砂退化，动效不减。仅横屏。

## 构建（无需 Mac / 无需签名）

GitHub Actions 的 macOS runner 上编译产出**无签名 IPA**：

1. Fork / 推送本仓库到 GitHub（workflow 需在默认分支）。
2. Actions → `Build unsigned IPA` → Run workflow（或 push 到 main 自动触发）。
3. 产物两处可下载：运行页 artifact `unsigned-ipa`；以及滚动预发布 [`ci-latest`](../../releases/tag/ci-latest) 的 `Folia-unsigned.ipa`（附 sha256）。

CI 会从源码构建 LGPL FFmpeg 静态库（arm64 设备）并按版本缓存；Spotify 播放依赖 Rust librespot 桥（同样 CI 构建）。仓库与流程不含任何证书、描述文件、签名密钥。

本地静态检查（无 Mac）：`scripts/` 下构建脚本可在任意 macOS 上复现 CI 步骤。

## 安装

无签名 IPA 需自签后安装（AltStore / Sideloadly / 企业签等均可）。注意：

- 宿主与 Widget 扩展（灵动岛）需要同一通配符 App ID 的描述文件才能一起签上；只签宿主不签扩展时灵动岛不渲染。
- Apple Music 的 MusicKit 通道需要签名环境带 MusicKit 权限；无权限时自动走网页会话兜底。
- 重签细节见上游社区通用指南（p12 需 3DES+SHA1 传统格式、entitlements 照抄描述文件、`--generate-entitlement-der`）。

## 已知限制与豁免

- **Node 子进程模组**：iOS 无 Node 运行时，依赖主进程 `main` 入口的模组不可用（模组管理页会标明原因）；纯 JS（client）模组正常。
- **Spotify**：播放需 Premium（上游同款限制）；音频经 librespot 取址 + AES-CTR 解密，与上游桌面端同链路。
- **Apple Music**：DRM 音频经 WKWebView 内的官方网页播放器出声（external 路线），不经宿主增益链；杜比全景声未验证、不保证。
- **时计（pendolo）鼓点**：上游依赖 htdemucs 鼓 stem 分离，iOS 以节拍 downbeat 信号等效驱动，其余参数逐一对照。
- 桌面专属形态（OBS 覆盖层、壁纸窗口、桌面小组件布局等）不在 iOS 交付范围。
- 第三方音源存在账号风控 / 封号风险，使用即视为接受。

## 许可证

AGPL-3.0（与上游一致），见 [LICENSE](LICENSE)。

## 致谢

- [chthollyphile/folia-major](https://github.com/chthollyphile/folia-major)：行为与接口基准（音源协议、歌词解析、动画参数、AI 配色、sync-server）。
- [Timingyyds/folia-android](https://github.com/Timingyyds/folia-android)、[chthollyphile/folia-sonnet](https://github.com/chthollyphile/folia-sonnet)：社区移植参考。
- [librespot](https://github.com/librespot-org/librespot)：Spotify 音频解析。
- [FFmpeg](https://ffmpeg.org/)（LGPL）：模组媒体桥接。