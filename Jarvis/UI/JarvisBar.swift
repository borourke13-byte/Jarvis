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
                    .lineLimit(2)
                    .padding(.horizontal, 4)
            }
            HStack(spacing: 12) {
                Image(systemName: "mic.slash")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .background(Theme.raised, in: Circle())
                    .foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Voice arrives in a later version")
                    .help("Voice arrives in a later version")
                TextField("Ask Jarvis, for example “turn off the basement TV”", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Theme.raised, in: Capsule())
                    .foregroundStyle(Theme.text)
                    .disabled(hub.status != .connected)
                Button(action: send) {
                    Image(systemName: sending ? "ellipsis" : "arrow.up")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .background(Theme.accent, in: Circle())
                        .foregroundStyle(Theme.ground)
                }
                .buttonStyle(.plain)
                .disabled(text.isEmpty || sending || hub.status != .connected)
                .accessibilityLabel("Send to Jarvis")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.tile)
    }

    private func send() {
        let request = text
        guard !request.isEmpty else { return }
        text = ""
        sending = true
        Task {
            await hub.ask(request)
            sending = false
        }
    }
}
