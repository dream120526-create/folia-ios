import Foundation
import JavaScriptCore

// MARK: - 单模组运行时上下文（JavaScriptCore 单队列）
//
// 每个启用模组独占一个 JSContext 与一条串行队列：所有 JS 执行、定时器回调、网络回调、
// 渲染回调都回到该队列，保证 JSContext 不被并发触碰（JSC 非线程安全）。
// 卸载时： disposers → 定时器 → rpc 监听 → 注册表摘除 → 释放 context。

/// 模组运行期错误
enum ModRuntimeError: LocalizedError {
    case entryMissing
    case entryNotFunction
    case activateFailed(String)
    case evaluateFailed(String)
    case netInvalidURL
    case netUnsupportedProtocol
    case netUnsupportedMethod(String)
    case netBodyTooLarge
    case netTimeout
    case permissionDenied(String)

    var errorDescription: String? {
        switch self {
        case .entryMissing: return "模组缺少可执行入口"
        case .entryNotFunction: return "入口必须导出默认函数 activate(folium)"
        case .activateFailed(let m): return "模组 activate 失败：\(m)"
        case .evaluateFailed(let m): return "JS 执行失败：\(m)"
        case .netInvalidURL: return "net.fetch：URL 非法"
        case .netUnsupportedProtocol: return "net.fetch：仅支持 http/https"
        case .netUnsupportedMethod(let m): return "net.fetch：不支持的方法 \(m)"
        case .netBodyTooLarge: return "net.fetch：响应体超限"
        case .netTimeout: return "net.fetch：超时"
        case .permissionDenied(let p): return "权限不足：\(p)"
        }
    }
}

final class ModRuntimeContext: @unchecked Sendable {
    let modId: String
    let manifest: ModManifest
    let sourceExempt: Bool
    let queue: DispatchQueue
    let registry: ModHostRegistry

    private var context: JSContext?
    private let storage: ModStorageStore
    private var locales: [String: String] = [:]
    private let tree = MirrorTree()
    private var disposers: [JSValue] = []
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var timerNextId = 1
    private var rpcListeners: [String: [Int: JSValue]] = [:]
    private var rpcNextId = 1
    private var frameListeners: [JSValue] = []
    private var eventHandlers: [String: [Int: JSValue]] = [:]
    private var eventNextId = 1
    private var renderers: [ModVisualizerRenderer] = []
    private let experimental: Set<String>
    private var mountedMount: JSValue?
    private var disposed = false
    private let modDirectory: URL

    init(manifest: ModManifest, modDirectory: URL, sourceExempt: Bool, registry: ModHostRegistry, experimental: Set<String> = []) {
        self.modId = manifest.id
        self.manifest = manifest
        self.sourceExempt = sourceExempt
        self.modDirectory = modDirectory
        self.registry = registry
        self.experimental = experimental
        self.queue = DispatchQueue(label: "folia.mod.\(manifest.id)")
        self.storage = ModStorageStore(modId: manifest.id, sourceExempt: sourceExempt)
    }

    // MARK: - 生命周期

    /// 激活：加载语言表 → 注入宿主 API → 执行入口 → 调用 activate(folium)
    func activate(localesFolder: String?, files: [String: Data], activate: @escaping (Error?) -> Void) {
        queue.async { [weak self] in
            guard let self else {
                activate(ModRuntimeError.evaluateFailed("context released"))
                return
            }
            do {
                try self.setupContext(localesFolder: localesFolder, files: files)
                try self.runEntry()
                // 成功也必须回调：之前只在 catch 里调用，withCheckedContinuation 永不恢复，
                // registerHostRenderers / 模组视觉器与命令注册全部卡死。
                activate(nil)
            } catch {
                activate(error)
            }
        }
    }

    /// 停用：跑 dispose、释放全部持有的 JS 资源并销毁上下文
    func deactivate() {
        queue.async { [weak self] in
            self?.teardown()
        }
    }

    /// 挂载注册项：调用模组的 mount 函数，传入舞台上下文 shim
    func attachMount(_ registration: ModRegistration) {
        queue.async { [weak self] in
            guard let self, let context = self.context, let mount = registration.mount else { return }
            let stageContext = context.evaluateScript("""
            ({
              root: document.body,
              onFrame: (cb) => __foliumFrameOn(cb),
              onResize: () => {},
              every: (ms, cb) => __foliumTimerAdd(ms, false, cb),
              getTheme: () => null,
              getSettings: () => ({}),
              getCoverUrl: () => null,
              audio: { power: 0, bands: { bass: 0, lowMid: 0, mid: 0, vocal: 0, treble: 0, spectrum: [] } }
            })
            """)
            let fallback = JSValue(undefinedIn: context)
            try? self.callJS(mount, arguments: [stageContext ?? fallback])
        }
    }

