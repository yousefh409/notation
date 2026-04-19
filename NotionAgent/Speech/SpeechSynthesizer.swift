import Foundation
import AVFoundation

/// Text-to-speech wrapper around `AVSpeechSynthesizer`. Used by the `speak` tool
/// so the agent can reply out loud for questions ("how many bullets are on my
/// daily page?") without the user having to read a toast.
final class SpeechSynthesizer {
    static let shared = SpeechSynthesizer()

    // Held at instance scope — if we let the synthesizer be deallocated mid-speech,
    // playback cuts off immediately.
    private let synth = AVSpeechSynthesizer()

    /// Speak `text` aloud. Stops anything currently speaking so overlapping calls
    /// don't stack. No-op for empty/whitespace text.
    func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: trimmed)
        // Use the user's default locale — picks up downloaded premium voices on macOS.
        utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.speak(utterance)
    }

    /// Stop any current utterance. Safe to call when idle.
    func stop() {
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }
    }
}
