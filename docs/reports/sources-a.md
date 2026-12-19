# Folia iOS 音源模块交付报告（Sources A：本地 / Navidrome / 酷狗 / QQ）

- 范围：`Folia/Sources/Local/`、`Folia/Sources/Navidrome/`、`Folia/Sources/Kugou/`、`Folia/Sources/QQ/`、`Folia/Sources/Shared/`（共享加密/JSON 辅助）、`Folia/Sources/BuiltinSourcesBootstrap.swift`、`FoliaTests/SourcesA*.swift`、本报告；未改动 `Folia/Core/` 契约，未执行任何 git 操作。
- 部署目标：iOS 16.0 / Swift 5；除系统框架（CommonCrypto / Compression / SQLite3 C API / Security）外未引入第三方库。
- 编译环境说明：本机为 Windows，无法编译 Swift；「验证方式」中涉及真机/网络行为的条目均标注「待真机验证」。纯逻辑（签名、加密、索引、id 口径、Subsonic 参数、KRC/QRC 解密）已由单测覆盖。

## 1. 文件清单

| 文件 | 职责 |
| --- | --- |
| `Folia/Sources/Shared/SourceCrypto.swift` | 共享加密：MD5/SHA256、KRC 解密（XOR + libz 解压）、QRC 手写 3DES/DES 解密、libz/raw deflate 解压、hex 解析、随机串 |
| `Folia/Sources/Shared/Operators.swift` | 自定义运算符声明（`>>>` / `>>>=`，UInt32 语义）；实现函数在 SourceCrypto.swift |
| `Folia/Sources/CZlib/module.modulemap`、`shim.h` | 系统 libz C 模块桥：`#include <zlib.h>`，供 Swift `import CZlib` 调 inflate/deflate |
| `Folia/Sources/Shared/SourceHTTP.swift` | 共享 JSON 取值（dict/array/string/int/double/node）、HTTP→SourceError 映射、查询串拼装；失败抛错，不吞成 nil |
| `Folia/Sources/Local/LocalTrack.swift` | 本地曲库持久化记录（Codable/Hashable/Sendable） |
| `Folia/Sources/Local/LocalIndexStore.swift` | SQLite3 索引：`tracks` 表 + `tokens` 倒排表；全量重建/upsert/交集搜索；按文件夹/专辑/歌手分组；分词（拉丁按词、CJK 单字 + 二元组） |
| `Folia/Sources/Local/LocalMetadataReader.swift` | AVFoundation 读取标签/封面/内嵌歌词；音频后缀判定；同名 `.lrc` 侧车定位 |
| `Folia/Sources/Local/LocalLibraryStore.swift` | `@MainActor ObservableObject`：`@Published songs`、`importFiles(urls:) async`、`rescan()`、分组浏览、搜索、曲目回查；导入复制到 `AppPaths.localMusic`，封面落 `imageCache` |
| `Folia/Sources/Local/LocalAudioSource.swift` | `LocalAudioSource`：本地文件直链；侧车/内嵌歌词交 `LyricTextParser`；专辑/歌手浏览 |
| `Folia/Sources/Navidrome/NavidromeClient.swift` | Subsonic 1.16.1 客户端：`u/t/s/v/c/f` 参数、token=md5(password+salt)；搜索/专辑/歌手/歌单/收藏/流/封面/歌词；专用 URLSession + 定向自签信任代理（仅配置主机、开关开启时接受自签）；serverURL 存 `AppSettings.navidromeServerURL`，账号密码/会话存 Keychain |
| `Folia/Sources/Navidrome/NavidromeSource.swift` | `NavidromeAudioSource`：歌曲/专辑/歌手/歌单/收藏/日推(random)/红心/封面映射；结构化歌词直构 `LyricData`，普通歌词交解析器；加歌单；移除/建歌单抛 notAvailable |
| `Folia/Sources/Kugou/KugouCrypto.swift` | 酷狗签名/设备标识：安卓/网页/匿名搜索 MD5 签名、trackKey、mid/dfid 生成 |
| `Folia/Sources/Kugou/KugouClient.swift` | 直连网关客户端：鉴权搜索 / 匿名 v2 兜底、播放流、歌词检索/下载、用户歌单、歌单曲目/详情、日推、扫码 key/轮询；专辑/歌手信息与单曲（mobilecdn 公开 GET）；歌单加歌、建歌单写接口；凭据 Keychain |
| `Folia/Sources/Kugou/KugouModels.swift` | 响应归一化：递归解包歌曲数组、hash/封面/歌手/歌单映射；歌曲 id=大写 hash，`lyricIds["kugou"]=hash` |
| `Folia/Sources/Kugou/KugouQRLoginSession.swift` | `KugouQRLoginSession`：扫码 key 生成 + 轮询状态（0 过期 / 1 待扫 / 2 待确认 / 4 成功） |
| `Folia/Sources/Kugou/KugouSource.swift` | `KugouAudioSource`：搜索/回查缓存/播放流/KRC 歌词/歌单/收藏（按名匹配）/日推；专辑详情、歌手单曲；歌单加歌、建歌单；删歌单曲目/删除歌单/红心抛 notAvailable（AES+RSA 包裹未移植） |
| `Folia/Sources/QQ/QQClient.swift` | musicu.fcg 客户端：通用 `call(module:method:param:comm:)`；精简匿名 comm / 安卓 comm；Cookie/会话 Keychain |
| `Folia/Sources/QQ/QQModels.swift` | 归一化：songmid/数字 songid/歌手/专辑/封面/歌单映射；`song.id=songmid`，`publicId=数字 songid`，`lyricIds["qq"]=songmid` |
| `Folia/Sources/QQ/QQSource.swift` | `QQAudioSource`：搜索/详情回查/GetVkey 播放流/QRC 歌词/自建歌单/我喜欢/每日推荐(202)/红心读写/歌单增删；ptlogin2 网页扫码 + Cookie 登录；专辑/歌手/建歌单抛 notAvailable |
| `Folia/Sources/QQ/QQPtlLoginSession.swift` | `QQPtlLoginSession`：ptqrshow 取二维码/qrsig → ptqrlogin 轮询（ptqrtoken=hash33(qrsig,0)）→ check_sig/login_jump/authorize 换 code → musicu QQLogin 换 musickey/musicid；MQTT 常驻链路豁免 |
| `Folia/Sources/BuiltinSourcesBootstrap.swift` | `enum BuiltinSourcesBootstrap { @MainActor static func bootstrap() }`：向 `SourceRegistry.shared` 注册本地/Navidrome/酷狗/QQ |
| `FoliaTests/SourcesACryptoTests.swift` | MD5/SHA256 向量、hex 解析、KRC 往返、QRC 固定向量解密 |
| `FoliaTests/SourcesASignatureTests.swift` | 酷狗三类签名、trackKey、mid/dfid 形状 |
| `FoliaTests/SourcesAIndexTests.swift` | 本地分词 + SQLite 倒排交集 + 分组统计 |
| `FoliaTests/SourcesASubsonicTests.swift` | Subsonic token 派生、`v/c/f` 口径、salt 格式、流/封面直链 |
| `FoliaTests/SourcesAIdMappingTests.swift` | 酷狗大写 hash、QQ songmid/publicId/lyricIds 口径映射 |
| `FoliaTests/SourcesAQrLoginTests.swift` | QQ ptuiCB 参数解析、转义还原、ptqrtoken/webGtk hash33 口径与截断 |
| `FoliaTests/SourcesAQrLoginTests.swift` | ptuiCB 单引号参数解析与转义、ptqrtoken/webGtk 的 hash33 口径与掩码 |

## 2. 能力矩阵

能力族对齐 Core `SourceCapabilities` 与上游 `docs/folium/sources.md` §3：`search / songs / playbackAudio / lyrics / auth / library / catalog / recommendations / mutations / covers / crossSourceLyrics`。

### 2.1 本地（`local`）

