import SwiftUI
import MapKit
import Combine

private final class AirPin: NSObject, MKAnnotation {
    var station: Monitor?
    let coordinate: CLLocationCoordinate2D
    init(place: Place, station: Monitor? = nil) {
        coordinate = .init(latitude: place.lat, longitude: place.lon)
        self.station = station
    }
}

@MainActor
final class StationMap: NSObject, ObservableObject, MKMapViewDelegate {
    @Published private(set) var count = 0
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    @Published private(set) var checked: Date?
    @Published private(set) var selected: Monitor?
    @Published private(set) var credit: String?
    @Published private(set) var showOnRight = false
    @Published private(set) var focus: Place
    private(set) var now = Date() {
        willSet { if selected != nil { objectWillChange.send() } }
    }
    @Published private(set) var panned = false
    let store: Store
    private weak var map: MKMapView?
    private var pins = [Int:AirPin]()
    private var nextExpiry = Date.distantFuture
    private let images = NSCache<NSNumber,NSImage>()
    private var centerPin: AirPin?
    private var loaded: StationBounds?
    private var initialLayout: Task<Void,Never>?
    private var pending: Task<Void,Never>?
    private var info: Task<Void,Never>?
    private var refresh: AnyCancellable?
    private var menuLocation: AnyCancellable?
    private var lastAttempt = Date.distantPast
    private var active = false
    private var outsideRange = false
    private var currentLocation: Bool

    init(store: Store) {
        self.store = store
        currentLocation = store.automatic && store.place != nil
        focus = store.place ?? Place(name:"Almaty", lat:43.244, lon:76.925)
        super.init()
        images.countLimit = 96
    }

