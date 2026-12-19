import SwiftUI
import Combine

// MARK: - Folia 首页海报墙（Bravais 风格：暗底 + 双径向光 + 颗粒 + 12 列画框）

struct HomeWallCanvas: View {
    let feed: WallHomeFeed
    let isLoading: Bool
    let errorMessage: String?
    let onRetry: () -> Void
    let onTileTap: (WallTile) -> Void

    @EnvironmentObject private var playback: PlaybackBridge
    @EnvironmentObject private var env: AppEnvironment
    @State private var theme: Theme = .fallback

    private var accent: Color { Color(css: theme.accentColor) }
    private var secondary: Color { Color(css: theme.secondaryColor) }
    private var themePublisher: AnyPublisher<Theme, Never> {
        env.themes?.themePublisher ?? Just(Theme.fallback).eraseToAnyPublisher()
    }

    var body: some View {
        GeometryReader { geo in
            let hPad: CGFloat = 22
            let contentWidth = max(geo.size.width - hPad * 2, 220)
            ZStack {
                WallBackdrop(accent: accent, secondary: secondary)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        if let errorMessage, !isLoading {
                            errorBanner(errorMessage)
                        }
                        WallBoardView(
                            feed: feed,
                            width: contentWidth,
                            theme: theme,
                            currentSongUID: playback.isPlaying ? playback.currentSong?.uid : nil,
                            onTileTap: onTileTap
                        )
                    }
                    .padding(.horizontal, hPad)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                }
            }
        }
        .background(Color(red: 0.027, green: 0.027, blue: 0.027).ignoresSafeArea())
        .onAppear { theme = env.themes?.theme ?? .fallback }
        .onReceive(themePublisher) { theme = $0 }
        .onChange(of: env.ready) { _ in
            theme = env.themes?.theme ?? .fallback
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("FOLIA")
                .font(.system(size: 19, weight: .black))
                .tracking(3.6)
                .foregroundStyle(.white)
            Circle()
                .fill(accent)
                .frame(width: 5, height: 5)
            Text("音乐墙")
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.46))
            Spacer(minLength: 0)
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(accent)
                    .scaleEffect(0.82)
            }
            Button(action: onRetry) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.06), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(FoliaStrings.retry)
        }
        .frame(height: 32)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent.opacity(0.92))
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(2)
            Spacer(minLength: 6)
            Button(action: onRetry) {
                Text(FoliaStrings.retry)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }
}

// MARK: - 墙面背景（#070707 + 左上 accent 16% / 右下 secondary 20% 径向光 + 颗粒 + 暗角）

struct WallBackdrop: View {
    let accent: Color
    let secondary: Color

    var body: some View {
        ZStack {
            Color(red: 0.027, green: 0.027, blue: 0.027)
            RadialGradient(
                colors: [accent.opacity(0.16), accent.opacity(0)],
                center: .topLeading,
                startRadius: 0,
                endRadius: 560
            )
            RadialGradient(
                colors: [secondary.opacity(0.20), secondary.opacity(0)],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 660
            )
            WallGrain()
            RadialGradient(
                colors: [Color.clear, Color.black.opacity(0.52)],
                center: .center,
                startRadius: 240,
                endRadius: 950
            )
        }
        .ignoresSafeArea()
    }
}

private struct WallGrain: View {
    var body: some View {
        Canvas { context, size in
            var state: UInt64 = 0x9E37_79B9_7F4A_7C15
            let count = min(2200, max(260, Int(size.width * size.height / 520)))
            for _ in 0..<count {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let x = CGFloat((state >> 33) % 10_000) / 10_000 * size.width
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let y = CGFloat((state >> 33) % 10_000) / 10_000 * size.height
                let rect = CGRect(x: x, y: y, width: 1, height: 1)
                context.fill(Path(rect), with: .color(Color.white.opacity(0.032)))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 墙面布局

struct WallBoardView: View {
    let feed: WallHomeFeed
    let width: CGFloat
    let theme: Theme
    let currentSongUID: String?
    let onTileTap: (WallTile) -> Void

    var body: some View {
        let blockCount = WallHomeLayout.blockCount(forItemCount: feed.tiles.count)
        let placements = WallHomeLayout.placements(blockCount: blockCount, width: Double(width))
        let assigned = WallHomeLayout.assign(tiles: feed.tiles, to: placements)
        let pitch = CGFloat(WallHomeLayout.pitch(forWidth: Double(width)))
        let totalHeight = CGFloat(WallHomeLayout.totalHeight(blockCount: blockCount, width: Double(width)))
        ZStack(alignment: .topLeading) {
            ForEach(assigned) { entry in
                let w = CGFloat(entry.placement.width)
                let h = CGFloat(entry.placement.height)
                let centerX = CGFloat(entry.placement.x) + w / 2
                let centerY = CGFloat(entry.placement.y) + h / 2
                if let tile = entry.tile {
                    let playingUID: String? = {
                        if case .song(let song) = tile.kind { return song.uid }
                        return nil
                    }()
                    WallTileCard(
                        tile: tile,
                        size: CGSize(width: w, height: h),
                        pitch: pitch,
                        theme: theme,
                        isPlaying: playingUID != nil && playingUID == currentSongUID,
                        onTap: { onTileTap(tile) }
                    )
                    .frame(width: w, height: h)
                    .position(x: centerX, y: centerY)
                } else {
                    WallEmptyFrame()
                        .frame(width: w, height: h)
                        .position(x: centerX, y: centerY)
                }
            }
        }
        .frame(width: width, height: totalHeight, alignment: .topLeading)
    }
}

private struct WallEmptyFrame: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(Color.white.opacity(0.008))
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            )
    }
}

// MARK: - 单张海报

private struct WallTileCard: View {
    let tile: WallTile
    let size: CGSize
    let pitch: CGFloat
    let theme: Theme
    let isPlaying: Bool
    let onTap: () -> Void

