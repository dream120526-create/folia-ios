import SwiftUI
import Combine

// MARK: - Folia 首页海报墙（Bravais 风格）
//
// 对齐原版实拍（foliamusic.cn / foliaplayer.com / foliapro.cn）：
// 整屏铺满的密集封面墙，12×8 Bravais 块以桌面级格子尺寸平铺 → 手机横屏下块比屏幕更宽，
// 拖动空白处二维平移浏览；没有大页头、没有空画框、没有固定 4 块的留白；
// 小卡片是「封面铺满 + 底部渐变压字」，点按展开成居中大卡再播放；
// 顶部只保留极小的 FOLIA 信息条与圆形浮钮（设置/搜索/刷新）。

struct HomeWallCanvas: View {
    let feed: WallHomeFeed
    let isLoading: Bool
    let errorMessage: String?
    let onRetry: () -> Void
    let onOpenSettings: () -> Void
    let onOpenSearch: () -> Void
    let onActivate: (WallTile) -> Void

    @EnvironmentObject private var playback: PlaybackBridge
    @EnvironmentObject private var env: AppEnvironment
    @State private var theme: Theme = .fallback
    @State private var selectedTile: WallTile?

    private var accent: Color { Color(css: theme.accentColor) }
    private var secondary: Color { Color(css: theme.secondaryColor) }
    private var themePublisher: AnyPublisher<Theme, Never> {
        env.themes?.themePublisher ?? Just(Theme.fallback).eraseToAnyPublisher()
    }

    var body: some View {
        GeometryReader { geo in
            let pitch = CGFloat(WallHomeLayout.mobilePitch(
                viewportWidth: Double(geo.size.width),
                viewportHeight: Double(geo.size.height)
            ))
            ZStack {
                WallBackdrop(accent: accent, secondary: secondary)

                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    WallBoardView(
                        feed: feed,
                        pitch: pitch,
                        theme: theme,
                        currentSongUID: playback.isPlaying ? playback.currentSong?.uid : nil,
                        onTileTap: { tile in
                            withAnimation(.easeOut(duration: 0.16)) {
                                selectedTile = tile
                            }
                        }
                    )
                }
                .frame(width: geo.size.width, height: geo.size.height)

                if selectedTile == nil {
                    chrome
                        .transition(.opacity)
                    if let errorMessage, !isLoading {
                        VStack {
                            errorToast(errorMessage)
                                .padding(.top, 54)
                            Spacer()
                        }
                        .padding(.horizontal, 24)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }

                if let tile = selectedTile {
                    WallFocusOverlay(
                        tile: tile,
                        theme: theme,
                        accent: accent,
                        isPlaying: isCurrent(tile),
                        primaryTitle: primaryActionTitle(for: tile),
                        onClose: { closeFocus() },
                        onActivate: {
                            let actionTile = tile
                            closeFocus()
                            onActivate(actionTile)
                        }
                    )
                    .transition(.opacity)
                    .zIndex(5)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color(red: 0.027, green: 0.027, blue: 0.027).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .animation(.easeOut(duration: 0.18), value: errorMessage)
        .onAppear { theme = env.themes?.theme ?? .fallback }
        .onReceive(themePublisher) { theme = $0 }
        .onChange(of: env.ready) { _ in
            theme = env.themes?.theme ?? .fallback
        }
    }

    private func closeFocus() {
        withAnimation(.easeOut(duration: 0.16)) { selectedTile = nil }
    }

    private func isCurrent(_ tile: WallTile) -> Bool {
        guard let playing = playback.isPlaying ? playback.currentSong?.uid : nil else { return false }
        if case .song(let song) = tile.kind { return song.uid == playing }
        return false
    }

    private func primaryActionTitle(for tile: WallTile) -> String {
        switch tile.kind {
        case .song: return isCurrent(tile) ? "正在播放" : "播放"
        case .playlist: return "打开歌单"
        case .action(let action):
            switch action {
            case .favorites: return "查看收藏"
            case .daily: return feed.playableSongs.isEmpty ? "刷新推荐" : "播放推荐"
            case .local: return "本地曲库"
            case .playlists: return "全部歌单"
            case .search: return "搜索音乐"
            }
        }
    }

    // MARK: 顶部极简 chrome

    private var chrome: some View {
        VStack {
            ZStack {
                HStack {
                    roundButton(systemName: "arrow.clockwise", label: FoliaStrings.retry, action: onRetry, showsProgress: isLoading)
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        roundButton(systemName: "magnifyingglass", label: FoliaStrings.search, action: onOpenSearch)
                        roundButton(systemName: "gearshape.fill", label: "设置", action: onOpenSettings)
                    }
                }
                HStack(spacing: 6) {
                    Text("FOLIA")
                        .font(.system(size: 11, weight: .black))
                        .tracking(2.6)
                        .foregroundStyle(.white.opacity(0.72))
                    Circle()
                        .fill(accent)
                        .frame(width: 3.5, height: 3.5)
                    Text("音乐墙")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(.white.opacity(0.46))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.24), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.07), lineWidth: 0.8))
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            Spacer()
        }
    }

