import SwiftUI
import AVKit
import AVFoundation

// MARK: - 外部音频路线选择器（AVRoutePickerView 包装）

/// 系统输出路线入口：点击弹出 AirPlay / 蓝牙 / 扬声器选择面板。
public struct RoutePickerView: UIViewRepresentable {
    public init() {}

    public func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(Color(css: "#8B7CF6"))
        view.prioritizesVideoDevices = false
        return view
    }

    public func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// 当前活动输出路线的展示名；无输出时返回 nil。
public func currentRouteDisplayName() -> String? {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    guard let first = outputs.first else { return nil }
    return first.portName
}
