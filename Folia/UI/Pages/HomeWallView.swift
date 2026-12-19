import SwiftUI
import Combine

// MARK: - Folia 首页音乐墙（上游 Bravais 引擎 1:1 移植）
//
// 严格对照上游源码：
// - src/components/wall/layout.ts / blockTemplates.ts / blockReflows.ts：128px 格 + 8px 缝、12×8 块、
//   4 套模板 × 4 镜像、12 槽精确铺满、6×6 聚焦卡让位表、周期格重复。
// - src/library/suites/bravais/BravaisTile.tsx / BravaisFocusCardBody.tsx / wall.css / bravais.css：
//   封面铺满 + 底部渐变压字、左上类型/序号徽标、集合叠页边、播放中强调色描边；
//   点歌曲 → 就地展开 6×6 聚焦卡（所在块 12 格实时让位），再点聚焦卡上的播放键才播放；
//   双击歌曲直接播放；点歌单/功能卡直接打开；点空白墙面收起聚焦卡。
// - 相机：拖动画布（带惯性），展开时把聚焦卡移到视口中心，缩放按一屏 14 列（1440pt 与上游 0.76 一致）。
//
// 交互全部用普通 Button / onTapGesture + 单层自绘画面，不使用嵌套 ScrollView / 全屏透明遮罩，
// 避免手势冲突导致「点不动」。

struct HomeWallCanvas: View {
    let feed: WallHomeFeed
    let isLoading: Bool
    let errorMessage: String?
    let onRetry: () -> Void
    let onOpenSettings: () -> Void
    let onOpenSearch: () -> Void
    let onActivate: (WallTile) -> Void
    let onOpenPlayer: () -> Void

    @EnvironmentObject private var playback: PlaybackBridge
    @EnvironmentObject private var env: AppEnvironment
    @State private var theme: Theme = .fallback
    @State private var cameraCenter: CGPoint = .zero
    @State private var cameraReady = false
    @State private var focus: WallHomeLayout.WallFocusLocation?
    @State private var lastTapSlotId: String?
    @State private var lastTapDate: Date = .distantPast
    @State private var dragStartCenter: CGPoint?
    @State private var isDragging = false
    @State private var lastDragEnd: Date = .distantPast
    @State private var dragGeneration = 0

    private var accent: Color { Color(css: theme.accentColor) }
    private var secondary: Color { Color(css: theme.secondaryColor) }
    private var themePublisher: AnyPublisher<Theme, Never> {
        env.themes?.themePublisher ?? Just(Theme.fallback).eraseToAnyPublisher()
    }

