import AVFoundation
import Foundation

/// 本地系统 TTS 播报（走本机扬声器，不注入推流音频管线）。
final class SpeechService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechService()

    @Published var isSpeaking = false
    @Published var rate: Float = 0.5
    @Published var language = "zh-CN"

    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    var availableVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") }
    }

    func speak(_ text: String, rate overrideRate: Float? = nil) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: content)
        utterance.rate = overrideRate ?? rate
        if let voice = AVSpeechSynthesisVoice(language: language) {
            utterance.voice = voice
        }
        synth.speak(utterance)
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        publishSpeaking(true)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        publishSpeaking(false)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        publishSpeaking(false)
    }

    /// 代理回调线程不确定，统一回到主线程再改 @Published，避免后台发布导致界面异常。
    private func publishSpeaking(_ value: Bool) {
        if Thread.isMainThread {
            isSpeaking = value
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.isSpeaking = value
            }
        }
    }
}
