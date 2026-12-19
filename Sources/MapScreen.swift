import MapKit
import SwiftUI

private struct MapCanvas: NSViewRepresentable {
    let model: StationMap
    func makeNSView(context: Context) -> MKMapView {
        let view = MKMapView(frame:NSRect(x:0,y:0,width:1040,height:600))
        model.attach(view)
        return view
    }

    func updateNSView(_ view: MKMapView, context: Context) {}
}

struct MapScreen: View {
    @ObservedObject var model: StationMap
    @State private var query = ""
    @State private var matches: [Place] = []
    @State private var searchTask: Task<Void,Never>?
    @State private var searching = false
    @State private var searchMessage = ""
    @State private var showResults = false

    var body: some View {
        VStack(spacing:0) {
            toolbar
            Divider()
            ZStack(alignment:.top) {
                MapCanvas(model:model)
                if let station = model.selected {
                    detail(station)
                        .padding(14)
                        .frame(maxWidth:.infinity,alignment:model.showOnRight ? .trailing : .leading)
                        .padding(.trailing,model.showOnRight ? 42 : 0)
                } else if let message = model.message {
                    notice(message)
                } else if !model.loading && model.checked != nil && model.count == 0 {
                    notice("No recent station readings in view. Zoom out or try another area.")
                }
            }
            Divider()
            legend
        }
        .background {
            Button("Close map") { model.closeWindow() }
                .keyboardShortcut("w").hidden()
        }
        .onAppear { model.start() }
        .onDisappear { searchTask?.cancel(); model.stop() }
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(.callout).padding(.horizontal,16).padding(.vertical,9)
            .background(.regularMaterial,in:Capsule()).shadow(color:.black.opacity(0.12),radius:4,y:2)
            .padding(.top,16).allowsHitTesting(false)
    }

    private var toolbar: some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:3) {
                Text(model.panned ? "Map area" : model.focus.name).lineLimit(1)
                    .font(.system(size:17,weight:.semibold))
                HStack(spacing:5) {
                    Text("\(model.count) stations in view")
                    if model.loading { Text("· Updating…") }
                    else if let date = model.checked {
                        Text("· Checked " + date.formatted(date:.omitted,time:.shortened))
                    }
                }.font(.caption).foregroundStyle(.secondary)
                    .help("Zoom in to reveal stations hidden by nearby markers.")
            }.frame(minWidth:218,alignment:.leading)
            Spacer(minLength:0)
            HStack(spacing:7) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search city or coordinates",text:$query)
                    .textFieldStyle(.plain).onSubmit(search)
                if searching { ProgressView().controlSize(.small) }
                else if !query.isEmpty {
                    Button(action:search) { Image(systemName:"arrow.right.circle.fill") }
                        .buttonStyle(.plain).help("Search")
                }
            }
            .padding(.horizontal,10).padding(.vertical,7)
            .frame(width:228)
            .background(.quaternary.opacity(0.6),in:RoundedRectangle(cornerRadius:9))
            .popover(isPresented:$showResults,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:4) {
                    if !searchMessage.isEmpty { Text(searchMessage).padding(8) }
                    ForEach(matches.indices,id:\.self) { i in
                        Button {
                            showResults = false
                            query = ""
                            model.go(to:matches[i])
                        } label: {
                            Label(matches[i].name,systemImage:"mappin.and.ellipse").lineLimit(1)
                                .padding(7).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(8).frame(width:320)
            }
            ControlGroup {
                Button { model.recenter() } label: { Image(systemName:"scope") }
                    .help("Recenter on " + model.focus.name).accessibilityLabel("Recenter")
                Button { model.goToMenuLocation() }
                    label: { Image(systemName:"location.fill") }
                    .help("Go to menu bar location").accessibilityLabel("Menu bar location")
                    .disabled(model.store.place == nil)
                Button { model.reload() } label: { Image(systemName:"arrow.clockwise") }
                    .help("Refresh stations").keyboardShortcut("r").accessibilityLabel("Refresh stations")
                    .disabled(model.loading)
            }.controlSize(.large).fixedSize()
        }.padding(.horizontal,18).padding(.vertical,12)
    }

    private func search() {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        searchTask?.cancel()
        searching = true
        showResults = false
        searchTask = Task {
            do {
                let results = try await model.store.service.search(term)
                guard !Task.isCancelled else { return }
                matches = results
                searchMessage = matches.isEmpty ? "No match. Try a city name or coordinates." : ""
            } catch {
                guard !Task.isCancelled else { return }
                matches = []
                searchMessage = "Search unavailable. Try again."
            }
            searching = false
            showResults = true
        }
    }

    private func detail(_ row: Monitor) -> some View {
        let band = AQI.band(row.particleAQI)
        return VStack(alignment:.leading,spacing:11) {
            HStack(alignment:.top) {
                Text(row.name).font(.headline).lineLimit(3).fixedSize(horizontal:false,vertical:true)
                Spacer()
                Button { model.dismiss() } label: { Image(systemName:"xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close station details")
            }
            HStack(spacing:11) {
                Text(row.number).font(.system(size:34,weight:.semibold,design:.rounded))
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:5) {
                        Circle().fill(palette[band]).frame(width:9,height:9)
                        Text(AQI.names[band]).fontWeight(.semibold).fixedSize(horizontal:false,vertical:true)
                    }
                    Text("US AQI · Particle estimate").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            measurement("PM₂.₅",row.pm,AQI.estimate(row.pm))
            if let pm10 = row.pm10 { measurement("PM₁₀",pm10,AQI.coarse(pm10)) }
            Divider()
            VStack(alignment:.leading,spacing:5) {
                Text((row.reference ? "Reference station" : "Individual sensor") + " · " + age(row.time,model.now))
                    .help(row.time.formatted())
                Text("This reading can differ from the menu bar’s area summary.")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if row.hydromet {
                    Link("Kyrgyzhydromet ↗",destination:URL(string:"https://www.meteo.kg/ru/air-quality")!)
                } else {
                    let source = row.network == "AirGradient" ? "AirGradient" : row.network + " via AirGradient"
                    Link(source + " ↗",destination:URL(string:"https://www.airgradient.com/air-quality-api/")!)
                    if let credit = model.credit, !credit.isEmpty {
                        Text(credit).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }.font(.caption)
        }.padding(16).frame(width:290)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(.primary.opacity(0.12)))
            .shadow(color:.black.opacity(0.16),radius:10,y:3)
    }

    private func measurement(_ title:String,_ pm:Double,_ score:Int) -> some View {
        HStack {
            Text(title).fontWeight(.medium)
            Spacer()
            Text(String(format:"%.1f µg/m³",pm)).foregroundStyle(.secondary)
            Text(score > 500 ? "500+ AQI" : "\(score) AQI").frame(width:70,alignment:.trailing)
        }.monospacedDigit()
    }

    private var legend: some View {
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:3) {
                Text("US AQI").font(.headline)
                Text("Particle estimates").font(.caption).foregroundStyle(.secondary)
            }.padding(.trailing,6)
            ForEach(0..<6,id:\.self) { i in
                VStack(alignment:.leading,spacing:4) {
                    Capsule().fill(palette[i]).frame(height:5)
                    Text(["Good","Moderate","Sensitive groups","Unhealthy","Very unhealthy","Hazardous"][i])
                        .font(.system(size:11,weight:.medium)).lineLimit(1)
                    Text(["0–50","51–100","101–150","151–200","201–300","301+"][i])
                        .font(.system(size:10)).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).help(AQI.names[i])
            }
        }.padding(.horizontal,18).padding(.vertical,12)
    }
}
