import Foundation

// MARK: - 模组清单校验（对齐上游 electron/modSystem/manifest.cjs + docs/folium/quickstart.md）
//
// 解析并校验 mod.json：folium 版本、id/name/version、权限、client/main 入口、sources、locales。
// 契约类型 ModManifest 为只读 Core 定义；locales 目录名等附加信息放在 ParsedManifest 侧车中。

/// Any ↔ JSONValue 桥接（Core 未暴露转换工具，模块内私有实现）
enum ModJSONBridge {
    static func jsonValue(_ any: Any) -> JSONValue {
        switch any {
        case let v as Bool: return .bool(v)
        case let v as NSNumber:
            if let b = v as? Bool { return .bool(b) }
            return .number(v.doubleValue)
        case let v as String: return .string(v)
        case let v as [Any]: return .array(v.map(jsonValue))
        case let v as [String: Any]: return .object(v.mapValues(jsonValue))
        case is NSNull: return .null
        default: return .null
        }
    }

    static func any(_ value: JSONValue) -> Any {
        switch value {
        case .null: return NSNull()
        case let .bool(v): return v
        case let .number(v): return v
        case let .string(v): return v
        case let .array(a): return a.map(any)
        case let .object(o): return o.mapValues(any)
        }
    }

    static func decodeObject(_ data: Data) throws -> [String: Any] {
        let any = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard let dict = any as? [String: Any] else { throw ModManifestError.notObject }
        return dict
    }
}

/// 清单校验错误
public enum ModManifestError: LocalizedError, Equatable {
    case notObject
    case missingField(String)
    case invalidId(String)
    case invalidEntry(String)
    case invalidSource(String)
    case invalidPermission(String)
    case invalidLocales

    public var errorDescription: String? {
        switch self {
        case .notObject: return "mod.json 必须是 JSON 对象"
        case .missingField(let f): return "清单缺少必填字段：\(f)"
        case .invalidId(let id): return "模组 id 非法：\(id)（允许字母数字、点、下划线、短横线）"
        case .invalidEntry(let e): return "入口文件非法：\(e)"
        case .invalidSource(let s): return "音源声明非法：\(s)"
        case .invalidPermission(let p): return "未知权限：\(p)"
        case .invalidLocales: return "locales 必须是字符串目录名"
        }
    }
}

/// 解析后的清单（契约 ModManifest + 侧车元数据）
struct ParsedManifest {
    let manifest: ModManifest
    /// mod.json `locales` 目录名（契约 ModManifest 未承载，侧车保存）
    let localesFolder: String?
    /// 原始 JSON（注册表/调试用）
    let raw: [String: Any]
    let warnings: [String]
}

enum ModManifestValidator {
    /// 上游 foliumShared.json `permissions` 键（electron/modSystem/foliumShared.json:37-74）
    static let knownPermissions: Set<String> = [
        "filesystem.data", "playback.read", "playback.control", "playback.queue",
        "equalizer.control", "visualizer.renderQuality", "visualizer.mode",
        "visualizer.tuning", "visualizer.beatEffects", "visualizer.background",
        "visualizer.animationIntensity", "theme.write", "render.export",
        "net.fetch", "net.embed", "stageLayers",
        "platform.netease.read", "platform.netease.write",
    ]

    /// id 规则：上游 manifest.cjs 校验 `^[a-zA-Z0-9][a-zA-Z0-9._-]*$`（字符集手写判定，避免静态正则 try!）
    private static func isValidId(_ id: String) -> Bool {
        guard let first = id.first, first.isLetter || first.isNumber else { return false }
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" }
    }

    static func validate(data: Data) throws -> ParsedManifest {
        let raw = try ModJSONBridge.decodeObject(data)
        return try validate(raw: raw)
    }

    static func validate(raw: [String: Any]) throws -> ParsedManifest {
        var warnings: [String] = []

        guard let id = raw["id"] as? String, !id.isEmpty else {
            throw ModManifestError.missingField("id")
        }
        guard isValidId(id) else {
            throw ModManifestError.invalidId(id)
        }

        guard let name = raw["name"] as? String, !name.isEmpty else {
            throw ModManifestError.missingField("name")
        }
        guard let version = raw["version"] as? String, !version.isEmpty else {
            throw ModManifestError.missingField("version")
        }

        // folium：nil 视为 1；仅接受 1 / 2（manifestVersions: [1, 2]）
        var folium: Int?
        if let f = raw["folium"] {
            if let n = f as? NSNumber {
                let v = n.intValue
                guard v == 1 || v == 2 else { throw ModManifestError.invalidId("folium=\(v)") }
                folium = v
            } else {
                throw ModManifestError.invalidId("folium 必须是整数")
            }
        }

        // 入口：相对路径，禁止路径穿越 / 绝对路径 / 盘符
        let client = try validateEntry(raw["client"], field: "client")
        let main = try validateEntry(raw["main"], field: "main")

        var permissions: [String] = []
        if let perms = raw["permissions"] as? [Any] {
            for p in perms {
                guard let s = p as? String else { throw ModManifestError.invalidPermission("\(p)") }
                guard knownPermissions.contains(s) else {
                    throw ModManifestError.invalidPermission(s)
                }
                permissions.append(s)
            }
        }

        var sources: [ModManifest.ModSourceDecl] = []
        if let src = raw["sources"] {
            guard let arr = src as? [Any] else { throw ModManifestError.invalidSource("sources 必须是数组") }
            for entry in arr {
                guard let dict = entry as? [String: Any],
                      let sid = dict["id"] as? String, !sid.isEmpty else {
                    throw ModManifestError.invalidSource("source.id 缺失")
                }
                let requires = (dict["requires"] as? [Any])?.compactMap { $0 as? String }
                sources.append(ModManifest.ModSourceDecl(id: sid, requires: requires))
            }
        }

        // locales：可选字符串目录名（Folium 2 模组多语言表）
        var localesFolder: String?
        if let locales = raw["locales"] {
            guard let folder = locales as? String else { throw ModManifestError.invalidLocales }
            let trimmed = folder.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.contains("..") else { throw ModManifestError.invalidLocales }
            localesFolder = trimmed
        }

        let manifest = ModManifest(
            folium: folium,
            id: id,
            name: name,
            version: version,
            author: raw["author"] as? String,
            description: raw["description"] as? String,
            client: client,
            main: main,
            permissions: permissions,
            sources: sources.isEmpty ? nil : sources)

        if client == nil && main == nil {
            warnings.append("清单既无 client 也无 main 入口，模组不会运行")
        }
        if folium == nil {
            warnings.append("folium 字段缺省，按 Folium 1 契约处理")
        }

        return ParsedManifest(
            manifest: manifest,
            localesFolder: localesFolder,
            raw: raw,
            warnings: warnings)
    }

    private static func validateEntry(_ value: Any?, field: String) throws -> String? {
        guard let v = value else { return nil }
        guard let s = v as? String else { throw ModManifestError.invalidEntry(field) }
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.contains(".."),
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("\\"),
              !(trimmed.first?.isLetter == true && trimmed.contains(":")) else {
            throw ModManifestError.invalidEntry(trimmed)
        }
        return trimmed
    }
}
