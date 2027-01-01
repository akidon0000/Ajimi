import AppKit
import AVFoundation
import AXSimCore

/// 読み上げ文を Mac の声で読む（任意）。VoiceOver そのものの声ではない。
@MainActor
final class SpeechOutput {
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ utterance: Utterance, language: String?) {
        synthesizer.stopSpeaking(at: .immediate)
        let text = utterance.fullText.replacingOccurrences(of: "\n", with: "。 ")
        guard !text.isEmpty else { return }
        let speech = AVSpeechUtterance(string: text)
        let code = language ?? (utterance.language == .japanese ? "ja-JP" : "en-US")
        speech.voice = AVSpeechSynthesisVoice(language: code)
        speech.rate = AVSpeechUtteranceDefaultSpeechRate * 1.1
        synthesizer.speak(speech)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// 端まで来たときの音（VoiceOver の「ポン」の代わり）。
    func playBoundary() {
        NSSound.beep()
    }
}
