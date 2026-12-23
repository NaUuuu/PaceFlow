import Foundation
import AVFoundation

@MainActor
final class VoiceAnnouncer: NSObject {
    private let synthesizer = AVSpeechSynthesizer()
    private var sessionConfigured = false

    override init() {
        super.init()
        synthesizer.usesApplicationAudioSession = true
        synthesizer.delegate = self
    }

    /// Configures AVAudioSession to mix cleanly with background music (Apple Music, QQ音乐, 网易云音乐)
    /// WITHOUT `.duckOthers`, WITHOUT `.interruptSpokenAudioAndMixWithOthers`, and using `.default` mode
    /// so iOS never lowers background music volume.
    private func prepareAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])
            sessionConfigured = true
        } catch {
            sessionConfigured = false
        }
    }

    func announceKilometer(km: Int, splitPace: Double, totalDuration: TimeInterval, volume: Double) {
        let paceText = Formatters.spokenPace(splitPace)
        let durationText = Formatters.spokenDuration(totalDuration)
        let text = "已完成\(km)公里，最近一公里配速\(paceText)，总用时\(durationText)。"
        speak(text, volume: volume)
    }

    func speakSample(volume: Double) {
        let text = "试听播报：已完成3公里，最近一公里配速5分20秒，总用时16分钟。"
        speak(text, volume: volume)
    }

    func speak(_ text: String, volume: Double) {
        prepareAudioSession()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.volume = Float(min(max(volume, 0.0), 1.0))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        utterance.pitchMultiplier = 1.0
        utterance.preUtteranceDelay = 0.05
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }
}

extension VoiceAnnouncer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Keep session passive without triggering duck/unduck transitions on other music apps.
    }
}
