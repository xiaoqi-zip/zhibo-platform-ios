import SwiftUI

enum AppTheme {
    static let orange = Color(red: 1.0, green: 0.48, blue: 0.16)
    static let blue = Color(red: 0.20, green: 0.55, blue: 0.95)
    static let navy = Color(red: 0.035, green: 0.055, blue: 0.10)
    static let card = Color(red: 0.075, green: 0.10, blue: 0.16)
    static let secondaryCard = Color(red: 0.10, green: 0.135, blue: 0.20)
    static let muted = Color(red: 0.57, green: 0.63, blue: 0.72)
    static let success = Color(red: 0.20, green: 0.76, blue: 0.48)
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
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
