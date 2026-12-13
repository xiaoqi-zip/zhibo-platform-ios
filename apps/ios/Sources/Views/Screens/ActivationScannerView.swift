import AVFoundation
import AudioToolbox
import SwiftUI
import UIKit

struct ActivationScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onCode: (String) -> Void
    let onError: (String) -> Void

    var body: some View {
        ZStack {
            ActivationQRScanner(onCode: {
                dismiss()
                onCode($0)
            }, onError: {
                dismiss()
                onError($0)
            })
            .ignoresSafeArea()

            VStack {
                HStack {
                    Text("扫描电脑后台的授权二维码")
                        .font(.headline)
                    Spacer()
                    Button("取消") { dismiss() }
                        .padding(8)
                }
                .padding()
                .background(.black.opacity(0.45))
                Spacer()
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(AppTheme.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [18, 10]))
                    .frame(width: 250, height: 250)
                Spacer()
                Text("二维码已包含服务器地址和密钥，扫到后自动激活")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding()
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(.bottom, 28)
            }
            .foregroundStyle(.white)
        }
        .background(.black)
    }
}

private struct ActivationQRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> ActivationScannerController {
        let controller = ActivationScannerController()
        controller.onCode = onCode
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: ActivationScannerController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: ActivationScannerController, coordinator: ()) {
        uiViewController.stop()
    }
}

private final class ActivationScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.qicheng.zhibo.activation-scanner")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var configured = false
    private var didScan = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        previewLayer = preview
        checkPermissionAndConfigure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        if let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [session, configured] in
            if configured && !session.isRunning { session.startRunning() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stop()
    }

    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { self.configureSession() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        self.sessionQueue.async { self.configureSession() }
                    } else {
                        self.onError?("未获得相机权限，请到系统设置中允许相机，或改用手动输入")
                    }
                }
            }
        default:
            onError?("未获得相机权限，请到系统设置中允许相机，或改用手动输入")
        }
    }

    private func configureSession() {
        guard !configured else {
            if !session.isRunning { session.startRunning() }
            return
        }
        do {
            guard let camera = AVCaptureDevice.default(for: .video) else {
                DispatchQueue.main.async { self.onError?("没有找到可用相机，请改用手动输入") }
                return
            }
            let input = try AVCaptureDeviceInput(device: camera)
            let output = AVCaptureMetadataOutput()
            session.beginConfiguration()
            guard session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration()
                DispatchQueue.main.async { self.onError?("相机无法启动，请改用手动输入") }
                return
            }
            session.addInput(input)
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            output.metadataObjectTypes = [.qr]
            session.commitConfiguration()
            configured = true
            didScan = false
            session.startRunning()
        } catch {
            DispatchQueue.main.async { self.onError?("相机无法启动，请改用手动输入") }
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didScan,
              let object = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first,
              object.type == .qr,
              let value = object.stringValue, !value.isEmpty else { return }
        didScan = true
        AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
        onCode?(value)
    }
}
