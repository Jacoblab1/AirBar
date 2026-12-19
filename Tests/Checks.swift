import Foundation

@main struct Checks {
    static func main() async throws {
        for (pm, expected) in [(0.0,0),(9,50),(9.09,50),(9.1,51),(35.4,100),(35.5,101),
            (55.4,150),(55.5,151),(125.4,200),(125.5,201),(225.4,300),(225.5,301),(325.4,500),(330,501)] {
            precondition(AQI.estimate(pm) == expected)
        }
        precondition(AQI.band(0) == 0 && AQI.band(51) == 1 && AQI.band(301) == 5)
        let date = ISO8601DateFormatter().date(from:"2026-12-19T06:40:00Z")!
        let almaty = Place(name:"Almaty", lat:43.25, lon:76.93)
        let city = Place(name:"Sacramento", lat:38.56, lon: -121.46)
        let rows = """
        12/19/26|12/18/26|22:00|PST|0|O|N|Sacramento|CA|38.567|-121.467|OZONE|30|Good|No||EPA
        12/19/26|12/18/26|22:00|PST|0|O|Y|Sacramento|CA|38.567|-121.467|PM2.5|48|Good|No||EPA
        12/19/26|12/18/26|22:00|PST|1|F|Y|Sacramento|CA|38.56|-121.46|PM2.5|97|Moderate|No||EPA
        12/19/26|12/18/26|18:00|PST|0|O|Y|Sacramento|CA|38.56|-121.46|PM2.5|90|Moderate|No||EPA
        """
        let observed = Parser.airNow(Data(rows.utf8), place:city, now:date)
        precondition(observed?.value == 48 && observed?.time == date.addingTimeInterval(-2400))
        precondition(Parser.airNow(Data(rows.utf8), place:almaty, now:date) == nil)
        let areas = AirNowRows(Data(rows.replacingOccurrences(of:"\n",with:"\r\n").utf8),format:.reportingArea)
        precondition(areas.rows.count == 3)
        precondition(Parser.airNow(areas,place:city,now:date)?.value == observed?.value)
        precondition(Parser.airNow(areas,place:city,now:date.addingTimeInterval(4801)) == nil)
        let data = Data("""
        {"data":[
        {"locationId":1,"pm25":77,"latitude":43.25,"longitude":76.93,"measuredAt":"2026-12-19T05:00:00Z"},
        {"locationId":2,"pm25":93,"latitude":43.25,"longitude":76.93,"measuredAt":"2026-12-19T07:00:00Z"},
        {"locationId":3,"pm25":19,"latitude":43.251,"longitude":76.93,"measuredAt":"2026-12-19T06:36:00Z"},
        {"locationId":4,"pm25":800,"latitude":43.252,"longitude":76.93,"measuredAt":"2026-12-19T06:32:00.000Z"},
        {"locationId":5,"pm25":20,"latitude":43.253,"longitude":76.93,"measuredAt":"2026-12-19T06:33:00Z"},
        {"locationId":6,"pm25":3,"latitude":43.55,"longitude":76.93,"measuredAt":"2026-12-19T06:39:00Z"}
        ]}
        """.utf8)
        let estimate = try Parser.nearby(data, place:almaty, now:date)!
        precondition(estimate.value == AQI.estimate(19.5) && estimate.time == date.addingTimeInterval(-420))
        precondition(!estimate.current(at: date.addingTimeInterval(1400)))
        let empty = try Parser.nearby(data, place:city, now:date)
        precondition(empty == nil)
        let model = Data("{\"current\":{\"us_aqi\":35.6,\"time\":\(date.timeIntervalSince1970)}}".utf8)
        let fresh = try Parser.model(model, now:date)
        let stale = try Parser.model(model, now:date.addingTimeInterval(7200))
        precondition(fresh?.value == 36 && stale == nil)
        precondition(AQI.consensus([585.6]).isEmpty && AQI.consensus([0]).isEmpty)
        precondition(AQI.consensus([630.9,32.47]).isEmpty)
        precondition(AQI.consensus([0, 40, 42, 44, 585.6]) == [1,2,3])
        precondition(AQI.consensus([0,0,0]) == [0,1,2])
        precondition(AQI.consensus([585,600,580]).count == 3)
        precondition(AQI.nowCast([0:10,3:20]) == nil)
        precondition(AQI.nowCast([0:30,2:10]) == 26)
        precondition(AQI.nowCast([0:5,1:5,12:300]) == 5)
        precondition(AQI.coarse(54.9) == 50 && AQI.coarse(55) == 51 && AQI.coarse(425) == 301)
        let ottawa = Place(name:"Ottawa", lat:45.41117, lon: -75.69812)
        let bishkek = Place(name:"Bishkek", lat:42.87, lon:74.59)
        let sample = """
        "AQSID","SiteName","Status","EPARegion","Latitude","Longitude","Elevation","GMTOffset","CountryCode","StateName","ValidDate","ValidTime","DataSource","ReportingArea_PipeDelimited","OZONE_AQI","PM10_AQI","PM25_AQI","NO2_AQI"
        "1","Invalid","Active","CA","45.411","-75.698","0","-5","CA","CC","12/19/2026","04:00","Agency","","500","","0",""
        "2","Downtown, Ottawa","Active","CA","45.434333","-75.67599","0","-5","CA","CC","12/19/2026","05:00","Ontario, Canada","","24","","6.0","2"
        "3","Hull","Active","CA","45.4369","-75.7261","0","-5","CA","CC","12/19/2026","05:00","Quebec","","14","","4",""
        """
        let start = date.addingTimeInterval(-6000)
        let station = Parser.hourlyStation(Data(sample.utf8),place:ottawa,start:start,now:date)
        precondition(station?.value == 24 && station?.time == start.addingTimeInterval(3600))
        precondition(Parser.hourlyStation(Data(sample.utf8),place:ottawa,start:start,now:start.addingTimeInterval(10801)) == nil)
        let extra = """
        "4","Gare ""Est"", Montréal","Active","CA","45.5","-73.56","0","-5","CA","CC","12/19/2026","05:00","Québec, Canada","","","","","42","999"
        "5","Inactive","Inactive","CA","45.5","-73.56","0","-5","CA","CC","12/19/2026","05:00","QC","","100","","",""
        "6","No AQI","Active","CA","45.5","-73.56","0","-5","CA","CC","12/19/2026","05:00","QC","","","","","","999"
        "7","Truncated","Active","CA","45.5"
        """
        let csv = (sample + "\n" + extra).replacingOccurrences(of:"\n",with:"\r\n")
        let indexed = AirNowRows(Data(csv.utf8),format:.hourly)
        precondition(indexed.rows.count == 4)
        precondition(Parser.hourlyStation(indexed,place:ottawa,start:start,now:date)?.value == 24)
        let montreal = Place(name:"Montréal",lat:45.5,lon:-73.56)
        let shifted = Parser.hourlyStation(indexed,place:montreal,start:start,now:date)
        guard case .airNow(let name,let agency,let pollutants) = shifted?.origin,
              name.hasPrefix("Gare \"Est\", Montréal"), agency == "Québec, Canada",
              pollutants.first?.0 == "NO₂", shifted?.value == 42 else { fatalError("Cached station mismatch") }
        precondition(Parser.hourlyStation(indexed,place:ottawa,start:start,now:start.addingTimeInterval(10801)) == nil)
        precondition(AirNowRows(Data(extra.utf8),format:.hourly).rows.isEmpty)
        let sparse = Data("""
        {"data":[
        {"locationId":1,"pm25":0,"latitude":45.411,"longitude":-75.70,"measuredAt":"2026-12-19T06:38:00Z"},
        {"locationId":2,"sensorType":"Reference","pm25":1,"latitude":45.434,"longitude":-75.676,"measuredAt":"2026-12-19T05:00:00Z"}]}
        """.utf8)
        let ref = try Parser.nearby(sparse,place:ottawa,now:date)
        precondition(ref?.value == 6 && ref?.current(at:date) == true)
        let kg = Data("""
        [{"id":1,"lat":42.87,"long":74.59,"pm25":"63.18","pm10":"64.4","aqi":"317","measurementDate":"2026-12-19 11:59:40"},
         {"id":2,"lat":42.88,"long":74.59,"pm25":"65.4","pm10":"67.4","measurementDate":"2026-12-19 11:59:40"},
         {"id":3,"lat":42.89,"long":74.59,"pm25":"71.1","pm10":"73","measurementDate":"2026-12-19 11:59:40"},
         {"id":4,"lat":42.87,"long":74.591,"pm25":"585.6","measurementDate":"2026-12-19 11:59:40"},
         {"id":5,"lat":42.87,"long":74.592,"pm25":"0","measurementDate":"2026-12-19 08:59:40"},
         {"id":6,"lat":42.87,"long":74.593,"pm25":"","measurementDate":"2026-12-19 11:59:40"}]
        """.utf8)
        let sites = try KyrgyzHydromet.stations(kg, place:bishkek, now:date)
        precondition(sites.count == 4)
        precondition(sites.first?.time == date.addingTimeInterval(-2420))
        let kgCurrent = KyrgyzHydromet.reading(sites,histories:[:])
        precondition(kgCurrent?.value == AQI.estimate(65.4))
        let hist = Data("""
        [{"pm25":30,"pm10":40,"measurementDate":"2026-12-19 10:59"}]
        """.utf8)
        let kgHistory = KyrgyzHydromet.reading(sites,histories:[1:hist,2:hist,3:hist,4:hist])
        precondition(kgHistory?.value == AQI.estimate(53.6))
        let box = StationBounds(center:almaty, width:0.37, height:0.2)
        precondition(box.contains(almaty,width:0.37,height:0.2) && !box.contains(ottawa))
        let coarseData = Data("""
        {"data":[{"locationId":3,"pm10":220,"measuredAt":"2026-12-19T06:36:00Z"},
                 {"locationId":5,"pm10":900,"measuredAt":"2026-12-18T06:33:00Z"}]}
        """.utf8)
        let mapped = try Parser.monitors(data,coarse:coarseData,place:almaty,now:date)
        precondition(mapped.map(\.id) == [3,4,5,6])
        precondition(mapped[0].particleAQI == AQI.coarse(220) && mapped[2].pm10 == nil)
        precondition(mapped[0].location.lat == 43.251 && !mapped[0].current(at:date.addingTimeInterval(1800)))
        precondition(mapped[1].number == "500+" && !box.contains(mapped[3].location))
        precondition(mapped[1].current(at:mapped[1].time.addingTimeInterval(1800)))
        precondition(!mapped[1].current(at:mapped[1].time.addingTimeInterval(1800.1)))
        let matching = Data("""
        {"data":[{"locationId":3,"pm10":7,"measuredAt":"2026-12-19T06:36:00.000Z"},
                 {"locationId":4,"pm10":5,"measuredAt":"2026-12-19T06:32:00.100Z"}]}
        """.utf8)
        let paired = try Parser.monitors(data,coarse:matching,place:almaty,now:date)
        precondition(paired[0].pm10 == 7 && paired[1].pm10 == nil)
        let mapSites = try KyrgyzHydromet.allStations(kg,place:bishkek,now:date)
        precondition(mapSites.count == 4 && mapSites.first?.location.lon == 74.59)
        print("Passed AirNow cache reuse, quoted fields, station filtering and stale data tests.")
        print("Passed map bounds, station positions, particle pairing and expiry tests.")
        print("Passed station selection, outlier, NowCast, time zone, multi-pollutant and fallback tests.")
        if CommandLine.arguments.contains("--live") {
            let service = AirService()
            let markers = try await service.mapStations(center:almaty,bounds:box)
            precondition(!markers.isEmpty && markers.allSatisfy { box.contains($0.location) && $0.current(at:Date()) })
            print("Almaty map", markers.count, "stations in fetched area")
            let cities = try await service.search("Almaty")
            precondition(cities.contains { $0.distance(to:43.25,76.93) < 10 })
            let kgPlace = try await service.search("Bishkek").first!
            let caPlace = try await service.search("Ottawa").first!
            for place in [kgPlace, caPlace, almaty, city, Place(name:"Pacific", lat:0, lon: -140)] {
                let reading = try await service.reading(for:place, previous:nil)
                let labeled = await service.attributed(reading)
                print(place.name, labeled.number, labeled.time, labeled.origin)
                precondition(labeled.current(at:Date()))
                if place == kgPlace {
                    guard case .bishkek(_,_,let count,_,true) = labeled.origin, count >= 3
                    else { fatalError("No corroborated Bishkek NowCast") }
                }
                if place == caPlace {
                    guard case .airNow(_,_,let pollutants) = labeled.origin,
                          pollutants.contains(where: { $0.0 == "Ozone" }), pollutants.contains(where: { $0.0 == "PM₂.₅" })
                    else { fatalError("No multi-pollutant Ottawa observation") }
                }
            }
        }
    }
}