    var body: some View {
        GeometryReader { geo in
            let viewport = geo.size
            let scale = CGFloat(WallHomeLayout.cameraScale(
                viewportWidth: Double(viewport.width),
                viewportHeight: Double(viewport.height)
            ))
            ZStack(alignment: .top) {
                WallBackdrop(accent: accent, secondary: secondary)
                wallLayer(size: viewport, scale: scale)
                topChrome
                    .zIndex(40)
            }
            .frame(width: viewport.width, height: viewport.height)
            .overlay(alignment: .top) {
                if let errorMessage, !isLoading {
                    errorToast(errorMessage)
                        .padding(.top, 52)
                        .padding(.horizontal, 24)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .overlay(alignment: .bottom) {
                if let song = playback.snapshot.song {
                    miniPlayerBar(song: song)
                        .padding(.bottom, 8)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .onAppear {
                if !cameraReady {
                    cameraCenter = WallHomeLayout.initialCenter(
                        viewportWidth: Double(viewport.width),
                        viewportHeight: Double(viewport.height),
                        scale: Double(scale)
                    )
                    cameraReady = true
                }
            }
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

    // MARK: - 墙面

    private func wallLayer(size: CGSize, scale: CGFloat) -> some View {
        let center = cameraReady ? cameraCenter : WallHomeLayout.initialCenter(
            viewportWidth: Double(size.width),
            viewportHeight: Double(size.height),
            scale: Double(scale)
        )
        let world = WallHomeLayout.viewportWorldRect(
            center: center,
            viewportWidth: Double(size.width),
            viewportHeight: Double(size.height),
            scale: Double(scale)
        )
        let instances = WallHomeLayout.visibleInstances(
            in: world,
            itemCount: feed.tiles.count,
            focus: focus
        )
        let currentUID = playback.snapshot.song?.uid
        let queueUIDs = Set(playback.queue.map(\.uid))

        return ZStack(alignment: .topLeading) {
            // 空白墙面：点按收起聚焦卡（对应上游点墙面 collapse）。
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { collapseFocus() }

            ForEach(instances) { instance in
                let tile = feed.tiles[instance.itemIndex]
                let w = CGFloat(instance.rect.width) * scale
                let h = CGFloat(instance.rect.height) * scale
                let sx = CGFloat(instance.rect.midX - Double(center.x)) * scale + size.width / 2
                let sy = CGFloat(instance.rect.midY - Double(center.y)) * scale + size.height / 2
                let isCurrent: Bool = {
                    if case .song(let song) = tile.kind { return song.uid == currentUID }
                    return false
                }()
                let isQueued: Bool = {
                    if case .song(let song) = tile.kind { return queueUIDs.contains(song.uid) }
                    return false
                }()
                WallTileView(
                    tile: tile,
                    size: CGSize(width: w, height: h),
                    scale: scale,
                    theme: theme,
                    isCurrent: isCurrent,
                    isQueued: isQueued,
                    isExpanded: instance.isExpanded,
                    isPlayingNow: isCurrent && playback.isPlaying,
                    onTap: { handleTileTap(tile, instance: instance) },
                    onPlay: { handlePlay(tile) },
                    onToggleCurrent: { playback.togglePlayPause() },
                    onEnqueue: { enqueue(tile) },
                    onEnterPlayer: onOpenPlayer
                )
                .frame(width: w, height: h)
                .position(x: sx, y: sy)
                .zIndex(instance.isExpanded ? 20 : (isCurrent ? 2 : 1))
                .allowsHitTesting(true)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(panGesture(scale: scale))
    }

    // MARK: - 拖动相机（平移 + 轻惯性）

    private func panGesture(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if dragStartCenter == nil {
                    dragStartCenter = cameraCenter
                    isDragging = true
                    dragGeneration += 1
                }
                guard let start = dragStartCenter else { return }
                cameraCenter = CGPoint(
                    x: start.x - Double(value.translation.width) / Double(max(scale, 0.01)),
                    y: start.y - Double(value.translation.height) / Double(max(scale, 0.01))
                )
            }
            .onEnded { value in
                let start = dragStartCenter ?? cameraCenter
                let current = cameraCenter
                var extraX = Double(value.predictedEndTranslation.width - value.translation.width)
                var extraY = Double(value.predictedEndTranslation.height - value.translation.height)
                let extraLen = hypot(extraX, extraY)
                if extraLen > 240 {
                    let factor = 240 / extraLen
                    extraX *= factor
                    extraY *= factor
                }
                let target = CGPoint(
                    x: current.x - extraX / Double(max(scale, 0.01)),
                    y: current.y - extraY / Double(max(scale, 0.01))
                )
                let _ = start
                withAnimation(.timingCurve(0.16, 0.84, 0.44, 1, duration: 0.46)) {
                    cameraCenter = target
                }
                dragStartCenter = nil
                lastDragEnd = Date()
                let token = dragGeneration
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    if dragGeneration == token { isDragging = false }
                }
            }
    }

    // MARK: - 点击 / 聚焦 / 播放

    private func canAcceptTap() -> Bool {
        if isDragging { return false }
        if Date().timeIntervalSince(lastDragEnd) < 0.16 { return false }
        return true
    }

    private func handleTileTap(_ tile: WallTile, instance: WallHomeLayout.WallLatticeInstance) {
        guard canAcceptTap() else { return }
        switch tile.kind {
        case .song:
            // 双击歌曲磁贴：直接播放（上游 #834）。第一下已经将该卡就地展开。
            let now = Date()
            let wasDoubleTap = lastTapSlotId == instance.id && now.timeIntervalSince(lastTapDate) < 0.42
            lastTapSlotId = instance.id
            lastTapDate = now
            if wasDoubleTap, let f = focus,
               f.blockColumn == instance.blockColumn, f.blockRow == instance.blockRow, f.slotIndex == instance.slotIndex {
                handlePlay(tile)
                return
            }
            let target = WallHomeLayout.WallFocusLocation(
                blockColumn: instance.blockColumn,
                blockRow: instance.blockRow,
                slotIndex: instance.slotIndex,
                itemIndex: instance.itemIndex,
                tileId: tile.id
            )
            if focus == target {
                return // 已展开：再点卡面不重复动作；用卡上的播放键或双击播放。
            }
            withAnimation(.spring(response: 0.46, dampingFraction: 0.86)) {
                focus = target
            }
            if let rect = WallHomeLayout.expandedRect(
                blockColumn: instance.blockColumn,
                blockRow: instance.blockRow,
                slotIndex: instance.slotIndex,
                itemCount: feed.tiles.count
            ) {
                let destination = WallHomeLayout.revealCenter(for: rect)
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.42)) {
                    cameraCenter = destination
                }
            }
        case .playlist, .action:
            collapseFocus()
            onActivate(tile)
        }
    }

    private func collapseFocus() {
        guard focus != nil else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            focus = nil
        }
        lastTapSlotId = nil
    }

    private func handlePlay(_ tile: WallTile) {
        guard case .song(let song) = tile.kind else {
            onActivate(tile)
            return
        }
        if playback.snapshot.song?.uid == song.uid {
            if playback.isPlaying {
                onOpenPlayer()
            } else {
                playback.resume()
                onOpenPlayer()
            }
        } else {
            if let index = feed.playableSongs.firstIndex(where: { $0.uid == song.uid }) {
                playback.play(songs: feed.playableSongs, startAt: index)
            } else {
                playback.play(song: song)
            }
            onOpenPlayer()
        }
    }

    private func enqueue(_ tile: WallTile) {
        guard case .song(let song) = tile.kind else { return }
        playback.appendToQueue([song])
    }

    // MARK: - 顶部极简 chrome（只占顶部一条，不做全屏透明容器）

    private var topChrome: some View {
        ZStack {
            HStack {
                roundButton(systemName: "arrow.clockwise", label: FoliaStrings.retry,
                            identifier: "wall-tool-refresh", action: onRetry, showsProgress: isLoading)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    roundButton(systemName: "magnifyingglass", label: FoliaStrings.search,
                                identifier: "wall-tool-search", action: onOpenSearch)
                    roundButton(systemName: "gearshape.fill", label: "设置",
                                identifier: "wall-tool-settings", action: onOpenSettings)
                }
            }
            HStack(spacing: 6) {
                Text("FOLIA")
                    .font(.system(size: 10.5, weight: .black))
                    .tracking(2.4)
                    .foregroundStyle(.white.opacity(0.72))
                Circle().fill(accent).frame(width: 3.5, height: 3.5)
                Text("音乐墙")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.0)
                    .foregroundStyle(.white.opacity(0.46))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.24), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.07), lineWidth: 0.8))
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private func roundButton(systemName: String, label: String, identifier: String,
                             action: @escaping () -> Void, showsProgress: Bool = false) -> some View {
        Button(action: action) {
            ZStack {
                if showsProgress {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.85))
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.84))
                }
            }
            .frame(width: 34, height: 34)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(showsProgress)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 底部迷你播放条（对应上游海报墙底部播放胶囊）

    private func miniPlayerBar(song: Song) -> some View {
        let pos = playback.snapshot.positionSec
        let dur = max(playback.snapshot.durationSec, 0.001)
        let progress = min(max(pos / dur, 0), 1)
        return Button(action: onOpenPlayer) {
            HStack(spacing: 8) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                Text(Self.timeString(pos))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.66))
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.22))
                        Capsule().fill(Color.white.opacity(0.92))
                            .frame(width: max(2, proxy.size.width * CGFloat(progress)))
                    }
                    .frame(height: 2.5)
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(width: 86, height: 14)
                Text(Self.timeString(dur))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.66))
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.black.opacity(0.58), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开播放页：\(song.title)")
        .accessibilityIdentifier("wall-mini-player")
    }

    private static func timeString(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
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

// MARK: - 墙面背景（#070707 + 左上 accent 16% / 右下 secondary 20% 径向光 + 颗粒 + 暗角 52%）

struct WallBackdrop: View {
    let accent: Color
    let secondary: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Color(red: 0.027, green: 0.027, blue: 0.027)
                RadialGradient(
                    colors: [accent.opacity(0.16), accent.opacity(0)],
                    center: UnitPoint(x: 0.14, y: 0.12),
                    startRadius: 0,
                    endRadius: max(w, h) * 0.34
                )
                RadialGradient(
                    colors: [secondary.opacity(0.20), secondary.opacity(0)],
                    center: UnitPoint(x: 0.86, y: 0.82),
                    startRadius: 0,
                    endRadius: max(w, h) * 0.38
                )
                WallGrain()
                RadialGradient(
                    colors: [Color.clear, Color.black.opacity(0.52)],
                    center: .center,
                    startRadius: min(w, h) * 0.55,
                    endRadius: max(w, h) * 0.78
                )
            }
        }
        .ignoresSafeArea()
    }
}

