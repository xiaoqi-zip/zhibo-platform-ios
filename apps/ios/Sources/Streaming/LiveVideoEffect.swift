import CoreImage
import CoreMedia
import HaishinKit
import UIKit

struct VideoAppearanceConfiguration: Equatable {
    var brightness: Double = 0
    var contrast: Double = 1
    var saturation: Double = 1
    var watermarkEnabled = false
    var watermarkText = "知栖智播"
}

final class LiveVideoEffect: VideoEffect {
    private let lock = NSLock()
    private var appearance = VideoAppearanceConfiguration()
    private var watermarkCache: (text: String, image: CIImage)?

    func update(_ appearance: VideoAppearanceConfiguration) {
        lock.lock()
        self.appearance = appearance
        lock.unlock()
    }

    override func execute(_ image: CIImage, info: CMSampleBuffer?) -> CIImage {
        lock.lock()
        let current = appearance
        lock.unlock()

        var output = image
        if current.brightness != 0 || current.contrast != 1 || current.saturation != 1,
           let filter = CIFilter(name: "CIColorControls") {
            filter.setValue(output, forKey: kCIInputImageKey)
            filter.setValue(current.brightness, forKey: kCIInputBrightnessKey)
            filter.setValue(current.contrast, forKey: kCIInputContrastKey)
            filter.setValue(current.saturation, forKey: kCIInputSaturationKey)
            output = filter.outputImage ?? output
        }

        guard current.watermarkEnabled, let watermarkImage = watermarkImage(for: current.watermarkText) else { return output }
        let targetWidth = max(120, output.extent.width * 0.24)
        let scale = targetWidth / watermarkImage.extent.width
        let margin = output.extent.width * 0.035
        let transform = CGAffineTransform(translationX: output.extent.maxX - targetWidth - margin, y: output.extent.minY + margin)
            .scaledBy(x: scale, y: scale)
        let positionedWatermark = watermarkImage.transformed(by: transform)
        return positionedWatermark.composited(over: output).cropped(to: output.extent)
    }

    /// 水印图片按文字内容缓存，切换文字时重新绘制。
    private func watermarkImage(for text: String) -> CIImage? {
        lock.lock()
        let cached = watermarkCache
        lock.unlock()
        if let cached, cached.text == text {
            return cached.image
        }
        guard let image = Self.makeWatermarkImage(text: text) else { return nil }
        lock.lock()
        watermarkCache = (text, image)
        lock.unlock()
        return image
    }

    private static func makeWatermarkImage(text: String) -> CIImage? {
        let content = text.isEmpty ? "知栖智播" : text
        let font = UIFont.boldSystemFont(ofSize: 52)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let textSize = (content as NSString).size(withAttributes: attributes)
        let renderSize = CGSize(width: ceil(textSize.width) + 46, height: 104)
        let renderer = UIGraphicsImageRenderer(size: renderSize)
        let image = renderer.image { _ in
            UIColor(red: 0.04, green: 0.08, blue: 0.14, alpha: 0.72).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: renderSize), cornerRadius: 22).fill()
            (content as NSString).draw(at: CGPoint(x: 23, y: 26), withAttributes: attributes)
        }
        guard let cgImage = image.cgImage else { return nil }
        return CIImage(cgImage: cgImage)
    }
}
