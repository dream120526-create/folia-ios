import Foundation
import CoreGraphics
import QuartzCore

// MARK: - framer-motion 弹簧 / 缓动 → iOS 动画换算（公式见 docs/reports/lyrics-visualizers-a.md）
// framer-motion spring { type: "spring", stiffness, damping, mass, velocity } 与
// CASpringAnimation 的物理参数同名同义，直接一一对应；tween 的 duration/ease 映射到
// CABasicAnimation + CAMediaTimingFunction。

public enum SpringConverter {

    /// framer spring 参数 → CASpringAnimation（stiffness / damping / mass / velocity 直传）。
    public static func springAnimation(keyPath: String, stiffness: Double, damping: Double,
                                       mass: Double = 1, velocity: Double = 0) -> CASpringAnimation {
        let anim = CASpringAnimation(keyPath: keyPath)
        anim.stiffness = CGFloat(stiffness)
        anim.damping = CGFloat(damping)
        anim.mass = CGFloat(mass)
        anim.initialVelocity = CGFloat(velocity)
        anim.duration = settleTime(stiffness: stiffness, damping: damping, mass: mass)
        return anim
    }

    /// 弹簧近似稳定时间（秒）：按阻尼比与自然频率估计，避免 CA 默认 0.25s 截断慢弹簧。
    /// ζ = damping / (2·√(stiffness·mass))；ωn = √(stiffness/mass)；tsettle ≈ 4 / (ζ·ωn)。
    public static func settleTime(stiffness: Double, damping: Double, mass: Double = 1) -> Double {
        let mass = max(mass, 1e-3)
        let omegaN = sqrt(max(stiffness, 1e-3) / mass)
        let zeta = damping / (2 * sqrt(max(stiffness, 1e-3) * mass))
        guard zeta > 1e-3 else { return 0.6 }
        return min(max(4 / (zeta * omegaN), 0.2), 2.0)
    }

    /// framer 缓动名 → CAMediaTimingFunction。
    public static func timingFunction(_ ease: String) -> CAMediaTimingFunction {
        switch ease {
        case "easeOut": return CAMediaTimingFunction(name: .easeOut)
        case "easeIn": return CAMediaTimingFunction(name: .easeIn)
        case "easeInOut": return CAMediaTimingFunction(name: .easeInEaseOut)
        case "linear": return CAMediaTimingFunction(name: .linear)
        case "easeInOutCubic":
            return CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        default: return CAMediaTimingFunction(name: .easeOut)
        }
    }
}