    /// 执行注册命令：在模组串行队列内调用命令的 `run` 回调（上游 `FoliumCommandDef.run(ctx)`）。
    /// 命令参数表单尚未接线，`values` 先传空对象（等价上游快捷键触发的空 values 口径）。
    func invokeCommand(registration: ModRegistration, values: [String: Any] = [:]) {
        queue.async { [weak self] in
            guard let self, let context = self.context,
                  let callable = registration.mount, Self.isCallable(callable) else { return }
            let valuesJson = values.mapValues { ModJSONBridge.jsonValue($0) }
            let ctx = Self.jsValue(.object(valuesJson), in: context)
            let fallback = JSValue(undefinedIn: context)
            do {
                try self.callJS(callable, arguments: [ctx ?? fallback])
            } catch {
                FoliaLog.info("mod.\(self.modId)", "命令执行失败：\(error.localizedDescription)")
            }
        }
    }

    /// 每帧推进：回调模组帧监听
    func advanceFrame(timestamp: Double, _ input: VisualizerInput) {
        queue.async { [weak self] in
            guard let self else { return }
            for cb in self.frameListeners {
                try? self.callJS(cb, arguments: [timestamp])
            }
        }
    }

    func renderTree() -> MirrorTree { tree }

    // MARK: - 模组样式注册（VisualizerRegistry）

    /// 激活后把注册表内的视觉器条目包装成渲染器并注册到宿主样式注册表。
    func registerHostRenderers() {
        let regs = registry.snapshot(.visualizer)
        Task { @MainActor in
            let newRenderers = regs.map { ModVisualizerRenderer(context: self, registration: $0) }
            renderers = newRenderers
            for renderer in newRenderers {
                VisualizerRegistry.shared.registerMod(renderer, styleID: renderer.styleID)
            }
        }
    }

    // MARK: - 事件总线（对齐上游 FoliumEvents / eventTypes.ts）

    /// 宿主向模组派发事件；在模组串行队列内回调处理器。
    func dispatchEvent(type: String, payload: [String: Any] = [:]) {
        queue.async { [weak self] in
            guard let self, let context = self.context, let handlers = self.eventHandlers[type] else { return }
            let jsonPayload: [String: JSONValue] = payload.mapValues { ModJSONBridge.jsonValue($0) }
            let payloadValue = Self.jsValue(.object(jsonPayload), in: context)
            for handler in handlers.values {
                try? self.callJS(handler, arguments: [payloadValue ?? JSValue(undefinedIn: context)])
            }
        }
    }

    /// 当前已注册的事件类型（调试/诊断用）。
    var subscribedEventTypes: [String] { Array(eventHandlers.keys) }

    private func teardown() {
        guard !disposed else { return }
        disposed = true
        // 1. 模组注册的 dispose 函数（后进先出，对齐上游 unload）
        for disposer in disposers.reversed() {
            try? callJS(disposer, arguments: [])
        }
        disposers.removeAll()
        // 2. 定时器
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        // 3. rpc 监听、帧监听、事件监听
        rpcListeners.removeAll()
        frameListeners.removeAll()
        eventHandlers.removeAll()
        // 4. 宿主样式注册表摘除
        let unregister = renderers.map { $0.styleID }
        renderers.removeAll()
        let ownerID = ObjectIdentifier(self)
        Task { @MainActor [weak self] in
            guard let self else { return }
            for id in unregister {
                // 仅当当前注册表条目仍属于本上下文才摘除：快速禁用→启用 / 同 id 重装时，旧 teardown 不能误删新实例已注册的渲染器。
                if let current = VisualizerRegistry.shared.modRenderers[id] as? ModVisualizerRenderer,
                   current.isOwned(by: self) {
                    VisualizerRegistry.shared.unregisterMod(styleID: id)
                }
            }
        }
        // 5. 模组注册表摘除（仅本上下文实例注册的条目）
        registry.unregisterAll(modId: modId, owner: ownerID)
        mountedMount = nil
        context = nil
    }

    // MARK: - 上下文装配

    private func setupContext(localesFolder: String?, files: [String: Data]) throws {
        filesCache = files
        guard let js = JSContext() else {
            throw ModRuntimeError.evaluateFailed("无法创建 JSContext")
        }
        self.context = js
        js.exceptionHandler = { [weak self] _, exc in
            guard let self else { return }
            let msg = exc?.toString() ?? "unknown"
            FoliaLog.info("mod.\(self.modId)", "JS 异常：\(msg)")
        }

        loadLocales(folder: localesFolder, files: files)
        installBootstrap()
        installNativeBridge()
        installFoliaAPI()
    }

    /// 注入引导脚本：Promise 兜底、console、定时器桥、DOM 镜像桥、模块系统
    private func installBootstrap() {
        guard let context else { return }
        context.evaluateScript(Self.bootstrapJS)
    }

