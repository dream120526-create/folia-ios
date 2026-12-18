import Foundation

// MARK: - 镜台场景常量（对齐上游 diorama/dioramaSceneConstants.ts）
// 挂载窗口、邻行透明度、雾带、生命周期、配色阻尼、跟唱上限与包络步进。

/// 上游 LINES_AHEAD / LINES_BEHIND（dioramaSceneConstants.ts:9-10）。
public let dioramaLinesAhead = 3
public let dioramaLinesBehind = 2

/// 上游 OUTGOING_LINES_AHEAD / OUTGOING_LINES_BEHIND（:14-15）。
public let dioramaOutgoingLinesAhead = 1
public let dioramaOutgoingLinesBehind = 2

/// 上游 CORRIDOR_LINES_AHEAD / CORRIDOR_LINES_BEHIND（:25-26）。
public let dioramaCorridorLinesAhead = 7
public let dioramaCorridorLinesBehind = 6

/// 上游 NEIGHBOR_RASTER_BUDGET（:29）。
public let dioramaNeighborRasterBudget = 2

/// 上游 resolveNeighborLineOpacity（:33-40）：非活动行按相对当前行的偏移给透明度。
public func resolveDioramaNeighborLineOpacity(offset: Int) -> Double {
    switch offset {
    case -1: return 0.3
    case -2: return 0.1
    case 1: return 0.34
    case 2: return 0.16
    case 3: return 0.06
    default: return 0
    }
}

/// 上游 resolveOutgoingLineOpacity（:45-46）。
public func resolveDioramaOutgoingLineOpacity(offsetFromOutgoing: Int) -> Double {
    offsetFromOutgoing == 0 ? 0.7 : abs(offsetFromOutgoing) <= 2 ? 0.45 : 0.25
}

/// 上游 LINE_FONT_SIZE（:50）：一行歌词的世界尺寸（em）。
public let dioramaLineFontSize = 0.62
/// 上游 TARGET_FRAME_WIDTH_FRACTION（:54）。
public let dioramaTargetFrameWidthFraction = 0.72
/// 上游 MIN_FIT_SCALE（:56）。
public let dioramaMinFitScale = 0.28
/// 上游 DEG_TO_RAD（:57）。
public let dioramaDegToRad = Double.pi / 180

/// 上游雾带（:60-61）。
public let dioramaFogNear = 12.0
public let dioramaFogFar = 30.0
/// 上游文字近距溶解带（:64-65）。
public let dioramaTextDissolveStart = 2.0
public let dioramaTextDissolveEnd = 0.9
/// 上游文字远距生命周期（:74-75）。
public let dioramaTextFadeInStart = 32.0
public let dioramaTextFadeInEnd = 40.0

/// 上游 COLOR_DAMP_RATE（:80）：配色追目标的每秒指数平滑率。
public let dioramaColorDampRate = 1.2

/// 上游 DIORAMA_PARTICLE_AUDIO_SCALE_MAX（cameraPath.ts:764）：编队体素音频缩放上限。
public let dioramaParticleAudioScaleMax = 1.44

/// 上游跟唱不透明度（:84-87）。
public let dioramaActiveLineOpacity = 0.92
public let dioramaUnsungUnitOpacity = 0.5
public let dioramaUnitGlowMaxOpacity = 0.9

/// 上游灵魂出窍跟唱参数（:92-100）。
public let dioramaSoulMaxOpacity = 0.6
public let dioramaSoulActiveLiftEm = 0.06
public let dioramaSoulDetachLiftEm = 0.5
public let dioramaSoulActiveSwell = 0.1
public let dioramaSoulDetachSwell = 0.3
public let dioramaSoulHandoffSeconds = 0.5

/// 上游渐变跟唱 wake（:114-115）。
public let dioramaGradientHoldSeconds = 0.35
public let dioramaGradientTrailSeconds = 1.8
