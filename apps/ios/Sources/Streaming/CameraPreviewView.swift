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

    var summary: String {
        lock.lock()
        defer { lock.unlock() }
        return connected ? "已建立（\(reason)）" : reason
    }
}

/// 直接绑定 AVCaptureSession 的预览视图。
/// 除了依赖系统自动创建连接，还会在拿不到连接时手工补一条预览连接：
/// 采集输入若是以 addInputWithNoConnections 方式加入（HaishinKit 在 iOS 13+ 上就是这样做的），
/// 系统不会再为预览层自动建连接，表现就是“权限已给、会话在跑、画面全黑”。
struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession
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
        view.bind(session: session)
        return view
    }

    func updateUIView(_ view: CameraPreviewUIView, context: Context) {
        view.bind(session: session)
        view.previewLayer.videoGravity = .resizeAspect
        if let connection = view.previewLayer.connection {
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = mirrored
            }
        } else {
            view.refreshConnectionState()
        }
        context.coordinator.onTap = onTap
        context.coordinator.onDoubleTap = onDoubleTap
    }

    static func dismantleUIView(_ view: CameraPreviewUIView, coordinator: Coordinator) {
        view.bind(session: nil)
    }
}

final class CameraPreviewUIView: UIView {
    let previewLayer = AVCaptureVideoPreviewLayer()
    private var retryWorkItem: DispatchWorkItem?
    private var isChecking = false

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

    func bind(session: AVCaptureSession?) {
        if previewLayer.session !== session {
            previewLayer.session = session
            scheduleConnectionCheck(retry: 3)
            return
        }
        guard session != nil else {
            CameraPreviewSignal.shared.update(connected: false, reason: "未绑定会话")
            return
        }
        // 视图每秒刷新时不要重复补连接，只在仍然没有连接时重试。
        if previewLayer.connection == nil, !isChecking {
            scheduleConnectionCheck(retry: 2)
        }
    }

    /// 会话刚挂上时输入可能还没加入，稍等后检查连接是否建立。
    private func scheduleConnectionCheck(retry: Int) {
        guard !isChecking else { return }
        isChecking = true
        retryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isChecking = false
            self.ensureConnection(retry: retry)
        }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func refreshConnectionState() {
        if previewLayer.connection != nil {
            CameraPreviewSignal.shared.update(connected: true, reason: "系统自动连接")
        } else {
            CameraPreviewSignal.shared.update(connected: false, reason: "预览层暂无连接")
        }
    }

    private func ensureConnection(retry: Int) {
        guard let session = previewLayer.session else { return }
        if previewLayer.connection != nil {
            CameraPreviewSignal.shared.update(connected: true, reason: "系统自动连接")
            return
        }
        guard let deviceInput = session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first,
              let port = deviceInput.ports.first(where: { $0.mediaType == .video }) else {
            // 输入还没加入，再等一轮。
            if retry > 0 {
                scheduleConnectionCheck(retry: retry - 1)
            } else {
                CameraPreviewSignal.shared.update(connected: false, reason: "会话里没有视频输入")
            }
            return
        }

        let connection: AVCaptureConnection? = AVCaptureConnection(inputPorts: [port], videoPreviewLayer: previewLayer)
        if let connection {
            session.beginConfiguration()
            if session.canAddConnection(connection) {
                session.addConnection(connection)
            }
            session.commitConfiguration()
        }

        if previewLayer.connection != nil {
            CameraPreviewSignal.shared.update(connected: true, reason: "已手工补连接")
        } else if retry > 0 {
            CameraPreviewSignal.shared.update(connected: false, reason: "补连接重试中")
            scheduleConnectionCheck(retry: retry - 1)
        } else {
            CameraPreviewSignal.shared.update(connected: false, reason: "预览层拿不到连接")
        }
    }
}