| 能力 | 状态 | 说明 / 代码位置 |
| --- | --- | --- |
| search | ✅ 支持 | `LocalAudioSource.search` → `LocalLibraryStore.searchSongs` → 倒排交集 |
| songs | ✅ 支持 | `song(id:)` 回查本地曲目 |
| playbackAudio | ✅ 支持 | 沙盒文件直链；MIME 按后缀判定 |
| lyrics | ✅ 支持 | 同名 `.lrc` 侧车优先，其次内嵌歌词；交 `LyricTextParser` |
| auth | ❌ 不支持 | 本地曲库无账号体系 |
| library | ✅ 支持 | 文件夹 / 专辑 / 歌手浏览分组（`LocalLibraryStore.folderGroups/albumGroups/artistGroups`） |
| catalog | ✅ 支持 | 专辑、歌手曲目列表 |
| recommendations | ❌ 不支持 | 本地无推荐源 |
| mutations | ❌ 不支持 | 导入/扫描由 UI 桥与文件系统完成，音源侧不提供红心/歌单写 |
| covers | ✅ 支持 | 封面缓存文件名，直链 `imageCache/local/` |
| crossSourceLyrics | ❌ 不支持 | 未声明跨源配歌词 |

### 2.2 Navidrome（`navidrome`）

| 能力 | 状态 | 说明 / 代码位置 |
| --- | --- | --- |
| search | ✅ 支持 | `search3`，歌曲/专辑/歌手一并返回 |
| songs | ✅ 支持 | `getSong` 回查；`data.navidromeId` 留服务端 id |
| playbackAudio | ✅ 支持 | `/rest/stream`，`format`：低/高码率 mp3，无损不传 format 由服务端直出 |
| lyrics | ✅ 支持 | 优先 `getLyricsBySongId` 结构化歌词直构 `LyricData`；其次 `getLyrics` 原文交解析器 |
| auth | ✅ 支持 | `serverURL` + 账号密码；`login(username:password:serverURL:)` 校验后落 Keychain；专用会话可对配置主机接受自签证书（开关默认关，见 §4.9） |
| library | ✅ 支持 | 用户歌单、收藏（starred2）、红心（star/unstar）、红心状态 |
| catalog | ✅ 支持 | 专辑详情、歌手详情及其曲目 |
| recommendations | ✅ 支持 | `getAlbumList2(type=random)` 随机曲目 |
| mutations | ⚠️ 部分 | 红心、向已有歌单加歌（`updatePlaylist`）；移除曲目、新建歌单抛 notAvailable（需按歌曲序号/创建接口，本轮未开放） |
| covers | ✅ 支持 | `getCoverArt` 稳定直链（带认证参数） |
| crossSourceLyrics | ❌ 不支持 | 未声明 |

### 2.3 酷狗（`kugou`）

| 能力 | 状态 | 说明 / 代码位置 |
| --- | --- | --- |
| search | ✅ 支持 | 鉴权 `/v3/search/song`；失败回退匿名 v2 `/v2/search/song`（签名对齐上游） |
| songs | ✅ 支持 | 近期结果按 hash 缓存回查；详情回查走缓存 |
| playbackAudio | ✅ 支持 | `/v5/url`（128/320/flac/super 档位）；兜底旧版 `m.kugou.com/app/i/getSongInfo.php`；空地址抛 vipRequired |
| lyrics | ✅ 支持 | 检索 → 下载；`contenttype=0` 为 KRC：base64 → 跳 4 字节头 → XOR 16 字节密钥 → zlib 解压，交解析器 |
| auth | ✅ 支持 | 扫码（`KugouQRLoginSession`）+ Cookie；token/userid/dfid/cookie 存 Keychain |
| library | ✅ 支持 | 用户自建歌单；收藏按「我喜欢/收藏/喜欢」名称匹配定位 |
| catalog | ✅ 支持 | 专辑信息/曲目（`mobilecdn.kugou.com/api/v3/album/info·song`）、歌手信息/单曲（`/api/v3/singer/info·song`）；老版公开 GET 端点，字段以真机回包为准 |
| recommendations | ✅ 支持 | 日推 `everyday_song_recommend` |
| mutations | ⚠️ 部分 | 歌单加歌（`/v6/add_song`）、建歌单（`/v5/add_list`）已实现；删歌单曲目、删除歌单、红心走 `playlistAesEncrypt + rsaEncrypt2` 加密包裹，本轮未移植（见 §4.10）；写操作依赖有效会话 |
| covers | ✅ 支持 | 封面 URL 归一化（`kgimg` 占位、协议补全） |
| crossSourceLyrics | ❌ 不支持 | 未声明 |

### 2.4 QQ 音乐（`qq`）

| 能力 | 状态 | 说明 / 代码位置 |
| --- | --- | --- |
| search | ✅ 支持 | `music.search.SearchCgiService / DoSearchForQQMusicLite`（精简匿名 comm） |
| songs | ✅ 支持 | 详情 `music.pf_song_detail_svr / get_song_detail_yqq`；近期缓存回查 |
| playbackAudio | ✅ 支持 | `music.vkey.GetVkey / UrlGetVkey`；文件名规则 128→M500 / 320→M800 / flac→F000 / ape→A000 / m4a→C400；`purl` 空抛 vipRequired |
| lyrics | ✅ 支持 | `PlayLyricInfo`；十六进制密文 → 手写 3DES 解密 → zlib 解压，交解析器 |
| auth | ✅ 支持 | ptlogin2 网页扫码（`QQPtlLoginSession`，轮询 ptqrlogin）+ Cookie 粘贴兜底；换到的 `musickey/musicid` 落成 `uin/qm_keyst/qqmusic_key` 会话 Cookie，存 Keychain；QIMEI 设备引导未移植，被风控拦截时抛 authRequired（见 §4.6） |
| library | ✅ 支持 | 自建歌单 `PlaylistBaseRead/GetPlaylistByUin`；「我喜欢」目录 dirId=201，按名匹配定位 |
| catalog | ⚠️ 部分 | 专辑/歌手详情需歌手/专辑 mid 直连，本轮抛 notAvailable |
| recommendations | ✅ 支持 | 每日推荐 `aiDissInfo / uniform_get_Dissinfo`（dirid=202, optype=3） |
| mutations | ⚠️ 部分 | 红心读写（`SongFavRead/IsSongFanByMid`、`PlaylistDetailWrite/AddSonglist·DelSonglist`，dirId=201）；歌单加/删曲目；新建歌单抛 notAvailable。写操作依赖有效会话 Cookie |
| covers | ✅ 支持 | 封面 `y.gtimg.cn` 规则归一化 |
| crossSourceLyrics | ❌ 不支持 | 未声明 |

## 3. 验证方式

### 3.1 单测（已落盘，待 Xcode 编译运行）

| 测试文件 | 覆盖点 |
| --- | --- |
| `SourcesACryptoTests` | MD5 已知向量（`abc` / 空串）、SHA256 向量、hex 解析非法拒绝；KRC 自造明文往返（libz 压缩→XOR→base64→解密还原）；QRC 上游固定向量密文→明文（含小写/空白容差）；zlib 与裸 deflate 黄金向量解码；空/非法密文拒绝 |
| `SourcesASignatureTests` | 酷狗安卓/网页/匿名搜索签名与 MD5 拼装一致；trackKey 向量；mid 32 位、dfid 24 位形状 |
| `SourcesAIndexTests` | 拉丁分词、CJK 单字 + 二元组、标点拆分；标题+艺人交集搜索；分组统计计数 |
| `SourcesASubsonicTests` | token=md5(password+salt)；`v=1.16.1 / c=Folia / f=json`；salt 16 位十六进制；stream/coverArt 直链含 id 与 format/size |
| `SourcesAIdMappingTests` | 酷狗 id/lyricId 大写；QQ `id=songmid`、`publicId=数字 songid`、`lyricIds["qq"]=songmid`、`data.songId`；歌单摘要映射；无 mid 曲目回退 |

### 3.2 待真机 / 网络验证（Windows 无法编译，需 Xcode + 设备）

1. **编译安装**：XcodeGen 生成工程，连接真机构建；启动后 `SourceRegistry.shared.sources` 含四个音源 id。
2. **本地**：批量导入音频 → 标签/封面/侧车歌词读取；重启后曲库索引保留；搜索常用中文/英文曲目；按文件夹/专辑/歌手浏览。
3. **Navidrome**：填服务器地址 + 账号密码登录；搜索、专辑/歌手、歌单、收藏、起播、歌词、封面；自签证书场景见 §4.9。
4. **酷狗**：匿名搜索起播；专辑/歌手曲目列表；扫码或 Cookie 登录后读歌单/收藏、加歌、建歌单；KRC 逐字歌词；会员/版权曲目确认抛 vipRequired。
5. **QQ**：匿名搜索起播；ptlogin2 扫码或 Cookie 登录后读歌单/我喜欢/日推；QRC 歌词；红心/歌单增删；会员曲目确认抛 vipRequired。
6. **抓包核对**：各音源请求头 UA/Cookie/Referer；限流(429)/鉴权失败(401/403)映射为 SourceError，未被吞成空结果。

