import Foundation

// MARK: - 共享 HTTP / JSON 取值辅助（对齐 Core 契约：失败抛 SourceError，不吞成 nil）

enum SourceJSON {

    static func dict(_ any: Any?) -> [String: Any] {
        (any as? [String: Any]) ?? [:]
    }

    static func array(_ any: Any?) -> [Any] {
        (any as? [Any]) ?? []
    }

    static func string(_ any: Any?) -> String? {
        guard let v = any else { return nil }
        if let s = v as? String { return s.isEmpty ? nil : s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    static func int(_ any: Any?) -> Int? {
        guard let v = any else { return nil }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }

    static func double(_ any: Any?) -> Double? {
        guard let v = any else { return nil }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// 按嵌套键路径取字典节点。
    static func node(_ any: Any?, _ path: String...) -> Any? {
        var current: Any? = any
        for key in path {
            let d = dict(current)
            current = d[key]
        }
        return current
    }
}

enum SourceHTTPError {

    /// 把底层 HTTP/解析错误映射成 SourceError；网络失败不伪装成「没有数据」。
    static func make(_ error: Error, operation: String) -> SourceError {
        if error is CancellationError { return SourceError(.unknown, "请求已取消。") }
        if let se = error as? SourceError { return se }
        if let http = error as? HTTPError {
            switch http {
            case .badStatus(let status, _):
                if status == 401 {
                    return SourceError(.authRequired, "\(operation): 登录态已失效", httpStatus: status)
                }
                if status == 403 {
                    // 403 多数是版权/地区/风控拒绝，不是登录过期；误判成 authRequired 会触发全局「登录已过期」。
                    return SourceError(.notAvailable, "\(operation): 无权访问（可能受版权或地区限制）", httpStatus: status)
                }
                if status == 429 {
                    return SourceError(.rateLimited, "\(operation): 触发限流", httpStatus: status)
                }
                if status == 404 {
                    return SourceError(.notAvailable, "\(operation): 资源不存在", httpStatus: status)
                }
                if status >= 500 {
                    // 5xx 是服务端故障，不是用户网络差；保留 .network 供播放重试策略判断，但标记非连通性失败。
                    return SourceError(.network, "\(operation): 服务暂时不可用（HTTP \(status)）", httpStatus: status)
                }
                // 400/405/409/422 等客户端协议错误：过去误归为 .network → UI 显示「网络较弱」。
                return SourceError(.invalidResponse, "\(operation): 请求失败（HTTP \(status)）", httpStatus: status)
            case .transport(let cause):
                return SourceError.transport(cause, message: "\(operation): 网络错误：\(cause.localizedDescription)")
            case .invalidURL(let url):
                return SourceError(.invalidResponse, "\(operation): 地址无效：\(url)")
            }
        }
        return SourceError(.invalidResponse, "\(operation): 解析失败：\(error.localizedDescription)")
    }

    /// 解析 JSON 数据；失败抛 invalidResponse。
    static func jsonObject(from data: Data, operation: String) throws -> Any {
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw SourceError(.invalidResponse, "\(operation): 非 JSON 响应")
        }
    }
}

/// 查询串参数拼装（值做百分号编码）。
enum SourceQuery {
    static func items(_ pairs: [String: String]) -> [URLQueryItem] {
        pairs.map { URLQueryItem(name: $0.key, value: $0.value) }
    }

    static func encoded(_ pairs: [String: String]) -> String {
        pairs.map { key, value in
            let ek = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            let ev = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }
}
