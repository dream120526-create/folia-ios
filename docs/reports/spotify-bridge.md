# Folia iOS Spotify librespot 原生桥交付报告

- 范围：`native/librespot-bridge/`（Cargo 工程 + C 头文件）、`native/vendor/sysinfo/`（vendored 补丁源码）、`scripts/build-spotify-bridge.sh`、`FoliaTests/SpotifyBridgeResolutionTests.swift`、本报告；未改动其它目录，未执行任何 git 操作。
- 部署目标：iOS 16.0 / arm64 设备（`aarch64-apple-ios`）；桥内不引入任何音频解码/播放后端，下载与解密仍在 Swift 宿主侧。
- 编译环境说明：开发机 Windows，Rust 1.100.1 `stable-x86_64-pc-windows-gnu` + gcc 16.2（w64devkit）。本机 host target 已跑通 `cargo check`（零错误零警告）；release 静态库的本机 host 产物被本机安全软件误判隔离阻断（见第 7 节 R2），iOS 静态库交叉编译仍归 macOS CI。下列涉及实际联网取流的条目均标注「待 CI / 真机验证」。

## 1. 文件清单

| 文件 | 职责 |
| --- | --- |
| `native/librespot-bridge/Cargo.toml` | `staticlib` 工程；钉死 `librespot-core` / `librespot-metadata` `=0.8.0`；rustls + ring + webpki-roots 后端；release 段 strip / thin LTO；末尾 `[patch.crates-io]` 指向 vendored sysinfo |
| `native/librespot-bridge/Cargo.lock` | 依赖版本锁文件（随 crate 目录提交）；sysinfo 补丁来源见 `Cargo.toml` 的 `[patch.crates-io]` |
| `native/librespot-bridge/include/folia_spotify.h` | 对外 C ABI 头文件（四个签名固定，见第 5 节） |
| `native/librespot-bridge/src/lib.rs` | 会话初始化、曲目解析（元数据 → 优选文件 → AES 密钥 → CDN URL → 首字节探长）、超时、失效重连一次、字符串释放、关停 |
| `native/vendor/sysinfo/` | sysinfo 0.36.1 vendored 副本 + 最小 iOS 门控补丁；`PATCH.md` 记录根因、改动与回退；MIT 许可，可随仓库提交 |
| `scripts/build-spotify-bridge.sh` | macOS runner 构建：装 iOS target、`cargo build --release --target aarch64-apple-ios`，整理产物到 `Vendor/SpotifyBridge/{lib,include,Modules/CSpotifyBridge}`；产物已存在则幂等跳过（对齐 `scripts/build-ffmpeg-ios.sh`） |
| `FoliaTests/SpotifyBridgeResolutionTests.swift` | 纯逻辑单测：成功/失败 JSON 契约解析、32 位 hex 密钥校验、质量档位映射；不链接原生静态库，离线可跑 |

## 2. 上游行为对照

上游 Folia 桌面端（`F:\Agent_Work\Code\folia-major-upstream\sources\spotify\main\audio.cjs`）经 `@lox-audioserver/node-librespot` 只做解析：

1. 以 OAuth access token + 公开 client id 建立 Connect 会话；
2. `resolveAudioFileAsync({ uri: "spotify:track:<id>", bitrate })` 取 `{ cdnUrl, keyHex, format }`；
3. 宿主侧发首字节 Range 请求，从 `Content-Range` 解析文件总长；
4. 宿主侧按 AES-128-CTR（固定 IV `72e067fbddcbcf77ebe8bc643f630d93`）边下边解密，不落盘明文；
5. 连接被关时在新连接上重试一次；静默上限 30 秒。

本桥在 iOS 侧复刻第 1、2 步与首字节探长：返回 CDN URL、32 位 hex AES-128 密钥与字节数；**不下载音频体、不解密、不缓存明文**，与上游职责边界一致。

## 3. 版本选择依据

- 选用 librespot **0.8.0** 拆分 crate：`librespot-core` 0.8.0、`librespot-metadata` 0.8.0（2025-11-10 发布于 crates.io；`librespot-protocol` 0.8.0 为传递依赖）。
  - crates.io：<https://crates.io/crates/librespot-core/0.8.0>
  - 上游仓库：<https://github.com/librespot-org/librespot>
