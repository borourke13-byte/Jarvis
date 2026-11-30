import SwiftUI

/// The full screen behind each tile.
struct AreaScreen: View {
    let area: Area

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                #if os(macOS)
                Label(area.title, systemImage: area.symbol)
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .padding(.bottom, 4)
                #endif
                screen
            }
            .padding(20)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.ground)
    }

    @ViewBuilder
    private var screen: some View {
        switch area {
        case .climate: ClimateScreen()
        case .security: SecurityScreen()
        case .lights: LightsScreen()
        case .weather: WeatherScreen()
        case .cameras: CamerasScreen()
        case .media: MediaScreen()
        case .sprinklers:
            NotConnectedNote(
                title: "Rain Bird isn't connected yet",
                detail: "Once the sprinkler controller is hooked up to the hub, its zones (about 8) will appear here with start and stop buttons."
            )
        case .calendar: CalendarScreen()
        case .cars:
            NotConnectedNote(
                title: "The Ram and the Mercedes aren't connected yet",
                detail: "They can be added once Ram Connect and Mercedes me connect are active. Lock and unlock will be plain buttons, as you decided."
            )
        case .family: FamilyScreen()
        case .news:
            NotConnectedNote(
                title: "No news source chosen yet",
                detail: "National headlines, Columbus news, business and markets, and severe weather alerts will appear here once a source is picked."
            )
        case .more:
            NotConnectedNote(
                title: "Garage door, fridge and stove",
                detail: "You chose to decide on these later: the garage needs an add-on board, and Samsung charges $4.99 a month for outside access."
            )
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Theme.secondary)
            .padding(.top, 6)
    }
}

struct WaitingNote: View {
    @Environment(HubStore.self) private var hub
    let empty: String

    var body: some View {
        Panel {
            Text(hub.hasLoaded ? empty : "Waiting for the hub…")
                .foregroundStyle(Theme.secondary)
        }
    }
}
