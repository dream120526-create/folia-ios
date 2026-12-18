import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - 二维码生成（CIFilter，无第三方库）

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
        guard let ciImage = filter.outputImage else { return nil }
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let image = UIImage(ciImage: scaled)
        guard let tint else { return image }
        return image.withTintColor(tint, renderingMode: .alwaysOriginal)
    }
}
