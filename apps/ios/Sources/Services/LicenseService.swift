import Darwin
import Foundation
import UIKit

/// 授权状态：启动校验中 / 待输入密钥 / 已授权 / 已被服务端锁定
enum LicensePhase: Equatable {
    case checking
    case activation
    case active
    case locked(String)
}

enum LicenseError: LocalizedError {
    case server(code: String, message: String)
    case network(String)

    var code: String? {
        if case .server(let code, _) = self { return code }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .server(_, let message): return message
        case .network(let message): return message
        }
    }
}

private struct APIErrorBody: Decodable {
    struct Payload: Decodable {
        let code: String
        let message: String
    }
    let error: Payload
}

private struct LicenseSummary: Decodable {
    let maskedKey: String
    let plan: String
    let expiresAt: Int64?
}

private struct ActivateResponse: Decodable {
    let token: String
    let tokenExpiresAt: Int64
    let license: LicenseSummary
}

private struct HeartbeatResponse: Decodable {
    let valid: Bool
    let license: LicenseSummary
}

/// 授权门禁：密钥 + 设备绑定 + 心跳校验。
/// 密钥与令牌存 Keychain；服务端停用/封禁后，下次心跳即锁定界面。
@MainActor
final class LicenseService: ObservableObject {
    /// 断网时允许继续使用的天数（超过则必须联网校验一次）
    static let offlineGraceDays: Double = 7

    @Published private(set) var phase: LicensePhase = .checking
    @Published private(set) var maskedKey: String = ""
    @Published private(set) var plan: String = ""
    @Published private(set) var expiresAt: Date?
    @Published private(set) var lastVerifiedAt: Date?
    @Published private(set) var isOffline: Bool = false
    @Published private(set) var isBusy = false
    @Published var errorMessage: String?

    private var heartbeatTask: Task<Void, Never>?
    private var lastCheckStartedAt: Date?

    private enum Keys {
        static let licenseKey = "license.key"
        static let licenseToken = "license.token"
        static let deviceId = "license.device-id"
        static let maskedKey = "license.masked-key"
        static let plan = "license.plan"
        static let expiresAt = "license.expires-at"
        static let lastVerified = "license.last-verified"
        static let server = "license.server"
    }

    var hasStoredKey: Bool {
        !(KeychainStore.string(for: Keys.licenseKey) ?? "").isEmpty
    }

    var savedServerAddress: String {
        UserDefaults.standard.string(forKey: Keys.server) ?? ""
    }

