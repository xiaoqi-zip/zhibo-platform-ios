import SwiftUI

/// 把视图在全局坐标系中的 frame 回传给绑定，用于按区域截图。
private struct GlobalFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

extension View {
    func captureFrame(_ binding: Binding<CGRect>) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: GlobalFrameKey.self, value: proxy.frame(in: .global))
            }
        )
        .onPreferenceChange(GlobalFrameKey.self) { binding.wrappedValue = $0 }
    }
}
