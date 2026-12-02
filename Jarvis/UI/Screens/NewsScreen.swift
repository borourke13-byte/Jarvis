import SwiftUI

struct AlertLine: View {
    let alert: WeatherAlert

    var body: some View {
        Label(alert.headline, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(alert.severity == "Extreme" || alert.severity == "Severe" ? Theme.alert : Theme.warm)
            .lineLimit(2)
    }
}

struct NewsTile: View {
    @Environment(\.tileSize) private var size
    private var news: NewsStore { NewsStore.shared }

    var body: some View {
        let headlines = NewsSources.feeds.flatMap { news.items[$0.section]?.prefix(size.width >= 3 ? 3 : 2) ?? [] }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(news.alerts.prefix(2)) { AlertLine(alert: $0) }
            if headlines.isEmpty {
                QuietTile(text: news.updated == nil ? "Loading the news…" : "The news couldn't be loaded")
            }
            ForEach(headlines.prefix(max(3, size.height * 5))) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.source)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 84, alignment: .leading)
                        .lineLimit(1)
                    Text(item.title)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await news.refresh()
                try? await Task.sleep(nanoseconds: 600 * 1_000_000_000)
            }
        }
    }
}

struct NewsScreen: View {
    private var news: NewsStore { NewsStore.shared }

    var body: some View {
        SectionTitle(text: "Weather alerts")
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                if news.alertsFailed {
                    Text("The National Weather Service couldn't be reached.").foregroundStyle(Theme.secondary)
                } else if news.updated == nil {
                    Text("Checking…").foregroundStyle(Theme.secondary)
                } else if news.alerts.isEmpty {
                    Text("No weather alerts for Delaware County right now.").foregroundStyle(Theme.secondary)
                }
                ForEach(news.alerts) { alert in
                    VStack(alignment: .leading, spacing: 2) {
                        AlertLine(alert: alert)
                        if let ends = alert.ends {
                            Text("Until \(ends.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
        ForEach(NewsSources.feeds, id: \.self) { feed in
            SectionTitle(text: "\(feed.section) · \(feed.name)")
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    if news.failed.contains(feed.section) {
                        Text("\(feed.name) couldn't be loaded just now.").foregroundStyle(Theme.secondary)
                    }
                    ForEach((news.items[feed.section] ?? []).prefix(12)) { item in
                        HeadlineRow(item: item)
                    }
                }
            }
        }
        Text("From \(NewsSources.feeds.map(\.name).joined(separator: ", ")) and the National Weather Service. Tap a headline to read it.")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .task { await news.refresh(force: true) }
    }
}

struct HeadlineRow: View {
    let item: NewsItem

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(item.title)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.leading)
            if let published = item.published {
                Text(published.relativeText).font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let link = item.link {
            Link(destination: link) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}
