import Foundation
import JavaScriptCore

// MARK: - 模组注册收集器
// 上游每个注册表（visualizers/backgrounds/stageLayers/commands/sources）的条目在宿主侧集中登记，
// 模组停用/卸载时按 modId 全部摘除（对齐上游 clientLoader teardown：registry.unregisterAll(modId)）。

struct ModRegistration {
    let modId: String
    let localId: String
    let def: [String: Any]
    /// 视觉器/背景/图层的挂载函数（JSValue）；命令/音源可为空
    let mount: JSValue?
    /// 归属的上下文实例标识：旧上下文延迟 teardown 时只摘除自己注册的条目，避免误删同 id 新实例的注册。
    let owner: ObjectIdentifier?

    init(modId: String, localId: String, def: [String: Any], mount: JSValue?, owner: ObjectIdentifier? = nil) {
        self.modId = modId
        self.localId = localId
        self.def = def
        self.mount = mount
        self.owner = owner
    }
}

final class ModHostRegistry: @unchecked Sendable {
    private var visualizers: [ModRegistration] = []
    private var backgrounds: [ModRegistration] = []
    private var layers: [ModRegistration] = []
    private var commands: [ModRegistration] = []
    private var sources: [ModRegistration] = []
    private let lock = NSLock()

    func register(kind: ModKind, reg: ModRegistration) {
        lock.lock(); defer { lock.unlock() }
        switch kind {
        case .visualizer: visualizers.append(reg)
        case .background: backgrounds.append(reg)
        case .layer: layers.append(reg)
        case .command: commands.append(reg)
        case .source: sources.append(reg)
        case .other: break
        }
    }

    /// 摘除某模组全部注册；传 owner 时只摘除该上下文实例注册的条目（防旧实例延迟 teardown 误删新实例注册）。
    func unregisterAll(modId: String, owner: ObjectIdentifier? = nil) {
        lock.lock(); defer { lock.unlock() }
        let match: (ModRegistration) -> Bool = { reg in
            reg.modId == modId && (owner == nil || reg.owner == owner)
        }
        visualizers.removeAll(where: match)
        backgrounds.removeAll(where: match)
        layers.removeAll(where: match)
        commands.removeAll(where: match)
        sources.removeAll(where: match)
    }

    func snapshot(_ kind: ModKind) -> [ModRegistration] {
        lock.lock(); defer { lock.unlock() }
        switch kind {
        case .visualizer: return visualizers
        case .background: return backgrounds
        case .layer: return layers
        case .command: return commands
        case .source: return sources
        case .other: return []
        }
    }

    func commandModels() -> [ModCommand] {
        snapshot(.command).map { reg in
            let label = (reg.def["label"] as? String) ?? reg.localId
            let keywords = (reg.def["keywords"] as? [String]) ?? []
            return ModCommand(id: "\(reg.modId):\(reg.localId)", title: label, keywords: keywords)
        }
    }

    /// 按 modId + localId 取回命令注册项（执行入口用；元数据列表见 `commandModels()`）。
    func commandRegistration(modId: String, localId: String) -> ModRegistration? {
        lock.lock(); defer { lock.unlock() }
        return commands.first { $0.modId == modId && $0.localId == localId }
    }
}