private struct WallGrain: View {
    var body: some View {
        Canvas { context, size in
            var state: UInt64 = 0x9E37_79B9_7F4A_7C15
            let count = min(2600, max(300, Int(size.width * size.height / 420)))
            for _ in 0..<count {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let x = CGFloat((state >> 33) % 10_000) / 10_000 * size.width
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let y = CGFloat((state >> 33) % 10_000) / 10_000 * size.height
                let rect = CGRect(x: x, y: y, width: 1.2, height: 1.2)
                context.fill(Path(rect), with: .color(Color.white.opacity(0.05)))
            }
        }
        .blendMode(.softLight)
        .allowsHitTesting(false)
    }
}

// MARK: - 单张磁贴 / 6×6 聚焦卡

private struct WallTileView: View {
    let tile: WallTile
    let size: CGSize
    let scale: CGFloat
    let theme: Theme
    let isCurrent: Bool
    let isQueued: Bool
    let isExpanded: Bool
    let isPlayingNow: Bool
    let onTap: () -> Void
    let onPlay: () -> Void
    let onToggleCurrent: () -> Void
    let onEnqueue: () -> Void
    let onEnterPlayer: () -> Void

    private var accent: Color { Color(css: theme.accentColor) }
    private var gapPx: CGFloat { CGFloat(WallHomeLayout.cellGap) * scale }
    private var worldScale: CGFloat { scale }