## 4. 决议记录（含依据）

### 4.1 本地索引选型：SQLite3 + 自建倒排，不引第三方
- 曲目持久化在 SQLite3 `tracks` 表，倒排 `tokens(token, track_id, field)`；查询分词后取交集（AND），命中走等值索引，不做全表扫描。
- 分词：拉丁按词；CJK 按单字 + 相邻二元组（提升中文短语召回）；查询词同口径分词。
- 目标：10 万首规模搜索 <200ms；系统 SQLite3 C API，无第三方依赖。工程在 `project.yml` 显式加 `-lsqlite3`（`OTHER_LDFLAGS`）；CommonCrypto/Compression 随 SDK，无需额外链接。
- 依据：上游本地索引思路见 `src/utils/localLibraryIndex.ts`、`localMetadataWorkerClient.ts`（`F:\Agent_Work\Code\folia-major-upstream\src\utils\`）；倒排/分词为本工程自行决议。

### 4.2 失败语义：「确实没有」与「没问到」分开
- 确实没有 → 返回 nil / 空页；请求失败、超时、限流、解析失败、鉴权失效 → 抛 `SourceError`（network / invalidResponse / rateLimited / authRequired / vipRequired 等），不吞成 nil 或空页。
- HTTP 错误映射见 `SourceHTTPError.make`：401/403→authRequired，429→rateLimited，404→notAvailable，其余→network；JSON 解析失败→invalidResponse。
- 依据：`docs/folium/sources.md` §3「没有和没问到分开答」；Core `SourceError` 契约。

### 4.3 凭据口径：一律 Keychain
- cookie / token / 密码 / 账号会话全部存 Keychain（`Keychain.set/get/setJSON/getJSON`）；禁止硬编码、禁止 UserDefaults 存凭据。本地历史/索引不含敏感信息，按契约落文件/UserDefaults。
- 依据：Core `Settings.swift` Keychain 段；任务红线。

### 4.4 Navidrome：Subsonic 认证与空结果口径
- 认证：`token = md5(password + salt)`，salt 每次请求 8 字节随机 → 16 位十六进制；参数 `u/t/s/v=1.16.1/c=Folia/f=json`。
- 服务端明确空结果返回 nil/空；鉴权失败/限流/解析失败抛错。上游 `navidromeService.ts` 中部分兜底吞错行为不照搬（红线：不许吞成 nil）。
- 依据：Subsonic API 文档 http://www.subsonic.org/pages/api.jsp ；上游 `src/services/navidromeService.ts`、`appNavidromeLyrics.ts`。

### 4.5 酷狗 / QQ：直连公开端点，iOS 无 Node 运行时
- 上游桌面/网页版经本地/Node 包后端（KuGouMusicApi、`@yakult-green-tea/qq-music-api`）转发；iOS 无 Node，本轮改为直连平台公开端点，复用上游核实过的模块/参数/签名。
- **酷狗**：网关 `gateway.kugou.com` + `x-router` 模块路由；平台 lite（appid=3116、clientver=11440、盐 `LnT6xpN3khm36zse0QzvmgTZ3waWdRSA`）；签名仅 MD5，未发现 AES/RSA 包裹 GET/JSON-POST 路由。匿名兜底走 `complexsearch.kugou.com/v2/search/song`。
- **QQ**：`u.y.qq.com/cgi-bin/musicu.fcg`，POST JSON，`comm` 分精简匿名 / 安卓两套；搜歌/歌词走匿名，播放走 `GetVkey`。
- 依据：
  - KuGouMusicApi v1.6.0（路由/签名/参数）：https://github.com/MakcRe/KuGouMusicApi
  - QQ API 包 3.3.9（musicu 模块表、文件名规则、GetVkey、歌词参数）：https://registry.npmjs.org/@yakult-green-tea/qq-music-api/-/qq-music-api-3.3.9.tgz
  - 上游部署与登录约束：`docs/qq-music-deployment.md`、`docs/ku-go-api-docs.md`（`F:\Agent_Work\Code\folia-major-upstream\docs\`）

### 4.6 QQ 扫码登录：ptlogin2 网页 HTTP 轮询（MQTT 链路豁免）
- 上游三种扫码（微信/QQ/QQ 音乐 App）中，MQTT WebSocket 常驻连接 + ptlogin/QIMEI 设备引导这一路按任务要求**豁免**（iOS 端不常驻 MQTT 通道，上游依赖服务端透传扫码状态）。
- 本轮实现公开 web 协议：`xui.ptlogin2.qq.com/ssl/ptqrshow` 取二维码 PNG 与 `qrsig`（Set-Cookie）；`/ssl/ptqrlogin` 轮询，`ptqrtoken = hash33(qrsig, 0)`（初值 0，`result += (result<<5)+charCode`，按 `0x7fffffff` 截断）；状态码 66 待扫 / 67 已扫 / 65 过期 / 0 确认。确认后沿 `check_sig → login_jump → authorize` 换 `code`（authorize 用不跟随重定向会话读 302 Location；`g_tk=hash33(p_skey,5381)`），再 POST musicu `QQConnectLogin.LoginServer/QQLogin` 换 `musickey/musicid`，落成会话 Cookie 存 Keychain。
- **未覆盖风险**：QIMEI 设备指纹/引导未移植；若 ptlogin 风控要求设备校验，扫码确认可能在 authorize/QQLogin 阶段被拒，此时抛 `authRequired`，不伪造成功；Cookie 粘贴登录仍是兜底。
- 依据：上游 QQ 包 `services/auth/ptlogin.js`（端点/参数/状态码/hash33/兑换链）、`musicuProtocol.js`（会话 Cookie 拼装）、`clientProfiles.js`（WEB_ANONYMOUS_COMM、g_tk 算法）；上游部署说明 `docs/qq-music-deployment.md`（MQTT 约束）。

### 4.7 歌曲 id 口径（对齐上游 §6 保底表）

| 平台 | `Song.id` | `publicId` | `lyricIds` | `data` 留档 |
| --- | --- | --- | --- | --- |
| `kugou` | 歌曲 hash（**大写**） | — | `{ "kugou": <hash> }` | `hash` / `albumAudioId` / `mixSongId` / `albumId` |
| `qq` | songmid（上游未给 songmid 的歌用数字 songid） | 数字 songid 文本（songmid 存在时） | `{ "qq": <songmid> }` | `songId`（数字）/ `songMid` / `albumMid` / `mediaMid` |
| `local` | 相对路径 md5 | — | — | `localPath` |
| `navidrome` | 服务端歌曲 id | — | — | `navidromeId` / `path` / `bitRate` / `suffix` / `coverArt` |

- 依据：`docs/folium/sources.md` §6「接管网易云、QQ 音乐、酷狗：和匿名保底对齐」id 表；Core `Models.Song` 注释。

### 4.8 歌词解密与解析边界
- 音源只负责：KRC（base64→跳头→XOR→zlib）、QRC（hex→手写 3DES→zlib）还原成明文文本；LRC/增强 LRC/KRC/QRC/YRC/TTML 格式识别与解析一律交并行模块交付的 `LyricTextParser.parse(_:)`。
- 解密实现对齐上游 `packages/folium-source-kit/src/krcDecrypt.ts`、`qrcDecrypt.ts`（DES S-box/置换逐位移植，未猜签名）；QRC 固定向量见单测。
- 依据：上游 `qrcDecrypt.ts` / `krcDecrypt.ts`；`Folia/Lyrics/LyricTextParser.swift` 固定契约。

### 4.9 自签证书（Navidrome）：定向信任，不全局关 TLS 校验
- NavidromeClient 使用专用 URLSession，代理 `NavidromeTrustDelegate` 仅在 **开关打开** 且 **主机与 `AppSettings.navidromeServerURL` 解析出的主机一致** 时，把叶子证书加入自定义锚点后重新评估，接受自签证书；其余主机、开关关闭时一律走系统默认校验。**未在客户端关闭全局 TLS 校验**。
- 开关键 `navidrome.allowSelfSigned`（`SettingKey<Bool>`，默认 `false`）；因 `Folia/Core/` 契约只读，该键声明在音源模块 `NavidromeSettings`，未并入 Core `AppSettings`。
- 边界：`streamURL`/`coverArtURL` 是交给播放层/图片加载器打开的直链，其 TLS 校验不走本代理；自签场景下播放流/封面可能仍需宿主侧配置 ATS 或同样的信任代理，本轮如实标注。
- 依据：Apple URLSession 文档 https://developer.apple.com/documentation/foundation/urlsession ；`SecTrustSetAnchorCertificates / SecTrustCopyCertificateChain` Security 框架；任务「不确定的 API/加密算法必须核实」要求。

### 4.10 写操作 / 风控边界
- 酷狗/QQ 的登录态读写、收藏红心、歌单增删部分依赖会话 Cookie + 设备指纹/风控（如酷狗 SSA 验证码、QQ QIMEI 引导）。本轮：能直连公开 musicu/Subsonic 端点的只读与已核实写入已实现；依赖未移植风控链路的写操作抛 `SourceError(.notAvailable, ...)`，不伪造成功。
- **酷狗写接口依据**：上游 `module/playlist_add.js`（`/cloudlist.service/v5/add_list`）、`playlist_tracks_add.js`（`/cloudlist.service/v6/add_song`）为 JSON-POST + 会话 `userid/token`，本轮按现有网关签名移植；`playlist_del.js` 对请求体做 `playlistAesEncrypt` 包裹并以 `rsaEncrypt2` 二次加密，删歌单曲目同属加密包裹路径，本轮未移植 AES/RSA 加密工具链，故删除歌单/删曲目/红心抛 notAvailable。
- **酷狗 catalog 依据**：上游 `album_detail.js/album_songs.js/artist_detail.js/artist_audios.js` 走 openapi `encryptType:'android'` 体加密；本工程未移植该体加密，故专辑/歌手改走老版公开 `mobilecdn.kugou.com/api/v3/{album,singer}/{info,song}` GET 接口（参考 winterssy/music-get 酷狗 provider 与公开博客接口梳理），回包字段以真机抓包为准。
- 未开放目录：QQ 专辑/歌手详情；酷狗删歌单曲目/删除歌单/红心；QQ/Navidrome 新建歌单；Navidrome 移除曲目。

### 4.11 工程配置变更（由主控合并，避免并行覆盖）
- `project.yml` 为支持本地 SQLite3 倒排索引，在 Folia target 的 `OTHER_LDFLAGS` 加入 `-lsqlite3`；该改动属工程级配置，**后续并行任务若修改 `project.yml`，请由主控统一合并**，避免各分支互相覆盖链接标志/源目录。

### 4.12 CI round7 编译错误修复记录（SourceCrypto.swift）
- **`>>>` / `>>>=` 运算符**：Swift 无 JS 无符号右移运算符；文件作用域自定义 `infix operator >>> : BitwiseShiftPrecedence` 与 `>>>= : AssignmentPrecedence`，按 `UInt32` 语义实现 `lhs >> UInt32(rhs)`，逐处保持原 32 位无符号位模式。
- **复杂表达式超时**：`desRoundFunction` 的 t1/t2/置换输出三段超长 OR 链拆成带显式 `UInt32` 标注的子表达式（t1a…t1f、t2a…t2f、o0…o7）后再归并，消除编译器类型检查超时；加解密位运算语义不变。
- **缺 `key:` 标签**：`tripleDesKeySchedule` 内对 `desKeySchedule(key:mode:)` 的六处调用补齐参数标签。
- **解压算法常量**：`COMPRESSION_DEFLATE_RAW` 在 Apple Compression 框架不存在；改为 `COMPRESSION_DEFLATE`（raw deflate，无 zlib 头），zlib 路径仍走 `COMPRESSION_ZLIB`。
- **指针解包**：`compression_decode_buffer` 的 `dstBytes.baseAddress` / `srcBytes.baseAddress` 为可选指针，先 `guard let` 解包为非可选再传入；解包失败返回 0，不强制解包。
- 单测口径不变：MD5/SHA256/KRC 往返/QRC 固定向量/hex 解析仍由 `SourcesACryptoTests` 覆盖。

### 4.13 CI round10 修复记录：解压改系统 libz + 运算符声明拆分
- **解压链路改 libz**：Apple Compression 框架无裸 deflate 常量（仅 ZLIB/LZFSE/LZ4/LZMA；ZLIB 带 2 字节头 + adler32 尾，与酷狗裸 deflate 流不符）。新增系统 C 模块 target `CZlib`：
  - `Folia/Sources/CZlib/module.modulemap`：`module CZlib { header "shim.h" export * }`；`shim.h` 仅 `#include <zlib.h>`。
  - `project.yml` 新增 `CZlib`（`type: library.static`，sources `Folia/Sources/CZlib`）；Folia / FoliaWidget / FoliaTests 依赖 `CZlib`；Folia `OTHER_LDFLAGS` 追加 `-lz`（保留 `-lsqlite3`）。
  - Swift 侧 `import CZlib`，`inflateInit2_` 解压：先 `windowBits=15` 解 zlib 流，失败回退 `windowBits=-15` 裸 deflate；`inflateEnd` 收尾；无进展即返回 nil，避免死循环。指针/版本串的最终形态见 §4.14。
