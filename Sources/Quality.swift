import Foundation
import CoreLocation

struct Place: Codable, Equatable {
    var name: String
    let lat: Double
    let lon: Double

    func distance(to latitude: Double, _ longitude: Double) -> Double {
        CLLocation(latitude: lat, longitude: lon)
            .distance(from: CLLocation(latitude: latitude, longitude: longitude)) / 1000
    }

    var valid: Bool { (-90...90).contains(lat) && (-180...180).contains(lon) }

    var airNowRegion: Bool {
        ((24...50).contains(lat) && (-126 ... -66).contains(lon))
        || ((51...72).contains(lat) && lon < -129)
        || ((18...23).contains(lat) && (-161 ... -154).contains(lon))
        || ((17...19).contains(lat) && (-68 ... -64).contains(lon))
    }
}

enum AQI {
    // EPA 2024 PM2.5 breakpoints. Truncate concentration to tenths before interpolation.
    static func estimate(_ pm: Double) -> Int {
        let x = floor(pm * 10) / 10
        let bands: [(Double, Double, Int, Int)] = [
            (0,9,0,50), (9.1,35.4,51,100), (35.5,55.4,101,150),
            (55.5,125.4,151,200), (125.5,225.4,201,300), (225.5,325.4,301,500)
        ]
        for (low, high, a, b) in bands where x <= high {
            return a + Int(((x - low) * Double(b - a) / (high - low)).rounded())
        }
        return 501
    }

    static let limits = [0, 50, 100, 150, 200, 300, 500]
    static let names = ["Good", "Moderate", "Unhealthy for Sensitive Groups",
                        "Unhealthy", "Very Unhealthy", "Hazardous"]
    static func band(_ value: Int) -> Int {
        limits.dropFirst().firstIndex { value <= $0 }.map { $0 - 1 } ?? 5
    }

    static func position(_ value: Int) -> Double {
        let i = band(value)
        let fraction = Double(value - limits[i]) / Double(limits[i+1] - limits[i])
        return min(1, (Double(i) + fraction) / 6)
    }
}

struct Monitor: Identifiable {
    let location: Place
    let id: Int
    let name: String
    let network: String
    let distance: Double
    let pm: Double
    let time: Date
    var credit: String?
    var reference = false
    var pm10: Double?
    var hydromet = false
    var particleAQI: Int { max(AQI.estimate(pm), pm10.map(AQI.coarse) ?? 0) }
    var number: String { particleAQI > 500 ? "500+" : String(particleAQI) }
    var validity: ClosedRange<Date> {
        time.addingTimeInterval(-300)...time.addingTimeInterval(reference || hydromet ? 7200 : 1800)
    }
    func current(at date: Date) -> Bool { validity.contains(date) }
}

struct Reading {
    enum Origin {
        case airNow(area: String, agency: String, pollutants: [(String, Int)])
        case sensors(pm: Double, monitors: [Monitor])
        case bishkek(pm: Double, pm10: Double?, count: Int, radius: Double, nowCast: Bool)
        case model(pm25: Double?, pm10: Double?)
        var lifetime: TimeInterval {
            switch self {
            case .sensors(_, let monitors): return monitors.first?.reference == true ? 7200 : 1800
            case .airNow, .bishkek: return 120 * 60
            case .model: return 90 * 60
            }
        }
        var title: String {
            switch self {
            case .airNow: return "AirNow observation"
            case .sensors(_, let monitors): return monitors.first?.reference == true ? "Reference estimate" : "Sensor estimate"
            case .bishkek(_,_,_,_,let weighted): return weighted ? "Particle NowCast" : "Particle estimate"
            case .model: return "Regional model"
            }
        }
    }
    let value: Int
    let time: Date
    var origin: Origin
    var number: String { value > 500 ? "500+" : String(value) }
    var category: String { AQI.names[AQI.band(value)] }
    var estimated: Bool { if case .airNow = origin { return false }; return true }
    func current(at date: Date) -> Bool {
        (-300...origin.lifetime).contains(date.timeIntervalSince(time))
    }
}

enum Parser {
    private static let iso = ISO8601DateFormatter()
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static func date(_ stamp: String) -> Date? {
        // AirGradient normally sends UTC with a zero millisecond component.
        if stamp.hasSuffix(".000Z"), stamp.utf8.count == 24 {
            return try? Date.ISO8601FormatStyle(includingFractionalSeconds:true).parse(stamp)
        }
        if stamp.hasSuffix("Z"), stamp.utf8.count == 20 {
            return try? Date.ISO8601FormatStyle().parse(stamp)
        }
        return fractional.date(from:stamp) ?? iso.date(from:stamp)
    }

    private struct Area: Decodable {
        struct Point: Decodable {
            let locationId: Int?
            let locationName, dataSource, measuredAt, sensorType: String?
            let pm25, pm10, latitude, longitude: Double?
        }
        let data: [Point]
    }

