import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - 文件选择器（UIDocumentPickerViewController 包装；iOS 16+）
// 用于本地音乐导入、视频背景导入、模组 zip 安装。

public struct DocumentPicker: UIViewControllerRepresentable {
    public enum Kind: Sendable {
        case audio
        case video
        case archive

        var contentTypes: [UTType] {
            switch self {
            case .audio: return [.audio, .mp3, .wav, .mpeg4Audio]
            case .video: return [.movie, .video]
            case .archive: return [.zip]
            }
        }
    }

    public let kind: Kind
    public let allowsMultiple: Bool
    public let onPicked: ([URL]) -> Void

    public init(kind: Kind, allowsMultiple: Bool = true, onPicked: @escaping ([URL]) -> Void) {
        self.kind = kind
        self.allowsMultiple = allowsMultiple
        self.onPicked = onPicked
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: kind.contentTypes, asCopy: true)
        picker.allowsMultipleSelection = allowsMultiple
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {
        controller.allowsMultipleSelection = allowsMultiple
    }

    public func makeCoordinator() -> Coordinator { Coordinator(onPicked: onPicked) }

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPicked: ([URL]) -> Void
        init(onPicked: @escaping ([URL]) -> Void) { self.onPicked = onPicked }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPicked(urls)
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPicked([])
        }
    }
}