    private func roundButton(systemName: String, label: String, action: @escaping () -> Void, showsProgress: Bool = false) -> some View {
        Button(action: action) {
            ZStack {
                if showsProgress {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.85))
                        .scaleEffect(0.78)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                }
            }
            .frame(width: 34, height: 34)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .disabled(showsProgress)
        .accessibilityLabel(label)
    }

    private func errorToast(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accent.opacity(0.95))
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Button(action: onRetry) {
                Text(FoliaStrings.retry)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
        )
        .frame(maxWidth: 460)
    }
}

// MARK: - 墙面背景（#070707 + 左上 accent / 右下 secondary 低饱和径向光 + 颗粒 + 暗角）

struct WallBackdrop: View {
    let accent: Color
    let secondary: Color

    var body: some View {
        ZStack {
            Color(red: 0.027, green: 0.027, blue: 0.027)
            RadialGradient(
                colors: [accent.opacity(0.11), accent.opacity(0)],
                center: .topLeading,
                startRadius: 0,
                endRadius: 520
            )
            RadialGradient(
                colors: [secondary.opacity(0.13), secondary.opacity(0)],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 620
            )
            WallGrain()
            RadialGradient(
                colors: [Color.clear, Color.black.opacity(0.46)],
                center: .center,
                startRadius: 220,
                endRadius: 900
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
                context.fill(Path(rect), with: .color(Color.white.opacity(0.028)))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 墙面主体（二维拖动画布）

struct WallBoardView: View {
    let feed: WallHomeFeed
    let pitch: CGFloat
    let theme: Theme
    let currentSongUID: String?
    let onTileTap: (WallTile) -> Void

    private let blocksWide = 2
    private let blocksHigh = 2

    var body: some View {
        let placements = WallHomeLayout.gridPlacements(
            blocksWide: blocksWide,
            blocksHigh: blocksHigh,
            pitch: Double(pitch)
        )
        let assigned = WallHomeLayout.assignGrid(tiles: feed.tiles, to: placements)
        let canvas = WallHomeLayout.gridSize(blocksWide: blocksWide, blocksHigh: blocksHigh, pitch: Double(pitch))
        ZStack(alignment: .topLeading) {
            ForEach(assigned) { entry in
                if let tile = entry.tile {
                    let w = CGFloat(entry.placement.width)
                    let h = CGFloat(entry.placement.height)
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
                    .position(x: CGFloat(entry.placement.x) + w / 2,
                              y: CGFloat(entry.placement.y) + h / 2)
                }
            }
        }
        .frame(width: CGFloat(canvas.width), height: CGFloat(canvas.height), alignment: .topLeading)
    }
}

// MARK: - 单张海报（封面铺满 + 底部渐变标题）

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
        ("#C24B3A", "#F58B6C"),
        ("#2E7D6E", "#7AD7C4"),
    ]

    private var accent: Color { Color(css: theme.accentColor) }
    private var padding: CGFloat { max(8, min(pitch * 0.15, 14)) }
    private var titleFont: CGFloat {
        min(max(min(size.width / 9.0, size.height / 6.4), 12), 24)
    }
    private var subtitleFont: CGFloat {
        min(max(titleFont * 0.52, 10), 13)
    }
    private var titleLineLimit: Int {
        (size.width > 230 && size.height > 220) ? 3 : 2
    }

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
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if isPlaying {
                    Image(systemName: "waveform")
                        .font(.system(size: max(9, titleFont * 0.56), weight: .bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.58), in: Capsule())
                        .overlay(Capsule().stroke(accent.opacity(0.6), lineWidth: 1))
                        .padding(padding * 0.65)
                }
            }
            .overlay {
                if isPlaying {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(accent, lineWidth: 2)
                }
            }
            .shadow(color: Color.black.opacity(0.38), radius: 6, x: 0, y: 4)
            .shadow(color: isPlaying ? accent.opacity(0.28) : Color.clear, radius: 9, x: 0, y: 0)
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
        let minSide = min(size.width, size.height)
        return ZStack {
            LinearGradient(
                colors: [pair.0.opacity(0.92), pair.1.opacity(0.62), Color(red: 0.055, green: 0.055, blue: 0.075)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: size.width * 0.86, height: size.width * 0.86)
                .offset(x: size.width * 0.30, y: -size.height * 0.32)
            Circle()
                .fill(Color.black.opacity(0.20))
                .frame(width: size.width * 0.66, height: size.width * 0.66)
                .offset(x: -size.width * 0.30, y: size.height * 0.34)
            Image(systemName: tile.symbol)
                .font(.system(size: max(18, minSide * (tile.isFeature ? 0.36 : 0.26)), weight: .black))
                .foregroundStyle(Color.white.opacity(tile.isFeature ? 0.86 : 0.20))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: tile.isFeature ? .center : .topTrailing)
                .padding(tile.isFeature ? 0 : padding * 0.7)
                .offset(y: tile.isFeature ? -size.height * 0.06 : 0)
        }
        .frame(width: size.width, height: size.height)
    }

