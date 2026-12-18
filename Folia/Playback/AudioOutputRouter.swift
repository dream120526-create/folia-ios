import Foundation
import AVFoundation
import Combine

// MARK: - 输出设备路由（对齐上游 audio output device）
// 暴露当前音频输出端口供 UI 显示；监听 routeChangeNotification 并入中断/拔线处理。

public struct AudioOutputRoute: Hashable, Sendable {
    public let portName: String
    public let portType: String
}

@MainActor
public final class AudioOutputRouter: ObservableObject {

    public static let shared = AudioOutputRouter()

    @Published public private(set) var currentOutput: AudioOutputRoute?

    private var observers: [NSObjectProtocol] = []

    private init() {
        refresh()
        let observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }
        observers.append(observer)
    }

    /// 从当前路由输出端口提取描述（纯函数，便于单测）。
    static func route(from outputs: [AVAudioSessionPortDescription]) -> AudioOutputRoute? {
        guard let first = outputs.first else { return nil }
        return AudioOutputRoute(portName: first.portName, portType: first.portType.rawValue)
    }

    private func refresh() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        currentOutput = Self.route(from: outputs)
    }
}
