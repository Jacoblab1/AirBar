import Foundation

extension Place {
    var nearBishkek: Bool { distance(to: 42.87, 74.59) < 35 }
    var airNowStations: Bool {
        airNowRegion || ((41...84).contains(lat) && (-142 ... -52).contains(lon))
    }
}

extension AQI {
    static func coarse(_ pm: Double) -> Int {
        let x = Int(pm.rounded(.down))
        let high = [54, 154, 254, 354, 424, 604]
        guard let i = high.firstIndex(where: { $0 >= x }) else { return 501 }
        let low = i == 0 ? 0 : high[i-1] + 1
        let base = i == 0 ? 0 : limits[i] + 1
        return base + Int((Double((x-low) * (limits[i+1]-base)) / Double(high[i]-low)).rounded())
    }

    // Keys are hours before the latest period. Never collapse gaps in the series.
    static func nowCast(_ hours: [Int:Double]) -> Double? {
        let valid = hours.filter { (0..<12).contains($0.key) && (0...2000).contains($0.value) }
        guard valid.keys.filter({ $0 < 3 }).count >= 2,
              let low = valid.values.min(), let high = valid.values.max() else { return nil }
        if low == high { return high }
        let weight = max(0.5, low / high)
        var numerator = 0.0, denominator = 0.0
        for i in 0..<12 {
            guard let x = valid[i] else { continue }
            let w = pow(weight, Double(i))
            numerator += x * w
            denominator += w
        }
        return numerator / denominator
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count-1)/2] + sorted[sorted.count/2]) / 2
    }

    // Require a majority around the median. Two disagreeing readings cannot validate
    // each other, and a large spike cannot justify its own inclusion.
    static func consensus(_ values: [Double]) -> [Int] {
        guard values.count >= 2 else { return [] }
        let middle = median(values)
        let supported = values.indices.filter { i in
            let a = values[i]
            return abs(a - middle) <= max(5, middle * 0.5) &&
                values.indices.contains { j in
                    i != j && abs(a - values[j]) <= max(5, min(a, values[j]) * 0.75)
                }
        }
        return supported.count > values.count / 2 ? supported : []
    }
}

// Keep the national feeds reusable when changing cities. Index observations by
// latitude once per download, without retaining forecasts or unused CSV columns.
struct AirNowRows {
    enum Format { case reportingArea, hourly }
    struct Row {
        let latitude: Double
        let text: String
    }
    let rows: [Row]

    init(_ data: Data, format: Format) {
        rows = data.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to:UInt8.self)
            var result = [Row]()
            var needsHeader = format == .hourly
            for line in bytes.split(whereSeparator: { $0 == UInt8(ascii:"\n") || $0 == UInt8(ascii:"\r") }) {
                switch format {
                case .reportingArea:
                    let fields = line.split(separator:UInt8(ascii:"|"), maxSplits:11, omittingEmptySubsequences:false)
                    guard fields.count == 12, fields[5].elementsEqual("O".utf8),
                          let lat = Double(String(decoding:fields[9], as:UTF8.self)) else { continue }
                    result.append(Row(latitude:lat, text:String(decoding:line, as:UTF8.self)))
                case .hourly:
                    if needsHeader {
                        guard Self.fields(String(decoding:line, as:UTF8.self)).prefix(18).elementsEqual([
                            "AQSID","SiteName","Status","EPARegion","Latitude","Longitude","Elevation","GMTOffset",
                            "CountryCode","StateName","ValidDate","ValidTime","DataSource","ReportingArea_PipeDelimited",
                            "OZONE_AQI","PM10_AQI","PM25_AQI","NO2_AQI"]) else { return [] }
                        needsHeader = false
                    } else if let row = Self.hourlyRow(line) {
                        result.append(row)
                    }
                }
            }
            return result
        }
    }

    // Every field is quoted. Commas inside station names and agencies are data.
    static func fields(_ line: String) -> [String] {
        guard line.first == "\"", line.last == "\"" else { return [] }
        return String(line.dropFirst().dropLast()).components(separatedBy: "\",\"")
    }

    private static func hourlyRow(_ line: Slice<UnsafeBufferPointer<UInt8>>) -> Row? {
        let quote = UInt8(ascii:"\""), comma = UInt8(ascii:",")
        guard line.first == quote, line.last == quote else { return nil }
        var column = 0, start = line.startIndex + 1
        var latitude: Double?
        var hasAQI = false
        // Stop after the last AQI field. Keep the original quoted prefix for
        // the small number of stations that pass the local distance filter.
        for i in line.indices where line[i] == quote {
            let end = i + 1 == line.endIndex
            guard end || (i + 2 < line.endIndex && line[i+1] == comma && line[i+2] == quote) else { continue }
            guard start <= i else { return nil }
            if column == 2 && !line[start..<i].elementsEqual("Active".utf8) { return nil }
            if column == 4 { latitude = Double(String(decoding:line[start..<i],as:UTF8.self)) }
            if column >= 14 && i > start { hasAQI = true }
            if column == 17 {
                guard hasAQI, let latitude else { return nil }
                return Row(latitude:latitude, text:String(decoding:line[...i],as:UTF8.self))
            }
            column += 1
            start = i + 3
        }
        return nil
    }
}

extension Parser {
    // AirNow's dated HourlyAQObs file uses UTC at the START of each sampling hour.
    static func hourlyStation(_ data: Data, place: Place, start: Date, now: Date) -> Reading? {
        hourlyStation(AirNowRows(data,format:.hourly),place:place,start:start,now:now)
    }

