import SwiftUI

/// The gas range (Samsung, through the community LocalThings connector on the
/// hub, no cloud). The hub can read it, end a bake ("Stop") and switch its
/// lamp. Burners can only be watched: nothing here or on the hub can light one
/// or turn one off, and Jarvis deliberately has no way to start the oven.
@MainActor
struct Stove {
    nonisolated static let platform = "localthings"

    /// Where the hub's Burner 1-5 sit, as found by owners of two other Samsung
    /// gas ranges with this kind of control board.
    static let burnerNames = [1: "Front left", 2: "Back left", 3: "Center", 4: "Back right", 5: "Front right"]

    let parts: [HubEntity]

    /// Nil when the hub has no range.
    init?(_ hub: HubStore) {
        if let sample = Self.sampleParts(hub) { parts = sample; return }
        let all = hub.list(platform: Self.platform)
        // Other Samsung appliances could come through the same connector:
        // the range is the device with burners or an oven cavity.
        guard let mark = all.first(where: { Self.matches($0, "Burner 1") || Self.matches($0, "Cavity state") }) else { return nil }
        let device = hub.deviceIds[mark.entityId]
        parts = device == nil ? all : all.filter { hub.deviceIds[$0.entityId] == device }
    }

    // MARK: Finding readings

    /// The connector names its parts plainly ("Burner 1"); the hub makes the
    /// entity id from that, and either can be used to find one.
    private static func matches(_ entity: HubEntity, _ name: String) -> Bool {
        let ending = "_" + name.lowercased().replacingOccurrences(of: " ", with: "_")
        return entity.entityId.hasSuffix(ending) || entity.name.lowercased().hasSuffix(" " + name.lowercased())
    }

    private func part(_ domains: String..., name: String) -> HubEntity? {
        parts.first { domains.contains($0.domain) && Self.matches($0, name) && !$0.entityId.contains("probe") }
    }

    /// A reading's value, or nil while the hub doesn't know it.
    private func value(_ domain: String, _ name: String) -> String? {
        guard let entity = part(domain, name: name), !entity.isOffline, !entity.state.isEmpty else { return nil }
        return entity.state.lowercased()
    }

    // MARK: Oven

    /// Only true when no reading that says whether something is on has a value.
    var isOffline: Bool {
        value("binary_sensor", "Running") == nil && value("sensor", "Machine state") == nil
            && value("sensor", "Cavity state") == nil && value("sensor", "Active burners") == nil
            && (1...5).allSatisfy { burner($0) == nil }
    }

    var ovenPaused: Bool { value("sensor", "Machine state") == "pause" }
    var ovenOn: Bool {
        value("binary_sensor", "Running") == "on"
            || ["active", "pause"].contains(value("sensor", "Machine state") ?? "")
            || ["preheat", "cooking"].contains(value("sensor", "Cavity state") ?? "")
    }

    /// The inside temperature; the connector leaves it out while the oven is cold.
    var temperature: Double? { value("sensor", "Temperature").flatMap(Double.init) }

    /// What the oven is set to. Broil can report a level (1, 2, 3) here
    /// instead of degrees, which isn't shown as a temperature.
    var target: Double? {
        guard let degrees = value("number", "Setpoint").flatMap(Double.init), degrees >= 60, degrees <= 600 else { return nil }
        return degrees
    }