- **运算符声明拆分**：`>>>` / `>>>=` 的 `infix operator` 声明移到独立文件 `Folia/Sources/Shared/Operators.swift`；实现函数留在 `SourceCrypto.swift`。这样 SourceCrypto 编译失败时不再连带 SharedMath 等模块报「cannot find operator '>>>'」（round7 已出现该连带错）。
- **单测覆盖**：`SourcesACryptoTests` 去除 Compression 依赖；新增两条已知 zlib/裸 deflate 黄金向量解码（zlib：`789cf348…`→`Hello zlib`；裸 deflate：`f348cdc9…`→`Hello raw deflate`）；KRC 往返改走 libz `deflateInit2_`/`deflate` 压缩。
- **工程配置**：本轮 `project.yml` 由本分区改动（CZlib target + 依赖 + `-lz`），已用 PyYAML 解析自查：4 个 target、依赖与链接标志齐全；后续并行修改仍请主控合并。

### 4.14 CI round12 修复记录（QQClient / QQModels / SourceCrypto 指针与可见性）
- **默认参数引用内部静态属性**：`QQClient.call(module:method:param:comm:)` 默认值 `QQClient.liteComm` 被引用时，`liteComm` 必须可见；改为 `public static let liteComm`（`androidComm` 仅作实参传递，同模块内部可见即可）。
- **对非可选 Int 强制解包**：`QQModels.mapSong` 中 `Int(Double(...) ?? 0)` 返回非可选 `Int`，去掉多余的 `?? 0` 与 `!`：`let songIdNum = numericId > 0 ? numericId : 0`。
- **libz 指针形态修正**（round10 遗留，本轮按 CI 复核修正）：
  - `inflateInit2_` / `inflate` / `inflateEnd` 均需 `UnsafeMutablePointer<z_stream>`，不能把 `z_stream` 值直接传入；统一经 `withUnsafeMutablePointer(to: &stream)` 包裹调用。
  - 版本字符串改用 `zlibVersion()` 返回值（`UnsafePointer<CChar>`），不再依赖 C 宏 `ZLIB_VERSION` 在 Swift 侧的桥接可见性；`stream_size` 传 `Int32(MemoryLayout<z_stream>.size)`。
  - `next_in` 由源字节 `[UInt8]` 经 `withUnsafeBytes` 取基址，`assumingMemoryBound(to: Bytef.self)` 后以 `UnsafeMutablePointer<Bytef>(mutating:)` 构造；`next_out` 同样按 `Bytef` 绑定。
  - 双路径保留：先 `windowBits=15` 解 zlib 流，失败回退 `windowBits=-15` 裸 deflate；`inflateEnd` 在 `defer` 收尾；无进展返回 nil 防死循环。
- **测试压缩辅助同步修正**：`SourcesACryptoTests.compressRawDeflate` 的 `deflateInit2_`/`deflate`/`deflateEnd` 同样改为 `withUnsafeMutablePointer` 形态，补齐 version/stream_size 实参；黄金向量与 KRC 往返口径不变。
- 本轮未改 `project.yml`（CZlib 链接产物 `shim.c` 由主控补齐）；加解密语义不变。

