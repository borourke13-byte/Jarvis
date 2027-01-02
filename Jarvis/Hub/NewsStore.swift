import Foundation
import Observation

/// One headline from a news feed.
struct NewsItem: Identifiable, Hashable {
    let id: String
    let title: String
    let link: URL?
    let published: Date?
    let source: String
}

/// A National Weather Service alert for the house.
struct WeatherAlert: Identifiable, Hashable {
    let id: String
    let event: String
    let headline: String
    let severity: String
    let ends: Date?
}

/// Something that pops up at the top of the board until it's dismissed.
struct Popup: Identifiable, Hashable {
    let id: String
    let label: String
    let text: String
    let severe: Bool
    let link: URL?
}

/// News sources Brian picked (2026-12-01): Fox News for national, FOX 28
/// (WTTE) for Columbus, Fox Business for markets, and the National Weather
/// Service for alerts. Each feed was checked to load before it was added.
enum NewsSources {
    struct Feed: Hashable {
        let name: String
        let section: String
        let url: URL
    }

    static let feeds: [Feed] = [
        Feed(name: "Fox News", section: "National", url: URL(string: "https://moxie.foxnews.com/google-publisher/latest.xml")!),
        Feed(name: "FOX 28", section: "Columbus", url: URL(string: "https://myfox28columbus.com/news/local.rss")!),
        Feed(name: "Fox Business", section: "Business", url: URL(string: "https://moxie.foxbusiness.com/google-publisher/markets.xml")!),
    ]

    /// Weather alerts are asked for the whole state, then kept only when they
    /// cover the house's county, so the house's position is never sent out.
    /// Powell is in Delaware County, Ohio (county code 039041).
    static let alertsURL = URL(string: "https://api.weather.gov/alerts/active?area=OH")!
    static let homeCounty = "039041"

    /// Sent with every request. Generic on purpose: no personal details.
    static let userAgent = "Jarvis/1.0 (personal home dashboard)"
}

@Observable
@MainActor
final class NewsStore {
    static let shared = NewsStore()

    private(set) var items: [String: [NewsItem]] = [:]
    private(set) var failed: Set<String> = []
    private(set) var alerts: [WeatherAlert] = []
    private(set) var alertsFailed = false
    private(set) var updated: Date?
    @ObservationIgnored private var loading = false

    /// Alerts and stories Brian has dismissed, kept so they don't come back.
    private(set) var dismissed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "dismissedAlerts") ?? [])

    /// What pops up at the top of the board: weather alerts for the county
    /// first, then breaking stories from the last three hours. The feeds don't
    /// mark stories as breaking, so a story counts when its headline says so.
    var popups: [Popup] { current.filter { !dismissed.contains($0.id) } }

    /// Every alert and breaking story in effect now, dismissed or not (the
    /// bell's list).
    var current: [Popup] {
        let weather = alerts.map {
            Popup(id: "nws-\($0.id)", label: "WEATHER · NWS", text: $0.headline,
                  severe: $0.severity == "Extreme" || $0.severity == "Severe", link: nil)
        }
        let cutoff = Date().addingTimeInterval(-3 * 3600)
        let breaking = NewsSources.feeds.flatMap { items[$0.section] ?? [] }
            .filter { $0.title.uppercased().hasPrefix("BREAKING") && ($0.published ?? .distantPast) > cutoff }
            .map { item in
                Popup(id: "news-\(item.id)", label: "BREAKING · \(item.source.uppercased())",
                      text: Self.withoutBreakingPrefix(item.title), severe: false, link: item.link)
            }
        return weather + breaking
    }

    func dismiss(_ popup: Popup) {
        dismissed.insert(popup.id)
        // Keep the list from growing forever: only the latest few hundred.
        UserDefaults.standard.set(Array(dismissed.suffix(300)), forKey: "dismissedAlerts")
    }

    private static func withoutBreakingPrefix(_ title: String) -> String {
        var text = title
        if text.uppercased().hasPrefix("BREAKING NEWS") { text.removeFirst(13) }
        else if text.uppercased().hasPrefix("BREAKING") { text.removeFirst(8) }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " :-–—|"))
    }

    /// Refreshes at most every five minutes unless forced.
    func refresh(force: Bool = false) async {
        if loading { return }
        if !force, let updated, Date().timeIntervalSince(updated) < 300 { return }
        loading = true
        defer { loading = false }
        for feed in NewsSources.feeds {
            if let data = await get(feed.url) {
                items[feed.section] = RSSReader.items(from: data, source: feed.name)
                failed.remove(feed.section)
            } else {
                failed.insert(feed.section)
            }
        }
        if let data = await get(NewsSources.alertsURL, accept: "application/geo+json"),
           let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
            alerts = (json["features"]?.array ?? []).compactMap { feature in
                let p = feature["properties"]
                let counties = (p?["geocode"]?["SAME"]?.array ?? []).compactMap { $0.string }
                guard counties.contains(NewsSources.homeCounty),
                      let event = p?["event"]?.string else { return nil }
                return WeatherAlert(
                    id: p?["id"]?.string ?? UUID().uuidString,
                    event: event,
                    headline: p?["headline"]?.string ?? event,
                    severity: p?["severity"]?.string ?? "",
                    ends: (p?["ends"]?.string ?? p?["expires"]?.string).flatMap { ISO8601DateFormatter().date(from: $0) }
                )
            }
            alertsFailed = false
        } else {
            alertsFailed = true
        }
        updated = Date()
    }

    private func get(_ url: URL, accept: String? = nil) async -> Data? {
        var request = URLRequest(url: url)
        request.setValue(NewsSources.userAgent, forHTTPHeaderField: "User-Agent")
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// Reads the items of an RSS 2.0 feed.
final class RSSReader: NSObject, XMLParserDelegate {
    private var result: [NewsItem] = []
    private var current: [String: String] = [:]
    private var text = ""
    private var inItem = false
    private let source: String

    private init(source: String) { self.source = source }

    static func items(from data: Data, source: String) -> [NewsItem] {
        let reader = RSSReader(source: source)
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return reader.result
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" { inItem = true; current = [:] }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        text += String(decoding: block, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if inItem, ["title", "link", "pubDate", "guid"].contains(name), current[name] == nil {
            current[name] = value
        }
        if name == "item" {
            inItem = false
            if let title = current["title"], !title.isEmpty {
                result.append(NewsItem(
                    id: current["guid"] ?? current["link"] ?? title,
                    title: title,
                    link: current["link"].flatMap(URL.init(string:)),
                    published: current["pubDate"].flatMap(Self.date),
                    source: source
                ))
            }
        }
        text = ""
    }

    private static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
