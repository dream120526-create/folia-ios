import SwiftUI
import UIKit

// MARK: - Color → UIColor 桥接（iOS 16+ UIColor(self)）

extension Color {
    /// 解析后的 UIColor；供 CALayer / UILabel 等 UIKit 侧使用。
    var uiColor: UIColor { UIColor(self) }
}

extension Binding {
    /// 写回时触发回调（调参面板提交用）。
    func onChange(_ action: @escaping () -> Void) -> Binding<Value> {
        Binding(get: { self.wrappedValue }, set: { self.wrappedValue = $0; action() })
    }
}