- 未选用 crates.io 伞包 `librespot` 0.4.2：该单体版本停滞，且未按 core/metadata/protocol 拆分，iOS 裁剪面更大；0.8.0 是当前稳定的拆分发布，API（`Session` / `Credentials::with_access_token` / `Track::get` / `audio_key().request` / `CdnUrl`）已逐一对源码核对，未凭记忆猜测签名。
- 未采用 git 分支钉版：便于 CI 可复现构建；`Cargo.toml` 用 `=0.8.0` 精确钉死。
- 工具链要求：0.8.0 声明 `rust-version = 1.85`、`edition = 2024`，本桥工程对齐；CI 上 Rust 需 ≥ 1.85。
- TLS 后端选择 `rustls-tls-webpki-roots`：rustls + ring 密码学提供方，CA 根证书使用编译进库的 Mozilla roots（webpki-roots），不依赖系统 SecureTransport / 系统证书库，静态库自包含。

## 4. iOS 兼容性核查（`aarch64-apple-ios`）

目标平台参考：<https://doc.rust-lang.org/rustc/platform-support/apple-ios.html>（`aarch64-apple-ios` 为 Tier 2，std 可用）。

| 依赖（经 core 0.8.0 传递） | 角色 | iOS 支持依据 | 状态 |
| --- | --- | --- | --- |
| `ring` 0.17 | rustls 密码学提供方 | ring 构建脚本 `APPLE_ABI` 含 `"ios"`；aarch64 走 ios64 perlasm（读 ring `build.rs` 源码确认） | 支持 arm64 iOS |
| `rustls` 0.23 / `tokio-rustls` 0.26 / `hyper-rustls` 0.27 | TLS / HTTPS / WSS | 纯 Rust；`webpki-tokio` feature 仅打包 webpki-roots，**不**启用 `rustls-platform-verifier` 平台验证器（读 hyper-rustls `Cargo.toml` features 确认） | 无额外系统 TLS 链接 |
| `hyper` 1.6 / `hyper-util` 0.1 / `hyper-proxy2` 0.1 / `h2` / `http` / `http-body-util` | HTTP 客户端 | 纯 Rust | 预期可用 |
| `sysinfo` 0.36.1（system feature） | 会话主机名等系统信息 | 上游 `open_files` 的 macOS-only 调用漏 iOS 门控；已 vendored 补丁（见第 7 节 R2b / `native/vendor/sysinfo/PATCH.md`） | 本机 host 编译通过；iOS 待 CI |
| `rsa` 0.9 / `aes` 0.8 / `sha1` / `hmac` / `pbkdf2` / `sha` | 密钥协商与密码原语 | 纯 Rust 软件实现 | 预期可用 |
| `flate2` 1.1 | 压缩 | 默认 miniz_oxide 纯 Rust 后端 | 预期可用 |
| `quick-xml` / `protobuf` / `protobuf-json-mapping` | 元数据/协议解析 | 纯 Rust | 预期可用 |
| `tokio` 1（rt-multi-thread / net / time / sync） | 异步运行时 | 支持 iOS；桥内单 multi-thread runtime | 预期可用 |
| `reqwest` 0.12（经 `librespot-oauth` 传递引入） | oauth 流程 HTTP 客户端 | reqwest 将 iOS 视为 Apple-like 系统；**本桥不走 OAuth 流程，该 crate 仅随依赖编译** | 残留风险，见第 7 节 R1 |
| 其余 `bytes` / `num-*` / `serde` / `serde_json` / `url` / `uuid` / `time` / `futures-*` / `pin-project-lite` / `priority-queue` / `governor` 等 | 工具类 | 纯 Rust | 预期可用 |

未拉入本桥依赖：rodio / CPAL / 音频后端、mDNS / Connect 发现、播放器与音频流解码模块（`librespot-playback`、`librespot-discovery`、`librespot-connect`、`librespot-audio`），以缩小 iOS 链接面。

## 5. C ABI 说明

头文件：`native/librespot-bridge/include/folia_spotify.h`，四个签名固定：

