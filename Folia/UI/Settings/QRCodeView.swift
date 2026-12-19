import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - 二维码渲染（纯 SwiftUI Image；CIFilter 生成 → 白底静区 → CIContext 出 CGImage）
//
// 不能用 UIViewRepresentable + UIImageView：UIImageView 的 intrinsicContentSize 是图片像素尺寸
// （放大后的 QR 可达数百 pt），SwiftUI 的 .frame(220,220) 只约束布局盒不裁剪，图片按原生 pt 尺寸
// 溢出绘制 → 真机上整屏巨大二维码被裁切、状态文字叠在码上（2026-12-19 用户截图）。
// 改成纯 SwiftUI Image(resizable) 后尺寸严格受 frame 约束，配合 .interpolation(.none) 保持清晰。

public struct QRCodeView: View {
    private let payload: String
    private let tint: UIColor?

    public init(payload: String, tint: UIColor? = nil) {
        self.payload = payload
        self.tint = tint
    }

    public var body: some View {
        Group {
            if let image = Self.makeQRImage(payload: payload, tint: tint) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fit)
            } else {
                Color.clear
            }
        }
    }

    /// 生成二维码 UIImage：黑码白底，四周 ≥4 模块静区，整数倍模块缩放（避免非整数缩放发糊）。
    /// CIQRCodeGenerator 输出黑码 + 透明底；必须让码盖在白底上（scaled over white），顺序反了会把整块涂白。
    public static func makeQRImage(payload: String, tint: UIColor? = nil, module: CGFloat = 12) -> UIImage? {
        guard let data = payload.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage else { return nil }

        let scaled = code.transformed(by: CGAffineTransform(scaleX: module, y: module))
        let quiet = 4 * module
        let ext = scaled.extent
        let canvas = CGRect(x: ext.minX - quiet, y: ext.minY - quiet,
                            width: ext.width + quiet * 2, height: ext.height + quiet * 2)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 1)).cropped(to: canvas)
        let composed = scaled.composited(over: white)

        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(composed, from: canvas) else { return nil }
        let image = UIImage(cgImage: cgImage)
        guard let tint else { return image }
        return image.withTintColor(tint, renderingMode: .alwaysOriginal)
    }

    /// 兼容旧调用名。
    public static func makeQR(payload: String, tint: UIColor?) -> UIImage? {
        makeQRImage(payload: payload, tint: tint)
    }

    /// data:image/...;base64,... 直接解码为 UIImage（QQ ptqrshow 返回的二维码图片本身，不再二次编码）。
    public static func image(fromDataURL dataURL: String) -> UIImage? {
        guard let comma = dataURL.firstIndex(of: ","),
              let prefix = dataURL[..<comma].split(separator: ";").first,
              prefix.hasPrefix("data:image/") else { return nil }
        let base64 = String(dataURL[dataURL.index(after: comma)...])
        guard let data = Data(base64Encoded: base64) else { return nil }
        return UIImage(data: data)
    }
}