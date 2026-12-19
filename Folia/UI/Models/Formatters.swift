import Foundation

// MARK: - 纯逻辑格式化（单测覆盖）

/// 时长/时钟格式化。未知时长返回占位符，不写假数据。
public enum FoliaFormatters {

    /// 秒 → `m:ss`（≥1 小时 → `h:mm:ss`）；nil → `--:--`
    public static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "--:--" }
        let total = max(0, Int(seconds.rounded()))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// 播放进度时钟（与 duration 同形，nil 按 0 处理）
    public static func clock(_ seconds: Double) -> String {
        duration(seconds)
    }

    /// 时长毫米数 → 展示串；未知返回空串（列表行内不显示占位符）
    public static func durationMs(_ ms: Int?) -> String {
        guard let ms, ms > 0 else { return "" }
        return duration(Double(ms) / 1000.0)
    }

    /// 循环模式中文标签（对齐上游 player.loopOff / loopAll / loopOne）
    public static func repeatLabel(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: return "关闭循环"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }

    /// 速率档位文案：0.25...2.0，保留两位小数（固定两位，尾随零不省略）
    public static func rateLabel(_ rate: Float) -> String {
        String(format: "%.2fx", max(0.25, min(2.0, rate)))
    }

    /// 音量百分比文案（0...1）
    public static func volumeLabel(_ volume: Float) -> String {
        let pct = Int(round(max(0, min(1, volume)) * 100))
        return "\(pct)%"
    }

    /// 歌曲副标题：歌手 · 专辑；缺项自动跳过；全空返回通用占位
    public static func songSubtitle(_ song: Song) -> String {
        var parts: [String] = []
        if !song.artistNames.isEmpty { parts.append(song.artistNames) }
        if let album = song.album?.name, !album.isEmpty { parts.append(album) }
        return parts.isEmpty ? "未知歌手" : parts.joined(separator: " · ")
    }

    /// 搜索结果条数：共 n 条
    public static func resultCount(_ total: Int?) -> String {
        guard let total, total > 0 else { return "共 0 条" }
        return "共 \(total) 条"
    }

    /// 歌单曲目数文案
    public static func trackCount(_ count: Int?) -> String {
        guard let count, count > 0 else { return "0 首" }
        return "\(count) 首"
    }

    /// 缓存字节数 → 展示串（KB / MB / GB）
    public static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(0, value))
    }
}
