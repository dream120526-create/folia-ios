import Foundation
import UIKit
import AVFoundation
import Combine

// MARK: - 视频背景层（对齐上游 videoLayer/VideoLayer.tsx）
// 本地视频循环播放；手动拖动 + 双指缩放 + 旋转定位显示区域；不自动裁切，aspectFill 基准铺满。
// 歌词叠在视频层之上。

@MainActor
public final class StageVideoLayerView: UIView, UIGestureRecognizerDelegate {
    private let playerLayer = AVPlayerLayer()
    private var player: AVPlayer?
    private var videoFrame: VideoLayerFrame
    private var videoSize: CGSize = CGSize(width: 1, height: 1)
    private var persistence: ((VideoLayerFrame) -> Void)?
    private var endObserver: NSObjectProtocol?
    private var currentVideoPath: String?
    private var layerOpacity: Double = 1

    /// 手势开始时的帧（增量累加基准）。
    private var gestureStartFrame: VideoLayerFrame?

    /// 舞台单击回调：视频层启用时会整体接住触摸，外层 SwiftUI 的点击手势收不到，
    /// 由 UIKit 轻点手势把「点舞台」转给播放页唤回 chrome。
    public var onTap: (() -> Void)?

    public init(frame: VideoLayerFrame) {
        self.videoFrame = frame
        super.init(frame: .zero)
        backgroundColor = .clear
        playerLayer.videoGravity = .resize
        playerLayer.contentsGravity = .center
        layer.addSublayer(playerLayer)
        setupGestures()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 接入视频文件与持久化回调。
    public func configure(videoPath: String?, enabled: Bool, opacity: Double,
                          persistence: @escaping (VideoLayerFrame) -> Void) {
        self.persistence = persistence
        isHidden = !enabled
        applyOpacity(opacity)
        guard enabled, let videoPath, !videoPath.isEmpty else {
            teardownPlayer()
            return
        }
        let url = AppPaths.videoLayers.appendingPathComponent(videoPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            teardownPlayer()
            return
        }
        if player == nil || currentVideoPath != videoPath {
            teardownPlayer()
            currentVideoPath = videoPath
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.actionAtItemEnd = .none
            player.isMuted = true
            self.player = player
            playerLayer.player = player
            player.play()
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.player?.seek(to: .zero)
                self.player?.play()
            }
        }
        if let track = player?.currentItem?.asset.tracks(withMediaType: .video).first {
            videoSize = track.naturalSize
        }
        applyFrame()
    }

    private func teardownPlayer() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        player = nil
        playerLayer.player = nil
        currentVideoPath = nil
    }

    private func setupGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        let rotation = UIRotationGestureRecognizer(target: self, action: #selector(handleRotation(_:)))
        pan.delegate = self
        pinch.delegate = self
        rotation.delegate = self
        addGestureRecognizer(pan)
        addGestureRecognizer(pinch)
        addGestureRecognizer(rotation)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onTap?()
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began {
            gestureStartFrame = videoFrame
        }
        guard let start = gestureStartFrame else { return }
        let translation = gesture.translation(in: self)
        videoFrame = StageVideoLayerGeometry.applyPan(previous: start, translationPx: translation, view: bounds.size)
        applyFrame()
        if gesture.state == .ended { persistence?(videoFrame) }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began {
            gestureStartFrame = videoFrame
        }
        guard let start = gestureStartFrame else { return }
        videoFrame = StageVideoLayerGeometry.applyPinch(previous: start, factor: Double(gesture.scale))
        gesture.scale = 1
        applyFrame()
        if gesture.state == .ended { persistence?(videoFrame) }
    }

    @objc private func handleRotation(_ gesture: UIRotationGestureRecognizer) {
        if gesture.state == .began {
            gestureStartFrame = videoFrame
        }
        guard let start = gestureStartFrame else { return }
        videoFrame = StageVideoLayerGeometry.applyRotation(previous: start, deltaRadians: Double(gesture.rotation))
        gesture.rotation = 0
        applyFrame()
        if gesture.state == .ended { persistence?(videoFrame) }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
        applyFrame()
    }

    private func applyOpacity(_ opacity: Double) {
        layerOpacity = min(1, max(0, opacity))
        playerLayer.opacity = Float(layerOpacity)
    }

    private func applyFrame() {
        let transform = StageVideoLayerGeometry.baseTransform(
            frame: videoFrame, video: videoSize, view: bounds.size)
        playerLayer.setAffineTransform(transform)
        playerLayer.opacity = Float(layerOpacity)
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }
}