    private var scrim: some View {
        LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.04), location: 0.0),
                .init(color: Color.black.opacity(0.0), location: 0.36),
                .init(color: Color.black.opacity(0.26), location: 0.58),
                .init(color: Color.black.opacity(0.72), location: 0.82),
                .init(color: Color.black.opacity(0.92), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: max(1.5, titleFont * 0.14)) {
            Text(tile.title)
                .font(.system(size: titleFont, weight: .bold))
                .tracking(-0.3)
                .lineLimit(titleLineLimit)
                .minimumScaleFactor(0.66)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.50), radius: 3, x: 0, y: 1)
            if let subtitle = tile.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: subtitleFont, weight: .semibold))
                    .tracking(-0.05)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(.white.opacity(0.74))
                    .shadow(color: Color.black.opacity(0.50), radius: 3, x: 0, y: 1)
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

// MARK: - 展开大卡浮层（点海报展开 → 再选播放/打开）

private struct WallFocusOverlay: View {
    let tile: WallTile
    let theme: Theme
    let accent: Color
    let isPlaying: Bool
    let primaryTitle: String
    let onClose: () -> Void
    let onActivate: () -> Void

    @State private var appeared = false

    private var palette: (Color, Color) {
        let pairs: [(String, String)] = [
            ("#7C5CFF", "#B892FF"), ("#F26D8D", "#FF9DB6"), ("#2FAF9B", "#67E8D5"),
            ("#E58A3B", "#FFC56B"), ("#377DF5", "#75B4FF"), ("#9B5DE5", "#DFA5FF"),
        ]
        if let hex = tile.tintHex { return (Color(css: hex), Color(css: hex).opacity(0.55)) }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in tile.id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        let pair = pairs[Int(hash % UInt64(pairs.count))]
        return (Color(css: pair.0), Color(css: pair.1))
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(max(geo.size.height - 162, 148), min(geo.size.width * 0.34, 244))
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.52))
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { onClose() }

                VStack(spacing: 0) {
                    cover(side: side)
                    Text(tile.title)
                        .font(.system(size: 21, weight: .bold))
                        .tracking(-0.4)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.top, 10)
                    if let subtitle = tile.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(.white.opacity(0.58))
                            .padding(.top, 3)
                    }
                    HStack(spacing: 10) {
                        Button(action: onActivate) {
                            HStack(spacing: 6) {
                                Image(systemName: isPlaying ? "waveform" : primarySymbol)
                                    .font(.system(size: 12.5, weight: .bold))
                                Text(primaryTitle)
                                    .font(.system(size: 14, weight: .bold))
                            }
                            .foregroundStyle(Color.black.opacity(0.88))
                            .padding(.horizontal, 18)
                            .frame(height: 38)
                            .background(accent, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.78))
                                .frame(width: 38, height: 38)
                                .background(Color.white.opacity(0.08), in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭")
                    }
                    .padding(.top, 12)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(red: 0.072, green: 0.072, blue: 0.082).opacity(0.94))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.58), radius: 30, x: 0, y: 18)
                .scaleEffect(appeared ? 1 : 0.86)
                .opacity(appeared ? 1 : 0)
                .padding(.top, 6)

                VStack {
                    HStack {
                        Button(action: onClose) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.86))
                                .frame(width: 34, height: 34)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("返回")
                        Spacer()
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
            }
            .onAppear {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                    appeared = true
                }
            }
        }
    }

    private var primarySymbol: String {
        switch tile.kind {
        case .song: return "play.fill"
        case .playlist: return "music.note.list"
        case .action(let action):
            switch action {
            case .favorites: return "heart.fill"
            case .daily: return "sparkles"
            case .local: return "folder.fill"
            case .playlists: return "music.note.list"
            case .search: return "magnifyingglass"
            }
        }
    }

    @ViewBuilder
    private func cover(side: CGFloat) -> some View {
        let pair = palette
        Group {
            if let urlString = tile.coverUrl, let url = URL(string: urlString), !urlString.isEmpty {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.28))) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        fallbackCover(pair: pair)
                    }
                }
            } else {
                fallbackCover(pair: pair)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if isPlaying {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.60), in: Capsule())
                    .overlay(Capsule().stroke(accent.opacity(0.65), lineWidth: 1))
                    .padding(8)
            }
        }
        .shadow(color: Color.black.opacity(0.42), radius: 16, x: 0, y: 10)
    }

    private func fallbackCover(pair: (Color, Color)) -> some View {
        ZStack {
            LinearGradient(
                colors: [pair.0.opacity(0.94), pair.1.opacity(0.64), Color(red: 0.055, green: 0.055, blue: 0.075)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 180, height: 180)
                .offset(x: 70, y: -70)
            Image(systemName: tile.symbol)
                .font(.system(size: 64, weight: .black))
                .foregroundStyle(Color.white.opacity(tile.isFeature ? 0.86 : 0.24))
        }
    }
}