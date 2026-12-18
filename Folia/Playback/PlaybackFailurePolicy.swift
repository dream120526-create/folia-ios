import Foundation

// MARK: - 播放失败策略（对齐上游 onlineFailureCase / autoRetryDelays）
// 纯逻辑：把错误分类为「可重试 / 需停下处理 / 账号不可播」，并给出动作：
// 重试（延迟后）、跳下一首、停下。不触碰任何 AVFoundation。

enum FailureKind: Equatable {
    case retryable
    case stops
    case unplayable
}

enum FailureAction: Equatable {
    case retry(after: Double)
    case skipNext
    case stop
}

enum PlaybackFailurePolicy {

    /// 错误分类（对齐上游 CASES）：
    /// - network / unknown：可重试；
    /// - vip / region / copyright：账号不可播（开启自动跳过时跳过）；
    /// - auth / notConfigured / rateLimited：需停下处理，不自动跳；
    /// - invalidResponse / notAvailable：不可重试，停下。
    static func kind(for error: SourceError) -> FailureKind {
        switch error.code {
        case .network, .unknown:
            return .retryable
        case .vipRequired, .regionBlocked, .copyrightBlocked:
            return .unplayable
        case .authRequired, .notConfigured, .rateLimited:
            return .stops
        case .invalidResponse, .notAvailable:
            return .stops
        }
    }

    /// 重试延迟（秒）：网络问题 1s → 3s；其余可重试 1s。
    static func retryDelays(for error: SourceError) -> [Double] {
        switch error.code {
        case .network:
            return [1.0, 3.0]
        default:
            return [1.0]
        }
    }

    /// 依据当前重试次数与自动跳过开关给出动作。
    static func decision(error: SourceError, attempt: Int, autoSkipUnplayable: Bool) -> FailureAction {
        switch kind(for: error) {
        case .retryable:
            let delays = retryDelays(for: error)
            if attempt < delays.count {
                return .retry(after: delays[attempt])
            }
            return .stop
        case .unplayable:
            return autoSkipUnplayable ? .skipNext : .stop
        case .stops:
            return .stop
        }
    }
}
