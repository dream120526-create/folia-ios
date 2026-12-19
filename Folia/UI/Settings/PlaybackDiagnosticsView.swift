import SwiftUI

/// 播放诊断日志（设置 → 关于）：展示 FoliaLog 最近 300 行，Release 包里也能看，
/// 用于真机排查「点播放后自动暂停」这类只在真机上出现的问题。
struct PlaybackDiagnosticsView: View {
    @State private var lines: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
        }
        .navigationTitle("播放诊断日志")
        .onAppear { reload() }
        .toolbar {
            Button("刷新") { reload() }
        }
    }

    private func reload() {
        lines = Array(FoliaLog.recent().suffix(300).reversed())
    }
}
