import AVFoundation
import SwiftUI
import UIKit

/// 预览连接状态，供诊断卡片显示。可在任意线程读写。
final class CameraPreviewSignal {
    static let shared = CameraPreviewSignal()

    private let lock = NSLock()
    private var connected = false
    private var reason = "未尝试"

    func update(connected: Bool, reason: String) {
        lock.lock()
        self.connected = connected
        self.reason = reason
        lock.unlock()
    }

    func reset() {
        update(connected: false, reason: "未尝试")
    }

    var summary: String {
        lock.lock()
        defer { lock.unlock() }
        return connected ? "已建立（\(reason)）" : reason
    }
}

/// 直接绑定 AVCaptureSession 的预览视图。
/// 连接补全放在 RTMPPublisher 的采集串行队列里做，避免与推流管线同时配置会话导致崩溃。
struct CameraPreviewRepresentable: UIViewRepresentable {
    let publisher: RTMPPublisher
    var orientation: AVCaptureVideoOrientation = .portrait
    var mirrored: Bool = false
    var onTap: ((CGPoint) -> Void)?
    var onDoubleTap: (() -> Void)?

    final class Coordinator: NSObject {
        var onTap: ((CGPoint) -> Void)?
        var onDoubleTap: (() -> Void)?

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let location = gesture.location(in: view)
            guard view.bounds.width > 0, view.bounds.height > 0 else { return }
            onTap?(CGPoint(x: location.x / view.bounds.width, y: location.y / view.bounds.height))
        }

        @objc func handleDoubleTap() {
            onDoubleTap?()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView(frame: .zero)
        view.backgroundColor = .clear
        view.previewLayer.videoGravity = .resizeAspect
        context.coordinator.onTap = onTap
        context.coordinator.onDoubleTap = onDoubleTap
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.require(toFail: doubleTap)
        view.addGestureRecognizer(tap)
        view.bind(publisher: publisher)
        return view
    }

    func updateUIView(_ view: CameraPreviewUIView, context: Context) {
        view.bind(publisher: publisher)
        view.previewLayer.videoGravity = .resizeAspect
        if let connection = view.previewLayer.connection {
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
            // 新系统禁止在 automaticallyAdjustsVideoMirroring 为真时设置镜像，
            // 直接设置会抛 NSInvalidArgumentException 导致闪退，必须先关掉自动调整。
            if connection.isVideoMirroringSupported {
                if connection.automaticallyAdjustsVideoMirroring {
                    connection.automaticallyAdjustsVideoMirroring = false
                }
                connection.isVideoMirrored = mirrored
            }
        }
        context.coordinator.onTap = onTap
        context.coordinator.onDoubleTap = onDoubleTap
    }

    static func dismantleUIView(_ view: CameraPreviewUIView, coordinator: Coordinator) {
        view.previewLayer.session = nil
    }
}

final class CameraPreviewUIView: UIView {
    let previewLayer = AVCaptureVideoPreviewLayer()
    private weak var registeredPublisher: RTMPPublisher?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        layer.addSublayer(previewLayer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
    }

    func bind(publisher: RTMPPublisher) {
        let session = publisher.previewSession
        if previewLayer.session !== session {
            previewLayer.session = session
        }
        if registeredPublisher !== publisher {
            registeredPublisher = publisher
            publisher.registerPreviewLayer(previewLayer)
        }
    }
}
