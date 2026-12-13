import AVFoundation
import HaishinKit
import SwiftUI
import UIKit

/// 预览视图：使用 Metal 渲染推流管线真实输出的画面。
/// 相比 AVCaptureVideoPreviewLayer，MTHKView 显示的就是编码前的实际帧，
/// 滤镜、水印都对预览生效，且不依赖采集会话是否已 startRunning。
struct HKViewRepresentable: UIViewRepresentable {
    let stream: RTMPStream
    var orientation: AVCaptureVideoOrientation = .portrait
    var mirrored: Bool = false
    var onTap: ((CGPoint) -> Void)?

    final class Coordinator: NSObject {
        weak var attachedStream: RTMPStream?
        var onTap: ((CGPoint) -> Void)?

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let location = gesture.location(in: view)
            guard view.bounds.width > 0, view.bounds.height > 0 else { return }
            onTap?(CGPoint(x: location.x / view.bounds.width, y: location.y / view.bounds.height))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTHKView {
        let view = MTHKView(frame: .zero)
        view.backgroundColor = .black
        view.videoGravity = .resizeAspect
        view.isMirrored = mirrored
        view.videoOrientation = orientation
        view.attachStream(stream)
        context.coordinator.attachedStream = stream
        context.coordinator.onTap = onTap
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: MTHKView, context: Context) {
        if context.coordinator.attachedStream !== stream {
            view.attachStream(stream)
            context.coordinator.attachedStream = stream
        }
        view.videoGravity = .resizeAspect
        view.videoOrientation = orientation
        view.isMirrored = mirrored
        context.coordinator.onTap = onTap
    }

    static func dismantleUIView(_ view: MTHKView, coordinator: Coordinator) {
        view.attachStream(nil)
        coordinator.attachedStream = nil
    }
}
