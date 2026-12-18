import SwiftUI

// MARK: - 空态 / 错误态 / 加载态（对齐上游空态与弱网/登录失效提示）

/// 通用占位视图：加载中、空列表、错误重试三种形态。
public struct StateView: View {
    public enum Kind {
        case loading
        case empty(title: String, subtitle: String?, systemImage: String)
        case error(message: String, retryTitle: String, action: () -> Void)
    }

    private let kind: Kind
    private let iconSize: CGFloat

    public init(_ kind: Kind, iconSize: CGFloat = 44) {
        self.kind = kind
        self.iconSize = iconSize
    }

    public var body: some View {
        VStack(spacing: 12) {
            switch kind {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                Text(FoliaStrings.loading)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

            case .empty(let title, let subtitle, let systemImage):
                Image(systemName: systemImage)
                    .font(.system(size: iconSize))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.headline)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

            case .error(let message, let retryTitle, let action):
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: iconSize))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(retryTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

/// 音源未启用标记行（曲库/搜索/登录入口共用）。
public struct SourceDisabledBadge: View {
    public let text: String
    public init(_ text: String = FoliaStrings.sourceDisabled) { self.text = text }
    public var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.red.opacity(0.18), in: Capsule())
            .foregroundStyle(.red)
    }
}