    private func installNativeBridge() {
        guard let context = context, let global = context.globalObject else { return }

        let logBlock: @convention(block) (JSValue, JSValue) -> Void = { level, message in
            let lvl = level.toString() ?? "info"
            let msg = message.toString() ?? ""
            FoliaLog.info("mod.\(self.modId)", "[\(lvl)] \(msg)")
        }
        global.setObject(logBlock, forKeyedSubscript: "__foliumLog")

        // MARK: 存储桥
        let storageGet: @convention(block) (JSValue) -> JSValue? = { key in
            guard let k = key.toString() else { return nil }
            return Self.jsValue(self.storage.get(k) ?? .null, in: context)
        }
        let storageSet: @convention(block) (JSValue, JSValue) -> JSValue? = { key, value in
            guard let k = key.toString() else { return nil }
            let json = ModJSONBridge.jsonValue(Self.anyObject(value))
            do {
                try self.storage.set(k, json)
                return JSValue(bool: true, in: context)
            } catch {
                return JSValue(bool: false, in: context)
            }
        }
        let storageHas: @convention(block) (JSValue) -> JSValue? = { key in
            JSValue(bool: self.storage.has(key.toString() ?? ""), in: context)
        }
        let storageDelete: @convention(block) (JSValue) -> Void = { key in
            self.storage.delete(key.toString() ?? "")
        }
        let storageKeys: @convention(block) () -> JSValue? = {
            JSValue(object: self.storage.keys(), in: context)
        }
        global.setObject(storageGet, forKeyedSubscript: "__foliumStorageGet")
        global.setObject(storageSet, forKeyedSubscript: "__foliumStorageSet")
        global.setObject(storageHas, forKeyedSubscript: "__foliumStorageHas")
        global.setObject(storageDelete, forKeyedSubscript: "__foliumStorageDelete")
        global.setObject(storageKeys, forKeyedSubscript: "__foliumStorageKeys")

        // MARK: 定时器桥
        let timerAdd: @convention(block) (JSValue, JSValue, JSValue) -> Void = { ms, repeats, callback in
            guard let cb = callback as JSValue? else { return }
            let interval = max(16, ms.toDouble())
            let id = self.timerNextId; self.timerNextId += 1
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            let repeating = repeats.toBool()
            timer.schedule(deadline: .now() + interval / 1000.0,
                           repeating: repeating ? .milliseconds(Int(interval)) : .never)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                try? self.callJS(cb, arguments: [])
                if !repeating { self.timers.removeValue(forKey: id) }
            }
            self.timers[id] = timer
            timer.resume()
        }
        let timerRemove: @convention(block) (JSValue) -> Void = { id in
            guard let t = self.timers.removeValue(forKey: Int(id.toInt32())) else { return }
            t.cancel()
        }
        global.setObject(timerAdd, forKeyedSubscript: "__foliumTimerAdd")
        global.setObject(timerRemove, forKeyedSubscript: "__foliumTimerRemove")

        // MARK: DOM 镜像桥
        let allocNode: @convention(block) (JSValue) -> JSValue? = { tag in
            let node = self.tree.makeNode(tag: tag.toString() ?? "div")
            return JSValue(int32: Int32(node.id), in: context)
        }
        let domOp: @convention(block) (JSValue, JSValue, JSValue) -> Void = { op, nodeId, payload in
            guard let op = op.toString() else { return }
            let nid = nodeId.toInt32()
            switch op {
            case "append":
                if let parent = payload.toInt32() as Int32? { self.tree.append(childId: Int(nid), to: Int(parent)) }
            case "remove": self.tree.remove(childId: Int(nid))
            case "removeChildren": self.tree.removeChildren(of: Int(nid))
            case "setText": self.tree.setText(Int(nid), payload.toString())
            case "setStyle":
                if let dict = payload.toDictionary() as? [String: String] {
                    for (k, v) in dict { self.tree.setStyle(Int(nid), property: k, value: v) }
                }
            case "setAttr":
                if let dict = payload.toDictionary() as? [String: String] {
                    for (k, v) in dict { self.tree.setAttribute(Int(nid), name: k, value: v) }
                }
            case "addClass": self.tree.addClass(Int(nid), payload.toString() ?? "")
            case "removeClass": self.tree.removeClass(Int(nid), payload.toString() ?? "")
            default: break
            }
        }
        global.setObject(allocNode, forKeyedSubscript: "__foliumAllocNode")
        global.setObject(domOp, forKeyedSubscript: "__foliumDomOp")

        // MARK: i18n 桥
        let i18nText: @convention(block) (JSValue, JSValue) -> JSValue? = { key, params in
            let text = self.lookupI18n(key.toString() ?? "", params: Self.dict(params))
            return JSValue(object: text, in: context)
        }
        global.setObject(i18nText, forKeyedSubscript: "__foliumI18nText")

        // MARK: 注册表桥
        let register: @convention(block) (JSValue, JSValue) -> JSValue? = { kind, def in
            guard let kindStr = kind.toString() else { return nil }
            let defDict = def.toDictionary() as? [String: Any] ?? [:]
            let modKind = Self.registryKind(kindStr)
            let localId = (defDict["id"] as? String) ?? UUID().uuidString
            let mount = def.objectForKeyedSubscript("mount") ?? def.objectForKeyedSubscript("run")
            let reg = ModRegistration(modId: self.modId, localId: localId, def: defDict, mount: mount,
                                      owner: ObjectIdentifier(self))
            self.registry.register(kind: modKind, reg: reg)
            return JSValue(object: ["id": "\(self.modId):\(localId)"], in: context)
        }
        global.setObject(register, forKeyedSubscript: "__foliumRegister")