    /// 设备唯一标识：优先使用首次安装时写入钥匙串的 UUID，重装后仍保持一致。
    private var deviceId: String {
        if let value = KeychainStore.string(for: Keys.deviceId), !value.isEmpty { return value }
        let generated = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        try? KeychainStore.set(generated, for: Keys.deviceId)
        return generated
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var deviceModel: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafeBytes(of: &systemInfo.machine) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: Array(bytes), as: UTF8.self)
        }
        return machine.isEmpty ? UIDevice.current.model : machine
    }

    /// 启动时调用：有本地密钥就先静默校验，否则进入激活页。
    func bootstrap() async {
        lastVerifiedAt = storedDate(for: Keys.lastVerified)
        maskedKey = UserDefaults.standard.string(forKey: Keys.maskedKey) ?? ""
        plan = UserDefaults.standard.string(forKey: Keys.plan) ?? ""
        expiresAt = storedDate(for: Keys.expiresAt)
        guard hasStoredKey else {
            phase = .activation
            return
        }
        phase = .checking
        await verifyStored()
    }

    /// 用户在激活页提交
    func activate(key: String, serverAddress: String) async {
        let normalizedKey = key
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let address = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty else {
            errorMessage = "请输入授权密钥"
            return
        }
        guard !address.isEmpty else {
            errorMessage = "请输入授权服务器地址，例如 http://192.168.1.10:8787"
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let response: ActivateResponse = try await send(
                address: address,
                path: "/api/license/activate",
                body: [
                    "key": normalizedKey,
                    "deviceId": deviceId,
                    "deviceModel": deviceModel,
                    "osVersion": UIDevice.current.systemVersion,
                    "appVersion": appVersion
                ]
            )
            try persist(key: normalizedKey, token: response.token, license: response.license, address: address)
            phase = .active
            isOffline = false
            startHeartbeat()
        } catch let error as LicenseError {
            errorMessage = error.errorDescription
            phase = .activation
        } catch {
            errorMessage = error.localizedDescription
            phase = .activation
        }
    }

    /// 手动/自动校验
    func verifyStored() async {
        guard let address = savedServerAddress.nilIfEmpty,
              let token = KeychainStore.string(for: Keys.licenseToken), !token.isEmpty else {
            phase = .activation
            return
        }
        do {
            let response: HeartbeatResponse = try await send(
                address: address,
                path: "/api/license/heartbeat",
                body: ["token": token]
            )
            guard response.valid else {
                phase = .locked("授权校验未通过，请联系管理员")
                stopHeartbeat()
                return
            }
            apply(license: response.license)
            lastVerifiedAt = Date()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Keys.lastVerified)
            isOffline = false
            phase = .active
            startHeartbeat()
        } catch let error as LicenseError {
            switch error.code {
            case "LICENSE_SESSION_INVALID", "LICENSE_SESSION_EXPIRED":
                await reactivate(address: address)
            case "LICENSE_DISABLED", "LICENSE_EXPIRED", "DEVICE_BLOCKED", "LICENSE_INVALID":
                stopHeartbeat()
                phase = .locked(error.errorDescription ?? "授权已失效")
            default:
                fallbackToOfflineGrace(reason: error.errorDescription ?? "授权校验失败")
            }
        } catch {
            fallbackToOfflineGrace(reason: error.localizedDescription)
        }
    }

    /// 回到前台时做一次轻量校验（60 秒内不重复请求）
    func recheckOnForeground() async {
        guard phase == .active else {
            if phase == .checking { await verifyStored() }
            return
        }
        if let last = lastCheckStartedAt, Date().timeIntervalSince(last) < 60 { return }
        await verifyStored()
    }

    /// 被锁定后重新输入密钥
    func enterKeyAgain() {
        stopHeartbeat()
        errorMessage = nil
        phase = .activation
    }

    /// 重新校验（锁定页的重试按钮）
    func retryVerification() async {
        errorMessage = nil
        phase = .checking
        await verifyStored()
    }

    private func reactivate(address: String) async {
        guard let key = KeychainStore.string(for: Keys.licenseKey), !key.isEmpty else {
            phase = .activation
            return
        }
        do {
            let response: ActivateResponse = try await send(
                address: address,
                path: "/api/license/activate",
                body: [
                    "key": key,
                    "deviceId": deviceId,
                    "deviceModel": deviceModel,
                    "osVersion": UIDevice.current.systemVersion,
                    "appVersion": appVersion
                ]
            )
            try persist(key: key, token: response.token, license: response.license, address: address)
            phase = .active
            isOffline = false
            startHeartbeat()
        } catch let error as LicenseError {
            if error.code == "DEVICE_BLOCKED" || error.code == "LICENSE_DISABLED" || error.code == "LICENSE_EXPIRED" {
                stopHeartbeat()
                phase = .locked(error.errorDescription ?? "授权已失效")
            } else {
                fallbackToOfflineGrace(reason: error.errorDescription ?? "授权校验失败")
            }
        } catch {
            fallbackToOfflineGrace(reason: error.localizedDescription)
        }
    }

    private func fallbackToOfflineGrace(reason: String) {
        if let last = lastVerifiedAt,
           Date().timeIntervalSince(last) < Self.offlineGraceDays * 24 * 3600 {
            isOffline = true
            phase = .active
            return
        }
        stopHeartbeat()
        phase = .locked("无法连接授权服务器：\(reason)。请确认电脑端服务已启动，并与手机处于同一 Wi-Fi。")
    }

    private func startHeartbeat() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10 * 60 * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.verifyStored()
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
    }

    private func persist(
        key: String,
        token: String,
        license: LicenseSummary,
        address: String
    ) throws {
        try KeychainStore.set(key, for: Keys.licenseKey)
        try KeychainStore.set(token, for: Keys.licenseToken)
        UserDefaults.standard.set(address, forKey: Keys.server)
        apply(license: license)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Keys.lastVerified)
        lastVerifiedAt = Date()
        lastCheckStartedAt = Date()
    }

    private func apply(license: LicenseSummary) {
        maskedKey = license.maskedKey
        plan = license.plan
        expiresAt = license.expiresAt.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
        UserDefaults.standard.set(license.maskedKey, forKey: Keys.maskedKey)
        UserDefaults.standard.set(license.plan, forKey: Keys.plan)
        if let expiresAt {
            UserDefaults.standard.set(expiresAt.timeIntervalSince1970, forKey: Keys.expiresAt)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.expiresAt)
        }
    }

    private func storedDate(for key: String) -> Date? {
        let value = UserDefaults.standard.double(forKey: key)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    private func send<T: Decodable>(
        address: String,
        path: String,
        body: [String: Any]
    ) async throws -> T {
        let configuration = try BackendConfiguration(baseURLString: address, token: "")
        var request = URLRequest(url: configuration.url(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 15
        lastCheckStartedAt = Date()

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw LicenseError.network("网络请求失败（\(error.localizedDescription)）")
        }
        guard let http = response as? HTTPURLResponse else {
            throw LicenseError.network("授权服务器响应异常")
        }
        if (200..<300).contains(http.statusCode) {
            do {
                return try JSONDecoder().decode(T.self, from: data)
            } catch {
                throw LicenseError.network("授权服务器返回数据无法解析")
            }
        }
        if let apiError = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
            throw LicenseError.server(code: apiError.error.code, message: apiError.error.message)
        }
        throw LicenseError.server(code: "", message: "授权校验失败（HTTP \(http.statusCode)）")
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