| 函数 | 行为 |
| --- | --- |
| `int32_t folia_sp_init(const char *oauth_token)` | 以 OAuth access token 建会话；重复调用先关旧会话。返回 `0` 成功；负值：`-1` 参数非法、`-2` 连接失败、`-5` 内部错误 |
| `char *folia_sp_resolve(const char *track_id, int32_t quality)` | 解析曲目。`track_id` 为 22 位 base62 ID；`quality`：`0`=160 kbps，`1`=320 kbps。返回 JSON 串，由调用方用 `folia_sp_free` 释放 |
| `void folia_sp_free(char *s)` | 释放 `folia_sp_resolve` 返回的串；`NULL` 为空操作 |
| `void folia_sp_shutdown(void)` | 关停会话并释放运行时资源；之后可再次 `folia_sp_init` |

JSON 契约：

- 成功：`{"url":"<cdn-url>","key":"<32-hex-aes-key>","size":<bytes>}`
- 失败：`{"error":"<message>"}`

线程与超时规则：

- 内部单 tokio runtime，全局 `Mutex` 串行化所有入口；可从任意 Swift 线程调用。
- 单次 resolve 超时 30 秒（对齐上游 `QUIET_LIMIT_MS`）；超时返回 `error` JSON。
- 会话失效（`Session::is_invalid()`）时用存储的 token 自动重连一次并重试一次；仍失败返回 `error` JSON。
- 大小取自首字节 Range 请求的 `Content-Range`（`bytes 0-0/<total>`）；若 CDN 未返回该头，`size=0`，宿主可自行再探。

密钥红线：

- 仓库与本桥**不含任何 OAuth token / 刷新令牌 / 音频密钥**。
- `65b708073fc0480ea92a077233ca87bd` 是上游 `signIn.cjs` 中的公开桌面客户端标识（librespot keymaster client id），属公开常量，非密钥，按上游保留。

## 6. 构建流程与耗时预估

`scripts/build-spotify-bridge.sh`（macOS runner）：

1. `rustup target add aarch64-apple-ios`（幂等）；
2. `cargo build --release --target aarch64-apple-ios --manifest-path native/librespot-bridge/Cargo.toml`；
3. 整理到 `Vendor/SpotifyBridge/`：
   - `lib/libfolia_spotify_bridge.a`
   - `include/folia_spotify.h`
   - `Modules/CSpotifyBridge/shim.h` + `module.modulemap`（`link "folia_spotify_bridge"`，并链接 `Security`、`SystemConfiguration`）；
4. 静态库与 modulemap 均已存在则跳过构建。

耗时预估（首次、release + thin LTO + strip）：

- 依赖拉取 + 编译 ring / rustls / tokio / reqwest 等，macOS runner 估算 **8–15 分钟**；cargo 缓存命中后增量 **2–4 分钟**。
- strip 后静态库体积预估 **3–6 MB**，链接进 App 时只取被引用的目标文件。

工具链前提：macOS、Xcode 自带 iOS SDK、Rust ≥ 1.85、已 `rustup target add aarch64-apple-ios`。

## 6.1 本机校验记录（host target）

- 工具链：Rust 1.100.1 `stable-x86_64-pc-windows-gnu`；gcc 16.2（w64devkit）；cargo 源走 rsproxy sparse 镜像。
- `cargo check`（host）：**通过**，零错误、零警告。上游依赖（含 vendored sysinfo 0.36.1）在 host target 全部编译完成；补丁在 host 的行为与上游一致。
- `cargo build --release`（host）：**未完成**。卡在 `vergen-lib` 0.1.6 build-script exe 的启动环节（`os error 32`，安全软件误判隔离，详见 R2）；未产出 host 静态库二进制。host 产物仅作验证用途，不随仓库提交；`target/` 已在仓库 `.gitignore`（第 11 行）内排除。
- iOS target（`aarch64-apple-ios`）：本机 Windows 无 Apple SDK，未做交叉编译；ring 等 C 依赖的 iOS 构建与链接归 macOS CI。
- `Cargo.lock`：已生成在 `native/librespot-bridge/` 目录，随 crate 提交以锁版本。

## 6.2 模式清扫记录（全仓同类一次修完）

