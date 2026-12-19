import SwiftUI
import ServiceManagement

let palette = [0x33BF83, 0xF8C43A, 0xFF8B32, 0xF35357, 0xA664D6, 0x94294C].map {
    Color(red: Double($0 >> 16)/255, green: Double(($0 >> 8)&255)/255, blue: Double($0&255)/255)
}

func age(_ date: Date, _ now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(date)/60)
    return minutes < 1 ? "just now" : "\(minutes) min ago"
}

private struct Scale: View {
    let value: Int
    var body: some View {
        GeometryReader { g in
            let width = g.size.width
            let x = width * AQI.position(value)
            HStack(spacing: 3) {
                ForEach(0..<6, id: \.self) { i in
                    Capsule().fill(palette[i])
                }
            }.frame(height: 7).offset(y: 5)
            Circle().fill(palette[AQI.band(value)])
                .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                .frame(width: 16, height: 16).shadow(color: .black.opacity(0.32), radius: 2, y: 1)
                .position(x: x, y: 8.5)
            ForEach(0..<7, id: \.self) { i in
                Text(String(AQI.limits[i])).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary).monospacedDigit()
                    .position(x: min(width - 8, max(3, width * Double(i)/6)), y: 25)
            }
        }.frame(height: 31).accessibilityHidden(true)
    }
}

