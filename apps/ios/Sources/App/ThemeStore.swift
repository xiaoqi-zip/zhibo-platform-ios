import SwiftUI

/// 界面风格存储：持久化在 UserDefaults，切换时同步更新 AppTheme 全局配色。
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    private static let storageKey = "qixi.appearance.theme"
    private static let layoutKey = "qixi.appearance.layout"

    @Published private(set) var current: AppThemeID
    /// 横向布局：开启后部分页面使用双列紧凑排布
    @Published var preferWideLayout: Bool

    init() {
        let savedTheme = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        let id = AppThemeID(rawValue: savedTheme) ?? .midnight
        current = id
        preferWideLayout = UserDefaults.standard.object(forKey: Self.layoutKey) as? Bool ?? false
        AppTheme.palette = id.palette
    }

    func select(_ id: AppThemeID) {
        guard id != current else { return }
        // 先更新全局配色，再触发 UI 刷新，避免出现一帧旧颜色
        AppTheme.palette = id.palette
        current = id
        UserDefaults.standard.set(id.rawValue, forKey: Self.storageKey)
    }

    func setWideLayout(_ enabled: Bool) {
        preferWideLayout = enabled
        UserDefaults.standard.set(enabled, forKey: Self.layoutKey)
    }
}
