import Foundation

// MARK: - Crossfade 增益曲线（纯函数，可单测）
// 对齐上游 crossfadePlanner：plain crossfade 恒为 equal-power（等功率），
// 旧曲余弦淡出、新曲正弦淡入；中点两路等电平，合成 RMS 不塌。

public enum CrossfadeCurve {

    /// 允许的过渡时长范围（秒）。0 表示关闭过渡。
    /// 对齐上游 CROSSFADE_MIN_SEC=1 / CROSSFADE_MAX_SEC=AUTOMIX_MAX_OVERLAP_SEC=25。
    public static let minimumSeconds: Double = 1
    public static let maximumSeconds: Double = 25

    /// 把用户设置的秒数收敛到合法区间；非有限值回落 0（关闭）。
    public static func clampCrossfade(seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        if seconds <= 0 { return 0 }
        return min(maximumSeconds, max(minimumSeconds, seconds))
    }

    /// 旧曲（淡出）增益，progress 0...1，返回 1...0。
    public static func outGain(progress: Double) -> Float {
        let p = clamp(progress)
        return Float(cos(p * Double.pi / 2))
    }

    /// 新曲（淡入）增益，progress 0...1，返回 0...1。
    public static func inGain(progress: Double) -> Float {
        let p = clamp(progress)
        return Float(sin(p * Double.pi / 2))
    }

    /// 过渡中段为避免双路叠加削波的余量衰减（钟形凹陷，边部 1 = 不衰减，中段轻微下压）。
    public static func headroomAttenuation(progress: Double, maxDb: Double = 1.5) -> Double {
        let p = clamp(progress)
        let bell = sin(Double.pi * p) * sin(Double.pi * p)
        let minLinear = pow(10, -maxDb / 20)
        return 1 - (1 - minLinear) * bell
    }

    private static func clamp(_ v: Double) -> Double {
        min(1, max(0, v))
    }
}
