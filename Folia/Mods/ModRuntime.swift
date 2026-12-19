import Foundation
import Combine

// MARK: - 模组运行时宿主（ModRuntimeProviding 实现）
//
// 扫描/安装/启停/卸载模组；每个启用模组持有一个 ModRuntimeContext（JSC 单队列）。
// 注册表集中在 ModHostRegistry；停用/卸载按 modId 摘除全部注册。

@MainActor
final class ModRuntime: ModRuntimeProviding {
    private let registry = ModHostRegistry()
    private var contexts: [String: ModRuntimeContext] = [:]
    private var installed: [InstalledMod] = []
    private var communityIds: Set<String> = []
    private let stateURL: URL
    private let directoryLock = NSLock()

    private let modsSubject = PassthroughSubject<[InstalledMod], Never>()
    let modsPublisher: AnyPublisher<[InstalledMod], Never>
    private var cancellables = Set<AnyCancellable>()
    var mods: [InstalledMod] { installed }

    init() {
        let dir = AppPaths.mods
        self.stateURL = dir.appendingPathComponent("state.json")
        modsPublisher = modsSubject.eraseToAnyPublisher()
        loadState()
        scanInstalled()
        subscribeHostEvents()
    }

    // MARK: - 宿主事件广播（对齐上游事件总线已桥接的通知类事件）

    private var playbackBound = false
    private var lyricsBound = false
    private var themeBound = false

    private func subscribeHostEvents() {
        bindPlaybackIfNeeded()
        bindLyricsIfNeeded()
        bindThemeIfNeeded()
    }

    private func bindPlaybackIfNeeded() {
        guard !playbackBound, let playback = AppEnvironment.shared.playback else { return }
        playbackBound = true
        playback.snapshotPublisher
            .map { $0.song?.uid ?? "" }
            .removeDuplicates()
            .sink { [weak self] _ in self?.broadcast(type: "playback.songChanged") }
            .store(in: &cancellables)
        playback.snapshotPublisher
            .map { $0.isPlaying }
            .removeDuplicates()
            .sink { [weak self] _ in self?.broadcast(type: "playback.stateChanged") }
            .store(in: &cancellables)
    }

    private func bindLyricsIfNeeded() {
        guard !lyricsBound, let lyrics = AppEnvironment.shared.lyrics else { return }
        lyricsBound = true
        lyrics.lyricPublisher
            .sink { [weak self] _ in self?.broadcast(type: "lyrics.loaded") }
            .store(in: &cancellables)
    }

    private func bindThemeIfNeeded() {
        guard !themeBound, let themes = AppEnvironment.shared.themes else { return }
        themeBound = true
        themes.themePublisher
            .sink { [weak self] _ in self?.broadcast(type: "theme.changed") }
            .store(in: &cancellables)
    }

    private func broadcast(type: String, payload: [String: Any] = [:]) {
        bindPlaybackIfNeeded()
        bindLyricsIfNeeded()
        bindThemeIfNeeded()
        contexts.values.forEach { $0.dispatchEvent(type: type, payload: payload) }
    }

    // MARK: - 安装

    func install(zipURL: URL) async throws -> InstalledMod {
        let data = try Data(contentsOf: zipURL)
        let entries = try ZipArchive.parse(data: data)

        // 定位 mod.json（允许归档带一层顶层目录）
        guard let manifestEntry = entries.first(where: { $0.name.hasSuffix("mod.json") }) else {
            throw ModRuntimeError.entryMissing
        }
        let manifestData = manifestEntry.data
        let parsed = try ModManifestValidator.validate(data: manifestData)
        let manifest = parsed.manifest

        // 社区模组门禁：设置关闭时拒绝安装社区来源模组
        let isCommunity = parsed.raw["origin"] as? String != nil || communityIds.contains(manifest.id)
        if isCommunity && !SettingsStore.shared.value(AppSettings.communityModsEnabled) {
            throw ModRuntimeError.permissionDenied("community-mods-disabled")
        }

        // 同 id 重复安装：先停用旧实例、摘除其注册表条目与已装记录，避免旧命令/视觉器残留重复登记。
        if let existing = contexts.removeValue(forKey: manifest.id) {
            existing.deactivate()
        }
        registry.unregisterAll(modId: manifest.id)
        installed.removeAll { $0.id == manifest.id }

        let targetDir = AppPaths.mods.appendingPathComponent(manifest.id, isDirectory: true)
        if FileManager.default.fileExists(atPath: targetDir.path) {
            try FileManager.default.removeItem(at: targetDir)
        }
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        // 归档内可能有公共顶层目录，写入时去掉
        let topLevel = manifestEntry.name.split(separator: "/").first.map(String.init)
        for entry in entries {
            var path = entry.name
            if let topLevel, path.hasPrefix(topLevel + "/") {
                path = String(path.dropFirst(topLevel.count + 1))
            }
            guard !path.isEmpty else { continue }
            let dest = targetDir.appendingPathComponent(path)
            let parent = dest.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try entry.data.write(to: dest, options: Data.WritingOptions.atomic)
        }

        let unsupported = Self.unsupportedReason(for: manifest)
        let mod = InstalledMod(
            manifest: manifest,
            directoryPath: targetDir.path,
            enabled: true,
            kinds: Self.kinds(for: manifest),
            unsupportedReason: unsupported)
        installed.append(mod)
        if isCommunity { communityIds.insert(manifest.id) }
        persistState()
        modsSubject.send(installed)

        await activate(mod)
        return mod
    }

