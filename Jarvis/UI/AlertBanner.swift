import SwiftUI

/// Breaking news and weather alerts, shown at the top of the board one at a
/// time until Brian dismisses them. There is no News tile.
struct AlertBanner: View {
    private var news: NewsStore { NewsStore.shared }

    var body: some View {
        let popups = news.popups
        if let popup = popups.first {
            let color = popup.severe || popup.id.hasPrefix("nws-") ? Theme.alert : Theme.warm
            HStack(spacing: 12) {
                Image(systemName: popup.id.hasPrefix("nws-") ? "exclamationmark.triangle" : "bolt.fill")
                    .font(.title3)
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(popup.label + (popups.count > 1 ? " · 1 of \(popups.count)" : ""))
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(color)
                    if let link = popup.link {
                        Link(destination: link) {
                            Text(popup.text).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(Theme.text)
                    } else {
                        Text(popup.text)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                    }
                }
                Spacer(minLength: 8)
                Button("Dismiss") {
                    withAnimation(.snappy) { news.dismiss(popup) }
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(Theme.text)
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .frame(minHeight: 52)
            .background(Color(hex: 0x2A1A1A), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 15, y: 10)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
        }
    }
}
