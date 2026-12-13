import Foundation
import Combine

/// 应用级偏好：隐私模式、直播勿扰、开播前检查等。纯 UserDefaults 持久化，不依赖后端。
@MainActor
final class AppPrefs: ObservableObject {
    static let shared = AppPrefs()

    private enum Keys {
        static let privacy = "app.pref.privacy-mode"
        static let dnd = "app.pref.dnd-while-live"
        static let preflight = "app.pref.preflight-enabled"
    }

    /// 隐私模式：推流时在界面上掩盖 RTMP 地址、密钥等敏感信息。
    @Published var privacyMode: Bool {
        didSet { UserDefaults.standard.set(privacyMode, forKey: Keys.privacy) }
    }

    /// 直播时勿扰：直播期间保持屏幕常亮并屏蔽应用内非必要提示音。
    @Published var dndWhileLive: Bool {
        didSet { UserDefaults.standard.set(dndWhileLive, forKey: Keys.dnd) }
    }

    /// 开播前检查清单：点击开始直播时先展示权限/网络/连通性检查。
    @Published var preflightEnabled: Bool {
        didSet { UserDefaults.standard.set(preflightEnabled, forKey: Keys.preflight) }
    }

    private init() {
        let d = UserDefaults.standard
        privacyMode = d.bool(forKey: Keys.privacy)
        dndWhileLive = d.bool(forKey: Keys.dnd)
        if d.object(forKey: Keys.preflight) != nil {
            preflightEnabled = d.bool(forKey: Keys.preflight)
        } else {
            preflightEnabled = true
        }
    }
}

extension Notification.Name {
    /// 设置模板或场景预设应用后发出，LiveViewModel / AppState 监听后从 UserDefaults 重读。
    static let settingsTemplateApplied = Notification.Name("app.settingsTemplateApplied")
}
