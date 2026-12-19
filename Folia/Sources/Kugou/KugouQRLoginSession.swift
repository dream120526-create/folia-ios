import Foundation

// MARK: - 酷狗扫码登录会话（轮询 /v2/get_userinfo_qrcode）

public final class KugouQRLoginSession: QRLoginSession, @unchecked Sendable {
    public let qrPayload: String
    private let client: KugouClient
    private let key: String
    private var confirmed = false
    private var cancelled = false

    public init(client: KugouClient, key: String, qrPayload: String) {
        self.client = client
        self.key = key
        self.qrPayload = qrPayload
    }

    public static func begin(client: KugouClient) async throws -> KugouQRLoginSession {
        let root = try await client.qrKey()
        let data = SourceJSON.dict(SourceJSON.dict(root)["data"])
        let key = SourceJSON.string(data["qrcode"]) ?? SourceJSON.string(data["key"]) ?? ""
        guard !key.isEmpty else {
            throw SourceError(.invalidResponse, "酷狗二维码未返回 key")
        }
        let payload = "https://h5.kugou.com/apps/loginQRCode/html/index.html?qrcode=\(key)"
        return KugouQRLoginSession(client: client, key: key, qrPayload: payload)
    }

    public func poll() async throws -> QRLoginState {
        if cancelled { return .expired }
        let root = try await client.qrCheck(key: key)
        if cancelled { return .expired }
        let data = SourceJSON.dict(SourceJSON.dict(root)["data"])
        let status = SourceJSON.int(data["status"]) ?? -1
        switch status {
        case 0:
            return .expired
        case 1:
            return .waiting
        case 2:
            return .scanned
        case 4:
            confirmed = true
            let token = SourceJSON.string(data["token"]) ?? ""
            let userid = SourceJSON.string(data["userid"]) ?? SourceJSON.string(data["user_id"]) ?? ""
            let dfid = SourceJSON.string(data["dfid"]) ?? ""
            guard !token.isEmpty, !userid.isEmpty else {
                return .expired
            }
            let account = UserAccount(id: userid, nickname: userid)
            KugouClient.saveSession(cookie: nil, token: token, userid: userid,
                                    dfid: dfid.isEmpty ? nil : dfid, account: account)
            return .confirmed(account)
        default:
            return .waiting
        }
    }

    public func cancel() {
        cancelled = true
        confirmed = false
    }
}