    func attach(_ map: MKMapView) {
        self.map = map
        map.delegate = self
        let style = MKStandardMapConfiguration(elevationStyle:.flat, emphasisStyle:.muted)
        style.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = style
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.showsPitchControl = false
        map.showsZoomControls = true
        map.showsScale = true
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance:300, maxCenterCoordinateDistance:100_000)
        map.setRegion(region(for:focus), animated:false)
        let pin = AirPin(place: focus)
        centerPin = pin
        map.addAnnotation(pin)
    }

    func start() {
        active = true
        now = Date()
        // MapKit refits its region when the SwiftUI host first sizes the window.
        // Apply the city extent after layout, before loading the first viewport.
        loading = true
        initialLayout = Task {
            try? await Task.sleep(for:.milliseconds(180))
            guard !Task.isCancelled, active, let map else { return }
            map.window?.contentView?.layoutSubtreeIfNeeded()
            map.setRegion(region(for:focus), animated:false)
            initialLayout = nil
            reload()
        }
        refresh = store.$now.dropFirst().sink { [weak self] date in
            guard let self else { return }
            self.now = date
            self.expire()
            if !self.loading && date.timeIntervalSince(self.lastAttempt) >= Double(self.store.interval*60) {
                self.reload()
            }
        }
        menuLocation = store.$place.map { $0 != nil }.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    func closeWindow() { map?.window?.performClose(nil) }

    func stop() {
        active = false
        map?.delegate = nil
        initialLayout?.cancel()
        pending?.cancel()
        info?.cancel()
        refresh?.cancel()
        menuLocation?.cancel()
    }

    private func region(for location: Place) -> MKCoordinateRegion {
        location.mapRegion(currentLocation:currentLocation,thumbnail:false)
    }

    func recenter() { go(to:focus,current:currentLocation) }

    func goToMenuLocation() {
        if let place = store.place { go(to:place,current:store.automatic) }
    }

    func go(to place: Place, current: Bool = false) {
        guard let map else { return }
        if loaded?.contains(place) != true {
            checked = nil
            loaded = nil
            replace(with:[])
        }
        currentLocation = current
        focus = place
        dismiss()
        if let centerPin { map.removeAnnotation(centerPin) }
        let pin = AirPin(place:place)
        centerPin = pin
        map.addAnnotation(pin)
        map.setRegion(region(for:place), animated:false)
        schedule()
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        guard active, initialLayout == nil else { return }
        schedule()
    }

    private func schedule() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for:.milliseconds(400))
            guard !Task.isCancelled, active else { return }
            update(force:false)
        }
    }

    func reload() {
        pending?.cancel()
        update(force:true)
    }

    private func update(force: Bool) {
        guard active, let map else { return }
        let region = map.region
        let width = region.span.longitudeDelta, height = region.span.latitudeDelta
        let center = Place(name:"", lat:region.center.latitude, lon:region.center.longitude)
        guard center.valid else { return }
        let isPanned = center.distance(to:focus.lat,focus.lon) > 15
        if panned != isPanned { panned = isPanned }
        if loading { loading = false }
        expire()
        updateCount()
        if width > 1.6 || height > 1.0 {
            outsideRange = true
            message = "Zoom in to see nearby stations"
            replace(with:[])
            loaded = nil
            lastAttempt = Date()
            return
        }
        if outsideRange { outsideRange = false; message = nil }
        if !force, loaded?.contains(center, width:width, height:height) == true,
           let checked, now.timeIntervalSince(checked) < Double(store.interval * 60) { return }
        let bounds = StationBounds(center:center, width:width, height:height)
        loading = true
        message = nil
        lastAttempt = Date()
        pending = Task {
            do {
                let rows = try await store.service.mapStations(center:center, bounds:bounds)
                guard !Task.isCancelled else { return }
                now = Date()
                loaded = bounds
                checked = now
                replace(with:rows.filter { $0.current(at:now) })
            } catch {
                guard !Task.isCancelled else { return }
                message = "Couldn’t refresh stations. Check your connection."
                expire()
            }
            loading = false
        }
    }

    private func replace(with stations: [Monitor]) {
        guard let map else { return }
        let chosen = selected?.id
        var remaining = pins
        var added = [AirPin]()
        nextExpiry = .distantFuture
        for station in stations {
            let id = station.id
            nextExpiry = min(nextExpiry,station.validity.upperBound)
            if let pin = remaining[id], let old = pin.station,
               old.location.lat == station.location.lat, old.location.lon == station.location.lon {
                remaining[id] = nil
                pin.station = station
                if (old.name != station.name || old.particleAQI != station.particleAQI),
                   let view = map.view(for:pin) {
                    configure(view, for:pin, selected:chosen == id)
                }
            } else {
                let pin = AirPin(place:station.location,station:station)
                pins[id] = pin
                added.append(pin)
            }
        }
        // A moved station has a new pin with the same ID. Retire only the old object.
        for (id,pin) in remaining where pins[id] === pin { pins[id] = nil }
        if !remaining.isEmpty { map.removeAnnotations(Array(remaining.values)) }
        if !added.isEmpty { map.addAnnotations(added) }
        if let chosen {
            if let pin = pins[chosen], map.visibleMapRect.contains(MKMapPoint(pin.coordinate)) {
                if map.selectedAnnotations.contains(where: { $0 === pin }) {
                    selected = pin.station
                    showOnRight = map.convert(pin.coordinate, toPointTo:map).x < map.bounds.midX
                } else {
                    map.selectAnnotation(pin, animated:false)
                }
            } else { dismiss() }
        }
        updateCount()
    }

    private func expire() {
        guard now > nextExpiry else { return }
        let expired = pins.filter { $0.value.station?.current(at:now) != true }
        if !expired.isEmpty {
            if let id = selected?.id, expired[id] != nil { dismiss() }
            map?.removeAnnotations(Array(expired.values))
            for id in expired.keys { pins[id] = nil }
            updateCount()
        }
        nextExpiry = pins.values.compactMap { $0.station?.validity.upperBound }.min() ?? .distantFuture
    }

    private func updateCount() {
        guard let map else { return }
        let rect = map.visibleMapRect
        if let selected, let pin = pins[selected.id], !rect.contains(MKMapPoint(pin.coordinate)) {
            dismiss()
        }
        let visible = pins.values.reduce(into:0) { total, pin in
            if rect.contains(MKMapPoint(pin.coordinate)) { total += 1 }
        }
        if count != visible { count = visible }
    }

    func dismiss() {
        info?.cancel()
        selected = nil
        credit = nil
        if let map {
            for pin in map.selectedAnnotations { map.deselectAnnotation(pin, animated:false) }
        }
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        guard let pin = view.annotation as? AirPin, let station = pin.station else { return }
        showOnRight = mapView.convert(pin.coordinate, toPointTo:mapView).x < mapView.bounds.midX
        selected = station
        view.image = marker(for:station, selected:true)
        info?.cancel()
        credit = nil
        if !station.hydromet {
            info = Task {
                let value = await store.service.attribution(for:station.id)
                if !Task.isCancelled { credit = value }
            }
        }
    }

    func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
        guard let pin = view.annotation as? AirPin, let station = pin.station else { return }
        view.image = marker(for:station, selected:false)
        if selected?.id == station.id && pins[station.id] === pin {
            info?.cancel()
            selected = nil
        }
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let pin = annotation as? AirPin else { return nil }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier:"Reading") ??
            MKAnnotationView(annotation:annotation, reuseIdentifier:"Reading")
        view.annotation = pin
        view.canShowCallout = false
        view.collisionMode = .circle
        view.isEnabled = pin.station != nil
        view.displayPriority = pin.station == nil ? .required : .defaultHigh
        configure(view, for:pin, selected:pin.station != nil && selected?.id == pin.station?.id)
        return view
    }

    private func configure(_ view: MKAnnotationView, for pin: AirPin, selected: Bool) {
        view.image = marker(for:pin.station,selected:selected)
        if let row = pin.station {
            let label = "\(row.name) · US AQI ≈\(row.number) · \(AQI.names[AQI.band(row.particleAQI)])"
            view.toolTip = label
            view.setAccessibilityLabel(label)
        } else {
            view.toolTip = focus.name
            view.setAccessibilityLabel(focus.name)
        }
    }

    private func marker(for row: Monitor?, selected: Bool) -> NSImage {
        let score = row?.particleAQI
        let key = NSNumber(value:score ?? -1)
        if !selected, let image = images.object(forKey:key) { return image }
        let diameter: CGFloat = score == nil ? 14 : selected ? 42 : 32
        let side = diameter + 4
        let index = AQI.band(score ?? 0)
        let fill = score == nil ? NSColor.systemBlue : NSColor(palette[index])
        let label = row?.number ?? ""
        let ink: NSColor = index < 3 ? NSColor(white:0.09,alpha:1) : .white
        let image = NSImage(size:.init(width:side,height:side),flipped:false) { bounds in
            let disk = NSBezierPath(ovalIn:bounds.insetBy(dx:2,dy:2))
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width:0,height:-0.5)
            shadow.shadowBlurRadius = 2
            shadow.shadowColor = .black.withAlphaComponent(0.4)
            shadow.set()
            fill.setFill()
            disk.fill()
            NSGraphicsContext.restoreGraphicsState()
            (selected ? NSColor.systemBlue : NSColor.white).setStroke()
            disk.lineWidth = selected ? 3 : score == nil ? 2 : 1
            disk.stroke()
            let size: CGFloat = (selected ? 15 : 12) - (label.count > 3 ? 2 : 0)
            let text = NSAttributedString(string:label,attributes:[
                .font:NSFont.systemFont(ofSize:size,weight:.semibold), .foregroundColor:ink])
            let measure = text.size()
            text.draw(at:.init(x:(side-measure.width)/2,y:(side-measure.height)/2))
            return true
        }
        if !selected { images.setObject(image, forKey:key) }
        return image
    }
}
