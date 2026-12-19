import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - 二维码生成（CIFilter，无第三方库；quiet zone + 整数倍缩放）

public struct QRCodeView: UIViewRepresentable {
    private let payload: String
    private let tint: UIColor?

    public init(payload: String, tint: UIColor? = nil) {
        self.payload = payload
        self.tint = tint
    }

    public func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.image = Self.makeQR(payload: payload, tint: tint)
        return view
    }

    public func updateUIView(_ view: UIImageView, context: Context) {
        view.image = Self.makeQR(payload: payload, tint: tint)
    }

    static func makeQR(payload: String, tint: UIColor?) -> UIImage? {
        guard let data = payload.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage else { return nil }
        let module = 12 // 整数像素/模块，避免非整数缩放模糊
        let scaled = code.transformed(by: CGAffineTransform(scaleX: CGFloat(module), y: CGFloat(module)))
        // quiet zone：四周 ≥4 模块白边
        let quiet = 4 * module
        let extent = scaled.extent
        let padded = CIImage(color: .white)
            .cropped(to: CGRect(x: extent.minX - CGFloat(quiet),
                                y: extent.minY - CGFloat(quiet),
                                width: extent.width + CGFloat(quiet * 2),
                                height: extent.height + CGFloat(quiet * 2)))
            .composited(over: scaled)
        // 经 CIContext 出 CGImage 再包 UIImage，避免 UIImage(ciImage:) 按原生尺寸渲染导致的模糊/裁切
        guard let cgImage = CIContext().createCGImage(padded, from: padded.extent) else { return nil }
        let image = UIImage(cgImage: cgImage)
        guard let tint else { return image }
        return image.withTintColor(tint, renderingMode: .alwaysOriginal)
    }

    /// data:image/...;base64,... 直接解码为 UIImage（不再喂 QRCodeView 二次编码）。
    public static func image(fromDataURL dataURL: String) -> UIImage? {
        guard let comma = dataURL.firstIndex(of: ","),
              let prefix = dataURL[..<comma].split(separator: ";").first,
              prefix.hasPrefix("data:image/") else { return nil }
        let base64 = String(dataURL[dataURL.index(after: comma)...])
        guard let data = Data(base64Encoded: base64) else { return nil }
        return UIImage(data: data)
    }
}
