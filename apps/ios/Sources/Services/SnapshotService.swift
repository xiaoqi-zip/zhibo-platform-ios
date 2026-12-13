import Photos
import UIKit

/// 截图：截取预览窗口区域，保存到系统相册与 App 文档目录。
enum SnapshotService {
    static func capture(previewFrame: CGRect?) -> UIImage? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) else { return nil }
        let renderer = UIGraphicsImageRenderer(size: window.bounds.size)
        let full = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let previewFrame, let cg = full.cgImage else { return full }
        let scale = window.screen.scale
        let cropRect = CGRect(
            x: previewFrame.minX * scale,
            y: previewFrame.minY * scale,
            width: previewFrame.width * scale,
            height: previewFrame.height * scale
        ).intersection(CGRect(origin: .zero, size: CGSize(width: cg.width, height: cg.height)))
        guard !cropRect.isEmpty, let cropped = cg.cropping(to: cropRect) else { return full }
        return UIImage(cgImage: cropped, scale: scale, orientation: .up)
    }

    /// 只写系统相册，不再额外存 Documents，避免截图文件无限累积占用空间。
    /// 写入是异步的，用回调告知真实结果，不能在失败时谎报成功。
    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        } completionHandler: { success, _ in
            DispatchQueue.main.async { completion(success) }
        }
    }
}