    var mode: String? {
        guard let mode = value("select", "Cooking mode"), mode != "no_operation" else { return nil }
        let words = mode.replacingOccurrences(of: "_plus", with: "").replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// When a timed bake ends.
    var finish: Date? {
        guard ovenOn, let entity = part("sensor", name: "Estimated finish"), !entity.isOffline,
              let date = HubDate.parse(entity.state), date > Date() else { return nil }
        return date
    }

    var isHeating: Bool {
        if value("sensor", "Cavity state") == "preheat" { return true }
        guard let temperature, let target else { return false }
        return temperature < target - 10
    }

    var doorOpen: Bool? { value("binary_sensor", "Door").map { $0 == "on" } }
    /// The hub's lock readings are "on" when unlocked.
    var childLocked: Bool? { value("binary_sensor", "Child lock").map { $0 == "off" } }

    // MARK: Burners

    /// Nil while the hub doesn't know.
    func burner(_ number: Int) -> Bool? { value("binary_sensor", "Burner \(number)").map { $0 == "on" } }
    var litBurners: Set<Int> { Set((1...5).filter { burner($0) == true }) }
    var burnersOn: Int { max(litBurners.count, value("sensor", "Active burners").flatMap(Double.init).map { Int($0) } ?? 0) }

    var isOn: Bool { ovenOn || burnersOn > 0 }

    // MARK: Commands

    var stop: HubEntity? { part("button", name: "Stop").flatMap { $0.takesCommands ? $0 : nil } }
    var lamp: HubEntity? { part("switch", "light", name: "Lamp").flatMap { $0.takesCommands ? $0 : nil } }

    // MARK: Words

    private var burnerWords: String? {
        burnersOn == 0 ? nil : burnersOn == 1 ? "Burner on" : "\(burnersOn) burners on"
    }

    /// For the card's heading.
    var headline: String { ovenOn ? "Oven on" : burnerWords ?? "Off" }

    /// Under the picture on the card.
    var shortLine: String {
        if isOffline { return "Offline" }
        var words: [String] = []
        if ovenOn { words.append(temperature.map { "Oven \(formatTemperature($0))" } ?? "Oven on") }
        if let burnerWords { words.append(burnerWords) }
        if words.isEmpty { return temperature.map { "Off, oven still \(formatTemperature($0))" } ?? "Off" }
        return words.joined(separator: " · ")
    }

    /// For VoiceOver, in place of the drawing.
    var spoken: String {
        let lit = litBurners.sorted().compactMap { Self.burnerNames[$0]?.lowercased() }
        let burners = lit.isEmpty ? (burnerWords ?? "burners off") : "\(lit.joined(separator: " and ")) \(lit.count == 1 ? "burner" : "burners") on"
        return isOffline ? "Gas stove, offline" : "Gas stove, oven \(ovenOn ? "on" : "off"), \(burners)"
    }

    // MARK: Samples

    /// The simulator has no hub: "-JarvisStoveSample cook|burners|cooling|off|offline"
    /// shows the card and page with made-up readings, only while no hub is set up.
    private static func sample(_ hub: HubStore) -> String? {
        guard hub.status == .notSetUp else { return nil }
        return UserDefaults.standard.string(forKey: "JarvisStoveSample")
    }

    private static func sampleParts(_ hub: HubStore) -> [HubEntity]? {
        guard let kind = sample(hub) else { return nil }
        let cook = kind == "cook", gone = kind == "offline"
        let lit: Set<Int> = cook ? [1] : kind == "burners" ? [2, 3, 5] : []
        func make(_ domain: String, _ name: String, _ state: String) -> HubEntity {
            HubEntity(entityId: "\(domain).sample_range_" + name.lowercased().replacingOccurrences(of: " ", with: "_"),
                      state: gone ? "unavailable" : state, attributes: ["friendly_name": .string("Sample Range \(name)")])
        }
        let finish = ISO8601DateFormatter().string(from: Date().addingTimeInterval(25 * 60))
        let burners: [HubEntity] = (1...5).map { make("binary_sensor", "Burner \($0)", lit.contains($0) ? "on" : "off") }
        let others: [HubEntity] = [
            make("sensor", "Active burners", "\(lit.count)"),
            make("binary_sensor", "Running", cook ? "on" : "off"),
            make("sensor", "Machine state", cook ? "active" : "idle"),
            make("sensor", "Cavity state", cook ? "preheat" : "ready"),
            make("sensor", "Temperature", cook ? "325" : kind == "cooling" ? "240" : "unknown"),
            make("sensor", "Estimated finish", cook ? finish : "unknown"),
            make("number", "Setpoint", cook ? "350" : "unknown"),
            make("select", "Cooking mode", cook ? "bake" : "no_operation"),
            make("binary_sensor", "Door", "off"),
            make("binary_sensor", "Child lock", "on"),
            make("switch", "Lamp", cook ? "on" : "off"),
            make("button", "Stop", "unknown"),
        ]
        return burners + others
    }

    /// A stand-in vacuum to go with the sample stove (cleaning in "burners").
    static func sampleVacuum(_ hub: HubStore) -> HubEntity? {
        guard let kind = sample(hub) else { return nil }
        return HubEntity(entityId: "vacuum.sample", state: kind == "burners" ? "cleaning" : "docked",
                         attributes: ["friendly_name": .string("Sample vacuum"), "supported_features": .int(8192 + 512 + 16 + 8 + 4)])
    }
}

/// What the Appliances card says and glows in. The stove comes first: it's
/// the one that matters if it was left on.
@MainActor
enum Appliances {
    static func glow(_ hub: HubStore) -> Color? {
        if Stove(hub)?.isOn == true { return Theme.warm }
        guard let vacuum = Vacuum.device(hub) else { return nil }
        if Vacuum.problem(hub, vacuum) != nil { return Theme.alert }
        return Vacuum.isCleaning(hub, vacuum) ? Theme.good : nil
    }

