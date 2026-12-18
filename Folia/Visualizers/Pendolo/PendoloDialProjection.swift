import Foundation
import simd

// MARK: - 时计表盘投影（对齐上游 pendoloDialProjection.ts）
// 倾斜是绕过轮心、躺在表盘平面里的轴转出屏幕，再按透视投回屏幕；镜像在倾斜前先左右翻转。

/// 上游 PendoloDialProjection（dialProjection.ts:14-26）。
public struct PendoloDialProjection: Equatable, Sendable {
    /// 行主序 3x3：[x', y', w] = M · [x, y, 1]。
    public var matrix: [Double]
    /// 倾斜是否为 0（镜像不算）；平放时透视除法恒为 1。
    public var flat: Bool
    /// 抬高一层在齐次坐标里多出的一份 [x', y', w]。
    public var lift: [Double]
    /// 1 / 视距。
    public var invFocal: Double
}

private let perspectiveFactor = 1.2
private let hubViewFocalFactor = 0.75
private let hubViewTargetX = 0.5
private let hubViewTargetY = 0.42

/// 上游 buildPendoloTiltProjection（:32-64）。
public func buildPendoloTiltProjection(tiltDeg: Double, axisDeg: Double,
                                       viewportWidth: Double, viewportHeight: Double) -> PendoloDialProjection {
    var matrix = [1.0, 0, 0, 0, 1, 0, 0, 0, 1]
    let focal = perspectiveFactor * max(1, viewportWidth, viewportHeight)
    guard tiltDeg != 0 else {
        return PendoloDialProjection(matrix: matrix, flat: true,
                                     lift: [0, 0, -1 / focal], invFocal: 1 / focal)
    }
    let theta = (max(-PendoloLimits.tiltLimitDeg, min(PendoloLimits.tiltLimitDeg, tiltDeg)) * Double.pi) / 180
    let phi = axisDeg * Double.pi / 180
    let ux = Foundation.cos(phi)
    let uy = Foundation.sin(phi)
    let cos = Foundation.cos(theta)
    let sin = Foundation.sin(theta)
    let k = 1 - cos
    matrix[0] = cos + ux * ux * k
    matrix[1] = ux * uy * k
    matrix[3] = ux * uy * k
    matrix[4] = cos + uy * uy * k
    matrix[6] = (uy * sin) / focal
    matrix[7] = (-ux * sin) / focal
    let lift = [uy * sin, -ux * sin, -cos / focal]
    return PendoloDialProjection(matrix: matrix, flat: false, lift: lift, invFocal: 1 / focal)
}

/// 上游 buildPendoloHubViewProjection（:89-125）。
public func buildPendoloHubViewProjection(
    cameraHeightPx: Double, backDistancePx: Double, targetDistancePx: Double,
    side: Int, hubX: Double, hubY: Double,
    viewportWidth: Double, viewportHeight: Double
) -> PendoloDialProjection {
    let s = Double(side)
    let H = max(1, cameraHeightPx)
    let B = max(0, backDistancePx)
    let D = max(1, targetDistancePx)
    let Dc = D + B
    let L2 = Dc * Dc + H * H
    let L = sqrt(L2)
    let F = hubViewFocalFactor * max(1, viewportWidth, viewportHeight)
    let sx = viewportWidth * hubViewTargetX - hubX
    let sy = viewportHeight * hubViewTargetY - hubY

    let w0 = (s * Dc) / L2
    let wc = (Dc * B + H * H) / L2
    let matrix = [
        sx * w0, (F * s) / L, sx * wc,
        (-F * s * H) / L2 + sy * w0, 0, (F * D * H) / L2 + sy * wc,
        w0, 0, wc,
    ]
    let lw = -H / L2
    let lift = [sx * lw, (-F * Dc) / L2 + sy * lw, lw]
    return PendoloDialProjection(matrix: matrix, flat: false, lift: lift, invFocal: 0)
}

/// 上游 buildPendoloDialProjection（:128-141）：先镜像，再倾斜。
public func buildPendoloDialProjection(tilt: PendoloDialProjection, mirror: Bool) -> PendoloDialProjection {
    guard mirror else { return tilt }
    let m = tilt.matrix
    return PendoloDialProjection(
        matrix: [-m[0], m[1], m[2], -m[3], m[4], m[5], -m[6], m[7], m[8]],
        flat: tilt.flat, lift: tilt.lift, invFocal: tilt.invFocal)
}

/// 上游 buildPendoloLayerProjection（:147-163）：分层视差投影。
public func buildPendoloLayerProjection(projection: PendoloDialProjection, heightPx: Double) -> PendoloDialProjection {
    if projection.flat || heightPx == 0 { return projection }
    let m = projection.matrix
    let shrink = 1 - heightPx * projection.invFocal
    let lx = projection.lift[0], ly = projection.lift[1], lw = projection.lift[2]
    return PendoloDialProjection(
        matrix: [
            m[0] * shrink, m[1] * shrink, m[2] + heightPx * lx,
            m[3] * shrink, m[4] * shrink, m[5] + heightPx * ly,
            m[6] * shrink, m[7] * shrink, m[8] + heightPx * lw,
        ],
        flat: projection.flat, lift: projection.lift, invFocal: projection.invFocal)
}

/// 上游 projectPendoloDialPoint（:166-179）：相对轮心的点投到屏幕（仍相对轮心）。
public func projectPendoloDialPoint(projection: PendoloDialProjection, x: Double, y: Double)
-> (x: Double, y: Double, depthScale: Double) {
    let m = projection.matrix
    let w = m[6] * x + m[7] * y + m[8]
    let safeW = w > 1e-3 ? w : 1e-3
    return (
        x: (m[0] * x + m[1] * y + m[2]) / safeW,
        y: (m[3] * x + m[4] * y + m[5]) / safeW,
        depthScale: 1 / safeW)
}

/// 上游 invertPendoloProjectionMatrix（:182-195）：3x3 行主序求逆；奇异返回单位阵。
public func invertPendoloProjectionMatrix(_ m: [Double]) -> [Double] {
    let a = m[0], b = m[1], c = m[2], d = m[3], e = m[4], f = m[5], g = m[6], h = m[7], i = m[8]
    let A = e * i - f * h
    let B = -(d * i - f * g)
    let C = d * h - e * g
    let det = a * A + b * B + c * C
    if abs(det) < 1e-9 { return [1, 0, 0, 0, 1, 0, 0, 0, 1] }
    let inv = 1 / det
    return [
        A * inv, -(b * i - c * h) * inv, (b * f - c * e) * inv,
        B * inv, (a * i - c * g) * inv, -(a * f - c * d) * inv,
        C * inv, -(a * h - b * g) * inv, (a * e - b * d) * inv,
    ]
}
