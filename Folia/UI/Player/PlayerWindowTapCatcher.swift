import SwiftUI
import UIKit

/// 窗口级「点任意处」单击识别器。
///
/// 播放页舞台由多层 UIViewRepresentable（背景 / 视频 / 歌词动画 / 转场）叠成，
/// 在模拟器 UI 测试里 chrome 自动隐藏后，点舞台中心无法让 SwiftUI 的
/// `onTapGesture`（StageHostView / PlayerView 的 simultaneousGesture）触发，
/// 关闭按钮等不回来（用户反馈「播放页点不动」的另一种表现）。
/// 这里把 UITapGestureRecognizer 直接挂到承载播放页的 UIWindow：
/// 不抢触摸（cancelsTouchesInView = false）且允许和其他手势/按钮同时识别，
/// 只负责把「点播放页任意位置」转成 onTap 回调（播放页用它唤回 chrome）。
public struct PlayerWindowTapCatcher: UIViewRepresentable {
    public var onTap: () -> Void

    public init(onTap: @escaping () -> Void) {
        self.onTap = onTap
    }

    public func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    public func makeUIView(context: Context) -> WindowTapHostView {
        let view = WindowTapHostView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    public func updateUIView(_ uiView: WindowTapHostView, context: Context) {
        context.coordinator.onTap = onTap
        if let window = uiView.window {
            context.coordinator.attach(to: window)
        }
    }

    public static func dismantleUIView(_ uiView: WindowTapHostView, coordinator: Coordinator) {
        coordinator.attach(to: nil)
    }

    public final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: () -> Void
        private weak var window: UIWindow?
        private var recognizer: UITapGestureRecognizer?

        init(onTap: @escaping () -> Void) {
            self.onTap = onTap
        }

        func attach(to newWindow: UIWindow?) {
            if window !== newWindow, let old = window, let recognizer {
                old.removeGestureRecognizer(recognizer)
            }
            guard let newWindow else {
                window = nil
                return
            }
            if recognizer == nil {
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false
                tap.delegate = self
                recognizer = tap
            }
            if window !== newWindow, let recognizer {
                newWindow.addGestureRecognizer(recognizer)
                window = newWindow
            }
        }

        @objc private func handleTap() {
            onTap()
        }

        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

public final class WindowTapHostView: UIView {
    var onWindowChange: ((UIWindow?) -> Void)?
    public override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(window)
    }
}
