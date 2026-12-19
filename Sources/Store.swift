import AppKit
import CoreLocation
import Combine

@MainActor
final class Store: NSObject, ObservableObject, @MainActor CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    let service = AirService()
    @Published private(set) var place: Place?
    @Published private(set) var automatic = true
    @Published private(set) var reading: Reading? {
        didSet { if !panelVisible && !mapVisible { updateClock() } }
    }
    @Published private(set) var checked: Date?
    @Published private(set) var now = Date()
    @Published private(set) var refreshing = false
    @Published private(set) var warning: String?
    @Published private(set) var locating = false
    @Published var settings = false
    @Published var panelVisible = false {
        didSet { updateClock() }
    }
    var mapVisible = false {
        didSet { updateClock() }
    }
    @Published var interval = 5 {
        didSet {
            UserDefaults.standard.set(interval, forKey: "minutes")
            schedule()
        }
    }
    private var lastLocation: Date?
    private var timer: Timer?
    private var timeout: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var naming: Task<Void, Never>?
    private var clock: Timer?
    private var wake: AnyCancellable?

    var current: Reading? {
        guard let reading, reading.current(at: now) else { return nil }
        return reading
    }

    func start() {
        let saved = UserDefaults.standard.integer(forKey: "minutes")
        if [2,5,10,15].contains(saved) { interval = saved }
        if let data = UserDefaults.standard.data(forKey:"pin"),
           let pin = try? JSONDecoder().decode(Place.self, from: data), pin.valid {
            automatic = false
            place = pin
        }
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.delegate = self
        wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh(locate: true) }
        refresh(locate: true)
    }

    // Relative ages need a clock only while a view is open. The menu still
    // needs to clear an expired reading even if the next fetch fails or stalls.
    private func updateClock() {
        let visible = panelVisible || mapVisible
        if visible {
            now = Date()
            if let clock, clock.isValid, clock.timeInterval == 15 { return }
        }
        clock?.invalidate()
        clock = nil
        let fire: Date
        if visible {
            fire = now.addingTimeInterval(15)
        } else if let reading = current {
            fire = reading.time.addingTimeInterval(reading.origin.lifetime + 0.1)
        } else { return }
        let timer = Timer(fire:fire, interval:visible ? 15 : 0, repeats:visible) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
        if visible { timer.tolerance = 2 }
        RunLoop.main.add(timer, forMode:.common)
        clock = timer
    }

    private func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Double(interval * 60), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = 5
    }

    func setPlace(_ pin: Place?) {
        manager.stopUpdatingLocation()
        timeout?.cancel()
        locating = false
        task?.cancel()
        naming?.cancel()
        refreshing = false
        reading = nil
        checked = nil
        warning = nil
        lastLocation = nil
        automatic = pin == nil
        place = pin
        if let pin { UserDefaults.standard.set(try? JSONEncoder().encode(pin), forKey:"pin") }
        else { UserDefaults.standard.removeObject(forKey:"pin") }
        settings = false
        refresh(locate: true)
    }

    func refresh(locate: Bool = false) {
        now = Date()
        guard !refreshing, !locating else { return }
        schedule()
        if automatic && (locate || place == nil || now.timeIntervalSince(lastLocation ?? .distantPast) > 600) {
            switch manager.authorizationStatus {
            case .denied, .restricted:
                locationFailed(denied: true)
            case .notDetermined:
                NSApp.activate()
                manager.requestWhenInUseAuthorization()
                requestFix()
            default:
                requestFix()
            }
        } else { load() }
    }

    private func requestFix() {
        locating = true
        warning = nil
        manager.requestLocation()
        timeout?.cancel()
        timeout = Task {
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, locating else { return }
            manager.stopUpdatingLocation()
            locationFailed(denied: false)
        }
    }

    private func locationFailed(denied: Bool) {
        locating = false
        timeout?.cancel()
        if denied || now.timeIntervalSince(lastLocation ?? .distantPast) > 1800 {
            task?.cancel()
            naming?.cancel()
            refreshing = false
            place = nil
            reading = nil
            checked = nil
            warning = denied ? "Allow AirBar in System Settings → Privacy & Security → Location Services, or choose a city." :
                "No location fix. Check Wi-Fi and Location Services or choose a city."
        } else {
            warning = "Using the last known location."
            load()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard automatic else { return }
        switch manager.authorizationStatus {
        case .denied, .restricted: locationFailed(denied: true)
        case .authorizedAlways, .authorizedWhenInUse:
            if !locating && place == nil { refresh(locate: true) }
        default: break
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard automatic, locating else { return }
        locationFailed(denied: (error as? CLError)?.code == .denied)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard automatic, locating, let fix = locations.last else { return }
        timeout?.cancel()
        guard (0...5000).contains(fix.horizontalAccuracy), abs(fix.timestamp.timeIntervalSinceNow) < 600 else {
            locationFailed(denied: false)
            return
        }
        locating = false
        lastLocation = Date()
        let lat = fix.coordinate.latitude, lon = fix.coordinate.longitude
        let moved = (place?.distance(to: lat, lon) ?? .infinity) > 1
        if moved { reading = nil; checked = nil }
        place = Place(name: moved ? "Current location" : (place?.name ?? "Current location"), lat: lat, lon: lon)
        if moved || place?.name == "Current location" {
            naming?.cancel()
            naming = Task {
                let mark = try? await CLGeocoder().reverseGeocodeLocation(fix).first
                guard !Task.isCancelled, let city = mark?.locality ?? mark?.administrativeArea else { return }
                place?.name = city
            }
        }
        load()
    }

    private func load() {
        guard let place else { return }
        refreshing = true
        task?.cancel()
        task = Task {
            do {
                let result = try await service.reading(for: place, previous: current)
                guard !Task.isCancelled else { return }
                now = Date()
                checked = now
                reading = result
                if now.timeIntervalSince(lastLocation ?? now) < 600 { warning = nil }
                refreshing = false
                guard case .sensors = result.origin else { return }
                let credited = await service.attributed(result)
                if !Task.isCancelled { reading = credited }
            } catch {
                guard !Task.isCancelled else { return }
                now = Date()
                refreshing = false
                warning = current == nil ? "Couldn’t get a current reading. Retrying automatically." :
                    "Refresh failed. Showing the last reading."
            }
        }
    }
}