按「同一错误抽象成模式、全仓同类一次修完」的工作法，对 Rust 分区做了一遍同类排查，结论如下：

- **编译复跑**：`cargo check --locked --manifest-path native/librespot-bridge/Cargo.toml`（host `x86_64-pc-windows-gnu`）**零错误、零警告**；`--locked` 通过，`Cargo.lock` 与 `Cargo.toml` 一致。
- **C ABI 四签名逐一对齐**（头文件 `include/folia_spotify.h` ↔ `src/lib.rs`）：

  | 函数 | 头文件签名 | Rust 签名 | 一致项 |
  | --- | --- | --- | --- |
  | `folia_sp_init` | `int32_t (const char *)` | `extern "C" fn(*const c_char) -> c_int` | 调用约定 / 参数 / 返回 32 位整型一致 |
  | `folia_sp_resolve` | `char * (const char *, int32_t)` | `extern "C" fn(*const c_char, c_int) -> *mut c_char` | 入参 / 出参 `char*` 一致 |
  | `folia_sp_free` | `void (char *)` | `extern "C" fn(*mut c_char)` | 一致 |
  | `folia_sp_shutdown` | `void (void)` | `extern "C" fn()` | 一致 |

  - `c_int` 即 C `int`，在所有目标上为 32 位，与头文件 `int32_t` 兼容；无 `c_int32` 残留误用。
  - 四入口均为 `#[unsafe(no_mangle)]`（edition 2024 的 unsafe attribute 要求）。
  - **JSON 契约未变**：成功 `{"url","key","size"}`，失败 `{"error"}`；未增删字段，未改函数签名。
- **vendor sysinfo 补丁一致性核对**：
  - `src/unix/apple/process.rs::open_files` 已按补丁拆为 `#[cfg(target_os = "macos")]` 原逻辑 / `#[cfg(not(target_os = "macos"))]` 返回 `None`；`open_files_limit` 未动。
  - `Cargo.toml` `[patch.crates-io] sysinfo = { path = "../vendor/sysinfo" }` 路径正确；`PATCH.md` 根因、改动、回退与代码一致。
  - 同类排查：`apple/macos/` 整目录由 `cfg(all(target_os = "macos", ...))` 门控，iOS 不编译；`apple/` 根下 `cpu.rs` / `motherboard.rs` / `system.rs` / `disk.rs` / `network.rs` 等其余文件无第二处未门控的 macOS 专属 `proc_pidinfo` / `PROC_PIDLISTFDS` / `proc_fdinfo` 调用。
  - vendor 源码为 MIT 公开内容，已剔除 `.cargo_vcs_info.json`；无 `cargo-checksum` 残留。
