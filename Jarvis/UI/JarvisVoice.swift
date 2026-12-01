import AVFoundation
import SwiftUI

/// The words at the top of the board, shared so the spoken greeting matches.
@MainActor
enum Greeting {
    static func text(hub: HubStore, chosenName: String) -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : (hour < 17 ? "Good afternoon" : "Good evening")
        let chosen = chosenName.trimmingCharacters(in: .whitespaces)
        if !chosen.isEmpty { return "\(part), \(chosen)" }
        #if os(macOS)
        // The name on this Mac's user account, which is the person's own name.
        if let name = NSFullUserName().split(separator: " ").first, !name.isEmpty {
            return "\(part), \(name)"
        }
        #endif
        if let name = hub.userName?.split(separator: " ").first {
            return "\(part), \(name)"
        }
        return part
    }
}

/// Jarvis speaking. Until the real Jarvis voice is made (stage three), this
/// uses the best British English male voice installed on the device.
@MainActor
final class JarvisVoice {
    static let shared = JarvisVoice()

    private let synthesizer = AVSpeechSynthesizer()
    private var greeted = false

    /// The voice used: British English, male if one is installed, highest
    /// quality first (premium, then enhanced, then the standard voice).
    static var voice: AVSpeechSynthesisVoice? {
        let british = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-GB" }
        let ranked = british.sorted { a, b in
            if (a.gender == .male) != (b.gender == .male) { return a.gender == .male }
            return a.quality.rawValue > b.quality.rawValue
        }
        return ranked.first ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    func say(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.95
        utterance.pitchMultiplier = 0.95
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
    }

    /// Says the board's greeting once each time the app opens.
    func greetOnce(_ text: String) {
        guard !greeted else { return }
        greeted = true
        say(text + ".")
    }
}
