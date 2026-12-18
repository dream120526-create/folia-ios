import Foundation
import Combine
import UIKit

// MARK: - 主题服务（ThemeProviding 实现）
//
// 加载链：缓存 → AI 代理接口（AppSettings.aiThemeEndpoint，默认对齐上游公开代理）→ 封面取色兜底。
// 缓存持久化；手动覆盖 setOverride；日光/暗色按 AppSettings.daylightTheme 选择双端主题。

@MainActor
final class ThemeService: ThemeProviding {
    private static let defaultAIEndpoint = "https://folia-site.cielaniska.top/api/generate-theme"

    private let themeSubject = PassthroughSubject<Theme, Never>()
    let themePublisher: AnyPublisher<Theme, Never>
    private(set) var theme: Theme = Theme.fallback

    private let cache = ThemeCache()
    private var overrideTheme: Theme?
    private var currentDual: DualTheme?

    init() {
        themePublisher = themeSubject.eraseToAnyPublisher()
    }

    func loadTheme(for song: Song) async {
        let fingerprint = Self.fingerprint(of: song)

        // 1. 本地缓存
        if let cached = cache.entry(for: fingerprint) {
            currentDual = DualTheme(light: cached.light, dark: cached.dark)
            publish()
            return
        }

        // 2. AI 代理接口
        if let endpoint = resolvedEndpoint(),
           let dual = await fetchAITheme(endpoint: endpoint, song: song) {
            currentDual = dual
            cache.store(dual, fingerprint: fingerprint, source: "ai")
            publish()
            return
        }

        // 3. 封面取色兜底
        let dual = await coverFallbackTheme(for: song)
        currentDual = dual
        cache.store(dual, fingerprint: fingerprint, source: "cover")
        publish()
    }

    func setOverride(_ theme: Theme?) {
        overrideTheme = theme
        publish()
    }

    // MARK: - AI 代理

    private func resolvedEndpoint() -> String? {
        let configured = SettingsStore.shared.value(AppSettings.aiThemeEndpoint)
        return configured.isEmpty ? Self.defaultAIEndpoint : configured
    }

    private func fetchAITheme(endpoint: String, song: Song) async -> DualTheme? {
        // 对齐上游 useThemeController.ts:732-735：歌词行 fullText 以换行拼接；纯音乐用标题代替。
        let allLyrics = AppEnvironment.shared.lyrics?.lyric.lines
            .map(\.fullText)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isPureMusic = song.pureMusic ?? false
        let songTitle = song.title.trimmingCharacters(in: .whitespaces)
        let promptText = (isPureMusic ? songTitle : allLyrics) ?? allLyrics
        guard !promptText.isEmpty else { return nil }
        // 服务端 generate-theme.ts:85 截断 2000 字符；客户端对齐同一上限。
        let snippet = String(promptText.prefix(2000))
        let body: [String: Any] = [
            "lyricsText": snippet,
            "isPureMusic": isPureMusic,
            "songTitle": songTitle
        ]
        do {
            let session = HTTPPool.session("folia-theme")
            let response = try await session.postJSON(endpoint, json: body)
            guard let dict = try JSONSerialization.jsonObject(with: response.data) as? [String: Any] else {
                return nil
            }
            guard let lightDict = dict["light"] as? [String: Any],
                  let darkDict = dict["dark"] as? [String: Any] else { return nil }
            let light = parseTheme(lightDict, fallbackName: song.title)
            let dark = parseTheme(darkDict, fallbackName: song.title)
            return DualTheme(light: light, dark: dark)
        } catch {
            FoliaLog.info("theme", "AI 主题失败：\(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - 封面兜底

    private func coverFallbackTheme(for song: Song) async -> DualTheme {
        guard let coverURL = song.coverUrl,
              let image = await loadImage(from: coverURL) else {
            return ColorPalette.theme(from: [], name: song.title)
        }
        let colors = ColorPalette.extract(from: image)
        return ColorPalette.theme(from: colors, name: song.title)
    }

    private func loadImage(from urlString: String) async -> UIImage? {
        if urlString.hasPrefix("http://") || urlString.hasPrefix("https://") {
            do {
                let session = HTTPPool.session("folia-cover")
                let response = try await session.get(urlString)
                return UIImage(data: response.data)
            } catch { return nil }
        }
        let url = URL(fileURLWithPath: urlString)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    // MARK: - 解析

    private func parseTheme(_ dict: [String: Any], fallbackName: String) -> Theme {
        let name = (dict["name"] as? String) ?? fallbackName
        let backgroundColor = (dict["backgroundColor"] as? String) ?? "#0B0B10"
        let primaryColor = (dict["primaryColor"] as? String) ?? "#FFFFFF"
        let accentColor = (dict["accentColor"] as? String) ?? "#8B7CF6"
        let secondaryColor = (dict["secondaryColor"] as? String) ?? "#A0A0B8"
        var theme = Theme(
            name: name,
            backgroundColor: backgroundColor,
            primaryColor: primaryColor,
            accentColor: accentColor,
            secondaryColor: secondaryColor)
        theme.description = dict["description"] as? String
        theme.provider = dict["provider"] as? String ?? "AI"
        if let words = dict["wordColors"] as? [[String: Any]] {
            theme.wordColors = words.compactMap { entry in
                guard let word = entry["word"] as? String, let color = entry["color"] as? String else { return nil }
                return Theme.WordColor(word: word, color: color)
            }
        }
        if let icons = dict["lyricsIcons"] as? [String] {
            theme.lyricsIcons = icons
        }
        return theme
    }

    // MARK: - 发布

    private func publish() {
        let daylight = SettingsStore.shared.value(AppSettings.daylightTheme)
        let selected: Theme?
        if let dual = currentDual {
            selected = daylight ? dual.light : dual.dark
        } else {
            selected = nil
        }
        theme = overrideTheme ?? selected ?? Theme.fallback
        themeSubject.send(theme)
    }

    private static func fingerprint(of song: Song) -> String {
        if !song.uid.isEmpty { return song.uid }
        let base = "\(song.title)|\(song.artistNames)"
        var hasher = Hasher()
        hasher.combine(base)
        return String(hasher.finalize())
    }
}
