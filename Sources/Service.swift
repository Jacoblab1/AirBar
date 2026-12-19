import Foundation

// Round the envelope outward to a coarse grid, with room for small pans.
struct StationBounds: Equatable {
    let west, south, east, north: Double

    init(center: Place, width: Double, height: Double) {
        let x = max(width/2, 0.08), y = max(height/2, 0.08)
        west = max(-180, floor((center.lon - x) * 10 - 0.5) / 10)
        east = min(180, ceil((center.lon + x) * 10 + 0.5) / 10)
        south = max(-90, floor((center.lat - y) * 10 - 0.5) / 10)
        north = min(90, ceil((center.lat + y) * 10 + 0.5) / 10)
    }

    func contains(_ point: Place, width: Double = 0, height: Double = 0) -> Bool {
        west <= point.lon - width/2 && east >= point.lon + width/2 &&
            south <= point.lat - height/2 && north >= point.lat + height/2
    }

    var query: String { "xmin=\(west)&ymin=\(south)&xmax=\(east)&ymax=\(north)" }
}

actor AirService {
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    private let map = "https://map-data.airgradient.com/map/api/v1"
    private var airNowCache: (rows: AirNowRows, etag: String)?
    private let credits: NSCache<NSNumber,NSString> = {
        let cache = NSCache<NSNumber,NSString>()
        cache.countLimit = 256
        return cache
    }()

    private func fetch(_ url: String, etag: String? = nil, timeout: Double = 12) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard let url = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, [200,304].contains(http.statusCode)
        else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private var hourlyCache: (start: Date, rows: AirNowRows, checked: Date)?
    private var historyCache = [Int:(stamp: Date, data: Data)]()

    private func stationReading(_ place: Place) async -> Reading? {
        let now = Date()
        // HourlyAQObs is normally published about 35 minutes after the period ends.
        let hour = floor(now.timeIntervalSince1970 / 3600) * 3600
        let delay = now.timeIntervalSince1970 - hour
        let offsets = delay >= 30 * 60 ? [1,2] : [2]
        let format = DateFormatter()
        format.locale = Locale(identifier:"en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT:0)
        format.dateFormat = "yyyyMMddHH"
        for offset in offsets {
            let start = Date(timeIntervalSince1970:hour - Double(offset * 3600))
            let stamp = format.string(from:start)
            let url = "https://files.airnowtech.org/airnow/\(stamp.prefix(4))/\(stamp.prefix(8))/HourlyAQObs_\(stamp).dat"
            let rows: AirNowRows
            if let cached = hourlyCache, cached.start == start, now.timeIntervalSince(cached.checked) < 900 {
                rows = cached.rows
            } else if let result = try? await fetch(url) {
                rows = AirNowRows(result.0, format:.hourly)
                hourlyCache = (start, rows, now)
            } else { continue }
            if let result = Parser.hourlyStation(rows, place:place, start:start, now:Date()) { return result }
        }
        return nil
    }

    private func bishkekReading(_ place: Place) async -> Reading? {
        let base = "https://www.meteo.kg/ru/air-quality-data"
        guard let (data, _) = try? await fetch(base + ".json"),
              let sites = try? KyrgyzHydromet.stations(data, place:place, now:Date()),
              sites.count >= 3 else { return nil }
        var histories = [Int:Data]()
        historyCache = historyCache.filter { id, entry in
            sites.contains { $0.id == id && $0.time == entry.stamp }
        }
        await withTaskGroup(of: (Int,Date,Data?).self) { group in
            for site in sites {
                if let cached = historyCache[site.id], cached.stamp == site.time {
                    histories[site.id] = cached.data
                } else {
                    group.addTask {
                        let path = base + "-for-week.json?pointId=\(site.id)&type=PM25"
                        let result = try? await self.fetch(path, timeout:6)
                        return (site.id, site.time, result?.0)
                    }
                }
            }
            for await (id, stamp, data) in group {
                if let data {
                    historyCache[id] = (stamp,data)
                    histories[id] = data
                }
            }
        }
        return KyrgyzHydromet.reading(sites, histories:histories)
    }

    func reading(for place: Place, previous: Reading?) async throws -> Reading {
        if place.nearBishkek {
            if let observation = await bishkekReading(place) { return observation }
            if let previous, case .bishkek = previous.origin, previous.current(at:Date()) {
                throw URLError(.resourceUnavailable)
            }
        }
        if place.airNowRegion {
            do {
                let cached = airNowCache
                let (data, response) = try await fetch("https://files.airnowtech.org/airnow/today/reportingarea.dat",
                                                       etag: cached?.etag)
                let rows: AirNowRows
                if response.statusCode == 304, let cached {
                    rows = cached.rows
                } else {
                    rows = AirNowRows(data, format:.reportingArea)
                    airNowCache = response.value(forHTTPHeaderField:"ETag").map { (rows, $0) }
                }
                if let result = Parser.airNow(rows, place:place, now:Date()) { return result }
            } catch { try Task.checkCancellation() }
        }
        if place.airNowStations {
            if let observed = await stationReading(place) { return observed }
            if let previous, !previous.estimated, previous.current(at:Date()) {
                throw URLError(.resourceUnavailable)
            }
        }

        // Send only an area around a 0.1 degree grid point. Rank distances on this Mac.
        let lat = (place.lat * 10).rounded() / 10
        let lon = (place.lon * 10).rounded() / 10
        let dx = min(180, 0.2 / max(0.001, cos(lat * .pi / 180)))
        let box = "xmin=\(max(-180,lon-dx))&ymin=\(max(-90,lat-0.2))&xmax=\(min(180,lon+dx))&ymax=\(min(90,lat+0.2))"
        do {
            let (data, coarse) = try await particles(box:box)
            if let result = try Parser.nearby(data, coarse:coarse, place:place, now:Date()) { return result }
        } catch {
            if let previous, case .sensors = previous.origin, previous.current(at: Date()) { throw error }
        }
        let (data, _) = try await fetch("https://air-quality-api.open-meteo.com/v1/air-quality?latitude=\(lat)&longitude=\(lon)&current=us_aqi,pm2_5,pm10&timeformat=unixtime")
        guard let result = try Parser.model(data, now: Date()) else { throw URLError(.cannotParseResponse) }
        return result
    }

    private func particles(box: String) async throws -> (Data,Data?) {
        async let pm10 = try? fetch("\(map)/measurements/current/area?measure=pm10&\(box)&zoom=15", timeout:6)
        let (data, _) = try await fetch("\(map)/measurements/current/area?measure=pm25&\(box)&zoom=15")
        return await (data, pm10?.0)
    }

    func mapStations(center: Place, bounds: StationBounds) async throws -> [Monitor] {
        if center.nearBishkek,
           let result = try? await fetch("https://www.meteo.kg/ru/air-quality-data.json"),
           let local = try? KyrgyzHydromet.allStations(result.0, place:center, now:Date()),
           !local.isEmpty {
            return local.filter { bounds.contains($0.location) }.map {
                Monitor(location:$0.location, id: -$0.id, name:$0.location.name, network:"Kyrgyzhydromet",
                        distance:$0.distance, pm:$0.pm, time:$0.time, pm10:$0.coarse, hydromet:true)
            }
        }
        let (data, coarse) = try await particles(box:bounds.query)
        return try Parser.monitors(data, coarse:coarse, place:center, now:Date())
            .filter { bounds.contains($0.location) }
    }

    func attribution(for id: Int) async -> String? {
        struct Info: Decodable { let ownerName: String?; let licenses: [String]? }
        let key = NSNumber(value:id)
        if let cached = credits.object(forKey:key) { return cached as String }
        guard let result = try? await fetch("\(map)/locations/\(id)", timeout:5),
              let info = try? JSONDecoder().decode(Info.self, from:result.0) else { return nil }
        let credit = ([info.ownerName].compactMap { $0 } + (info.licenses ?? [])).joined(separator:" · ")
        credits.setObject(credit as NSString, forKey:key)
        return credit
    }

    // Load credits after publishing the reading so a slow metadata request never delays AQI.
    func attributed(_ reading: Reading) async -> Reading {
        guard case .sensors(let pm, var rows) = reading.origin else { return reading }
        for i in rows.indices {
            rows[i].credit = await attribution(for: rows[i].id)
        }
        return Reading(value: reading.value, time: reading.time, origin: .sensors(pm: pm, monitors: rows))
    }

    func search(_ input: String) async throws -> [Place] {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) {
            let place = Place(name: text, lat: lat, lon: lon)
            return place.valid ? [place] : []
        }
        struct Cities: Decodable {
            struct City: Decodable {
                let name: String
                let admin1, country: String?
                let latitude, longitude: Double
            }
            let results: [City]?
        }
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        url.queryItems = [URLQueryItem(name:"name", value:parts[0]), URLQueryItem(name:"count", value:"10")]
        let (data, _) = try await fetch(url.url!.absoluteString)
        let cities = try JSONDecoder().decode(Cities.self, from: data).results ?? []
        return cities.compactMap { city in
            let region = city.admin1 == city.name ? nil : city.admin1
            let title = [city.name, region, city.country].compactMap { $0 }.joined(separator: ", ")
            guard parts.dropFirst().allSatisfy({ title.localizedCaseInsensitiveContains($0) }) else { return nil }
            let place = Place(name: title, lat: city.latitude, lon: city.longitude)
            return place.valid ? place : nil
        }
    }
}
