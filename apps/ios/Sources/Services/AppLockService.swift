import CryptoKit
import Foundation
import LocalAuthentication
import Combine

/// 应用密码锁 + Face ID 状态。口令哈希存 Keychain，开关存 UserDefaults。
@MainActor
final class LockState: ObservableObject {
    static let shared = LockState()

    private enum Keys {
        static let passcode = "app.lock.passcode"
        static let faceID = "app.lock.faceid-enabled"
        static let autoLock = "app.lock.auto-lock-on-background"
    }

    @Published private(set) var isLocked: Bool
    @Published private(set) var hasPasscode: Bool
    @Published private(set) var biometryAvailable = false
    @Published private(set) var lastError: String?

    @Published var faceIDEnabled: Bool {
        didSet { UserDefaults.standard.set(faceIDEnabled, forKey: Keys.faceID) }
    }
    @Published var autoLockOnBackground: Bool {
        didSet { UserDefaults.standard.set(autoLockOnBackground, forKey: Keys.autoLock) }
    }

    private init() {
        let d = UserDefaults.standard
        let has = KeychainStore.string(for: Keys.passcode) != nil
        hasPasscode = has
        isLocked = has
        if d.object(forKey: Keys.faceID) != nil {
            faceIDEnabled = d.bool(forKey: Keys.faceID)
        } else {
            faceIDEnabled = false
        }
        if d.object(forKey: Keys.autoLock) != nil {
            autoLockOnBackground = d.bool(forKey: Keys.autoLock)
        } else {
            autoLockOnBackground = true
        }
        refreshBiometryAvailability()
    }

    // MARK: - 口令

    func setPasscode(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else {
            lastError = "口令至少需要 4 位。"
            return false
        }
        do {
            try KeychainStore.set(sha256Hex(trimmed), for: Keys.passcode)
            hasPasscode = true
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func changePasscode(from old: String, to new: String) -> Bool {
        guard verify(old) else {
            lastError = "原口令不正确。"
            return false
        }
        return setPasscode(new)
    }

    func removePasscode(_ code: String) -> Bool {
        guard verify(code) else {
            lastError = "口令不正确，无法关闭。"
            return false
        }
        do {
            try KeychainStore.delete(Keys.passcode)
            hasPasscode = false
            isLocked = false
            faceIDEnabled = false
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func verify(_ code: String) -> Bool {
        guard let stored = KeychainStore.string(for: Keys.passcode) else { return false }
        return stored == sha256Hex(code)
    }

    // MARK: - 生物识别

    private func refreshBiometryAvailability() {
        let context = LAContext()
        var error: NSError?
        biometryAvailable = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        if !biometryAvailable {
            faceIDEnabled = false
        }
    }

    /// 尝试 Face ID 解锁。成功后自动解锁。
    func tryBiometricUnlock() async -> Bool {
        guard biometryAvailable, faceIDEnabled else { return false }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            lastError = error?.localizedDescription ?? "生物识别不可用。"
            return false
        }
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                   localizedReason: "解锁栖息智播") { success, _ in
                cont.resume(returning: success)
            }
        }
        if ok { unlock() }
        return ok
    }

    // MARK: - 锁定状态

    func lock() {
        guard hasPasscode else { return }
        isLocked = true
    }

    func unlock(with code: String) -> Bool {
        guard verify(code) else {
            lastError = "口令不正确。"
            return false
        }
        unlock()
        return true
    }

    private func unlock() {
        isLocked = false
        lastError = nil
    }

    /// 进入后台时调用：如已设置口令且开启自动锁定，则上锁。
    func handleBackground() {
        if hasPasscode && autoLockOnBackground {
            isLocked = true
        }
    }

    private func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