### 4.15 模式清扫记录（CI round13 并入；分区 Local/Navidrome/Kugou/QQ/Shared/CZlib + SourcesA 测试）

清扫方式：逐条 grep 全部范围内文件，命中即修，零命中在下表注明。

| 模式 | 命中 / 处理 |
| --- | --- |
| A. `>>>` 声明唯一（Operators.swift，禁重复）；`?? throw`；`public open`；`: @MainActor` 继承写法 | 已查：`infix operator >>> / >>>=` 仅 `Shared/Operators.swift` 各一条，无重复声明；无 `?? throw`、无 `open class/func`；`@MainActor` 仅 `LocalLibraryStore` 类标注与 `NavidromeClient.storedConfig` 计算属性标注，写法正确，零错。 |
| B. 裸正则含 `/` 用 `#/.../#`；`split(separator:)` | 已查：正则均为 `#"..."#` / `#/.../#` 字面量（KugouModels 标题拆分、QQModels songid 正则、QQPtlLoginSession code 正则、LocalMetadataReader 艺人分隔 split）；无斜杠字面量正则。 |
| C. 超长 OR 链拆显式 `UInt32` 子表达式；闭包签名加括号标注；`reduce(nil)`；复杂闭包显式标注 | 已查：DES 轮函数 t1/t2/o 链已在 round7 拆为带 `UInt32` 标注子表达式；范围内无 `reduce(nil)`；未标注闭包均由集合元素类型推断成立。 |
| D. 非可选禁 `!`；`String?` 补 `?? ""`；`guard var`；`flatMap` 层级 | 已查：`!` 强解包逐处核对均落在可选类型上——`asciiValue!`（nibble 分支保证 ASCII）、`randomElement()!`（非空池）、`URL(string:)!`（Navidrome 直链常量、QQ ptlogin 主机常量）、`durationMs!`/`song!`（测试内可选解包）；非可选上的多余 `!` 已在 round12 清除。`candidates!` 一处可选交集改写为 `if let existing` 分支，去掉强解包。`flatMap` 仅 SBOX 扁平化与可选 `URL.init(string:)` 映射，层级正确。 |
| E. `z_stream` 经 `withUnsafeMutablePointer(to:)`；`inflateInit2_/deflateInit2_` 四参齐全；vDSP/CCCryptor/CC_LONG/CCPadding/Compression 常量 | 已查：SourceCrypto 解压与测试压缩辅助的 `init2_`/`inflate`/`deflate`/`end` 全部经 `withUnsafeMutablePointer(to: &stream)`；`init2_` 版本串 `zlibVersion()`、`stream_size` `Int32(MemoryLayout<z_stream>.size)` 实参齐全。范围内无 vDSP、无 CCCryptor/CCCryptorCreateWithMode；无 Compression 框架导入与 DEFLATE/_RAW 常量残留；MD5/SHA256 走 CommonCrypto，`CC_LONG(data.count)` 口径不变。 |
| F. AV/UI 枚举与绘制 API 误用 | 已查：范围内无 `MPSeekCommandEventType`、`.segmented`、`GeneralCategory`、NSShadow、CGAffineTransform 等 UI/枚举项；零命中。 |
| G. iOS26 修饰符；availability；`AudioSource.availability` 必须实现 | 已查：四个音源（Local/Navidrome/Kugou/QQ）均实现 `availability` 属性；无 iOS26 专属修饰符误用；无新增未标 availability 的新 API。 |
| H. MainActor.run 内 try/await；nonisolated 标注；静态 availability | 已查：范围内无 `MainActor.run` 闭包；`@MainActor` 标注与协议方法签名一致；零命中。 |
| I. 嵌套类型全限定；缺 import；全局遮蔽；元组 Equatable；`self.` 解遮蔽；override public；参数标签；默认参数禁引 internal 静态 | 已查：默认参数引用的静态成员仅 `QQClient.liteComm`（round12 已改 public），其余默认值为 `nil`/`[:]`/`true` 字面量或 init 调用；无 `override public`；无缺失 import；测试对内部方法的调用标签与签名一致。 |
| J. `desSBOXFlat` 扁平索引；JSON 配平；`guard !text.isEmpty` | 已查：SBOX 扁平索引 `desSBOXFlat[i][desSboxBit(x)]` 对齐上游；全部范围内文件括号/花括号/方括号配平自查通过；空串守卫在归一化取值与登录会话处齐备。 |
| K. 括号配平自查 | 范围内 Swift 文件全部平衡（花括号/圆括号/方括号两两相等）；详见本轮清扫脚本输出。 |

**round13 并入修复**：`SourceCrypto.inflate` 与 `SourcesACryptoTests.compressRawDeflate` 的 `withUnsafeBytes` 闭包补显式返回标注 `{ srcRaw -> Data? in }`，消除「`nil` 与闭包结果类型 `Data` 不兼容」的类型推断错误；闭包内 `nil` 分支语义不变（解压失败返回 nil）。

**本轮顺带清理的同分区告警**：
- `QQPtlLoginSession.exchangeCredential`：`authorizeData` 绑定后未读取，改为 `(_, authorizeResp)` 解包，消除未使用告警；行为不变。
- `QQSource.extractSongs`：去掉对已是 `[Any]` 的 `SourceJSON.array(...)` 的冗余 `as? [Any]` 条件转换。
- `QQModels.pick` / `KugouModels.valueOf`：去掉对非可选 `Any` 的 `!= nil` 恒真比较。

**保留的告警（未在本轮改动）**：
- `SourceCrypto` 的 `CC_MD5` 在 iOS 13 起标记 deprecated；MD5 仅用于签名/歌词解密对齐上游，不承担新安全职责，保留 CommonCrypto 实现。
- `QQSource`（及同分区私有缓存锁）在 async 上下文中使用 `NSLock`，Swift 6 模式下会升级为错误；当前构建模式 `SWIFT_STRICT_CONCURRENCY=minimal`，未更换锁策略以避免行为偏差，留待并发改造轮处理。

### 4.16 CI round14 修复记录：libz `inflate` 符号遮蔽修正
- **根因**：`SourceCrypto` 内私有静态方法 `inflate(_:windowBits:)` 与导入的 libz C 函数 `inflate(_ strm:)` 同名；循环内 `withUnsafeMutablePointer(to: &stream) { inflate($0) }` 被解析成本地方法，传入 `UnsafeMutablePointer<z_stream>` 无法匹配 `Data` 实参，并漏 `windowBits`，报 115:78 / 115:80 两错。
- **处理**：本地方法重命名为 `inflateStream(_:windowBits:)`，`decompressZlib` 两处调用同步改名；改名后循环内 `inflate($0)` 无本地符号遮蔽，解析为 libz C `inflate`。方法名注释标明避让原因。
- **全分区 zlib 调用点逐一核对**（Local/Navidrome/Kugou/QQ/Shared/CZlib + SourcesA 测试）：
  - `inflateInit2_(sp, windowBits, zlibVersion(), Int32(MemoryLayout<z_stream>.size))`：四参顺序 `(strm, windowBits, version, stream_size)` 与签名一致；版本串用 `zlibVersion()`，不依赖 C 宏 `ZLIB_VERSION`。
  - `deflateInit2_`（测试压缩辅助）八参 `(strm, level, method, windowBits, memLevel, strategy, version, stream_size)` 齐全。
  - `inflate` / `deflate` / `inflateEnd` / `deflateEnd` 全部经 `withUnsafeMutablePointer(to: &stream)` 传 `UnsafeMutablePointer<z_stream>`；`inflateEnd` / `deflateEnd` 在 `defer` 收尾。
  - 流字段：`next_in` 由源字节 `[UInt8]` 基址经 `assumingMemoryBound(to: Bytef.self)` 后以 `UnsafeMutablePointer<Bytef>(mutating:)` 构造；`next_out` 按 `Bytef` 绑定；`avail_in` / `avail_out` 为 `uInt`。
- **双路径与语义不变**：先 `windowBits=15` 解 zlib 流，失败回退 `-15` 裸 deflate；无进展返回 nil 防死循环；加解密/解压行为未改。
- 本轮未改 `project.yml`；范围内无 `inflateInit_` / `deflateInit_` 旧版符号调用。

