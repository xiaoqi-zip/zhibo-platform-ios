import CoreImage
import CoreMedia
import HaishinKit
import UIKit

struct VideoAppearanceConfiguration: Equatable {
    var brightness: Double = 0
    var contrast: Double = 1
    var saturation: Double = 1
    var watermarkEnabled = false
}

final class LiveVideoEffect: VideoEffect {
    private let lock = NSLock()
    private var appearance = VideoAppearanceConfiguration()
    private lazy var watermarkImage: CIImage? = Self.makeWatermarkImage()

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

        guard current.watermarkEnabled, let watermarkImage else { return output }
        let targetWidth = max(120, output.extent.width * 0.24)
        let scale = targetWidth / watermarkImage.extent.width
        let margin = output.extent.width * 0.035
        let transform = CGAffineTransform(translationX: output.extent.maxX - targetWidth - margin, y: output.extent.minY + margin)
            .scaledBy(x: scale, y: scale)
        let positionedWatermark = watermarkImage.transformed(by: transform)
        return positionedWatermark.composited(over: output).cropped(to: output.extent)
    }

    private static func makeWatermarkImage() -> CIImage? {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 104))
        let image = renderer.image { _ in
            UIColor(red: 0.04, green: 0.08, blue: 0.14, alpha: 0.72).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 360, height: 104), cornerRadius: 22).fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 52),
                .foregroundColor: UIColor.white
            ]
            NSAttributedString(string: "智播平台", attributes: attributes).draw(at: CGPoint(x: 46, y: 20))
        }
        guard let cgImage = image.cgImage else { return nil }
        return CIImage(cgImage: cgImage)
    }
}