struct Summary<Preview: View>: View {
    @ViewBuilder let preview: () -> Preview
    let reading: Reading
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 15) {
                Text(reading.number).font(.system(size: 54, weight: .semibold, design: .rounded))
                    .tracking(-2).lineLimit(1).minimumScaleFactor(0.8)
                VStack(alignment: .leading, spacing: 3) {
                    Text(reading.category).font(.system(size: 17, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("US AQI · \(reading.origin.title)").font(.system(size: 12))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Scale(value: reading.value)
            preview()
            details
        }
    }

    private func particle(_ name: String, _ amount: Double, _ score: Int) -> some View {
        HStack {
            Text(name).fontWeight(.medium)
            Spacer()
            Text(String(format:"%.1f µg/m³", amount)).foregroundStyle(.secondary)
            Text(score > 500 ? "500+ AQI" : "\(score) AQI")
                .fontWeight(score == reading.value ? .semibold : .regular)
                .frame(width: 72, alignment: .trailing)
        }.monospacedDigit()
    }

    @ViewBuilder private var details: some View {
        switch reading.origin {
        case .bishkek(let pm, let pm10, let count, let radius, let weighted):
            VStack(alignment: .leading, spacing: 10) {
                Text("\(count) stations within " + String(format:"%.1f km", radius)).font(.headline)
                Text("Observed \(age(reading.time, now)) · Hourly")
                    .font(.caption).foregroundStyle(.secondary)
                particle("PM₂.₅", pm, AQI.estimate(pm))
                if let pm10 { particle("PM₁₀", pm10, AQI.coarse(pm10)) }
                Text(weighted ? "Median of nearby stations’ weighted particle readings over the last 12 hours." :
                    "Median of the latest hourly particle readings. Limited history.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Link("Kyrgyzhydromet ↗", destination:URL(string:"https://www.meteo.kg/ru/air-quality")!)
            }
        case .sensors(let pm, let monitors):
            VStack(alignment: .leading, spacing: 7) {
                particle("PM₂.₅", pm, AQI.estimate(pm))
                if let pm10 = Parser.coarseMedian(monitors) { particle("PM₁₀", pm10, AQI.coarse(pm10)) }
                Divider()
                HStack {
                    Text(monitors.first?.reference == true ? "Reference station" : "Nearby sensors")
                    Spacer()
                    Text("PM₂.₅ · µg/m³")
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(monitors, id: \.id) { row in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).font(.system(size:12)).lineLimit(1).help(row.name)
                            Text(String(format: "%.1f km", row.distance) + "  ·  " + age(row.time, now))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(String(format: "%.1f", row.pm)).monospacedDigit()
                    }.help([row.network, row.credit ?? "", row.time.formatted()].joined(separator:" · "))
                }
                let credits = Set(monitors.compactMap(\.credit).filter { !$0.isEmpty }).sorted()
                let networks = Set(monitors.map(\.network)).subtracting(["AirGradient"]).sorted()
                VStack(alignment: .leading, spacing: 3) {
                    Link("AirGradient ↗", destination: URL(string:"https://www.airgradient.com/air-quality-api/")!)
                    if !credits.isEmpty || !networks.isEmpty {
                        Text((networks + credits).joined(separator:" · ")).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.font(.caption)
            }.help("Estimated from recent particle concentrations using US AQI breakpoints. This source excludes gases.")
        case .airNow(let area, let agency, let pollutants):
            VStack(alignment: .leading, spacing: 10) {
                Text(area).font(.headline)
                Text("Observed \(age(reading.time, now)) · Hourly").font(.caption).foregroundStyle(.secondary)
                ForEach(pollutants.indices, id: \.self) { i in
                    HStack {
                        Text(pollutants[i].0)
                        Spacer()
                        Text("\(pollutants[i].1) AQI").monospacedDigit()
                    }
                }
                Link("EPA AirNow ↗", destination: URL(string:"https://www.airnow.gov/")!)
                if !agency.isEmpty { Text(agency).font(.caption).foregroundStyle(.secondary) }
            }
        case .model(let pm25, let pm10):
            VStack(alignment: .leading, spacing: 10) {
                Text("Insufficient verified local data").font(.headline)
                Text("Model estimate for \(reading.time.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.secondary)
                if let pm25 { HStack { Text("PM₂.₅"); Spacer(); Text(String(format:"%.1f µg/m³", pm25)) } }
                if let pm10 { HStack { Text("PM₁₀"); Spacer(); Text(String(format:"%.1f µg/m³", pm10)) } }
                Link("CAMS ENSEMBLE · Open-Meteo ↗", destination: URL(string:"https://open-meteo.com/en/docs/air-quality-api")!)
                    .font(.caption)
            }
        }
    }
}

struct Panel: View {
    let openMap: () -> Void
    let expandMap: () -> Void
    @ObservedObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if store.settings {
                    Button { store.settings = false } label: { Label("Back", systemImage:"chevron.left") }
                    Spacer()
                    Text("Settings").font(.headline)
                } else {
                    Button { store.settings = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: store.automatic ? "location.fill" : "mappin.and.ellipse")
                                .foregroundStyle(.secondary)
                            Text(store.place?.name ?? "AirBar").font(.headline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                        }
                    }.help("Change location")
                    Spacer(minLength: 0)
                    Button(action:openMap) {
                        Label("Map", systemImage:"map").font(.system(size:13,weight:.medium))
                            .padding(.horizontal,8).padding(.vertical,4)
                            .background(.quaternary,in:Capsule())
                    }.help("Open air quality map").keyboardShortcut("m",modifiers:[.command,.shift])
                    Button { store.settings = true } label: { Image(systemName: "gearshape") }
                        .help("Settings").accessibilityLabel("Settings")
                }
            }.buttonStyle(.plain).controlSize(.large)
            if store.settings {
                SettingsPanel(store: store)
            } else {
                if let reading = store.current {
                    Summary(preview: {
                        if let place = store.place {
                            MapThumbnail(store:store, place:place, open:expandMap)
                                .id([place.lat, place.lon, store.automatic ? 1 : 0])
                        }
                    }, reading:reading, now:store.now)
                } else {
                    VStack(spacing: 10) {
                        if store.refreshing || store.locating {
                            ProgressView().controlSize(.small)
                            Text(store.locating ? "Finding your location…" : "Checking air quality…")
                        } else {
                            Image(systemName: "wind").font(.largeTitle).foregroundStyle(.secondary)
                            Text(store.place == nil ? "Choose your location" : "No recent reading").font(.headline)
                        }
                        if store.place == nil {
                            Button("Choose a city or coordinates…") { store.settings = true }
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                if let warning = store.warning {
                    Label(warning, systemImage:"exclamationmark.triangle")
                        .font(.callout).fixedSize(horizontal:false, vertical:true)
                }
                Divider()
                HStack(spacing: 8) {
                    Button { store.refresh(locate: true) } label: {
                        Image(systemName: "arrow.clockwise")
                    }.help("Refresh now").accessibilityLabel("Refresh now")
                        .disabled(store.refreshing || store.locating).keyboardShortcut("r")
                    Text(store.refreshing || store.locating ? "Updating…" :
                        store.checked.map { "Checked " + age($0, store.now) } ?? "Refresh")
                    Spacer()
                    Text("Every \(store.interval) min")
                    Divider().frame(height: 12)
                    Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
                }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 350)
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment:.top) {
            if !store.settings, let reading = store.current {
                LinearGradient(colors: [palette[AQI.band(reading.value)].opacity(0.12), .clear],
                               startPoint: .top, endPoint: .bottom).frame(height: 175)
            }
        }
    }
}

private struct SettingsPanel: View {
    @ObservedObject var store: Store
    @State private var text = ""
    @State private var results = [Place]()
    @State private var message = ""
    @State private var search: Task<Void,Never>?
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError = false

    var body: some View {
        VStack(alignment:.leading, spacing: 13) {
            Divider()
            Button { store.setPlace(nil) } label: {
                Label("Use Mac location", systemImage:"location.fill")
                Spacer()
                if store.automatic { Image(systemName:"checkmark").foregroundStyle(.tint) }
            }.buttonStyle(.plain)
            HStack {
                TextField("City or latitude, longitude", text:$text).onSubmit(find)
                Button("Search", action:find).disabled(text.isEmpty)
            }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            if !results.isEmpty {
                ScrollView {
                    VStack(alignment:.leading, spacing: 0) {
                        ForEach(results.indices, id: \.self) { i in
                            Button { store.setPlace(results[i]) } label: {
                                Text(results[i].name).lineLimit(1).frame(maxWidth:.infinity, alignment:.leading)
                                    .padding(.vertical, 6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height: min(140, CGFloat(results.count * 30)))
            }
            Text("City search uses the city center. Use coordinates for a specific neighborhood.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
            Divider()
            Picker("Check for updates", selection:$store.interval) {
                ForEach([2,5,10,15],id: \.self) { i in Text("Every \(i) minutes").tag(i) }
            }
            Toggle("Launch at login", isOn:Binding(get:{ login }, set:{ enabled in
                do {
                    if enabled { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                    loginError = SMAppService.mainApp.status == .requiresApproval
                } catch { loginError = true }
                login = SMAppService.mainApp.status == .enabled
            }))
            if loginError { Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() } }
            Divider()
            Text("AirBar shows the highest available US pollutant AQI. ≈ marks a particle estimate or regional model. Check times can differ from observation times.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
            Button("Quit AirBar") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }.onDisappear { search?.cancel() }
    }

    private func find() {
        guard !text.isEmpty else { return }
        search?.cancel()
        results = []
        message = "Searching…"
        search = Task {
            do {
                let places = try await store.service.search(text)
                guard !Task.isCancelled else { return }
                results = places
                message = results.isEmpty ? "No match. Try a city name or two decimal coordinates." : "Select a location"
            } catch {
                if !Task.isCancelled { message = "Search unavailable. Try coordinates or check your connection." }
            }
        }
    }
}