    static func hourlyStation(_ feed: AirNowRows, place: Place, start: Date, now: Date) -> Reading? {
        let end = start.addingTimeInterval(3600)
        guard (0...7200).contains(now.timeIntervalSince(end)) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MM/dd/yyyy"
        let date = formatter.string(from: start)
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: start)
        var best = 10.0
        var reading: Reading?
        for row in feed.rows where abs(row.latitude - place.lat) < 0.1 {
            let f = AirNowRows.fields(row.text)
            guard f.count >= 18, f[2] == "Active", f[10] == date, f[11] == time,
                  let lon = Double(f[5]),
                  (-180...180).contains(lon) else { continue }
            let distance = place.distance(to: row.latitude, lon)
            guard distance <= best else { continue }
            var pollutants = [(String, Int)]()
            for (i, name) in ["Ozone", "PM₁₀", "PM₂.₅", "NO₂"].enumerated() {
                if let x = Double(f[14+i]), (0...500).contains(x) { pollutants.append((name, Int(x.rounded()))) }
            }
            pollutants.sort { $0.1 > $1.1 }
            guard let high = pollutants.first else { continue }
            best = distance
            let name = f[1].replacingOccurrences(of: "\"\"", with: "\"")
            reading = Reading(value: high.1, time: end, origin: .airNow(
                area: name + String(format:" · %.1f km", distance), agency: f[12], pollutants: pollutants))
        }
        return reading
    }
}

enum KyrgyzHydromet {
    struct Station {
        let location: Place
        let id: Int
        let distance: Double
        let time: Date
        let pm: Double
        let coarse: Double?
    }
    // Both feeds use Bishkek wall time. History omits the seconds field.
    private static let localTime = Date.ISO8601FormatStyle(dateTimeSeparator:.space,
        timeZone:TimeZone(identifier:"Asia/Bishkek")!).year().month().day().time(includingFractionalSeconds:false)

    static func allStations(_ data: Data, place: Place, now: Date) throws -> [Station] {
        let rows = try JSONSerialization.jsonObject(with: data) as? [[String:Any]] ?? []
        var sites = [Int:Station]()
        for item in rows {
            guard let id = item["id"] as? Int, let lat = item["lat"] as? Double,
                  let lon = item["long"] as? Double, (42...44).contains(lat), (73...76).contains(lon),
                  let stamp = item["measurementDate"] as? String, let date = try? localTime.parse(stamp),
                  (0...7200).contains(now.timeIntervalSince(date)),
                  let pm = concentration(item["pm25"]), date > (sites[id]?.time ?? .distantPast)
            else { continue }
            let km = place.distance(to: lat, lon)
            let name = item["name"] as? String ?? "Station \(id)"
            sites[id] = Station(location:Place(name:name,lat:lat,lon:lon), id:id, distance:km, time:date, pm:pm, coarse:concentration(item["pm10"]))
        }
        return sites.values.sorted { $0.distance < $1.distance }
    }

    static func stations(_ data: Data, place: Place, now: Date) throws -> [Station] {
        let sites = try allStations(data, place:place, now:now).filter { $0.distance <= 10 }
        guard let latest = sites.map(\.time).max() else { return [] }
        return Array(sites.lazy.filter { latest.timeIntervalSince($0.time) < 600 }.prefix(5))
    }

    private static func concentration(_ raw: Any?) -> Double? {
        guard let x = (raw as? Double) ?? Double(raw as? String ?? ""), (0...2000).contains(x) else { return nil }
        return x
    }

    static func reading(_ stations: [Station], histories: [Int:Data]) -> Reading? {
        var weighted = [Station]()
        for station in stations {
            guard let data = histories[station.id],
                  let rows = try? JSONSerialization.jsonObject(with: data) as? [[String:Any]] else { continue }
            var fine = [0:station.pm], coarse = [Int:Double]()
            coarse[0] = station.coarse
            for row in rows {
                guard let stamp = row["measurementDate"] as? String, let t = try? localTime.parse(stamp + ":00") else { continue }
                let hours = station.time.timeIntervalSince(t) / 3600
                let index = Int(hours.rounded())
                guard (1..<12).contains(index), abs(hours-Double(index)) < 0.15 else { continue }
                fine[index] = concentration(row["pm25"])
                coarse[index] = concentration(row["pm10"])
            }
            if let pm = AQI.nowCast(fine) {
                weighted.append(Station(location:station.location, id:station.id, distance:station.distance, time:station.time,
                                        pm:pm, coarse:station.coarse == nil ? nil : AQI.nowCast(coarse)))
            }
        }
        let useHistory = weighted.count >= 3
        let candidates = useHistory ? weighted : stations
        let selected = AQI.consensus(candidates.map(\.pm)).map { candidates[$0] }
        guard selected.count >= 3 else { return nil }
        let pm = AQI.median(selected.map(\.pm))
        let coarse = selected.compactMap(\.coarse)
        let accepted = AQI.consensus(coarse).map { coarse[$0] }
        let pm10 = accepted.count >= 3 ? AQI.median(accepted) : nil
        let score = max(AQI.estimate(pm), pm10.map(AQI.coarse) ?? 0)
        return Reading(value:score, time:selected.map(\.time).min()!,
            origin:.bishkek(pm:pm, pm10:pm10, count:selected.count, radius:selected.map(\.distance).max()!,
                            nowCast:useHistory))
    }
}