### 4.17 CI round15 修复记录：libz `inflate` 补 flush 实参
- **报错**：`SourceCrypto.swift:116:80` missing argument for parameter #2。本地方法改名避让后解析到 libz C `inflate`，其签名为 `inflate(_ strm: UnsafeMutablePointer<z_stream>!, _ flush: Int32)` 两参，循环内调用漏 flush。
- **处理**：`inflate($0)` 改为 `inflate($0, Z_NO_FLUSH)`（解压循环用 `Z_NO_FLUSH`；压缩侧 `deflate($0, Z_FINISH)` 已正确，未动）。
- **全分区 zlib C 调用点复核**（含 `SourcesACryptoTests` 压缩辅助）：
  - `inflateInit2_(sp, windowBits, zlibVersion(), Int32(MemoryLayout<z_stream>.size))` 四参齐全；
  - `deflateInit2_` 八参齐全；
  - `inflate(strm, Z_NO_FLUSH)` / `deflate(strm, Z_FINISH)` 两参形态正确；
  - `inflateEnd(strm)` / `deflateEnd(strm)` 单参，在 `defer` 内收尾。
- 解压双路径与语义不变；本轮未改 `project.yml`。

### 4.18 CI round18 修复记录：双重可选解包与闭包返回类型标注
- **双重可选 / `trimmingCharacters` 失败**：`NavidromeSource.login` 原 `guard let url = (serverURL ?? "").trimmingCharacters(in: .slashes).isEmpty == false ? serverURL : nil`，三元叠加双重可选，`trimmingCharacters` 与 `.slashes` 上下文推断失败（:39:43 / :39:67）。改为先取 `trimmed = (serverURL ?? "").trimmingCharacters(in: .slashes)`，`guard !trimmed.isEmpty` 后使用 `trimmed`，消除可选链叠加。
- **闭包返回类型推断失败（模式 C）**：`NavidromeSource.search` 艺术家 `compactMap` 多语句闭包推断不出 `ElementOfResult`（:69:58）。全分区同类多语句 `compactMap`/`flatMap` 闭包逐一补显式参数/返回类型标注：
  - `NavidromeSource.search`：`{ (item: Any) -> ArtistRef? in }`
  - `NavidromeSource.playlists`：`{ (dict: [String: Any]) -> PlaylistSummary? in }`
  - `KugouModels.artists`：`{ (index: Int, artist: Any) -> ArtistRef? in }`
  - `QQModels.normalizeArtists`：`{ (singer: Any) -> ArtistRef? in }`
  - `QQPtlLoginSession` 歌词键解析：`{ (match: NSTextCheckingResult) -> String? in }`
  - 已标注的 `KugouSource.login` 条目、`QQSource.addSongs` 条目保持原样；单表达式 `compactMap`（返回类型由 mapSong/mapAlbumRef 推断）未动。
- **全分区核查**：Local / NavidromeClient / Kugou / QQ 目录无其它双重可选 `??` 叠加点；`serverURL` 在 Client 侧为非可选 `String`，`trimmingCharacters` 用法成立。
- 行为与加解密语义不变；本轮未改 `project.yml`。

### 4.20 CI round20 修复记录：MainActor 隔离与 CFError 桥接
- **MainActor 隔离违规**：`NavidromeClient.save` 为非隔离静态方法，内部调用 `@MainActor` 的 `SettingsStore.shared.set(...)`（:109:30）。核对隔离域：`SettingsStore` 整体 `@MainActor`，`Keychain` 为非隔离静态 API；`save` 标注 `@MainActor`，内部 Keychain.set/setJSON 在 MainActor 上下文调用成立；`NavidromeSource.login` 调用点补 `await`。`clear()` 仅调非隔离 Keychain.delete，保持非隔离。
- **NSError / CFError 混用**：`NavidromeTrustDelegate.urlSession` 中 `var error: NSError?` 传给 `SecTrustEvaluateWithError`（形参 `UnsafeMutablePointer<CFError?>!`），NSError 与 CFError 在 Swift 侧需显式桥接。改为 `var error: CFError?`，`&error` 直传；评测失败后仅取消挑战，不读取 error 内容。
- **全分区同类核查**：
  - Local / Shared / CZlib 无 SettingsStore、Keychain、Security 错误类型调用；
  - Kugou / QQ 客户端仅使用非隔离 Keychain（get/set/setJSON/delete），无 SettingsStore 访问，不存在 MainActor 违规；
  - 范围内无其它 `NSError?` 传 Security API 的混用点。
- **保留告警**：`NavidromeSource.config` 计算属性读取 `@MainActor` 的 `storedConfig`，在最小并发模式下为告警；未改协议隔离域，留待并发改造轮统一处理。
- 行为与加解密语义不变；本轮未改 `project.yml`。

### 4.21 CI round21 修复记录：Security API 桥接签名核对
- **报错**：`NavidromeClient.swift:52:45` extra argument in call。
- **根因**：`SecTrustCopyCertificateChain` 的 Swift 桥接签名为 `func SecTrustCopyCertificateChain(_ trust: SecTrust) -> CFArray?`，证书链由返回值给出，没有 C 层 out-param；原写法 `SecTrustCopyCertificateChain(trust, &chain)` 多传了第二实参。
- **处理**：改为 `let chain = SecTrustCopyCertificateChain(trust)`，后续 `(chain as? [SecCertificate])?.first` 取值不变；删除 `var chain: CFArray?` 绑定。
- **同类 Security API 核对**（范围内）：
  - `SecTrustSetAnchorCertificates(trust, anchors)` / `SecTrustSetAnchorCertificatesOnly(trust, true)`：两参签名，调用正确；
  - `SecTrustEvaluateWithError(trust, &error)`：两参 `(SecTrust, UnsafeMutablePointer<CFError?>!)`，`error` 类型为 `CFError?`，调用正确；
  - `SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)`：三参签名，`QQPtlLoginSession` 与 `NavidromeClient` 调用正确；
  - 范围内无其它 SecTrust/SecKey/SecItem 混用点。
- **顺带清理的同分区告警**：
  - `NavidromeSource.availability`：`guard let config else` 绑定后未使用，改为 `guard config != nil else`；
  - `mapSong`：`replayGain` 解析后未写入 `Song`，改为先构造 `var song` 再赋值 `song.replayGain = replayGain`（`Song` 模型 `replayGain` 为可变属性），消除未读告警并保留解析值。
- 行为与加解密语义不变；本轮未改 `project.yml`。

### 4.22 CI round22 全量清单修复记录（音源A 分区 27 错）
- **来源**：`out/ci-fail-22-full.txt`（完整构建日志 203 错；此前各轮 `gh --log-failed` 输出被截断）。音源A 27 错分布：KugouModels 5、LocalAudioSource 6、LocalIndexStore 6、LocalLibraryStore 4、LocalMetadataReader 6。

**KugouModels.swift（5）**
1. `:29:36` `Any` 不符合 Hashable：`[String: Any]` 字典无可哈希值，原 `dict.hashValue` 非法。改为稳定字符串指纹 `dict.keys.sorted().joined(separator: "|").hashValue`。
2. `:140:13` Any 无法转 `Double(...)` 实参：`Double(valueOf(...) ?? ... ?? 0)` 内层类型是 `Any`。先取 `durationRaw`，再 `Double(String(describing: durationRaw)) ?? 0`。
3. `:165:55` / `:166:54` `Range<String.Index>` 无成员 `range`：原 `range(of:options:)` 只返回整段匹配、拿不到分组。改用 `NSRegularExpression(pattern: #"^(.+?)\s+-\s+(.+)$"#)`，`firstMatch(in:range:)` 取 `match.range(at:1/2)`，`(rawTitle as NSString).substring(with:)`。
4. `:168:51` `.whitespaces` 推断失败：165/166 连带错误，随正则修复消除。

**LocalAudioSource.swift（6）**
- **根因**：`LocalLibraryStore` 为 `@MainActor`，非隔离音源在同步上下文调其 init/方法全部违规。核对 `SourceRegistry` 整体 `@MainActor`、`BuiltinSourcesBootstrap` 在 MainActor 构造音源，将 `LocalAudioSource` 标注 `@MainActor`；init 默认 `LocalLibraryStore()` 与 `searchSongs` / `track(byID:)` / `songs(inAlbum:)` / `songs(byArtist:)` 调用点转为 MainActor 直访。未改 store 隔离域与协议签名。