    // MARK: - 启停

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let index = installed.firstIndex(where: { $0.id == id }) else { return }
        installed[index].enabled = enabled
        if enabled {
            Task { await activate(installed[index]) }
        } else {
            contexts[id]?.deactivate()
            contexts.removeValue(forKey: id)
        }
        persistState()
        modsSubject.send(installed)
    }

    func uninstall(_ id: String) throws {
        contexts[id]?.deactivate()
        contexts.removeValue(forKey: id)
        registry.unregisterAll(modId: id)
        installed.removeAll { $0.id == id }
        communityIds.remove(id)
        let dir = AppPaths.mods.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
        persistState()
        modsSubject.send(installed)
    }

    // MARK: - 注册查询

    func modVisualizerRenderer(id: String) -> VisualizerRendering? {
        // id 形态：mod:<modId>:<localId>
        let stripped = id.hasPrefix("mod:") ? String(id.dropFirst(4)) : id
        let parts = stripped.split(separator: ":").map(String.init)
        guard parts.count >= 2 else { return nil }
        let modId = parts[0]
        let localId = parts[1]
        guard let context = contexts[modId] else { return nil }
        let registration = registry.snapshot(.visualizer).first {
            $0.modId == modId && $0.localId == localId
        }
        guard let registration else { return nil }
        return ModVisualizerRenderer(context: context, registration: registration)
    }

    func modCommands() -> [ModCommand] {
        registry.commandModels()
    }

    /// 执行命令面板选中的模组命令。命令 id 形态 `modId:localId`，与 `ModCommand.id` 一致。
    /// 仅解析已启用且已激活的模组；未注册/未激活的命令静默忽略，不假执行。
    func executeCommand(commandID: String) {
        let parts = commandID.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let context = contexts[parts[0]] else { return }
        guard let registration = registry.commandRegistration(modId: parts[0], localId: parts[1]) else { return }
        context.invokeCommand(registration: registration)
    }

    // MARK: - 内部

    private func activate(_ mod: InstalledMod) async {
        guard mod.enabled, mod.manifest.client != nil else { return }
        let directory = URL(fileURLWithPath: mod.directoryPath)
        let files = readFiles(in: directory)
        let sourceExempt = (mod.manifest.folium == 2) && (mod.manifest.sources != nil)
        let experimental = Self.experimentalOptIns(files: files)
        let context = ModRuntimeContext(
            manifest: mod.manifest,
            modDirectory: directory,
            sourceExempt: sourceExempt,
            registry: registry,
            experimental: experimental)
        contexts[mod.id] = context
        let localesFolder = parsedLocalesFolder(for: mod.manifest, files: files)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            context.activate(localesFolder: localesFolder, files: files) { _ in
                continuation.resume()
            }
        }
        context.registerHostRenderers()
    }

    /// 读取 mod.json `experimental` 声明（实验接口 opt-in 列表）。
    private static func experimentalOptIns(files: [String: Data]) -> Set<String> {
        guard let data = files["mod.json"],
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = raw["experimental"] as? [Any] else { return [] }
        return Set(list.compactMap { $0 as? String })
    }

    private func readFiles(in directory: URL) -> [String: Data] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]) else { return [:] }
        var out: [String: Data] = [:]
        for case let fileURL as URL in enumerator {
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            let rel = fileURL.path.replacingOccurrences(of: directory.path + "/", with: "")
            out[rel] = data
        }
        return out
    }

    private func parsedLocalesFolder(for manifest: ModManifest, files: [String: Data]) -> String? {
        // 清单未承载 locales 字段；从 mod.json 原始副本读取
        guard let manifestData = files["mod.json"],
              let raw = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              let folder = raw["locales"] as? String else { return nil }
        return folder
    }

    private static func unsupportedReason(for manifest: ModManifest) -> String? {
        switch (manifest.main, manifest.client) {
        case (nil, nil):
            return "no-entry: 清单缺少 client/main 入口"
        case (_?, nil):
            return "node-entry-not-supported: 依赖 Node 主入口，iOS 暂不支持"
        case (_?, _?):
            return "node-main-unavailable: Node 主入口不可用，仅运行客户端部分"
        case (nil, _):
            return nil
        }
    }

    private static func kinds(for manifest: ModManifest) -> [ModKind] {
        var kinds: [ModKind] = []
        if manifest.sources != nil { kinds.append(.source) }
        if kinds.isEmpty { kinds.append(.other) }
        return kinds
    }

    // MARK: - 状态持久化

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL),
              let dict = try? JSONDecoder().decode([String: Bool].self, from: data) else { return }
        stateCache = dict
    }

    private var stateCache: [String: Bool] = [:]

    private func persistState() {
        let dict = installed.reduce(into: [String: Bool]()) { $0[$1.id] = $1.enabled }
        stateCache = dict
        if let data = try? JSONEncoder().encode(dict) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    private func scanInstalled() {
        let dir = AppPaths.mods
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants]) else { return }
        for case let subURL as URL in enumerator {
            let manifestURL = subURL.appendingPathComponent("mod.json")
            guard FileManager.default.fileExists(atPath: manifestURL.path),
                  let data = try? Data(contentsOf: manifestURL),
                  let parsed = try? ModManifestValidator.validate(data: data) else { continue }
            let manifest = parsed.manifest
            let enabled = stateCache[manifest.id] ?? true
            let mod = InstalledMod(
                manifest: manifest,
                directoryPath: subURL.path,
                enabled: enabled,
                kinds: Self.kinds(for: manifest),
                unsupportedReason: Self.unsupportedReason(for: manifest))
            installed.append(mod)
        }
    }
}
