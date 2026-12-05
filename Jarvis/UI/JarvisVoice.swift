import AVFoundation
import SwiftUI

/// The words at the top of the board, shared so the spoken greeting matches.
@MainActor
enum Greeting {
    static func parts(hub: HubStore, chosenName: String) -> (opening: String, name: String?) {
        let hour = Calendar.current.component(.hour, from: Date())
        let opening = hour < 12 ? "Good morning" : (hour < 17 ? "Good afternoon" : "Good evening")
        let chosen = chosenName.trimmingCharacters(in: .whitespaces)
        if !chosen.isEmpty { return (opening, chosen) }
        #if os(macOS)
        // The name on this Mac's user account, which is the person's own name.
        if let name = NSFullUserName().split(separator: " ").first, !name.isEmpty {
            return (opening, String(name))
        }
        #endif
        if let name = hub.userName?.split(separator: " ").first {
            return (opening, String(name))
        }
        return (opening, nil)
    }

    static func text(hub: HubStore, chosenName: String) -> String {
        let (opening, name) = parts(hub: hub, chosenName: chosenName)
        return name.map { "\(opening), \($0)" } ?? opening
    }

    /// How names are said, in the phonetic alphabet, where the built-in
    /// voices get them wrong.
    static let pronunciations: [String: String] = [
        "brian": "ˈbɹaɪən",
    ]

    /// The greeting as spoken: no comma, so there's no pause before the name,
    /// and the name said the way the person asked for.
    static func spoken(hub: HubStore, chosenName: String, sayNameAs: String) -> NSAttributedString {
        let (opening, name) = parts(hub: hub, chosenName: chosenName)
        let line = NSMutableAttributedString(string: opening)
        guard let name else {
            line.append(NSAttributedString(string: "."))
            return line
        }
        line.append(NSAttributedString(string: " "))
        let respelled = sayNameAs.trimmingCharacters(in: .whitespaces)
        if !respelled.isEmpty {
            line.append(NSAttributedString(string: respelled))
        } else if let ipa = pronunciations[name.lowercased()] {
            line.append(NSAttributedString(string: name, attributes: [
                NSAttributedString.Key(AVSpeechSynthesisIPANotationAttribute): ipa,
            ]))
        } else {
            line.append(NSAttributedString(string: name))
        }
        line.append(NSAttributedString(string: "."))
        return line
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

    func say(_ text: NSAttributedString) {
        let utterance = AVSpeechUtterance(attributedString: text)
        utterance.voice = Self.voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.95
        utterance.pitchMultiplier = 0.95
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
    }

    /// Says the board's greeting once each time the app opens.
    func greetOnce(_ text: NSAttributedString) {
        guard !greeted else { return }
        greeted = true
        say(text)
    }
}