    static func status(_ hub: HubStore) -> String? {
        let stove = Stove(hub)
        if let stove, stove.isOn { return stove.headline }
        if let vacuum = Vacuum.device(hub) {
            if Vacuum.problem(hub, vacuum) != nil { return "Check vacuum" }
            if Vacuum.isCleaning(hub, vacuum) { return "Vacuuming" }
        }
        guard let stove else { return nil }
        return stove.isOffline ? "Stove offline" : "All off"
    }
}

// MARK: - Drawing

/// The gas range from the front and a little above, as in the approved
/// mockup: flames on the burners that are lit, and a glowing display and
/// window while the oven is on.
struct StovePicture: View {
    let lit: Set<Int>
    let ovenOn: Bool

    private static let size = CGSize(width: 160, height: 156)
    /// Center and size of each burner, by the hub's number.
    private static let burners: [(number: Int, x: CGFloat, y: CGFloat, r: CGFloat)] = [
        (2, 46, 20, 8.5), (4, 114, 20, 8.5), (3, 80, 33, 11), (1, 34, 48, 10.5), (5, 126, 48, 10.5),
    ]
    /// The three cast-iron grates' frames, then the fingers across them.
    private static let frames: [[(CGFloat, CGFloat)]] = [
        [(29, 11), (61, 11), (56, 62), (11, 62)],
        [(64, 11), (96, 11), (101, 62), (59, 62)],
        [(99, 11), (131, 11), (149, 62), (104, 62)],
    ]
    private static let bars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (20.5, 36, 58.5, 36), (61.5, 36, 70, 36), (90, 36, 98.5, 36), (101.5, 36, 139.5, 36),
        (46, 11, 46, 17), (46, 24, 46, 36), (27, 20, 38, 20), (54, 20, 60, 20),
        (34, 36, 34, 42), (32, 55, 31, 62), (15, 48, 26, 48), (44, 48, 57, 48),
        (114, 11, 114, 17), (114, 24, 114, 36), (133, 20, 122, 20), (106, 20, 100, 20),
        (126, 36, 126, 42), (128, 55, 129, 62), (145, 48, 134, 48), (116, 48, 103, 48),
        (80, 11, 80, 25), (80, 42, 80, 62),
    ]
    private static let line = Color(hex: 0x5B6878)

