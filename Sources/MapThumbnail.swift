import SwiftUI
import MapKit

extension Place {
    func mapRegion(currentLocation: Bool, thumbnail: Bool) -> MKCoordinateRegion {
        // Keep a similar east-west span as the compact preview expands into a taller window.
        let scale = currentLocation ? 0.5 : 1.0
        return MKCoordinateRegion(center:.init(latitude:lat,longitude:lon),
            latitudinalMeters:(thumbnail ? 13_000 : 20_000) * scale,
            longitudinalMeters:(thumbnail ? 31_500 : 29_000) * scale)
    }
}

/// Lightweight, non-interactive map. Keep the basemap between checks and only
/// request readings while the popover is visible.
struct MapThumbnail: View {
    @ObservedObject var store: Store
    let place: Place
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var snapshot: MKMapSnapshotter.Snapshot?
    @State private var candidates: [Pin] = []
    @State private var markers: [Pin] = []
    @State private var checked: Date?
    @State private var renderedScheme: ColorScheme?
    private struct Request: Equatable {
        let checked: Date?
        let scheme: ColorScheme
    }
    @State private var failed = false
    @State private var loading = false
    @State private var hovering = false

    private static let size = CGSize(width:310,height:128)
    private static let diameter: CGFloat = 18
    private var region: MKCoordinateRegion {
        place.mapRegion(currentLocation:store.automatic,thumbnail:true)
    }

    private struct Pin: Identifiable {
        let id: Int
        let point: CGPoint
        let number: String
        let band: Int
        let validity: ClosedRange<Date>
    }

    private func project(_ stations: [Monitor], on shot: MKMapSnapshotter.Snapshot) -> [Pin] {
        let size = Self.size
        let radius = Self.diameter / 2
        let safe = CGRect(origin:.zero,size:size).insetBy(dx:radius+2,dy:radius+2)
        let center = CGPoint(x:size.width/2,y:size.height/2)
        var result: [Pin] = []
        // Snapshot coordinates on macOS use the bottom-left origin. Leave room
        // for the center dot, the expand button and Apple's map attribution.
        for row in stations {
            let raw = shot.point(for:.init(latitude:row.location.lat,longitude:row.location.lon))
            let p = CGPoint(x:raw.x, y:size.height-raw.y)
            guard safe.contains(p),
                  hypot(p.x - (size.width-19), p.y-19) >= radius+14,
                  !(p.x < 88+radius && p.y > size.height-18-radius),
                  hypot(p.x-center.x,p.y-center.y) >= radius+6 else { continue }
            let score = row.particleAQI
            result.append(Pin(id:row.id, point:p, number:score > 500 ? "500+" : String(score),
                              band:AQI.band(score), validity:row.validity))
        }
        return result
    }

    // Both providers return nearest first. Keep occluded candidates so they can
    // replace an expired marker without projecting the whole feed again.
    private func layout(_ pins: [Pin], at date: Date) -> [Pin] {
        var result: [Pin] = []
        for pin in pins where pin.validity.contains(date) {
            let p = pin.point
            if !result.contains(where: { hypot(p.x-$0.point.x,p.y-$0.point.y) < Self.diameter+1 }) {
                result.append(pin)
            }
        }
        return result
    }

    var body: some View {
        Button(action:open) {
            ZStack {
                if let snapshot {
                    Image(nsImage:snapshot.image).resizable()
                    ForEach(markers) { pin in
                        let band = pin.band
                        Text(pin.number)
                            .font(.system(size:9,weight:.bold,design:.rounded))
                            .fontWidth(pin.number.count >= 3 ? .condensed : .standard)
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .frame(width:Self.diameter-2.5)
                            .foregroundStyle(band < 3 ? Color.black : Color.white)
                            .frame(width:Self.diameter,height:Self.diameter)
                            .background(palette[band],in:Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.9),lineWidth:0.75))
                            .shadow(color:.black.opacity(0.22),radius:1,y:0.5)
                            .position(pin.point)
                    }
                    Circle().fill(.blue).frame(width:10,height:10)
                        .overlay(Circle().strokeBorder(.white,lineWidth:1.5))
                        .shadow(color:.black.opacity(0.35),radius:2)
                    if markers.isEmpty && !loading {
                        Text(failed ? "Stations unavailable" : "No recent stations nearby")
                            .font(.caption).padding(.horizontal,8).padding(.vertical,4)
                            .background(.regularMaterial,in:Capsule()).offset(y:25)
                    }
                } else if failed {
                    Label("Open air quality map",systemImage:"map").font(.callout)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width:Self.size.width,height:Self.size.height)
            .background(.quaternary.opacity(0.5))
            .overlay(alignment:.topTrailing) {
                Image(systemName:"arrow.up.left.and.arrow.down.right")
                    .font(.system(size:11,weight:.semibold))
                    .frame(width:24,height:24)
                    .background(.regularMaterial,in:Circle())
                    .shadow(color:.black.opacity(0.15),radius:2,y:1).padding(7)
            }
            .clipShape(RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12)
                .strokeBorder(hovering ? Color.accentColor : .primary.opacity(0.12),lineWidth:hovering ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onChange(of:store.now) { old, new in
            if candidates.contains(where: { $0.validity.contains(old) != $0.validity.contains(new) }) {
                markers = layout(candidates, at:new)
            }
        }
        .accessibilityLabel("Open map preview for " + place.name)
        .help("Individual stations’ estimated US particle AQI. Click to open the map.")
        .task(id:store.panelVisible ? Request(checked:store.checked,scheme:scheme) : nil) {
            guard store.panelVisible else { return }
            if renderedScheme != scheme { snapshot = nil }
            await load()
        }
    }

    @MainActor private func load() async {
        if snapshot != nil, !failed, let checked, checked >= (store.checked ?? .distantPast),
           Date().timeIntervalSince(checked) < Double(store.interval * 60) { return }
        loading = true
        failed = false
        let bounds = StationBounds(center:place,width:region.span.longitudeDelta,height:region.span.latitudeDelta)
        async let rows = store.service.mapStations(center:place,bounds:bounds)
        if snapshot == nil {
            let options = MKMapSnapshotter.Options()
            let style = MKStandardMapConfiguration(elevationStyle:.flat, emphasisStyle:.muted)
            style.pointOfInterestFilter = .excludingAll
            options.preferredConfiguration = style
            options.appearance = NSAppearance(named:scheme == .dark ? .darkAqua : .aqua)
            options.size = Self.size
            options.region = region
            let image = try? await MKMapSnapshotter(options:options).start()
            guard !Task.isCancelled else { return }
            snapshot = image
            renderedScheme = scheme
        }
        do {
            let result = try await rows
            guard !Task.isCancelled else { return }
            if let snapshot {
                let pins = project(result, on:snapshot)
                candidates = pins
                markers = layout(pins, at:store.now)
            }
            checked = Date()
            failed = snapshot == nil
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}