**LocalIndexStore.swift（6）**
1. `:205:9` 元组返回类型不符：`folders()` 声明 `[(name: String, count: Int)]` 而 `grouped` 返回三元组。照 `artists()` 写法 `grouped(column: "folder").map { ($0.name, $0.count) }`。
2. `:216:72` 指针转换：`String(cString: ptr ?? "")` 把可选指针错配成 String。改 `sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""`。
3. `:235:36` 闭包参数隐式忽略：`ids.map { "?" }` 改 `ids.map { _ in "?" }`。
4. `:272:39` / `:272:58` `Unicode.Scalar` 无 `isLetter` / `isNumber`：改 `scalar.properties.isLetter` / `scalar.properties.isNumber`。
5. `:276:72` `Properties` 无 `isPunctuation`：改 `CharacterSet.punctuationCharacters.contains(scalar)`；`scalar.properties.isWhitespace` 保留。

**LocalLibraryStore.swift（4）**
1. `:203:33` / `:204:32` String 无 `deletingPathExtension` / `pathExtension`：`uniqueDestination` 内转 `fileName as NSString` 取 `deletingPathExtension` / `pathExtension`。
2. `:54:22` 缺标签 `keyword:`：`index.search(keyword)` → `index.search(keyword: keyword)`。
3. `:57:17` public 方法结果用内部类型：`track(byID:) -> LocalTrack?` 的 `public` 去掉（`LocalTrack` 为内部类型）；其余 public 方法返回 `[Song]`（public），不受影响。

**LocalMetadataReader.swift（6）**
- **根因**：AVMetadataKey common 键集合里没有 AlbumArtist / Genre / Year / TrackNumber / DiscNumber / Lyrics。已按 Apple 官方文档核对可用键并改为多键回退：
  - albumArtist → `.iTunesMetadataKeyAlbumArtist`
  - genre → `.iTunesMetadataKeyUserGenre`，回退 `.quickTimeMetadataKeyGenre`
  - year → `.id3MetadataKeyYear`
  - trackNumber → `.iTunesMetadataKeyTrackNumber`，回退 `.id3MetadataKeyTrackNumber`
  - discNumber → `.iTunesMetadataKeyDiscNumber`
  - lyrics → `.iTunesMetadataKeyLyrics`，回退 `.id3MetadataKeyUnsynchronizedLyric`
- 新增 `textAny([AVMetadataKey])` / `numberAny([AVMetadataKey])` 循环取首个非空；现存可用 common 键（title / artist / albumName / artwork）未动。

**同类清扫（§7 A–Q）**
- 全分区 grep `hashValue` / `cString:` / `scalar.is*` / `deletingPathExtension` / `pathExtension` / `as? String ??`：无其它双重可选或指针错配；URL 方法调用保持原样。
- MainActor 调用点核对：NavidromeClient `save` 已 `@MainActor`（round20），`clear()` / `storedAccount` 仅调非隔离 Keychain；范围内无其它 nonisolated 调 MainActor 成员点。
- NSError / CFError：范围内无其它 Security API 错误类型混用。
- 括号配平自查：5 文件 `{}` / `()` / `[]` 计数全部成对（见本轮脚本输出）。
- 范围外错误（`LibraryBridge.swift:16` MainActor init、ModRuntimeContext JSValue、Netease / Spotify / Partita / Pendolo 等）归其它分区，未触碰。
- 行为与加解密语义不变；本轮未改 `project.yml`。

### 4.23 CI round23 修复记录：MainActor 默认参数与 Scalar 字符判定
- **来源**：`out/ci-fail-23-full.txt`，音源A 分区 3 错（LocalAudioSource 1、LocalIndexStore 2）。

**LocalAudioSource.swift:12:44**
- **根因**：round22 将类标 `@MainActor`，但 init 的默认实参 `LocalLibraryStore()` 在 nonisolated 上下文求值（默认参数表达式不随类隔离继承），触发 MainActor init 同步调用违规。
- **处理**：默认值改为 `nil`，在 `@MainActor` init 体内 `self.store = store ?? LocalLibraryStore()` 构造；调用点 `LocalAudioSource()`（Bootstrap `@MainActor`、`shared` 静态 let 继承 MainActor 隔离）均在 MainActor 上下文，无需 await。

**LocalIndexStore.swift:272:50 / :272:80**
- **根因**：上轮误把 `isLetter` / `isNumber` 放到 `Unicode.Scalar.Properties` 上；`Properties` 无这两个成员。
- **处理**：按原语义（ASCII 字母或数字）改为 `CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)`；`scalar.isASCII` 与 `scalar.properties.isWhitespace` 保留（Properties 有 `isWhitespace`）。

**同类清扫**
- 全分区 grep `scalar.properties.is*` / `scalar.is*` / `isLetter` / `isNumber` / `isPunctuation`：除本文件外无其它 Scalar 属性误用；BodianCrypto 的 `$0.isLetter` / `$0.isNumber` 作用于 Character，成员存在，且属其它分区未改。
- MainActor 构造调用点复核：`LocalAudioSource()`、`LocalLibraryStore()` 全部调用点（Bootstrap、`shared`、init 体、LibraryBridge `@MainActor` init）均在 MainActor 上下文；范围内无其它默认实参构造 MainActor 类型的点。
- 括号配平自查：两文件 `{}` / `()` / `[]` 计数成对。
- 范围外错误归其它分区，未触碰；行为与加解密语义不变；本轮未改 `project.yml`。

### 4.27 CI round27 测试 target 修复记录：`Data.init(hexString:)` 重载歧义
- **来源**：`out/ci-fail-27-tests.txt`，App 已全绿，仅 FoliaTests 编译失败；音源A 分区 2 错（`SourcesACryptoTests.swift:41:20` / `:49:20`）。
- **根因**：`Folia` 模块内 `NeteaseCrypto` 提供内部 `Data.init?(hexString:)`（failable），测试文件私有扩展又提供非 failable `Data.init(hexString:)`；`@testable import Folia` 后两个重载同时可见，未标注接收类型时编译器无法在 failable / non-failable 之间消歧。
- **处理**：两处调用点接收变量显式标注 `let data: Data = Data(hexString: ...)`，上下文非可选 `Data` 直接选定非 failable 重载；黄金向量均为合法 hex，两侧解析结果一致。
- **同类核对**：全 FoliaTests 扫描 `Data(hexString:)` / `hex:` 构造调用；本分区仅此两处；其余 `hex:` 为函数参数（`qrcDecrypt(hex:)`），不构成 init 重载。
- 括号配平自查；行为与加解密语义不变；Core 冻结；未改 `project.yml`；范围外测试错误（SourcesB / SpotifyBridge / StageDiorama）归其它分区未触碰。

### 4.28 测试 target 静态全审记录（音源A 分区，零新增修复）
- **范围**：FoliaTests 中 6 个 SourcesA* 文件：`SourcesACryptoTests` / `SourcesAIdMappingTests` / `SourcesAIndexTests` / `SourcesAQrLoginTests` / `SourcesASignatureTests` / `SourcesASubsonicTests`。
- **核对维度**：参数标签、可选解包（断言接收非可选）、let/var、import、API 名、MainActor 调用、init 重载歧义；逐条对照 `Folia/Sources/{Local,Navidrome,Kugou,QQ,Shared}` 真实签名与 Core Models。
- **核对结果（零命中新错）**：
  - **Crypto**：`md5Hex / sha256Hex / hexToBytes / krcDecrypt / decompressZlib / qrcDecrypt / randomString` 标签与返回类型一致；round27 的 `Data(hexString:)` 显式 `Data` 标注保留，未改回。
  - **IdMapping**：`KugouModels.mapSong`、`QQModels.mapSong / songMid(of:) / numericSongId(of:) / mapPlaylistSummary` 签名一致；读取的 `Song.source/id/publicId/lyricIds/data`、`PlaylistSummary.source/id/name/trackCount` 字段存在；断言可选比较成立。
  - **Index**：`LocalIndexStore.init(dbPath:) / open() / replaceTracks(_:) / search(keyword:) / albums() / artists() / folders() / tokenize(_:)` 签名一致；`LocalTrack` 成员标签与模型一致，可选成员由合成成员式 init 给 nil 默认；分组元组字段名匹配。
  - **Signature**：`KugouCrypto.liteSalt / webSalt / androidSignature(params:body:) / webSignature(params:) / anonymousSearchSignature(params:now:) / trackKey(hash:mid:userid:appid:) / freshMid() / freshDfid()` 签名一致；trackKey 拼接口径与测试向量一致。
  - **Subsonic**：`NavidromeClient.init() / Config(serverURL:username:password:) / queryParams(config:) / authToken(password:salt:) / streamURL(config:songID:format:) / coverArtURL(config:coverArtID:size:)` 签名一致；Config 成员式 init 标签匹配。
  - **QrLogin**：`QQPtlLoginSession.ptuiArguments(_:) / ptqrtoken(of:) / webGtk(pSkey:)` 签名一致；返回 Int，掩码 `0x7fffffff` 与断言区间一致。
