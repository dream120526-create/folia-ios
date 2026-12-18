import SwiftUI

// 骨架启动入口：UI 模块交付时由 UI/App 的正式实现替换本文件内容。
@main
struct FoliaApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Folia")
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(css: "#0B0B10"))
                .preferredColorScheme(.dark)
        }
    }
}