    private static let palettes: [(String, String)] = [
        ("#7C5CFF", "#B892FF"),
        ("#F26D8D", "#FF9DB6"),
        ("#2FAF9B", "#67E8D5"),
        ("#E58A3B", "#FFC56B"),
        ("#377DF5", "#75B4FF"),
        ("#9B5DE5", "#DFA5FF"),
    ]

    private var accent: Color { Color(css: theme.accentColor) }
    private var padding: CGFloat { max(8, min(pitch * 0.16, 16)) }
    private var titleFont: CGFloat { min(max(min(size.width / 7.2, size.height / 5.6), 12), 32) }
    private var subtitleFont: CGFloat { min(max(titleFont * 0.5, 10), 14) }
    private var lineLimit: Int { size.height > 170 || size.width > 170 ? 3 : 2 }

    private var paletteIndex: Int {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in tile.id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return Int(hash % UInt64(Self.palettes.count))
    }

    private var colors: (Color, Color) {
        if let hex = tile.tintHex {
            return (Color(css: hex), Color(css: hex).opacity(0.55))
        }
        let pair = Self.palettes[paletteIndex]
        return (Color(css: pair.0), Color(css: pair.1))
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                artwork
                scrim
                textBlock
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(alignment: .topLeading) {
                if tile.isFeature {
                    Image(systemName: tile.symbol)
                        .font(.system(size: max(10, min(size.width, size.height) * 0.11), weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: max(22, min(size.width, size.height) * 0.2),
                               height: max(22, min(size.width, size.height) * 0.2))
                        .background(Color.black.opacity(0.42), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
                        .padding(padding * 0.8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isPlaying {
                    HStack(spacing: 3) {
                        Image(systemName: "waveform")
                            .font(.system(size: max(9, titleFont * 0.55), weight: .bold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.58), in: Capsule())
                    .overlay(Capsule().stroke(accent.opacity(0.55), lineWidth: 1))
                    .padding(padding * 0.75)
                }
            }
            .overlay {
                if isPlaying {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(accent, lineWidth: 2)
                }
            }
            .shadow(color: Color.black.opacity(0.40), radius: 7, x: 0, y: 4)
            .shadow(color: isPlaying ? accent.opacity(0.45) : Color.clear, radius: 12, x: 0, y: 0)
            .animation(.easeOut(duration: 0.22), value: isPlaying)
        }
        .buttonStyle(WallTileButtonStyle())
        .accessibilityLabel(Text(tile.title))
        .accessibilityHint(Text(tile.subtitle ?? ""))
    }

    @ViewBuilder
    private var artwork: some View {
        let pair = colors
        if let urlString = tile.coverUrl, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.28))) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    fallbackArtwork(pair: pair)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        } else {
            fallbackArtwork(pair: pair)
        }
    }

    private func fallbackArtwork(pair: (Color, Color)) -> some View {
        ZStack {
            LinearGradient(
                colors: [pair.0.opacity(0.95), pair.1.opacity(0.68), Color(red: 0.05, green: 0.05, blue: 0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.white.opacity(0.07))
                .frame(width: size.width * 0.92, height: size.width * 0.92)
                .offset(x: size.width * 0.30, y: -size.height * 0.34)
            Circle()
                .fill(Color.black.opacity(0.16))
                .frame(width: size.width * 0.7, height: size.width * 0.7)
                .offset(x: -size.width * 0.32, y: size.height * 0.36)
            Image(systemName: tile.symbol)
                .font(.system(size: min(size.width, size.height) * 0.44, weight: .black))
                .foregroundStyle(Color.white.opacity(tile.isFeature ? 0.20 : 0.13))
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: tile.isFeature ? .center : .topTrailing)
                .padding(tile.isFeature ? 0 : padding * 0.7)
                .offset(y: tile.isFeature ? -size.height * 0.05 : 0)
        }
        .frame(width: size.width, height: size.height)
    }

    private var scrim: some View {
        ZStack {
            LinearGradient(
                colors: [Color.black.opacity(0.20), Color.black.opacity(0.0)],
                startPoint: .top,
                endPoint: .center
            )
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0), location: 0.28),
                    .init(color: Color.black.opacity(0.30), location: 0.58),
                    .init(color: Color.black.opacity(0.82), location: 0.84),
                    .init(color: Color.black.opacity(0.96), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: max(2, titleFont * 0.16)) {
            Text(tile.title)
                .font(.system(size: titleFont, weight: .heavy))
                .tracking(-0.55)
                .lineLimit(lineLimit)
                .minimumScaleFactor(0.66)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.35), radius: 2, x: 0, y: 1)
            if let subtitle = tile.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: subtitleFont, weight: .semibold))
                    .tracking(-0.1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(.white.opacity(0.78))
                    .shadow(color: Color.black.opacity(0.35), radius: 2, x: 0, y: 1)
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WallTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1.0)
            .brightness(configuration.isPressed ? 0.07 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.76), value: configuration.isPressed)
    }
}