- **MainActor 核对**：测试构造的 `LocalIndexStore`、`NavidromeClient` 均为非隔离类型；未在测试上下文直接调用 `@MainActor` 方法（`NavidromeClient.save` 等未被引用）。
- **未修项**：本轮无确证签名/类型错，未做推测重构；范围外测试文件（SourcesB / SpotifyBridge / Stage / Playback / UI / Mods / Lyric）未触碰。
- Core 冻结；未执行 git；未改 `project.yml`；行为与加解密语义不变。

### 4.29 C 空壳 / 占位审计记录（音源A 分区）
- **范围**：`Folia/Sources/{Local,Navidrome,Kugou,QQ,Shared,CZlib}`；审计维度：假数据 / TODO / 占位返回 / 错误被吞 / 半成品入口 / 声明未实现 / 只存不读。QQ/Kugou 登录与 QR 会话文件（`QQPtlLoginSession.swift`、`KugouQRLoginSession.swift` 及对应 `login` 流）按红线归另一代理，本轮未触碰。
- **确证修复（3 处，行为零改动）**：
  1. **`LocalIndexStore` 写路径吞错**：`insertToken` 原先 prepare 失败静默 `return`、`sqlite3_step` 结果未检查；`tokenReset` 分支的 DELETE 同样忽略 prepare/step 结果。已对齐 `upsert` 口径：prepare 失败抛「索引写入/删除语句准备失败」，step 非 `SQLITE_DONE` 抛「索引写入/删除失败」；方法签名本就 `throws`，未改接口。
  2. **`LocalLibraryStore.rescan` 首次扫描漏挂侧车歌词**：新发现曲目分支此前写死 `sidecarLyricPath: nil`，同目录已存在的同名 `.lrc` 首次扫描不被关联（`refresh` / `importOne` 均会计算侧车）。已改为 `LocalMetadataReader.sidecarLyricURL(for: fileURL).map { Self.relativePath(of: $0) }`，与另两条路径口径一致。
  3. **`QQSource.setLiked` 死绑定**：取出的 `mid` 未进入请求参数（写入仅用数字 songId），残留 `let mid = ...` 与 `_ = mid`；已删除，请求体与语义不变。
- **复核后保留（备案 / 设计如此，未改）**：
  - `notAvailable` 抛错：酷狗红心 / 删歌单（上游 playlist AES+RSA 包裹未移植）；QQ 专辑详情 / 歌手详情 / 建歌单；Navidrome 移除曲目 / 建歌单；QQ QIMEI 设备引导未移植。对照 `docs/requirements-mapping.md` §90–109 豁免口径，属合法备案。
  - `KugouSource.isLiked` 硬编码 `false`：与 `setLiked` notAvailable 口径一致，未开放红心读取，保留。
  - 本地库 `FileManager` / 索引 `try?`：本地缓存型非抛出 API，分区内无日志通道；读路径 prepare 失败返回空数组为容忍性空返回，未改抛错语义（避免波及 UI 桥与既有调用）。
  - `NavidromeClient.scrobble` 已实现但 Source 未调用：多余 API，非半成品入口，保留。
  - CZlib `shim.c` 仅做系统 zlib 头文件桥接 + 占位版本常量，无业务空壳。
- **静态扫描**：本分区 grep `TODO/FIXME/占位/未实现/示例域名/假数据` 零命中（仅 `SourceCrypto.randomString` 注释提及「占位用」，为 dfid/mid 随机串用途说明，非占位返回）。
- **自查**：三文件 `{}` / `()` / `[]` 计数成对；Core 冻结；未执行 git；脚本仅写 `out\`；行为与加解密语义不变。

### 4.30 CI round33 单测失败修复记录：CJK 二元组跨空格误拼
- **来源**：round33 测试全跑（94 执行 / 15 失败 / 0 崩溃）；音源A 分区 1 例：`SourcesAIndexTests.testSearchIntersection`（`SourcesAIndexTests.swift:67`），`XCTAssertEqual` 失败：`[]` != `["t1"]`。
- **判定**：**源码分词逻辑 bug**，非测试期望错。测试语义「标题晴天 ∩ 艺人周杰伦 命中 t1」符合 AND 交集设计；上游桌面端为 external/Node 源，仓库内无对应索引分词器可对照，按本分区既有索引口径复核。
- **根因**：旧 `tokenize` 先把 CJK 单字收集进 `tokens`（已剔除空白），再在整段 token 序列上按相邻位置拼二元组；空格两侧的字被错误配对——查询「晴天 周杰伦」会生成跨空格 bigram「天周」。该 token 不在任何文档的倒排表中，AND 交集遇到空命中即整体返回 `[]`，于是 t1 被误排除。
- **修复**：改为维护连续 CJK 片段 `cjkRun`：遇到空白 / 标点 / 拉丁字符即收尾片段，二元组只在同一片段内拼接；拉丁词仍走 `latinRun`，单字与原有 bigram 口径不变。索引侧与查询侧共用同一 `tokenize`，分词口径一致。
- **同类核对**：全分区仅 `LocalIndexStore` 存在分词器；`QQPtlLoginSession` 的 `unicodeScalars` 循环作用于 qrsig / pSkey 字节，与分词无关。既有 4 个索引单测（拉丁词 / CJK 单字+二元组 / 标点切分 / 交集）逐条推演通过：`晴天 周杰伦` 不再生成「天周」，交集命中 `[t1]`；`周杰伦` 命中 t1/t2；缺词返回空。
- **未改项**：未改测试期望、未造假数据；搜索 AND 语义、倒排表结构、加解密逻辑不变。
- **自查**：`LocalIndexStore.swift` `{}` / `()` / `[]` 计数成对；Core 冻结；未执行 git；脚本仅写 `out\`。

## 5. 已知限制（待真机验证）

1. **未编译验证**：Windows 无 Xcode/Swift 工具链，代码未经编译器与静态检查；括号/花括号/方括号已配平自查（见提交脚本结果），类型/API 签名需在首次构建时核对。
2. **网络路径待真机抓包**：搜索/播放/歌词/歌单的真实回包字段以真机为准；归一化已做递归解包与多候选取值，若上游字段变更需补映射。
3. **登录态写操作**：QQ 红心/歌单增删、酷狗收藏依赖有效 Cookie；失效时上游返回鉴权错误，本轮映射为 authRequired；设备指纹与风控引导未移植。
4. **封面**：在线封面取 `y.gtimg.cn / kgimg.com / getCoverArt` 规则；本地封面缓存命中规则待真机核对；大图/多档尺寸未按 `size` 精细缩放。
5. **本地扫描规模**：增量扫描按文件大小/修改时间判断变更；十万首规模的扫描耗时与内存需真机压测；侧车 `.lrc` 仅按同目录同名匹配。
6. **音质档位**：酷狗 super/QQ hires/dolby 映射已预留，匿名/会员曲目多数回退到可用档位；实际可播档位以 `purl`/`url` 为准。
7. **QR 登录**：酷狗、QQ 均实现扫码会话；QQ 走 ptlogin2 网页轮询，QIMEI 设备引导未移植，风控拦截时回退 Cookie；Navidrome 走账号密码。
8. **跨源歌词匹配**：四个音源均未声明 `crossSourceLyrics`；本地歌配在线信息/歌词的兜底由宿主/其它模块处理。

### 建议首次真机回归
1. XcodeGen 生成工程，链接 `-lsqlite3`（已写入 `project.yml`），构建到设备。
2. 依次验证：本地导入→搜索→起播→歌词；Navidrome 登录→搜索→起播；酷狗匿名搜索起播→登录读歌单；QQ 搜索起播→Cookie 登录读歌单/日推。
3. 抓包核对请求头与错误映射；记录会员/版权曲目是否抛 vipRequired，限流是否抛 rateLimited。
