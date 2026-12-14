import SwiftUI

/// 一套界面配色。全 App 的取色都走 AppTheme，因此换主题时所有页面一起变。
struct ThemePalette {
    let navy: Color
    let card: Color
    let secondaryCard: Color
    let muted: Color
    let orange: Color
    let blue: Color
    let success: Color
    let isLight: Bool
}

/// 可选界面风格
enum AppThemeID: String, CaseIterable, Identifiable {
    case midnight
    case daylight
    case emerald
    case violet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .midnight: return "深蓝"
        case .daylight: return "浅色"
        case .emerald: return "墨绿"
        case .violet: return "暗紫"
        }
    }

    var palette: ThemePalette {
        switch self {
        case .midnight:
            return ThemePalette(
                navy: Color(red: 0.035, green: 0.055, blue: 0.10),
                card: Color(red: 0.075, green: 0.10, blue: 0.16),
                secondaryCard: Color(red: 0.10, green: 0.135, blue: 0.20),
                muted: Color(red: 0.57, green: 0.63, blue: 0.72),
                orange: Color(red: 1.0, green: 0.48, blue: 0.16),
                blue: Color(red: 0.20, green: 0.55, blue: 0.95),
                success: Color(red: 0.20, green: 0.76, blue: 0.48),
                isLight: false
            )
        case .daylight:
            return ThemePalette(
                navy: Color(red: 0.949, green: 0.965, blue: 0.988),
                card: .white,
                secondaryCard: Color(red: 0.918, green: 0.941, blue: 0.973),
                muted: Color(red: 0.38, green: 0.45, blue: 0.55),
                orange: Color(red: 0.93, green: 0.38, blue: 0.09),
                blue: Color(red: 0.16, green: 0.42, blue: 0.86),
                success: Color(red: 0.09, green: 0.60, blue: 0.36),
                isLight: true
            )
        case .emerald:
            return ThemePalette(
                navy: Color(red: 0.024, green: 0.086, blue: 0.071),
                card: Color(red: 0.047, green: 0.137, blue: 0.114),
                secondaryCard: Color(red: 0.071, green: 0.192, blue: 0.161),
                muted: Color(red: 0.54, green: 0.66, blue: 0.62),
                orange: Color(red: 0.18, green: 0.83, blue: 0.65),
                blue: Color(red: 0.22, green: 0.74, blue: 0.97),
                success: Color(red: 0.18, green: 0.83, blue: 0.65),
                isLight: false
            )
        case .violet:
            return ThemePalette(
                navy: Color(red: 0.059, green: 0.039, blue: 0.094),
                card: Color(red: 0.102, green: 0.071, blue: 0.149),
                secondaryCard: Color(red: 0.141, green: 0.094, blue: 0.208),
                muted: Color(red: 0.65, green: 0.59, blue: 0.76),
                orange: Color(red: 0.69, green: 0.51, blue: 1.0),
                blue: Color(red: 0.49, green: 0.61, blue: 1.0),
                success: Color(red: 0.29, green: 0.82, blue: 0.65),
                isLight: false
            )
        }
    }
}

enum AppTheme {
    /// 当前配色；由 ThemeStore 在切换时同步写入
    static var palette: ThemePalette = AppThemeID.midnight.palette

    static var orange: Color { palette.orange }
    static var blue: Color { palette.blue }
    static var navy: Color { palette.navy }
    static var card: Color { palette.card }
    static var secondaryCard: Color { palette.secondaryCard }
    static var muted: Color { palette.muted }
    static var success: Color { palette.success }
    static var isLight: Bool { palette.isLight }
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(AppTheme.isLight ? 0.07 : 0.06), lineWidth: 1)
            }
    }
}

extension View {
    func businessCard() -> some View {
        modifier(CardStyle())
    }

    func screenBackground() -> some View {
        background(AppTheme.navy.ignoresSafeArea())
    }
}

extension View {
    func inlineError(_ message: String?) -> some View {
        overlay(alignment: .bottom) {
            if let message, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, 4)
            }
        }
    }
}
