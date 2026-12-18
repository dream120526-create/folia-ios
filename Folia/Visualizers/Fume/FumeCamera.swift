import Foundation
import CoreGraphics

// MARK: - 浮名 fume 相机（对齐上游 fumeCameraStep.ts / fumeCamera.ts）
// 目标焦点块 → 弹簧追踪；初始概览居中；idle 浮动；iOS 侧保留弹簧物理与关键参数，桥接飞行按直飞简化。

enum FumeCameraConst {
    static let scaleMin: CGFloat = 0.22
    static let scaleMax: CGFloat = 2.24
}

struct FumeCameraState {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var velocityX: CGFloat = 0
    var velocityY: CGFloat = 0
    var focusX: CGFloat = 0
    var focusY: CGFloat = 0
    var scale: CGFloat = 1.18
    var velocityScale: CGFloat = 0
    var focusScale: CGFloat = 1.18
    var initialized: Bool = false
}

enum FumeCamera {

    static func resolveFocusBlock(article: FumeArticleLayout, lineIndex: Int, time: Double) -> FumeBlock? {
        if lineIndex >= 0, let active = article.blockBySourceLineIndex[lineIndex] { return active }
        let last = article.chronologicalBlocks.last
        if let last, time >= article.lastChronologicalRenderEndTime { return last }
        return article.chronologicalBlocks.first
    }

    static func resolveCameraScale(block: FumeBlock, viewport: CGSize) -> CGFloat {
        let minSide = max(min(viewport.width, viewport.height), 1)
        let targetLineHeight = clamp(minSide * 0.115, 64, 124)
        return clamp(targetLineHeight / max(block.lineHeight, 1), 0.88, 2.2)
    }

    static func entryFocusPoint(block: FumeBlock) -> CGPoint {
        guard let first = block.renderLines.first else {
            return CGPoint(x: block.x + block.width * 0.5, y: block.y + block.height * 0.5)
        }
        return CGPoint(x: block.x + first.left, y: block.y + first.top + block.lineHeight * 0.5)
    }

    static func step(state: inout FumeCameraState, article: FumeArticleLayout, time: Double, now: Double,
                     dt: Double, lineIndex: Int, viewport: CGSize, cameraSpeed: Double,
                     trackingMode: String, staticMode: Bool, intensity: String) {
        let focusBlock = resolveFocusBlock(article: article, lineIndex: lineIndex, time: time)

        if !state.initialized {
            state.x = article.width * 0.5
            state.y = article.height * 0.5
            state.focusX = state.x; state.focusY = state.y
            state.scale = 1.18; state.focusScale = 1.18
            state.initialized = true
        }

        var targetX = article.width * 0.5
        var targetY = article.height * 0.5
        var targetScale: CGFloat = 1.18

        if let block = focusBlock {
            let focusPoint = entryFocusPoint(block: block)
            targetX = focusPoint.x
            targetY = focusPoint.y
            targetScale = resolveCameraScale(block: block, viewport: viewport)
        }

        // idle 浮动（对齐 floatConfig）
        if !staticMode {
            let float: (distance: Double, duration: Double, scaleAmp: Double)
            switch intensity {
            case "chaotic": float = (24, 5.8, 0.014)
            case "calm": float = (14, 8.5, 0.008)
            default: float = (18, 7, 0.011)
            }
            let phase = (now / 1000 / float.duration) * .pi * 2
            let floatX = sin(phase * 0.74 + 0.8) * float.distance * 0.34
            let floatY = (sin(phase) * float.distance + sin(phase * 0.5 + 1.1) * float.distance * 0.22)
            let divisor = max(targetScale, 0.001)
            targetX -= CGFloat(Double(floatX) / Double(divisor))
            targetY -= CGFloat(Double(floatY) / Double(divisor))
            targetScale = clamp(targetScale * CGFloat(1 + sin(phase + 0.9) * float.scaleAmp),
                                 FumeCameraConst.scaleMin, FumeCameraConst.scaleMax)
        }

        // 弹簧追踪（对齐 springStrength / damping / catchUp）
        let catchUp = 1 - exp(-dt * 11.2)
        state.focusX += (targetX - state.focusX) * catchUp
        state.focusY += (targetY - state.focusY) * catchUp
        state.focusScale += (targetScale - state.focusScale) * (1 - exp(-dt * 5.4))

        let springStrength = 208.0
        let damping = 24.0
        let accelX = (Double(state.focusX) - Double(state.x)) * springStrength - Double(state.velocityX) * damping
        let accelY = (Double(state.focusY) - Double(state.y)) * springStrength - Double(state.velocityY) * damping
        state.velocityX += accelX * dt
        state.velocityY += accelY * dt
        state.velocityX = clamp(state.velocityX, -1320, 1320)
        state.velocityY = clamp(state.velocityY, -1320, 1320)
        state.x += state.velocityX * dt
        state.y += state.velocityY * dt

        let scaleStrength = 54.0
        let scaleDamping = 13.5
        let accelScale = (Double(state.focusScale) - Double(state.scale)) * scaleStrength
            - Double(state.velocityScale) * scaleDamping
        state.velocityScale += accelScale * dt
        state.velocityScale = clamp(state.velocityScale, -1.6, 1.6)
        state.scale += state.velocityScale * dt
        state.scale = clamp(state.scale, FumeCameraConst.scaleMin, FumeCameraConst.scaleMax)
    }
}
