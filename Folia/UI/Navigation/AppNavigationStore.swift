import Foundation
import Combine

// MARK: - 导航状态机（纯逻辑，单测覆盖）
// 职责：顶层 tab、播放页覆盖层、二级详情栈、队列/设置/命令面板的开合互斥关系。
// 不触碰播放内核与音源；视图层只读写本 store 的状态。

@MainActor
public final class AppNavigationStore: ObservableObject {

    @Published public var activeTab: NavigationTab = .home
    @Published public var playerPresented: Bool = false
    @Published public var detailPath: [DetailRoute] = []
    @Published public var queuePanelPresented: Bool = false
    @Published public var settingsPresented: Bool = false
    @Published public var palettePresented: Bool = false
    /// 播放页 chrome 是否自动隐藏（对齐上游 isPlayerChromeHidden）
    @Published public var chromeHidden: Bool = false

    public init() {}

    // MARK: 顶层 Tab

    public func select(_ tab: NavigationTab) {
        activeTab = tab
    }

    // MARK: 播放页覆盖层

    public func openPlayer() {
        playerPresented = true
    }

    public func closePlayer() {
        playerPresented = false
        queuePanelPresented = false
    }

    // MARK: 二级详情栈

    public func push(_ route: DetailRoute) {
        detailPath.append(route)
    }

    public func pop() {
        guard !detailPath.isEmpty else { return }
        detailPath.removeLast()
    }

    public func popToRoot() {
        detailPath.removeAll()
    }

    // MARK: 面板开合（互斥：设置/命令面板/队列同时只开一个）

    public func presentSettings() {
        palettePresented = false
        queuePanelPresented = false
        settingsPresented = true
    }

    public func dismissSettings() {
        settingsPresented = false
    }

    public func toggleQueuePanel() {
        palettePresented = false
        settingsPresented = false
        queuePanelPresented.toggle()
    }

    public func closeQueuePanel() {
        queuePanelPresented = false
    }

    public func togglePalette() {
        queuePanelPresented = false
        settingsPresented = false
        palettePresented.toggle()
    }

    public func closePalette() {
        palettePresented = false
    }

    /// 回到主页根层（清除详情栈与覆盖层）。
    public func resetToRoot() {
        detailPath.removeAll()
        queuePanelPresented = false
        settingsPresented = false
        palettePresented = false
        chromeHidden = false
    }

    // MARK: 播放页 chrome 显隐（对齐上游 autoHidePlayerChrome 行为）

    public func revealChrome() {
        chromeHidden = false
    }

    public func hideChrome() {
        chromeHidden = true
    }

    public func toggleChrome() {
        chromeHidden.toggle()
    }
}