        // MARK: dispose 桥
        let onDispose: @convention(block) (JSValue) -> Void = { disposer in
            if let fn = disposer as JSValue? { self.disposers.append(fn) }
        }
        global.setObject(onDispose, forKeyedSubscript: "__foliumOnDispose")

        // MARK: 网络桥（Promise 由原生回调 resolve/reject）
        let netFetch: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void =
        { url, options, resolve, reject in
            guard let resolveFn = resolve as JSValue?, let rejectFn = reject as JSValue? else { return }
            Task { await self.performNetFetch(url: url, options: options, resolve: resolveFn, reject: rejectFn) }
        }
        global.setObject(netFetch, forKeyedSubscript: "__foliumNetFetch")

        // MARK: FFmpeg 桥（probe / transcode / extractFrame，Promise 回调）
        let ffmpegProbe: @convention(block) (JSValue, JSValue, JSValue) -> Void = { input, resolve, reject in
            let path = input.toString() ?? ""
            Task { await self.ffmpegProbe(path: path, resolve: resolve, reject: reject) }
        }
        let ffmpegTranscode: @convention(block) (JSValue, JSValue, JSValue) -> Void = { options, resolve, reject in
            Task { await self.ffmpegTranscode(options: Self.dict(options), resolve: resolve, reject: reject) }
        }
        let ffmpegExtract: @convention(block) (JSValue, JSValue, JSValue) -> Void = { options, resolve, reject in
            Task { await self.ffmpegExtract(options: Self.dict(options), resolve: resolve, reject: reject) }
        }
        global.setObject(ffmpegProbe, forKeyedSubscript: "__foliumFfmpegProbe")
        global.setObject(ffmpegTranscode, forKeyedSubscript: "__foliumFfmpegTranscode")
        global.setObject(ffmpegExtract, forKeyedSubscript: "__foliumFfmpegExtract")

        // MARK: 帧监听桥
        let frameOn: @convention(block) (JSValue) -> Void = { listener in
            if let fn = listener as JSValue? { self.frameListeners.append(fn) }
        }
        global.setObject(frameOn, forKeyedSubscript: "__foliumFrameOn")

        // MARK: 事件总线桥（on 校验类型；未知事件抛 unknown-event，实验接口未声明抛 experimental-not-declared）
        let unsubscribe: @convention(block) (JSValue) -> Void = { idValue in
            let raw = idValue.toString() ?? ""
            guard let id = Int(raw) else { return }
            for (type, var table) in self.eventHandlers {
                table[id] = nil
                self.eventHandlers[type] = table
            }
        }
        global.setObject(unsubscribe, forKeyedSubscript: "__foliumEventsUnsubscribe")

        let eventsOn: @convention(block) (JSValue, JSValue, JSValue) -> JSValue? = { type, handler, _ in
            guard let typeStr = type.toString() else { return nil }
            if let optin = Self.experimentalEvents[typeStr], !self.experimental.contains(optin) {
                _ = context.evaluateScript("throw new Error(\"experimental-not-declared:\(optin)\")")
                return nil
            }
            guard Self.knownEventTypes[typeStr] != nil else {
                _ = context.evaluateScript("throw new Error(\"unknown-event:\(typeStr)\")")
                return nil
            }
            guard let fn = handler as JSValue? else { return nil }
            let id = self.eventNextId; self.eventNextId += 1
            self.eventHandlers[typeStr, default: [:]][id] = fn
            // 返回 JS 闭包（FoliumDisposer = () => void），内部回调原生卸载块，避免裸闭包无法被 JS 调用。
            return context.evaluateScript("""
            (function () {
                var id = \(id);
                return function () { __foliumEventsUnsubscribe(id); };
            })()
            """)
        }
        global.setObject(eventsOn, forKeyedSubscript: "__foliumEventsOn")