- **目录外产物核查**：系统 `Temp`（`AppData\Local\Temp\folia-target`）已清理，工作目录外无本轮脚本/产物；`AppData\Local\folia-major-updater` 为 2026-11-28 旧桌面端安装器缓存，与本桥无关，保留未动。后续临时脚本只写仓库内 `out\`，正式脚本归 `scripts\`。
- **入库排除**：`out/`、`target/` 均在仓库 `.gitignore` 内；host 构建二进制不提交。

## 7. 风险与回退（如实声明）

- **R1：`reqwest` / `librespot-oauth` 传递依赖未在 iOS 实际编译验证。** 本桥不调用 OAuth 流程，但 core 0.8.0 传递依赖 oauth，oauth 拉入 reqwest 0.12。证据：reqwest 文档把 macOS-like（含 iOS）列入接口/代理支持范围；但未在本机或 CI 实编。
  - 回退 A：若 CI 编译在 reqwest / sysinfo / ring 处报错，将 `librespot-core` / `librespot-metadata` vendor 进仓库，裁剪掉 oauth、发现、播放器路径（本桥仅需 Connect 会话 + 元数据 + audio_key + CDN URL）。
  - 回退 B：TLS 后端从 rustls 切到 `native-tls`（SecureTransport），模块map 已链 `Security`；反之亦然。
- **R2：本机仅完成 host target `cargo check`，release 静态库与 iOS 交叉编译未在本机完成。** 0.8.0 API 签名已按源码核对；`cargo check` 在 host（x86_64-pc-windows-gnu）零错误、零警告通过。本机 release `cargo build` 在编译 `vergen-lib` 0.1.6 的 build-script exe 之后无法启动该 exe：新生成的 exe 被本机安全软件（卡巴斯基）实时扫描误判隔离（`os error 32` 共享违反；隔离区可见 5 个约 876 KB 的同日 `.klq`，与该 exe 体积吻合）。这是环境侧误报，不是代码或链接错误。Windows 无 Apple SDK，ring 等 C 依赖的 iOS 交叉编译不在本机进行，iOS 静态库产物由 macOS CI 构建验证；若 CI 报出小范围类型/导入问题，按报错微调即可，不改变 ABI 契约。
- **R2b：sysinfo 0.36.1 vendored 补丁（iOS 门控）。** `librespot-core` 0.8.0 硬依赖 `sysinfo ^0.36`（feature `system`，不可选）。上游 `src/unix/apple/process.rs::open_files` 无条件调用 macOS 专属 `proc_pidinfo` / `PROC_PIDLISTFDS` / `proc_fdinfo`，iOS target 编译必炸（CI run 50347181320 实证）；其余 apple 文件（`system.rs` / `cpu.rs` / `motherboard.rs`）与 `ios.rs` 后端门控齐全，仅此一处漏门控。补丁：把 `open_files` 函数体拆为 `#[cfg(target_os = "macos")]` 原逻辑、`#[cfg(not(target_os = "macos"))]` 返回 `None`；`open_files_limit` 不动；macOS 行为与上游一致。源码 vendored 到 `native/vendor/sysinfo/`（MIT，可随仓库提交；已剔除 `.cargo_vcs_info.json`），`Cargo.toml` 以 `[patch.crates-io] sysinfo = { path = "../vendor/sysinfo" }` 替换 crates.io 版本。回退：删除 vendor 目录与该 patch 段即回到 crates.io。
- **R3：文件大小依赖 CDN 的 `Content-Range`。** 个别节点不返回时 `size=0`；宿主侧可自行发 `bytes=0-0` 探测（与上游 `audio.cjs` 首字节探长一致）。
- **R4：服务端策略限制。** 2024 年前后注册、Spotify 不发音频密钥的账号会被拒 key；这是服务端策略，桥返回 `error` JSON，宿主按无可用音频处理。
- **R5：仅构建设备目标 `aarch64-apple-ios`。** iOS 模拟器目标（`arm64-apple-ios-sim` / `x86_64-apple-ios`）未纳入脚本；如需模拟器调试再补目标与 Fat 库合并。
- **R6：ABI 契约未含 `format` 字段。** 上游返回 `format`（OGG_VORBIS_* / MP3_*）用于宿主选择 MIME 与跳过节 lead 页；当前固定 JSON 仅含 url/key/size。后续如需补 `format`，在 JSON 增加字段即可，C 函数签名无需变更。

### 未验证清单（不做成功推定）

- [ ] macOS CI 首次 `cargo build --release --target aarch64-apple-ios` 通过；
- [ ] 产物 `.a` / 头文件 / modulemap 落位且 Xcode 能 `import CSpotifyBridge`；
- [ ] 真机上用有效 Premium 账号 token 完成 `folia_sp_init` → `folia_sp_resolve`，返回 URL、32 位 hex 密钥、非零大小；
- [ ] 宿主侧按上游 AES-128-CTR（固定 IV）解密首字节可识别 OggS/MP3 帧头。

## 8. 待 CI / 真机验证步骤

1. macOS runner 执行 `scripts/build-spotify-bridge.sh`，确认 `Vendor/SpotifyBridge/lib/libfolia_spotify_bridge.a`、`include/folia_spotify.h`、`Modules/CSpotifyBridge/module.modulemap` 生成；
2. Swift 侧 `import CSpotifyBridge`，以 OAuth access token 调 `folia_sp_init`；
3. 选一首 Premium 曲目，22 位 base62 ID 调 `folia_sp_resolve(id, 0/1)`；
4. 校验返回 JSON：URL 非空、`key` 为 32 位小写 hex、`size` 为正整数；
5. 宿主 Range 拉取首字节，按上游 IV 做 AES-128-CTR 解密，验证 Ogg 页/MP3 帧头。
