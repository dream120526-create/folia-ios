import SwiftUI

// MARK: - 睡眠定时（预设分钟数；实际倒计时由播放内核执行）

public struct SleepTimerControl: View {
    @Binding var minutes: Int
    let onSelected: (Int) -> Void

    private let presets: [(Int, String)] = [
        (0, FoliaStrings.cancel),
        (15, "15 分钟"),
        (30, "30 分钟"),
        (45, "45 分钟"),
        (60, "1 小时"),
        (90, "1.5 小时"),
    ]

    public init(minutes: Binding<Int>, onSelected: @escaping (Int) -> Void) {
        self._minutes = minutes
        self.onSelected = onSelected
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(FoliaStrings.sleepTimer)
                .font(.headline)
            ForEach(presets, id: \.0) { preset in
                Button {
                    minutes = preset.0
                    onSelected(preset.0)
                } label: {
                    HStack {
                        Text(preset.1)
                        Spacer()
                        if minutes == preset.0 {
                            Image(systemName: "checkmark").foregroundStyle(Color(css: "#8B7CF6"))
                        }
                    }
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .foliaGlass(tier: .thin, cornerRadius: 18)
    }
}
