import SwiftUI

/// Breaking news and weather alerts, shown at the top of the board one at a
/// time until Brian dismisses them. There is no News tile.
struct AlertBanner: View {
    private var news: NewsStore { NewsStore.shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                .foregroundStyle(Theme.text)
                .glassEffect(.regular.interactive(), in: Capsule())
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .frame(minHeight: 52)
            .glassEffect(.regular.tint(color.opacity(0.25)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(color.opacity(0.7), lineWidth: 1))
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            .sensoryFeedback(.warning, trigger: popup.id)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

/// The round glass bell at the top of the board. A dot shows while an alert
/// is waiting; tapping lists every alert in effect now, dismissed ones too.
struct AlertBell: View {
    private var news: NewsStore { NewsStore.shared }
    @State private var showing = false

    var body: some View {
        let waiting = news.popups.count
        Button { showing = true } label: {
            Image(systemName: waiting > 0 ? "bell.badge.fill" : "bell.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(waiting > 0 ? Theme.alert : Theme.text, Theme.text)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .jarvisGlass(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(waiting > 0 ? "Alerts, \(waiting) new" : "Alerts")
        .popover(isPresented: $showing) {
            AlertList()
                .frame(minWidth: 320, idealWidth: 380, minHeight: 160)
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.medium, .large])
        }
    }
}

private struct AlertList: View {
    private var news: NewsStore { NewsStore.shared }

    var body: some View {
        let items = news.current
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Alerts")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.text)
                if items.isEmpty {
                    Text("No weather alerts for Delaware County and no breaking news right now.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                ForEach(items, id: \.id) { popup in
                    let color = popup.severe || popup.id.hasPrefix("nws-") ? Theme.alert : Theme.warm
                    VStack(alignment: .leading, spacing: 4) {
                        Text(popup.label)
                            .font(.caption2.weight(.bold))
                            .tracking(0.8)
                            .foregroundStyle(color)
                        if let link = popup.link {
                            Link(popup.text, destination: link)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                        } else {
                            Text(popup.text)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background { TileSurface().clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                }
            }
            .padding(20)
        }
    }
}
