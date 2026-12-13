import AVFoundation
import SwiftUI
import UIKit

/// 直接绑定 AVCaptureSession 的预览视图。
/// 不经过编码管线，只要采集会话在跑、相机已挂载，就一定有画面。
struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession
    var orientation: AVCaptureVideoOrientation = .portrait
    var mirrored: Bool = false
    var onTap: ((CGPoint) -> Void)?

    final class Coordinator: NSObject {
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

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView(frame: .zero)
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        view.previewLayer.connection?.videoOrientation = orientation
        view.previewLayer.connection?.isVideoMirrored = mirrored
        context.coordinator.onTap = onTap
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: CameraPreviewUIView, context: Context) {
        if view.previewLayer.session !== session {
            view.previewLayer.session = session
        }
        view.previewLayer.videoGravity = .resizeAspect
        if let connection = view.previewLayer.connection {
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = mirrored
            }
        }
        context.coordinator.onTap = onTap
    }

    static func dismantleUIView(_ view: CameraPreviewUIView, coordinator: Coordinator) {
        view.previewLayer.session = nil
    }
}

final class CameraPreviewUIView: UIView {
    let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
    }
}