    var body: some View {
        Group {
            if isExpanded, case .song(let song) = tile.kind {
                expandedCard(song: song)
            } else {
                Button(action: onTap) {
                    compactCard
                }
                .buttonStyle(WallTilePressStyle(size: size, gapPx: gapPx))
                .accessibilityLabel(Text(tile.title))
                .accessibilityHint(Text(tile.subtitle ?? ""))
                .accessibilityIdentifier("wall-tile-\(tile.id)")
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var compactCard: some View {
        ZStack {
            if tile.form == .stack {
                stackEdges
            }
            ZStack(alignment: .bottomLeading) {
                WallArtwork(tile: tile, size: size, scale: scale)
                WallShadeOverlay(expanded: false)
                WallBadge(tile: tile, scale: scale, isCurrent: isCurrent)
                WallCompactCopy(tile: tile, size: size, scale: scale)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .overlay {
                if isCurrent {
                    WallPlayingBorder(accent: accent, scale: scale)
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var stackEdges: some View {
        ZStack {
            Rectangle()
                .fill(Color(red: 0.22, green: 0.22, blue: 0.23))
                .overlay(Rectangle().stroke(Color.black.opacity(0.9), lineWidth: 1))
                .frame(width: size.width, height: size.height)
                .offset(x: 6 * scale, y: 6 * scale)
            Rectangle()
                .fill(Color(red: 0.34, green: 0.34, blue: 0.35))
                .overlay(Rectangle().stroke(Color.black.opacity(0.9), lineWidth: 1))
                .frame(width: size.width, height: size.height)
                .offset(x: 3 * scale, y: 3 * scale)
        }
        .allowsHitTesting(false)
    }

    // MARK: 6×6 聚焦卡（上游 BravaisFocusCardBody）

    private func expandedCard(song: Song) -> some View {
        ZStack(alignment: .bottomLeading) {
            WallArtwork(tile: tile, size: size, scale: scale)
            WallShadeOverlay(expanded: true)
            WallBadge(tile: tile, scale: scale, isCurrent: isCurrent)

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Text(tile.title)
                    .font(.system(size: expandedTitleSize, weight: .black))
                    .tracking(-0.045 * expandedTitleSize)
                    .lineLimit(3)
                    .minimumScaleFactor(0.55)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white)
                    .shadow(color: Color.black.opacity(0.45), radius: 4, x: 0, y: 2)
                focusLinks(song: song)
                    .padding(.top, 4 * scale)
                focusActions(song: song)
                    .padding(.top, 14 * scale)
            }
            .padding(.leading, 32 * scale)
            .padding(.trailing, 28 * scale)
            .padding(.bottom, 24 * scale)
            .frame(width: size.width, height: size.height, alignment: .bottomLeading)

            if isCurrent {
                WallPlayingBorder(accent: accent, scale: scale)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wall-focus-card")
    }

    private var expandedTitleSize: CGFloat {
        // 上游 clamp(48px, 6vw, 82px)：由相机 scale 反推视口宽度（scale<0.76 时 W=scale*1904）。
        let viewportWidth: Double = scale >= 0.759 ? 1440 : Double(scale) * 1904
        let world = max(48.0, min(82.0, 0.06 * viewportWidth))
        return CGFloat(world) * scale
    }

    private func focusLinks(song: Song) -> some View {
        let parts: [String] = {
            var out: [String] = []
            if !song.artistNames.isEmpty { out.append(song.artistNames) }
            if let album = song.album?.name, !album.isEmpty { out.append(album) }
            if let dur = song.durationSec, dur > 0 { out.append(Self.formatDuration(dur)) }
            return out
        }()
        return Text(parts.joined(separator: "  ·  "))
            .font(.system(size: max(9.5, 17 * scale), weight: .semibold))
            .foregroundStyle(.white.opacity(0.82))
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .shadow(color: Color.black.opacity(0.5), radius: 2, x: 0, y: 1)
    }

    private func focusActions(song: Song) -> some View {
        HStack(spacing: 8) {
            Button(action: {
                if isCurrent { onToggleCurrent() } else { onPlay() }
            }) {
                Image(systemName: isCurrent && isPlayingNow ? "pause.fill" : "play.fill")
                    .font(.system(size: max(12, 20 * scale), weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCurrent ? (isPlayingNow ? "暂停" : "继续播放") : "立即播放")
            .accessibilityIdentifier("wall-focus-play")

            if isCurrent {
                Button(action: onEnterPlayer) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: max(11, 18 * scale), weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 40, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("进入播放页")
                .accessibilityIdentifier("wall-focus-enter")
            }

            Button(action: onEnqueue) {
                HStack(spacing: 5) {
                    Image(systemName: isQueued ? "checkmark" : "plus")
                        .font(.system(size: max(10.5, 15 * scale), weight: .bold))
                    Text(isQueued ? "已在队列" : "加入队列")
                        .font(.system(size: max(10.5, 15 * scale), weight: .bold))
                }
                .foregroundStyle(.white.opacity(isQueued ? 0.6 : 0.92))
                .padding(.horizontal, 10)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isQueued)
            .accessibilityIdentifier("wall-focus-enqueue")
        }
        .padding(.horizontal, 4)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct WallTilePressStyle: ButtonStyle {
    let size: CGSize
    let gapPx: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let popX = size.width > 0 ? (size.width + gapPx * 2) / size.width : 1
        let popY = size.height > 0 ? (size.height + gapPx * 2) / size.height : 1
        return configuration.label
            .scaleEffect(x: configuration.isPressed ? popX : 1, y: configuration.isPressed ? popY : 1)
            .brightness(configuration.isPressed ? 0.05 : 0)
            .animation(.easeOut(duration: 0.18), value: configuration.isPressed)
    }
}

// MARK: - 封面 / 渐变与遮罩 / 徽标 / 标题

private struct WallArtwork: View {
    let tile: WallTile
    let size: CGSize
    let scale: CGFloat

    var body: some View {
        ZStack {
            fallback
            if let urlString = tile.coverUrl, !urlString.isEmpty, let url = URL(string: urlString) {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.clear
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private var fallback: some View {
        let colors = Self.fallbackColors(tile: tile)
        return ZStack {
            LinearGradient(
                colors: [colors.0, colors.1],
                startPoint: UnitPoint(x: 0.12, y: 0.0),
                endPoint: UnitPoint(x: 0.88, y: 1.0)
            )
            if tile.isFeature {
                Image(systemName: tile.symbol)
                    .font(.system(size: max(16, min(size.width, size.height) * 0.34), weight: .black))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .shadow(color: Color.black.opacity(0.28), radius: 4, x: 0, y: 2)
            }
        }
    }

    /// 上游 fallbackBackground：hue = 所有 UTF-16 码元和 % 360；linear-gradient(145deg, hsl(h 68% 58%), hsl(h+52 62% 18%))。
    static func fallbackColors(tile: WallTile) -> (Color, Color) {
        if tile.isFeature, let hex = tile.tintHex {
            let base = Color(css: hex)
            return (base, base.opacity(0.42))
        }
        let units = Array(tile.id.utf16)
        let sum = units.reduce(0) { $0 + Int($1) }
        let hue = Double(sum % 360)
        return (hsl(hue: hue, s: 0.68, l: 0.58), hsl(hue: (hue + 52).truncatingRemainder(dividingBy: 360), s: 0.62, l: 0.18))
    }

    static func hsl(hue: Double, s: Double, l: Double) -> Color {
        let c = (1 - abs(2 * l - 1)) * s
        let hPrime = ((hue / 60).truncatingRemainder(dividingBy: 6) + 6).truncatingRemainder(dividingBy: 6)
        let x = c * (1 - abs(hPrime.truncatingRemainder(dividingBy: 2) - 1))
        var r = 0.0, g = 0.0, b = 0.0
        if hPrime < 1 { r = c; g = x; b = 0 }
        else if hPrime < 2 { r = x; g = c; b = 0 }
        else if hPrime < 3 { r = 0; g = c; b = x }
        else if hPrime < 4 { r = 0; g = x; b = c }
        else if hPrime < 5 { r = x; g = 0; b = c }
        else { r = c; g = 0; b = x }
        let m = l - c / 2
        return Color(red: r + m, green: g + m, blue: b + m)
    }
}

private struct WallShadeOverlay: View {
    let expanded: Bool

    var body: some View {
        if expanded {
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0), location: 0.0),
                        .init(color: Color.black.opacity(0), location: 0.24),
                        .init(color: Color.black.opacity(0.26), location: 0.54),
                        .init(color: Color.black.opacity(0.62), location: 0.86),
                        .init(color: Color.black.opacity(0.86), location: 1.0),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.88), location: 0.0),
                        .init(color: Color.black.opacity(0.50), location: 0.52),
                        .init(color: Color.black.opacity(0.08), location: 1.0),
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            .allowsHitTesting(false)
        } else {
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.05), location: 0.0),
                    .init(color: Color.black.opacity(0.05), location: 0.34),
                    .init(color: Color.black.opacity(0.24), location: 0.56),
                    .init(color: Color.black.opacity(0.92), location: 1.0),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
    }
}

private struct WallBadge: View {
    let tile: WallTile
    let scale: CGFloat
    let isCurrent: Bool

    var body: some View {
        if !tile.badge.isEmpty {
            Text(tile.badge)
                .font(.system(size: max(6, 11 * scale), weight: .heavy))
                .tracking(0.08 * max(6, 11 * scale))
                .monospacedDigit()
                .foregroundStyle(isCurrent ? Color.white : Color.white.opacity(0.92))
                .padding(.horizontal, max(2.5, 8 * scale))
                .padding(.vertical, max(1.5, 5 * scale))
                .background(Color.black.opacity(isCurrent ? 0.78 : 0.62))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 14 * scale)
                .padding(.leading, 14 * scale)
                .allowsHitTesting(false)
        }
    }
}

private struct WallCompactCopy: View {
    let tile: WallTile
    let size: CGSize
    let scale: CGFloat

    private var titleSize: CGFloat {
        // 上游 clamp(22px, 2vw, 36px) 再乘相机 scale；viewport 近似按 800–1440 之间取 2vw=成比例 22–36。
        let world = max(22.0, min(36.0, 22.0 + 8.0 * Double(scale - 0.459) / 0.30))
        return CGFloat(world) * scale
    }

    private var subtitleSize: CGFloat {
        max(6.5, 13 * scale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: max(1.5, 5 * scale)) {
            Text(tile.title)
                .font(.system(size: max(9, titleSize), weight: .heavy))
                .tracking(-0.045 * max(9, titleSize))
                .lineLimit(3)
                .minimumScaleFactor(0.62)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.42), radius: 2, x: 0, y: 1)
            if let subtitle = tile.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: subtitleSize, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.white.opacity(0.78))
                    .shadow(color: Color.black.opacity(0.42), radius: 2, x: 0, y: 1)
            }
        }
        .padding(.leading, 17 * scale)
        .padding(.trailing, 17 * scale)
        .padding(.bottom, 17 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .allowsHitTesting(false)
    }
}

private struct WallPlayingBorder: View {
    let accent: Color
    let scale: CGFloat

    var body: some View {
        Rectangle()
            .strokeBorder(accent, lineWidth: max(1.5, 2 * scale))
            .overlay(
                Rectangle()
                    .stroke(accent.opacity(0.35), lineWidth: max(3, 4 * scale))
                    .blur(radius: 3)
            )
            .allowsHitTesting(false)
    }
}