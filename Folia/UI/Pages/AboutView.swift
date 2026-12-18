import SwiftUI

// MARK: - 关于：版本 / 上游致谢 / AGPL

public struct AboutView: View {
    private let version: String = {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }()

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Folia iOS")
                        .font(.title.bold())
                    Text("\(FoliaStrings.version)：\(version)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(FoliaStrings.upstreamCredit)
                        .font(.headline)
                    Text(FoliaStrings.upstreamName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(FoliaStrings.license)
                        .font(.headline)
                    Text(FoliaStrings.licenseText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Text(FoliaStrings.aboutBody)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
        }
        .navigationTitle(FoliaStrings.about)
    }
}
