# sysinfo 0.36.1 本地补丁说明

- 上游源码：<https://github.com/GuillaumeGomez/sysinfo>，版本 `0.36.1`，MIT 许可（见 `LICENSE`）。
- 本目录为随仓库提交的 vendored 副本，供 `native/librespot-bridge/Cargo.toml` 的 `[patch.crates-io]` 替换 crates.io 上的 `sysinfo = ^0.36.1`。
- 补丁只改一处，未改动任何其它行为。

## 根因

`librespot-core` 0.8.0 硬依赖 `sysinfo ^0.36`（feature `system`，不可选）。sysinfo 0.36.1 的
`src/unix/apple/process.rs` 中 `ProcessInner::open_files` 无条件调用 macOS 专属 libc 接口：

- `libc::proc_pidinfo`
- `libc::PROC_PIDLISTFDS`
- `libc::proc_fdinfo`

这些符号在 iOS target（`target_os = "ios"`）不存在，交叉编译 `aarch64-apple-ios` 必然失败。
上游其余 apple 文件（`system.rs` / `cpu.rs` / `motherboard.rs`）与 `ios.rs` 后端的 cfg 门控齐全，
仅此一处漏门控。

## 改动

文件：`src/unix/apple/process.rs`

`open_files` 函数体用 cfg 拆分：

```rust
pub(crate) fn open_files(&self) -> Option<usize> {
    #[cfg(target_os = "macos")]
    {
        // 原 proc_pidinfo(PROC_PIDLISTFDS) 统计打开文件数的逻辑，原样保留
    }
    // iOS（target_os = "ios"）没有 proc_pidinfo / proc_fdinfo，
    // 打开文件数按不可用返回 None。
    #[cfg(not(target_os = "macos"))]
    {
        None
    }
}
```

- `open_files_limit` 未改动。
- macOS 编译路径与上游行为完全一致；iOS 编译路径下 `open_files` 返回 `None`，不影响本桥
  （桥接只做 Spotify 曲目解析，不读取进程打开文件数）。

## 回退

若未来 sysinfo 上游发布修复该门控的版本，删除本 vendored 目录与 `Cargo.toml` 中的
`[patch.crates-io]` 段即可回到 crates.io 依赖。
