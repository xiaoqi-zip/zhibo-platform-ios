import AVFoundation

struct PermissionService {
    static func requestCameraAndMicrophone() async -> (camera: Bool, microphone: Bool) {
        async let camera = request(.video)
        async let microphone = request(.audio)
        return await (camera, microphone)
    }

    /// 只请求相机，避免麦克风未授权时连预览都起不来。
    static func requestCamera() async -> Bool {
        await request(.video)
    }

    static func requestMicrophone() async -> Bool {
        await request(.audio)
    }

    static func status(for mediaType: AVMediaType) -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: mediaType)
    }

    static func describe(_ mediaType: AVMediaType) -> String {
        switch status(for: mediaType) {
        case .authorized: return "已授权"
        case .denied: return "已拒绝"
        case .restricted: return "受限制"
        case .notDetermined: return "未询问"
        @unknown default: return "未知"
        }
    }

    private static func request(_ mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: mediaType) { granted in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}
