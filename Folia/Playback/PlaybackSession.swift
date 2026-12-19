import Foundation
import AVFoundation
import Network

// MARK: - 音频会话 + 中断 / 路由 / 网络监听
// category .playback 支持后台播放；来电中断暂停、结束按 shouldResume 恢复；
// 耳机拔出暂停；NWPathMonitor 监听断网/恢复，恢复后由引擎在 2 秒内续播。

final class PlaybackSession {

    var onInterruptionBegan: (() -> Void)?
    var onInterruptionEndedShouldResume: (() -> Void)?
    var onRouteDisconnected: (() -> Void)?
    var onNetworkSatisfied: (() -> Void)?
    var onNetworkUnsatisfied: (() -> Void)?

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "folia.network.monitor")
    private var observers: [NSObjectProtocol] = []
    private var isConfigured = false

    private var categoryConfigured = false

    /// 仅设置类别、不激活会话：让 AVAudioEngine 在启动阶段就能拿到有效的输出硬件格式
    /// （默认 ambient 类别下模拟器/后台可能给 0Hz 格式，导致 EQ 频率为 0、引擎启动失败）。
    /// 只配置一次：会话激活状态下重复 setCategory 会重协商路由/采样率并发出
    /// AVAudioEngineConfigurationChange（引擎停机），恢复流程又会 activate → 循环。
    func configureCategory() {
        guard !categoryConfigured else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback, mode: .default, policy: .longFormAudio, options: []
            )
            categoryConfigured = true
        } catch {
            FoliaLog.info("Playback", "setCategory failed: \(error as NSError)")
        }
    }

    func configure() {
        guard !isConfigured else { return }
        isConfigured = true

        let center = NotificationCenter.default

        let interruption = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        }
        observers.append(interruption)

        let routeChange = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            self?.handleRouteChange(note)
        }
        observers.append(routeChange)

        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                if path.status == .satisfied {
                    self.onNetworkSatisfied?()
                } else {
                    self.onNetworkUnsatisfied?()
                }
            }
        }
        monitor.start(queue: monitorQueue)
    }

    func activate() throws {
        // 类别只在启动时配置一次；之后 activate 只 setActive(true)。
        configureCategory()
        try AVAudioSession.sharedInstance().setActive(true)
    }

    func deactivate() throws {
        try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    func teardown() {
        monitor.cancel()
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    // MARK: - 私有处理

    private func handleInterruption(_ note: Notification) {
        guard let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        switch type {
        case .began:
            onInterruptionBegan?()
        case .ended:
            guard let optionValue = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: optionValue)
            if options.contains(.shouldResume) {
                onInterruptionEndedShouldResume?()
            }
        default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard let reasonValue = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt else { return }
        let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
        if reason == .oldDeviceUnavailable {
            onRouteDisconnected?()
        }
    }
}
