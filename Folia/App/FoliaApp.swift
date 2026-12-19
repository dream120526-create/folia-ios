import SwiftUI
import UIKit

// MARK: - App 入口
// 1. 启动按固定顺序装配全部 Bootstrap（重活异步，首屏先出）。
// 2. 横屏锁定：Info.plist 已配 Landscape，App 侧 supportedInterfaceOrientations 兜底。
// 3. 深色沉浸；UI 只经 Core 契约消费其它模块。

@main
struct FoliaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // 在 init 里显式创建并把同一个实例同时交给 StateObject 和启动 Task。
    // 旧写法在 init 里直接读 `playback`（StateObject 尚未安装到视图）会拿到另一个临时实例，
    // 导致真正注入环境的 PlaybackBridge 从未 rebind：引擎已在播但 snapshot/queue 永远为空，
    // 表现为“点播放/加入队列没反应”。（v6 UI 测试实证）
    @StateObject private var navigation: AppNavigationStore
    @StateObject private var playback: PlaybackBridge
    @StateObject private var library: LibraryBridge
    @StateObject private var environment: AppEnvironment

    init() {
        let nav = AppNavigationStore()
        let bridge = PlaybackBridge()
        let lib = LibraryBridge()
        let appEnv = AppEnvironment.shared
        _navigation = StateObject(wrappedValue: nav)
        _playback = StateObject(wrappedValue: bridge)
        _library = StateObject(wrappedValue: lib)
        _environment = StateObject(wrappedValue: appEnv)
        Task { @MainActor in
            // 固定顺序（任务书第 1 条）：播放 → 内置音源 → 在线音源 → 歌词渲染 → 舞台渲染 → 模组 → 主题 → 同步
            PlaybackBootstrap.bootstrap()
            BuiltinSourcesBootstrap.bootstrap()
            OnlineSourcesBootstrap.bootstrap()
            SourceRegistry.shared.finishSeedingDefaults()
            LyricVisualizersBootstrap.bootstrap()
            StageVisualizersBootstrap.bootstrap()
            ModsBootstrap.bootstrap()
            ThemeBootstrap.bootstrap()
            SyncBootstrap.bootstrap()

            bridge.rebind()
            appEnv.ready = true
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(navigation)
                .environmentObject(playback)
                .environmentObject(library)
                .environmentObject(environment)
                .preferredColorScheme(.dark)
                .statusBar(hidden: true)
        }
    }
}

// MARK: - 横屏兜底

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .landscape
    }
}

// MARK: - 根视图：Tab 导航 + 详情栈 + 覆盖层（播放页 / 设置 / 命令面板 / 队列）

struct RootView: View {
    @EnvironmentObject private var nav: AppNavigationStore
    @EnvironmentObject private var playback: PlaybackBridge
    @EnvironmentObject private var library: LibraryBridge
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        NavigationStack(path: $nav.detailPath) {
            TabView(selection: $nav.activeTab) {
                HomeView(library: library)
                    .tabItem { Label(FoliaStrings.home, systemImage: "house.fill") }
                    .tag(NavigationTab.home)

                LibraryView(library: library)
                    .tabItem { Label(FoliaStrings.library, systemImage: "music.note.list") }
                    .tag(NavigationTab.library)

                SearchView(library: library)
                    .tabItem { Label(FoliaStrings.search, systemImage: "magnifyingglass") }
                    .tag(NavigationTab.search)

                PlaylistsView(library: library)
                    .tabItem { Label(FoliaStrings.playlists, systemImage: "music.note") }
                    .tag(NavigationTab.playlists)
            }
            .navigationDestination(for: DetailRoute.self) { route in
                destination(for: route)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if nav.activeTab != .home {
                        Button {
                            nav.togglePalette()
                        } label: {
                            Image(systemName: "command")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if nav.activeTab != .home {
                        Button {
                            nav.presentSettings()
                        } label: {
                            Image(systemName: "gearshape")
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $nav.settingsPresented) {
            NavigationStack {
                SettingsView()
            }
        }
        .fullScreenCover(isPresented: $nav.playerPresented) {
            PlayerView()
        }
        .overlay {
            if nav.palettePresented {
                ZStack {
                    Color.black.opacity(0.35)
                        .onTapGesture { nav.closePalette() }
                    CommandPaletteView(playback: playback, env: env)
                        .padding(36)
                }
                .transition(.opacity)
            }
        }
        .onAppear { playback.rebind() }
        .onChange(of: env.ready) { ready in
            // 兜底：若 RootView.onAppear 早于 PlaybackBootstrap 执行，rebind 时 env.playback 还是 nil；
            // 装配完成（ready 翻 true）后再绑定一次，确保 snapshot/queue 订阅真正挂上。
            if ready { playback.rebind() }
        }
    }

    @ViewBuilder
    private func destination(for route: DetailRoute) -> some View {
        Group {
            switch route {
            case .playlist(let summary):
                PlaylistDetailView(summary: summary)
            case .album(let album):
                AlbumDetailView(album: album)
            case .artist(let artist):
                ArtistDetailView(artist: artist)
            case .favorites:
                FavoritesView(library: library)
            case .recent:
                RecentView()
            }
        }
        // 首页海报墙是沉浸式全屏（隐藏导航栏/标签栏）；从墙面 push 出的详情恢复系统导航。
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.visible, for: .tabBar)
    }
}
