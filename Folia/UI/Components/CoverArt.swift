import SwiftUI

// MARK: - 封面与音源标记

/// 歌曲/歌单封面。URL 为空或加载失败时退化为渐变占位 + 符号；不写假封面数据。
public struct CoverArtView: View {
    private let url: URL?
    private let size: CGFloat
    private let fallbackGlyph: String

    public init(url: URL?, size: CGFloat, fallbackGlyph: String = "music.note") {
        self.url = url
        self.size = size
        self.fallbackGlyph = fallbackGlyph
    }

    public var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFill()
            } else if phase.error != nil {
                placeholder
            } else {
                placeholder
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(css: "#2A2A38"), Color(css: "#16161F")],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: fallbackGlyph)
                .font(.system(size: size * 0.4))
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

/// 音源记号：一个字 + 颜色（对齐上游 mark，不用平台商标图）。
public struct SourceMarkBadge: View {
    private let glyph: String
    private let colorHex: String
    private let size: CGFloat

    public init(glyph: String, colorHex: String, size: CGFloat = 22) {
        self.glyph = glyph
        self.colorHex = colorHex
        self.size = size
    }

    public var body: some View {
        Text(glyph.isEmpty ? "♪" : glyph)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(css: colorHex), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}
