import SwiftUI

/// The bar at the bottom: type a request, see Jarvis's last reply.
/// Talking out loud comes in stage three; for now the microphone is shown but off.
struct JarvisBar: View {
    @Environment(HubStore.self) private var hub
    @State private var text = ""
    @State private var sending = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reply = hub.lastReply {
                Text("“\(reply)”")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(3)
                    .padding(.horizontal, 4)
            }
            // Choices from Jarvis's last question: tap one to answer.
            if !hub.replyOptions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(hub.replyOptions, id: \.self) { option in
                            Button(option) { answer(option) }
                                .buttonStyle(.plain)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .glassEffect(.regular.tint(Theme.accent.opacity(0.35)).interactive(), in: Capsule())
                                .foregroundStyle(Theme.text)
                                .disabled(sending)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
            HStack(spacing: 12) {
                #if os(iOS)
                if focused {
                    // Puts the on-screen keyboard away.
                    Button { focused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.interactive(), in: Circle())
                            .foregroundStyle(Theme.text)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide keyboard")
                } else {
                    micPlaceholder
                }
                #else
                micPlaceholder
                #endif
                TextField("Ask Jarvis, for example “turn off the basement TV”", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .foregroundStyle(Theme.text)
                    .disabled(hub.status != .connected)
                Button(action: send) {
                    Image(systemName: sending ? "ellipsis" : "arrow.up")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .foregroundStyle(.white)
                        .glassEffect(.regular.tint(Theme.accent).interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(text.isEmpty || sending || hub.status != .connected)
                .accessibilityLabel("Send to Jarvis")
            }
        }
        #if os(iOS)
        // On iPhone it floats above the tab bar as a glass panel.
        .padding(12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        #else
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
        #endif
    }

    private var micPlaceholder: some View {
        Image(systemName: "mic.slash")
            .font(.title3)
            .frame(width: 44, height: 44)
            .glassEffect(.regular, in: Circle())
            .foregroundStyle(Theme.secondary)
            .accessibilityLabel("Voice arrives in a later version")
            .help("Voice arrives in a later version")
    }

    private func answer(_ option: String) {
        sending = true
        Task {
            await hub.ask(option)
            sending = false
        }
    }

    private func send() {
        let request = text
        guard !request.isEmpty else { return }
        text = ""
        focused = false
        sending = true
        Task {
            await hub.ask(request)
            sending = false
        }
    }
}