        // MARK: RPC 桥
        let rpcOn: @convention(block) (JSValue, JSValue) -> Void = { name, listener in
            guard let name = name.toString(), let fn = listener as JSValue? else { return }
            let id = self.rpcNextId; self.rpcNextId += 1
        self.rpcListeners[name, default: [:]][id] = fn
        }
        let rpcCall: @convention(block) (JSValue, JSValue, JSValue) -> Void = { name, args, resolve in
            // 跨模组/宿主 RPC：iOS 首版无 Node 主入口，调用回退为 rpc-not-found
            _ = name; _ = args
            if let resolveFn = resolve as JSValue? {
                try? self.callJS(resolveFn, arguments: [JSValue(undefinedIn: context)])
            }
        }
        global.setObject(rpcOn, forKeyedSubscript: "__foliumRpcOn")
        global.setObject(rpcCall, forKeyedSubscript: "__foliumRpcCall")
    }

    private func installFoliaAPI() {
        guard let context else { return }
        let apiJS = """
        folium = {
            modId: "\(modId)",
            host: { folium: { major: 2, minor: 2 }, folia: "0.1.0" },
            env: { context: "main" },
            log: {
                info: (m, d) => __foliumLog("info", m),
                warn: (m, d) => __foliumLog("warn", m),
                error: (m, d) => __foliumLog("error", m)
            },
            registries: {
                visualizers: { register: (def) => __foliumRegister("visualizer", def) },
                backgrounds: { register: (def) => __foliumRegister("background", def) },
                layers: { register: (def) => __foliumRegister("layer", def) },
                commands: { register: (def) => __foliumRegister("command", def) },
                sources: { register: (def) => __foliumRegister("source", def) }
            },
            storage: {
                get: (k) => __foliumStorageGet(k),
                set: (k, v) => __foliumStorageSet(k, v),
                has: (k) => __foliumStorageHas(k),
                delete: (k) => __foliumStorageDelete(k),
                keys: () => __foliumStorageKeys()
            },
            net: {
                fetch: (url, options) => new Promise((resolve, reject) =>
                    __foliumNetFetch(url, options || {}, resolve, reject))
            },
            rpc: {
                on: (name, fn) => __foliumRpcOn(name, fn),
                call: (name, ...args) => new Promise((resolve) => __foliumRpcCall(name, args, resolve))
            },
            i18n: {
                text: (key, params) => __foliumI18nText(key, params || {}),
                key: (key, params) => ({ i18nKey: key, params: params || {} })
            },
            every: (ms, fn) => { __foliumTimerAdd(ms, false, fn); return () => {}; },
            onDispose: (fn) => __foliumOnDispose(fn),
            events: { on: (type, handler, options) => __foliumEventsOn(type, handler, options) },
            ffmpeg: {
                probe: (p) => new Promise((res, rej) => __foliumFfmpegProbe(p, res, rej)),
                transcode: (o) => new Promise((res, rej) => __foliumFfmpegTranscode(o, res, rej)),
                extractFrame: (o) => new Promise((res, rej) => __foliumFfmpegExtract(o, res, rej))
            }
        };
        """
        context.evaluateScript(apiJS)
    }

    // MARK: - 入口执行

    private func runEntry() throws {
        guard let context else { throw ModRuntimeError.entryMissing }
        // 模块清单：files 相对路径 → 编译为 CJS 子集并注册
        for (path, data) in filesCache {
            guard let source = String(data: data, encoding: .utf8) else { continue }
            let transformed = Self.transformESM(source)
            let script = """
            __foliumDefine("\(path)", function(require, module, exports, folium) {
            \(transformed)
            });
            """
            context.evaluateScript(script)
        }
        guard let entry = manifest.client ?? manifest.main else { throw ModRuntimeError.entryMissing }
        let entryModule = context.evaluateScript("__foliumRequire(\"\(entry)\")")
        let activateFn = entryModule?.objectForKeyedSubscript("default") ?? entryModule
        guard let fn = activateFn, Self.isCallable(fn) else {
            throw ModRuntimeError.entryNotFunction
        }
        mountedMount = fn
        do {
            let folium = context.globalObject?.objectForKeyedSubscript("folium")
            let result = try callJS(fn, arguments: [folium ?? JSValue(undefinedIn: context)])
            if let disposer = result as JSValue?, Self.isCallable(disposer) {
                disposers.append(disposer)
            }
        } catch {
            throw ModRuntimeError.activateFailed(error.localizedDescription)
        }
    }

    private var filesCache: [String: Data] = [:]

    // MARK: - 网络（对齐上游 netFetch.cjs 限额）

    private func performNetFetch(url: JSValue, options: JSValue, resolve: JSValue, reject: JSValue) async {
        guard let urlString = url.toString(), let target = URL(string: urlString) else {
            return rejectCall(reject, ModRuntimeError.netInvalidURL)
        }
        guard target.scheme == "http" || target.scheme == "https" else {
            return rejectCall(reject, ModRuntimeError.netUnsupportedProtocol)
        }
        let opts = Self.dict(options)
        let method = (opts["method"] as? String ?? "GET").uppercased()
        let allowed: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"]
        guard allowed.contains(method) else {
            return rejectCall(reject, ModRuntimeError.netUnsupportedMethod(method))
        }

        // 权限：普通模组需 net.fetch；source 豁免
        if !sourceExempt, !(manifest.permissions ?? []).contains("net.fetch") {
            return rejectCall(reject, ModRuntimeError.permissionDenied("net.fetch"))
        }

        let defaultTimeout = sourceExempt ? 15_000 : 15_000
        let maxTimeout = sourceExempt ? nil : 60_000
        let asked = (opts["timeoutMs"] as? Double) ?? Double(defaultTimeout)
        let timeoutMs = maxTimeout.map { Swift.min(Double($0), asked) } ?? asked
        let maxBody = sourceExempt ? nil : 5_242_880

        do {
            let session = HTTPPool.session("mod-\(modId)")
            var headers = (opts["headers"] as? [String: String]) ?? [:]
            let body: Data? = (opts["body"] as? String)?.data(using: .utf8)
            let response = try await session.request(
                method, urlString,
                headers: headers, body: body,
                timeout: timeoutMs / 1000.0)
            if let maxBody, response.data.count > maxBody {
                return rejectCall(reject, ModRuntimeError.netBodyTooLarge)
            }
            let result: [String: Any] = [
                "status": response.statusCode,
                "statusText": "",
                "headers": response.headers,
                "body": response.text
            ]
            resolveCall(resolve, ["ok": true, "result": result])
        } catch {
            if let http = error as? HTTPError, case .badStatus(let code, _) = http, code == 408 {
                return rejectCall(reject, ModRuntimeError.netTimeout)
            }
            rejectCall(reject, ModRuntimeError.evaluateFailed(error.localizedDescription))
        }
    }

    private func resolveCall(_ resolve: JSValue, _ payload: [String: Any]) {
        hopToQueue { [weak self] in
            guard let self, let context = self.context else { return }
            try? self.callJS(resolve, arguments: [JSValue(object: payload, in: context)])
        }
    }

    private func rejectCall(_ reject: JSValue, _ error: Error) {
        hopToQueue { [weak self] in
            guard let self, let context = self.context else { return }
            try? self.callJS(reject, arguments: [JSValue(object: ["ok": false, "error": error.localizedDescription], in: context)])
        }
    }

    /// JSC 回调隔离：异步完成后跳回模组串行队列再触碰 JSContext（JSC 非线程安全）。
    private func hopToQueue(_ block: @escaping () -> Void) {
        queue.async { [weak self] in
            guard self != nil else { return }
            block()
        }
    }

    // MARK: - FFmpeg 桥回调

    private func ffmpegProbe(path: String, resolve: JSValue, reject: JSValue) async {
        guard let url = URL(string: path), !path.isEmpty else {
            return rejectCall(reject, FFmpegBridgeError.probeFailed("路径为空"))
        }
        do {
            let result = try await FFmpegBridge.probe(url: url)
            resolveCall(resolve, ["ok": true, "result": result])
        } catch {
            rejectCall(reject, error)
        }
    }

    private func ffmpegTranscode(options: [String: Any], resolve: JSValue, reject: JSValue) async {
        guard let inputPath = options["input"] as? String,
              let outputPath = options["output"] as? String else {
            return rejectCall(reject, FFmpegBridgeError.transcodeFailed("缺少 input/output"))
        }
        do {
            let result = try await FFmpegBridge.transcode(
                input: URL(fileURLWithPath: inputPath),
                output: URL(fileURLWithPath: outputPath),
                options: options)
            resolveCall(resolve, ["ok": true, "result": result])
        } catch {
            rejectCall(reject, error)
        }
    }

    private func ffmpegExtract(options: [String: Any], resolve: JSValue, reject: JSValue) async {
        guard let inputPath = options["input"] as? String else {
            return rejectCall(reject, FFmpegBridgeError.frameFailed("缺少 input"))
        }
        let time = (options["time"] as? Double) ?? 0
        do {
            let result = try await FFmpegBridge.extractFrame(url: URL(fileURLWithPath: inputPath), time: time)
            resolveCall(resolve, ["ok": true, "result": result])
        } catch {
            rejectCall(reject, error)
        }
    }

    // MARK: - 语言表

    private func loadLocales(folder: String?, files: [String: Data]) {
        filesCache = files
        guard let folder = folder?.trimmingCharacters(in: .whitespaces), !folder.isEmpty else { return }
        let preferred = (Locale.preferredLanguages.first ?? "en").lowercased()
        var candidates = [preferred, "en"]
        // 精确匹配失败时回退主语言（zh-CN → zh）
        if let dash = preferred.firstIndex(of: "-") {
            candidates.append(String(preferred[..<dash]))
        }
        for lang in candidates {
            let name = "\(folder)/\(lang).json"
            guard let data = files[name],
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            locales = Self.flatten(dict, prefix: "")
            return
        }
    }

    private func lookupI18n(_ key: String, params: [String: Any]) -> String {
        if let text = locales[key] {
            return Self.substitute(text, params: params)
        }
        // 嵌套对象：点分段遍历
        var node: Any? = locales
        for segment in key.split(separator: ".") {
            node = (node as? [String: Any])?[String(segment)]
        }
        guard let text = node as? String else { return "" }
        return Self.substitute(text, params: params)
    }

    // MARK: - JS 调用工具

    @discardableResult
    private func callJS(_ fn: JSValue, arguments: [Any]) throws -> JSValue? {
        guard let context else { throw ModRuntimeError.evaluateFailed("context 已释放") }
        guard Self.isCallable(fn) else { return fn }
        let result = fn.call(withArguments: arguments)
        if let exc = context.exception, !exc.isUndefined {
            throw ModRuntimeError.evaluateFailed(exc.toString() ?? "exception")
        }
        return result
    }

    /// JSValue 无 isFunction 成员；以函数对象特征判定可调用（isObject + call/apply 自有属性）。
    private static func isCallable(_ value: JSValue) -> Bool {
        value.isObject && value.hasProperty("call") && value.hasProperty("apply")
    }

    // MARK: - 静态桥接工具

    /// 上游事件类型表（src/mods/folium/eventTypes.ts:32-57）；非实验接口。
    private static let knownEventTypes: [String: String] = [
        "playback.songChanged": "notification",
        "playback.stateChanged": "notification",
        "playback.seeked": "notification",
        "lyrics.loaded": "notification",
        "app.viewChanged": "notification",
        "visualizer.modeChanged": "notification",
        "theme.changed": "notification",
        "theme.overrideChanged": "notification",
        "playback.likeChanged": "notification",
        "playback.volumeChanged": "notification",
        "playback.loopModeChanged": "notification",
        "playback.queueChanged": "notification",
        "playback.failed": "notification",
        "account.changed": "notification",
        "equalizer.changed": "notification",
        "visualizer.renderQualityChanged": "notification",
        "visualizer.tuningChanged": "notification",
        "visualizer.beatEffectsChanged": "notification",
        "visualizer.backgroundChanged": "notification",
        "visualizer.animationIntensityChanged": "notification",
        "lyrics.transform": "hook",
        "playback.beforePlay": "hook"
    ]

    /// 实验接口事件：监听需在 mod.json `experimental` 声明对应 opt-in。
    private static let experimentalEvents: [String: String] = [
        "omni.lyricsResolved": "omni.hooks",
        "omni.audioSourceResolved": "omni.hooks"
    ]

    private static func registryKind(_ kind: String) -> ModKind {
        switch kind {
        case "visualizer": return .visualizer
        case "background": return .background
        case "layer": return .layer
        case "command": return .command
        case "source": return .source
        default: return .other
        }
    }

    private static func dict(_ value: JSValue?) -> [String: Any] {
        guard let dict = value?.toDictionary() else { return [:] }
        return dict as? [String: Any] ?? [:]
    }

    private static func anyObject(_ value: JSValue) -> Any {
        if value.isUndefined || value.isNull { return NSNull() }
        // 按 JS 实际类型分派：不能用 toBool() 兜底（它会把任意值强转布尔，数字/字符串/对象全变 true）。
        if value.isBoolean { return value.toBool() }
        if value.isNumber { return value.toDouble() }
        if value.isString { return value.toString() ?? "" }
        if value.isArray { return value.toArray() ?? [] }
        if value.isObject { return value.toDictionary() ?? [:] }
        return NSNull()
    }

    private static func jsValue(_ value: JSONValue, in context: JSContext) -> JSValue? {
        JSValue(object: ModJSONBridge.any(value), in: context)
    }

    private static func flatten(_ dict: [String: Any], prefix: String) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in dict {
            let key = prefix.isEmpty ? k : "\(prefix).\(k)"
            if let child = v as? [String: Any] {
                out.merge(flatten(child, prefix: key)) { a, _ in a }
            } else if let s = v as? String {
                out[key] = s
            }
        }
        return out
    }

    private static func substitute(_ text: String, params: [String: Any]) -> String {
        var result = text
        for (k, v) in params {
            let placeholder = "{{\(k)}}"
            result = result.replacingOccurrences(of: placeholder, with: "\(v)")
        }
        return result
    }

    // MARK: - ESM → CJS 子集转换

    /// 模组为 ES Module（import/export）。JSC 不支持 ESM，按子集做正则转换：
    /// - `import x from './rel'` → require 注入
    /// - `export default …` / `export const/function` / `export { a, b }`
    static func transformESM(_ source: String) -> String {
        var out = source
        // import default: import Name from './file'
        out = out.replacingOccurrences(
            of: #"import\s+(\w+)\s+from\s+['"]([^'"]+)['"];?"#,
            with: #"const $1 = require('$2');"#,
            options: .regularExpression)
        // import { a, b } from './file'
        out = out.replacingOccurrences(
            of: #"import\s+\{([^}]+)\}\s+from\s+['"]([^'"]+)['"];?"#,
            with: #"const {$1} = require('$2');"#,
            options: .regularExpression)
        // export default function / const / class
        out = out.replacingOccurrences(
            of: #"export\s+default\s+(function|const|class)\b"#,
            with: #"module.exports.default = $1"#,
            options: .regularExpression)
        // export const x =
        out = out.replacingOccurrences(
            of: #"export\s+const\s+(\w+)\s*="#,
            with: #"exports.$1 ="#,
            options: .regularExpression)
        // export function x
        out = out.replacingOccurrences(
            of: #"export\s+function\s+(\w+)"#,
            with: #"exports.$1 = function $1"#,
            options: .regularExpression)
        // export { a, b }
        out = out.replacingOccurrences(
            of: #"export\s+\{([^}]+)\}"#,
            with: #"Object.assign(exports, {$1})"#,
            options: .regularExpression)
        return out
    }

    // MARK: - 注入引导脚本（Promise 兜底 / console / 定时器 / DOM 镜像 / 模块系统）

    private static let bootstrapJS: String = """
    // ---- Promise 兜底（JSC 无内置 Promise）----
    (function () {
      function FoliumPromise(executor) {
        this._state = 'pending';
        this._value = undefined;
        this._handlers = [];
        var self = this;
        function resolve(value) { settle(self, 'fulfilled', value); }
        function reject(reason) { settle(self, 'rejected', reason); }
        try { executor(resolve, reject); } catch (e) { reject(e); }
      }
      function settle(p, state, value) {
        if (p._state !== 'pending') return;
        p._state = state; p._value = value;
        p._handlers.forEach(function (h) { run(h, state, value); });
        p._handlers = [];
      }
      function run(h, state, value) {
        var fn = state === 'fulfilled' ? h.onF : h.onR;
        if (typeof fn === 'function') { try { h.resolve(fn(value)); } catch (e) { h.reject(e); } }
        else { state === 'fulfilled' ? h.resolve(value) : h.reject(value); }
      }
      FoliumPromise.prototype.then = function (onF, onR) {
        var self = this;
        return new FoliumPromise(function (resolve, reject) {
          var handler = { onF: onF, onR: onR, resolve: resolve, reject: reject };
          if (self._state === 'pending') { self._handlers.push(handler); }
          else { run(handler, self._state, self._value); }
        });
      };
      FoliumPromise.resolve = function (v) { return new FoliumPromise(function (r) { r(v); }); };
      FoliumPromise.reject = function (r) { return new FoliumPromise(function (_, j) { j(r); }); };
      globalThis.Promise = FoliumPromise;
    })();

    // ---- console ----
    globalThis.console = {
      log: function (m) { __foliumLog('info', String(m)); },
      info: function (m) { __foliumLog('info', String(m)); },
      warn: function (m) { __foliumLog('warn', String(m)); },
      error: function (m) { __foliumLog('error', String(m)); }
    };

    // ---- 定时器桥 ----
    globalThis.setTimeout = function (fn, ms) { return __foliumTimerAdd(ms || 0, false, fn); };
    globalThis.clearTimeout = function (id) { __foliumTimerRemove(id); };
    globalThis.setInterval = function (fn, ms) { return __foliumTimerAdd(ms || 0, true, fn); };
    globalThis.clearInterval = function (id) { __foliumTimerRemove(id); };

    // ---- DOM 镜像桥（上游模组视觉层使用 DOM 语义）----
    function makeStyle(id) {
      return new Proxy({}, {
        get: function (t, p) { return t[p]; },
        set: function (t, p, v) {
          t[p] = v;
          var payload = {}; payload[p] = String(v);
          __foliumDomOp('setStyle', id, payload);
          return true;
        }
      });
    }
    function El(tag) {
      var id = __foliumAllocNode(tag);
      this.__id = id;
      this.tag = tag;
      this.children = [];
      this.childNodes = [];
      this.attributes = {};
      this.classList = {
        add: function (c) { __foliumDomOp('addClass', id, c); },
        remove: function (c) { __foliumDomOp('removeClass', id, c); }
      };
      this.style = makeStyle(id);
    }
    El.prototype.appendChild = function (child) {
      this.children.push(child); this.childNodes.push(child);
      __foliumDomOp('append', child.__id, this.__id);
      return child;
    };
    El.prototype.removeChild = function (child) {
      this.children = this.children.filter(function (c) { return c !== child; });
      __foliumDomOp('remove', child.__id, null);
    };
    El.prototype.removeChildren = function () {
      this.children = []; this.childNodes = [];
      __foliumDomOp('removeChildren', this.__id, null);
    };
    El.prototype.remove = function () { __foliumDomOp('remove', this.__id, null); };
    El.prototype.setAttribute = function (k, v) {
      this.attributes[k] = v;
      var payload = {}; payload[k] = String(v);
      __foliumDomOp('setAttr', this.__id, payload);
    };
    Object.defineProperty(El.prototype, 'textContent', {
      get: function () { return this._text || ''; },
      set: function (v) { this._text = String(v); __foliumDomOp('setText', this.__id, String(v)); }
    });
    globalThis.document = {
      createElement: function (tag) { return new El(tag); },
      createTextNode: function (t) { var e = new El('#text'); e.textContent = t; return e; },
      body: new El('body')
    };

    // ---- 模块系统（ESM 子集 → CJS）----
    var __foliumCache = {};
    function resolvePath(base, rel) {
      if (rel.charAt(0) !== '.') return rel;
      var baseParts = base.split('/');
      baseParts.pop();
      var relParts = rel.split('/');
      relParts.forEach(function (p) {
        if (p === '.') return;
        if (p === '..') baseParts.pop();
        else baseParts.push(p);
      });
      return baseParts.join('/');
    }
    globalThis.__foliumDefine = function (path, factory) {
      __foliumCache[path] = { factory: factory, exports: {}, loaded: false };
    };
    globalThis.__foliumRequire = function (path) {
      var mod = __foliumCache[path];
      if (!mod) throw new Error('module not found: ' + path);
      if (mod.loaded) return mod.exports;
      mod.loaded = true;
      var require = function (rel) { return __foliumRequire(resolvePath(path, rel)); };
      mod.factory(require, mod, mod.exports, folium);
      return mod.exports;
    };
    """
}
