import AVFoundation
import HaishinKit
import SwiftUI
import UIKit

struct HKViewRepresentable: UIViewRepresentable {
    let stream: RTMPStream
    var orientation: AVCaptureVideoOrientation = .portrait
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

    func makeUIView(context: Context) -> HKView {
        let view = HKView(frame: .zero)
        view.backgroundColor = .black
        view.videoGravity = .resizeAspect
        view.attachStream(stream)
        view.videoOrientation = orientation
        context.coordinator.attachedStream = stream
        context.coordinator.onTap = onTap
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: HKView, context: Context) {
        if context.coordinator.attachedStream !== stream {
            view.attachStream(stream)
            context.coordinator.attachedStream = stream
        }
        view.videoGravity = .resizeAspect
        view.videoOrientation = orientation
        context.coordinator.onTap = onTap
    }

    static func dismantleUIView(_ view: HKView, coordinator: Coordinator) {
        view.attachStream(nil)
        coordinator.attachedStream = nil
    }
}