    static func monitors(_ data: Data, coarse: Data? = nil, place: Place, now: Date) throws -> [Monitor] {
        let rows = try JSONDecoder().decode(Area.self, from: data).data
        var particles = [Int:(Date, Double)]()
        if let coarse, let batch = try? JSONDecoder().decode(Area.self, from: coarse) {
            for point in batch.data {
                guard let id = point.locationId, let x = point.pm10, (0...2000).contains(x),
                      let stamp = point.measuredAt, let time = date(stamp) else { continue }
                particles[id] = (time, x)
            }
        }
        var monitors = [Int: Monitor]()
        for row in rows {
            let reference = row.sensorType == "Reference"
            guard let pm = row.pm25, (0...2000).contains(pm),
                  let id = row.locationId, let lat = row.latitude, let lon = row.longitude,
                  (-90...90).contains(lat), (-180...180).contains(lon),
                  let stamp = row.measuredAt, let time = date(stamp) else { continue }
            let distance = place.distance(to: lat, lon)
            guard time > (monitors[id]?.time ?? .distantPast) else { continue }
            let pm10 = particles[id].flatMap { $0.0 == time ? $0.1 : nil }
            let name = row.locationName ?? "Station \(id)"
            let monitor = Monitor(location:Place(name:name,lat:lat,lon:lon), id:id, name:name,
                network: row.dataSource ?? "AirGradient", distance: distance, pm: pm, time: time, reference:reference, pm10:pm10)
            if monitor.current(at:now) { monitors[id] = monitor }
        }
        return monitors.values.sorted { $0.distance < $1.distance }
    }

    static func nearby(_ data: Data, coarse: Data? = nil, place: Place, now: Date) throws -> Reading? {
        let sorted = try monitors(data, coarse:coarse, place:place, now:now).filter { $0.distance <= 10 }
        let selected: [Monitor]
        if let reference = sorted.first(where: { $0.reference }) {
            selected = [reference]
        } else {
            // Do not count multiple reports from the same spot as corroboration.
            var neighborhood = [Monitor]()
            for row in sorted {
                if neighborhood.contains(where: { other in
                    row.location.distance(to:other.location.lat,other.location.lon) < 0.05
                }) { continue }
                neighborhood.append(row)
                if neighborhood.count == 5 { break }
            }
            selected = AQI.consensus(neighborhood.map(\.pm)).map { neighborhood[$0] }
        }
        guard !selected.isEmpty else { return nil }
        let pm = AQI.median(selected.map(\.pm))
        let pm10 = coarseMedian(selected)
        return Reading(value:max(AQI.estimate(pm),pm10.map(AQI.coarse) ?? 0), time:selected.map(\.time).min()!,
                       origin: .sensors(pm: pm, monitors: selected))
    }

    static func coarseMedian(_ selected: [Monitor]) -> Double? {
        if let first = selected.first, first.reference { return first.pm10 }
        let coarse = selected.compactMap(\.pm10)
        let accepted = AQI.consensus(coarse).map { coarse[$0] }
        return accepted.isEmpty ? nil : AQI.median(accepted)
    }

    static func airNow(_ data: Data, place: Place, now: Date) -> Reading? {
        airNow(AirNowRows(data,format:.reportingArea),place:place,now:now)
    }

    static func airNow(_ feed: AirNowRows, place: Place, now: Date) -> Reading? {
        let offsets = ["EST":-5, "EDT":-4, "CST":-6, "CDT":-5, "MST":-7, "MDT":-6,
                       "PST":-8, "PDT":-7, "AKT":-9, "AKST":-9, "AKDT":-8,
                       "HST":-10, "AST":-4, "AZT":-7]
        var best = 40.0
        var area = "", agency = ""
        var stamp = Date.distantPast
        var values = [String:Int]()
        for row in feed.rows where abs(row.latitude - place.lat) < 0.4 {
            let f = row.text.split(separator: "|", omittingEmptySubsequences: false)
            guard f.count >= 14, let lon = Double(f[10]),
                  let value = Int(f[12]), (0...500).contains(value),
                  let offset = offsets[String(f[3])] else { continue }
            let km = place.distance(to: row.latitude, lon)
            guard km <= best else { continue }
            let date = f[1].split(separator: "/").compactMap { Int($0) }
            let clock = f[2].split(separator: ":").compactMap { Int($0) }
            guard date.count == 3, clock.count == 2,
                  let t = DateComponents(calendar: Calendar(identifier: .gregorian),
                    timeZone: TimeZone(secondsFromGMT: offset * 3600),
                    year: date[2] + 2000, month: date[0], day: date[1],
                    hour: clock[0], minute: clock[1]).date,
                  (-300...7200).contains(now.timeIntervalSince(t)) else { continue }
            let title = [f[7], f[8]].filter { !$0.isEmpty }.joined(separator: ", ")
            if km == best && !values.isEmpty && (title != area || t < stamp) { continue }
            if km < best || t > stamp {
                values.removeAll()
                best = km
                area = title
                stamp = t
                agency = f.count > 16 ? String(f[16]) : ""
            }
            let key = ["PM2.5":"PM₂.₅", "PM10":"PM₁₀", "OZONE":"Ozone"][String(f[11])] ?? String(f[11])
            values[key] = max(values[key] ?? 0, value)
        }
        guard let high = values.values.max() else { return nil }
        return Reading(value: high, time: stamp, origin: .airNow(area: area, agency: agency,
            pollutants: values.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }))
    }

    private struct Model: Decodable {
        struct Current: Decodable {
            let time, us_aqi: Double
            let pm2_5, pm10: Double?
        }
        let current: Current
    }
    static func model(_ data: Data, now: Date) throws -> Reading? {
        let m = try JSONDecoder().decode(Model.self, from: data).current
        guard (0...2000).contains(m.us_aqi) else { return nil }
        let reading = Reading(value: Int(m.us_aqi.rounded()), time: Date(timeIntervalSince1970: m.time),
                              origin: .model(pm25: m.pm2_5, pm10: m.pm10))
        return reading.current(at: now) ? reading : nil
    }
}