    var body: some View {
        Canvas { context, canvas in
            let scale = min(canvas.width / Self.size.width, canvas.height / Self.size.height)
            context.translateBy(x: (canvas.width - Self.size.width * scale) / 2, y: (canvas.height - Self.size.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            draw(&context)
        }
        .aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
    }

    private func draw(_ context: inout GraphicsContext) {
        // Cooktop, burners, grates.
        let top = Self.polygon([(24, 6), (136, 6), (154, 64), (6, 64)])
        context.fill(top, with: .color(Color(hex: 0x1A212B)))
        context.stroke(top, with: .color(Self.line), lineWidth: 1.5)
        for burner in Self.burners { draw(burner.x, burner.y, burner.r, lit: lit.contains(burner.number), in: &context) }
        let iron = Color(hex: 0x8E9BA9)
        for frame in Self.frames {
            context.stroke(Self.polygon(frame), with: .color(iron), style: StrokeStyle(lineWidth: 2.6, lineJoin: .round))
        }
        for bar in Self.bars {
            context.stroke(Self.segment(bar), with: .color(iron), style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
        }
        // Control panel: five knobs and the display.
        let panel = Path(CGRect(x: 6, y: 64, width: 148, height: 18))
        context.fill(panel, with: .color(Color(hex: 0x3A4654)))
        context.stroke(panel, with: .color(Self.line), lineWidth: 1.5)
        for x in [18, 33, 48, 127, 142] as [CGFloat] {
            let knob = Path(ellipseIn: CGRect(x: x - 5, y: 68, width: 10, height: 10))
            context.fill(knob, with: .color(Color(hex: 0xC9D6E3)))
            context.stroke(knob, with: .color(Color(hex: 0x7F8D9B)), lineWidth: 1)
            context.stroke(Self.segment((x, 69.5, x, 73)), with: .color(Color(hex: 0x27313D)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        context.fill(Path(roundedRect: CGRect(x: 62, y: 68, width: 50, height: 10), cornerRadius: 2),
                     with: .color(ovenOn ? Theme.warm : Color(hex: 0x1A222C)))
        // Oven door, handle, window and racks.
        let door = Path(roundedRect: CGRect(x: 6, y: 82, width: 148, height: 68), cornerRadius: 5)
        context.fill(door, with: .color(Color(hex: 0x27313D)))
        context.stroke(door, with: .color(Self.line), lineWidth: 1.5)
        context.stroke(Self.segment((26, 91, 134, 91)), with: .color(Color(hex: 0xC9D6E3)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        let window = Path(roundedRect: CGRect(x: 28, y: 100, width: 104, height: 40), cornerRadius: 5)
        context.fill(window, with: .color(ovenOn ? Color(hex: 0xC8692F) : Color(hex: 0x10151D)))
        for y in [115, 127] as [CGFloat] {
            context.stroke(Self.segment((30, y, 130, y)), with: .color(ovenOn ? Color(hex: 0xFFD9A0) : Color(hex: 0x3A4653)), lineWidth: 1.5)
        }
        context.stroke(window, with: .color(Self.line), lineWidth: 1.5)
    }

    private func draw(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, lit: Bool, in context: inout GraphicsContext) {
        let ry = r * 0.5
        context.fill(Self.ellipse(x, y + 1, r, ry), with: .color(Color(hex: 0x59636F)))
        if lit {
            context.fill(Self.ellipse(x, y, r * 1.75, ry * 1.75), with: .color(Color(hex: 0x2F7BFF).opacity(0.35)))
            // Twelve little flames around the cap, the back ones first.
            for n in 0..<12 {
                let angle = (-90 + (n.isMultiple(of: 2) ? -1.0 : 1.0) * Double((n + 1) / 2) * 30) * .pi / 180
                let px = x + r * CGFloat(cos(angle)), py = y + ry * CGFloat(sin(angle))
                let height = r * (0.75 + 0.25 * CGFloat(sin(angle))), width = r * 0.24
                var flame = Path()
                flame.move(to: CGPoint(x: px - width, y: py))
                flame.addQuadCurve(to: CGPoint(x: px, y: py - height), control: CGPoint(x: px - width * 0.9, y: py - height * 0.45))
                flame.addQuadCurve(to: CGPoint(x: px + width, y: py), control: CGPoint(x: px + width * 0.9, y: py - height * 0.45))
                flame.addQuadCurve(to: CGPoint(x: px - width, y: py), control: CGPoint(x: px, y: py + width))
                flame.closeSubpath()
                context.fill(flame, with: .color(Color(hex: 0x4FA8FF)))
                context.stroke(flame, with: .color(Color(hex: 0xC9E8FF)), lineWidth: 0.7)
            }
        }
        let cap = Self.ellipse(x, y - 1.5, r * 0.72, ry * 0.72)
        context.fill(cap, with: .color(Color(hex: 0x0B0E13)))
        context.stroke(cap, with: .color(Color(hex: 0x3A4450)), lineWidth: 1)
    }

    private static func polygon(_ points: [(CGFloat, CGFloat)]) -> Path {
        Path { path in
            path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
        }
    }

    private static func segment(_ ends: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Path {
        Path { path in
            path.move(to: CGPoint(x: ends.0, y: ends.1))
            path.addLine(to: CGPoint(x: ends.2, y: ends.3))
        }
    }

    private static func ellipse(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }
}

// MARK: - Card

/// The stove and the robot vacuum side by side, each with its picture
/// (Brian picked "Pictures", 2026-12-31). A smaller tile gets two plain rows.
struct AppliancesTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        let stove = Stove(hub)
        let vacuum = Vacuum.device(hub)
        if size.width >= 2 && size.height >= 2 {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    picture { StovePicture(lit: stove?.litBurners ?? [], ovenOn: stove?.ovenOn ?? false) }
                        .opacity(stove == nil || stove?.isOffline == true ? 0.45 : 1)
                        .accessibilityElement()
                        .accessibilityLabel(stove?.spoken ?? "Stove, not on the hub")
                    picture {
                        if let vacuum, let map = Vacuum.map(hub, vacuum) {
                            VacuumMap(image: map)
                        } else {
                            Image(systemName: Vacuum.filledSymbol)
                                .font(.system(size: 64))
                                .foregroundStyle(Theme.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    words("Stove", stoveLine(stove), alert: false) { EmptyView() }
                    words("Vacuum", vacuumLine(vacuum), alert: hasProblem(vacuum)) {
                        if let vacuum { vacuumPill(vacuum) }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                row("oven.fill", stove?.isOn == true ? Theme.warm : Theme.secondary, "Stove", stoveLine(stove), alert: false) { EmptyView() }
                row(Vacuum.filledSymbol, vacuum.map { Vacuum.isCleaning(hub, $0) } == true ? Theme.good : Theme.secondary,
                    "Vacuum", vacuumLine(vacuum), alert: hasProblem(vacuum)) {
                    if let vacuum { vacuumRound(vacuum) }
                }
            }
        }
    }

    /// Takes the height the tile has on the Mac; 144 where the tile fits its
    /// content (iPhone).
    private func picture<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 80, idealHeight: 144, maxHeight: .infinity)
    }

    private func words<Control: View>(_ title: String, _ line: String, alert: Bool, @ViewBuilder button: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).foregroundStyle(Theme.text)
            Text(line)
                .font(.subheadline)
                .foregroundStyle(alert ? Theme.alert : Theme.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            button().padding(.top, 4)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func row<Control: View>(_ symbol: String, _ color: Color, _ title: String, _ line: String, alert: Bool,
                                   @ViewBuilder button: () -> Control) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text(line)
                    .font(.caption)
                    .foregroundStyle(alert ? Theme.alert : Theme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            button()
        }
    }

    private func stoveLine(_ stove: Stove?) -> String {
        stove?.shortLine ?? (hub.hasLoaded ? "Not on the hub" : "Waiting for the hub…")
    }

    private func hasProblem(_ vacuum: HubEntity?) -> Bool { vacuum.flatMap { Vacuum.problem(hub, $0) } != nil }

    private func vacuumLine(_ vacuum: HubEntity?) -> String {
        guard let vacuum else { return hub.hasLoaded ? "Not on the hub" : "Waiting for the hub…" }
        if let problem = Vacuum.problem(hub, vacuum) { return problem }
        guard let progress = Vacuum.progress(hub, vacuum) else { return Vacuum.status(hub, vacuum) }
        return "\(progress)%\(Vacuum.room(hub, vacuum).map { " · \($0)" } ?? "")"
    }

    private func canPause(_ vacuum: HubEntity) -> Bool {
        Vacuum.isCleaning(hub, vacuum) && Vacuum.supports(vacuum, Vacuum.pauseBit)
    }

    private func startOrPause(_ vacuum: HubEntity) {
        let service = canPause(vacuum) ? "pause" : "start"
        Task { await hub.call("vacuum", service, entity: vacuum.entityId) }
    }

    private func vacuumPill(_ vacuum: HubEntity) -> some View {
        PillButton(title: canPause(vacuum) ? "Pause" : "Start", symbol: canPause(vacuum) ? "pause.fill" : "play.fill") {
            startOrPause(vacuum)
        }
        .disabled(vacuum.isOffline)
        .opacity(vacuum.isOffline ? 0.5 : 1)
    }

    private func vacuumRound(_ vacuum: HubEntity) -> some View {
        RoundButton(symbol: canPause(vacuum) ? "pause.fill" : "play.fill",
                    label: canPause(vacuum) ? "Pause vacuum" : "Start vacuum", size: 34) { startOrPause(vacuum) }
            .disabled(vacuum.isOffline)
    }
}

// MARK: - Page

struct AppliancesScreen: View {
    var body: some View {
        SectionTitle(text: "Stove")
        StovePanel()
        SectionTitle(text: "Vacuum")
        VacuumScreen()
    }
}

struct StovePanel: View {
    @Environment(HubStore.self) private var hub
    @State private var confirmingStop = false
    @State private var sending = false
    @State private var outcome: String?

    var body: some View {
        if let stove = Stove(hub) {
            Panel {
                // Every minute, so the time left counts down.
                TimelineView(.everyMinute) { _ in
                    VStack(alignment: .leading, spacing: 14) {
                        // Side by side in a wide window, stacked on an iPhone.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 24) {
                                top(stove)
                                Spacer(minLength: 0)
                                burners(stove).frame(width: 380)
                            }
                            VStack(alignment: .leading, spacing: 14) {
                                top(stove)
                                burners(stove)
                            }
                        }
                        buttons(stove)
                        if let outcome {
                            Text(outcome).font(.footnote).foregroundStyle(Theme.alert)
                        }
                    }
                }
            }
            .confirmationDialog("Stop the oven?", isPresented: $confirmingStop, titleVisibility: .visible) {
                Button("Stop oven", role: .destructive) {
                    if let stop = Stove(hub)?.stop { send("button", "press", stop) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This ends the bake. Burners aren't affected; turn those off at the stove.")
            }
            Text("Jarvis can watch the burners but can't turn them off. The oven is started at the stove.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        } else {
            WaitingNote(empty: "The stove isn't on the hub yet.")
        }
    }

    private func top(_ stove: Stove) -> some View {
        HStack(spacing: 16) {
            StovePicture(lit: stove.litBurners, ovenOn: stove.ovenOn)
                .frame(width: 152, height: 148)
                .opacity(stove.isOffline ? 0.45 : 1)
                .accessibilityElement()
                .accessibilityLabel(stove.spoken)
            VStack(alignment: .leading, spacing: 4) {
                if stove.isOffline {
                    OfflineBadge()
                } else {
                    if stove.ovenOn {
                        Text(stove.temperature.map { formatTemperature($0) } ?? "Oven on")
                            .font(.system(size: stove.temperature == nil ? 26 : 34, weight: .bold))
                            .foregroundStyle(Theme.text)
                    } else {
                        Text(stove.burnersOn > 0 ? "Oven off" : "Off").font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.text)
                    }
                    ForEach(ovenLines(stove), id: \.self) { Text($0) }
                    let extras = extraLines(stove)
                    if !extras.isEmpty {
                        VStack(alignment: .leading, spacing: 4) { ForEach(extras, id: \.self) { Text($0) } }
                            .padding(.top, 6)
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
        }
    }

    private func ovenLines(_ stove: Stove) -> [String] {
        guard stove.ovenOn else {
            if let temperature = stove.temperature { return ["Still \(formatTemperature(temperature)) inside"] }
            return stove.burnersOn > 0 ? [] : ["Oven and burners"]
        }
        var lines: [String] = []
        if stove.ovenPaused { lines.append("Paused") }
        if let target = stove.target { lines.append((stove.isHeating ? "Heating to " : "Set to ") + formatTemperature(target)) }
        let left = stove.finish.map { finish -> String in
            let minutes = max(1, Int((finish.timeIntervalSinceNow / 60).rounded(.up)))
            return minutes < 60 ? "\(minutes) min left" : "\(minutes / 60) h \(minutes % 60) min left"
        }
        let second = [stove.mode, left].compactMap { $0 }.joined(separator: " · ")
        if !second.isEmpty { lines.append(second) }
        if let finish = stove.finish { lines.append("Done about \(finish.formatted(date: .omitted, time: .shortened))") }
        return lines
    }

    private func extraLines(_ stove: Stove) -> [String] {
        [stove.doorOpen.map { $0 ? "Door open" : "Door closed" },
         stove.childLocked.map { $0 ? "Child lock on" : "Child lock off" }].compactMap { $0 }
    }

    /// The five burners where they are on the cooktop.
    private func burners(_ stove: Stove) -> some View {
        HStack(spacing: 8) {
            VStack(spacing: 8) { cell(stove, 2); cell(stove, 1) }
            cell(stove, 3)
            VStack(spacing: 8) { cell(stove, 4); cell(stove, 5) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cell(_ stove: Stove, _ number: Int) -> some View {
        let state = stove.burner(number)
        return VStack(spacing: 1) {
            Text(Stove.burnerNames[number] ?? "Burner \(number)")
                .font(.footnote)
                .foregroundStyle(Theme.text)
            Text(state.map { $0 ? "On" : "Off" } ?? "Unknown")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(state == true ? Theme.warm : Theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.vertical, 9)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buttons(_ stove: Stove) -> some View {
        let canStop = stove.ovenOn && stove.stop != nil
        if canStop || stove.lamp != nil {
            PillRows(spacing: 10) {
                if canStop {
                    PillButton(title: "Stop oven", symbol: "power") { confirmingStop = true }
                }
                if let lamp = stove.lamp {
                    PillButton(title: lamp.state == "on" ? "Lamp on" : "Lamp off",
                               symbol: lamp.state == "on" ? "lightbulb.fill" : "lightbulb",
                               lit: lamp.state == "on", tint: Theme.warm) {
                        send(lamp.domain, lamp.state == "on" ? "turn_off" : "turn_on", lamp)
                    }
                }
            }
            .disabled(sending)
            .opacity(sending ? 0.5 : 1)
        }
    }

    private func send(_ domain: String, _ service: String, _ entity: HubEntity) {
        guard !sending else { return }
        sending = true
        outcome = nil
        Task {
            let problem = await hub.call(domain, service, entity: entity.entityId)
            outcome = problem.map { "That didn't work: \($0)" }
            sending = false
        }
    }
}
