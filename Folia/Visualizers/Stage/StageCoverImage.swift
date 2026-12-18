import Foundation
import UIKit
import CoreImage
import Combine

// MARK: - 封面取色流体层（对齐上游 backgrounds/common/FluidBackground.tsx）
// 上游：封面图 object-cover 铺满 + blur 40px + 放大 1.5；对角主色→透明→副色渐变 0.4 overlay；
// 径向 accent/secondary/primary 光晕；背景色兜底 0.8 透明度。iOS 侧离屏烘焙一次模糊底图，
// 渐变层逐帧跟随主题色（指数阻尼），不在每帧跑 CIFilter。

@MainActor
public final class StageCoverImageLoader: ObservableObject {
    public static let shared = StageCoverImageLoader()
    @Published public var image: UIImage?
    @Published public var blurred: UIImage?

    private var cache: [String: UIImage] = [:]
    private var cacheBlur: [String: UIImage] = [:]
    private var currentKey: String?
    private var task: URLSessionDataTask?
    private let ciContext = CIContext(options: nil)

    private init() {}

    /// 接入封面 URL（远程 http/https 或本地文件路径）；空串清空。
    public func load(_ urlString: String?, coverAspect: CGSize = CGSize(width: 16, height: 9)) {
        guard let urlString, !urlString.isEmpty else {
            image = nil; blurred = nil; currentKey = nil; task?.cancel(); return
        }
        if let cached = cache[urlString] {
            image = cached
            blurred = cacheBlur[urlString] ?? Self.blurredCover(cached, aspect: coverAspect)
            cacheBlur[urlString] = blurred
            currentKey = urlString
            return
        }
        if urlString.hasPrefix("http://") || urlString.hasPrefix("https://") {
            guard let url = URL(string: urlString) else { return }
            task?.cancel()
            task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let self, let data, let ui = UIImage(data: data) else { return }
                Task { @MainActor in
                    self.cache[urlString] = ui
                    self.image = ui
                    let blurred = Self.blurredCover(ui, aspect: coverAspect)
                    self.cacheBlur[urlString] = blurred
                    self.blurred = blurred
                    self.currentKey = urlString
                }
            }
            task?.resume()
        } else {
            let fileURL = URL(fileURLWithPath: urlString)
            guard let ui = UIImage(contentsOfFile: fileURL.path) else { return }
            cache[urlString] = ui
            image = ui
            let blurred = Self.blurredCover(ui, aspect: coverAspect)
            cacheBlur[urlString] = blurred
            self.blurred = blurred
            currentKey = urlString
        }
    }

    /// 上游烘焙模糊封面：低分辨率 aspectFill 裁切 + CIGaussianBlur(40px)，再放大 1.5 铺满。
    static func blurredCover(_ image: UIImage, aspect: CGSize) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let source = CIImage(cgImage: cg)
        let targetAspect = aspect.width / max(1, aspect.height)
        let sourceAspect = CGFloat(cg.width) / max(1, CGFloat(cg.height))

        // aspectFill 裁切框（上游 object-cover）。
        var cropX: CGFloat = 0, cropY: CGFloat = 0
        var cropW = CGFloat(cg.width), cropH = CGFloat(cg.height)
        if sourceAspect > targetAspect {
            cropW = CGFloat(cg.height) * targetAspect
            cropX = (CGFloat(cg.width) - cropW) / 2
        } else {
            cropH = CGFloat(cg.width) / targetAspect
            cropY = (CGFloat(cg.height) - cropH) / 2
        }
        let cropped = source.cropped(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH))

        // 低分辨率烘焙，再放大 1.5（上游 transform: scale(1.5)）。
        let baseWidth: CGFloat = 320
        let baseHeight = baseWidth / max(0.1, targetAspect)
        let blur = cropped.applyingGaussianBlur(sigma: 40 / 2.0)
        let scaled = blur.transformed(by: CGAffineTransform(scaleX: baseWidth / cropW, y: baseHeight / cropH))

        let render = CIContext(options: nil)
        guard let output = render.createCGImage(scaled, from: scaled.extent) else { return nil }
        let ui = UIImage(cgImage: output)
        // 1.5 放大由显示层 transform 完成，避免离屏二次缩放糊化。
        return ui
    }
}
