import SwiftUI

// MARK: - 玻璃图标按钮（控制条 / 面板共用）

public struct ChromeButton: View {
    public enum Size: Sendable {
        case regular, compact, large
        var diameter: CGFloat {
            switch self {
            case .compact: return 32
            case .regular: return 40
            case .large: return 56
            }
        }
        var iconSize: CGFloat {
            switch self {
            case .compact: return 15
            case .regular: return 19
            case .large: return 26
            }
        }
    }

    private let systemImage: String
    private let label: String?
    private let size: Size
    private let isOn: Bool
    private let action: () -> Void

    public init(_ systemImage: String,
                label: String? = nil,
                size: Size = .regular,
                isOn: Bool = false,
                action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.label = label
        self.size = size
        self.isOn = isOn
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size.iconSize, weight: .medium))
                .symbolRenderingMode(isOn ? .hierarchical : .monochrome)
                .foregroundStyle(isOn ? Color(css: "#8B7CF6") : .primary)
                .frame(width: size.diameter, height: size.diameter)
                .foliaGlass(tier: .thin, cornerRadius: size.diameter / 2)
        }
        .accessibilityLabel(label ?? systemImage)
        .buttonStyle(.plain)
    }
}
