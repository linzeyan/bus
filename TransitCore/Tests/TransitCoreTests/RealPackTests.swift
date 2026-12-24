import Foundation
import Testing

@testable import TransitCore

/// Checks against the shipped pack, using trips the user judged by hand (2026-12-01).
private let packURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Bus/Resources/BusPack.json")

private let network: Network = Network(pack: try! BusPack.load(from: packURL))

private let yongheBoaiSt = Coordinate(lat: 25.0158, lon: 121.5184)
private let taipeiMainStation = Coordinate(lat: 25.0478, lon: 121.5170)

@Test func yongheToTaipeiMainOffersTheBusesARiderExpects() {
    // Coverage, not ranking: without live data every wait is the same guess, so the
    // order among direct buses is arbitrary here.
    var options = PlanOptions()
    options.maxDirect = 100
    let routes = Set(
        Planner(network: network, options: options).plan(from: yongheBoaiSt, to: taipeiMainStation, live: .empty)
            .filter { $0.transfers == 0 }.map { $0.legs[0].routeName })
    #expect(routes.contains("262區"))
    // 706 ends at 中華路北站, 838 m from the station's map point: missed with a 600 m radius.
    #expect(routes.contains("706"))
}

@Test func searchIsFastEnoughForTyping() {
    let planner = Planner(network: network)
    let start = Date()
    _ = planner.plan(from: yongheBoaiSt, to: Coordinate(lat: 25.0973, lon: 121.5150), live: .empty)
    // Debug build on the Mac; the phone target is < 300 ms in release.
    #expect(Date().timeIntervalSince(start) < 1.0)
}

@Test func fb20261222a_mrtStationNameFindsTheBusStopsAtIt() {
    // 使用者：「我搜尋頂溪捷運站都找不到」. Apple's search returns nothing for MRT
    // station names, so the rider could not start or end a trip at a station.
    let dingxi = Coordinate(lat: 25.01384, lon: 121.51538)
    for query in ["頂溪捷運站", "捷運頂溪站", "頂溪站"] {
        let first = network.searchStops(query).first
        #expect(first?.name == "捷運頂溪站", "\(query)")
        #expect((first?.coordinate.distance(to: dingxi) ?? .infinity) < 300, "\(query)")
    }
}

@Test func fb20261222d_interCityBusesAreOffered() {
    // 使用者：「要搭配國道客運」. 捷運南京復興站 → 桃園公車站 is one 9069 ride; with
    // city buses only the trip came back empty.
    let nanjingFuxing = Coordinate(lat: 25.0521, lon: 121.5439)
    let taoyuanBusStation = Coordinate(lat: 24.9904, lon: 121.3125)
    let result = Planner(network: network).plan(from: nanjingFuxing, to: taoyuanBusStation, live: .empty)
    #expect(result.contains { $0.legs.contains { network.pack.routes[network.pack.patterns[$0.pattern].route].isInterCity } })
}

@Test func fb20261224a_coachStationsAreFoundByWhatRidersCallThem() {
    // 使用者：「國道客運站好像沒辦法查到」. No stop is named 國道客運, so the words a rider
    // uses for these stations matched nothing.
    let all = network.searchStops("國道客運站").map(\.name)
    for station in ["臺北轉運站", "市府轉運站", "板橋客運站"] { #expect(all.contains(station), "\(all)") }
    #expect(network.searchStops("台北國道客運站").first?.name == "臺北轉運站")
    #expect(network.searchStops("板橋國道客運").first?.name == "板橋客運站")
}

@Test func multiTransferSearchIsFastEnoughForTyping() {
    // Rounds beyond one transfer scan most of the network; 淡水 → 烏來 needs them.
    let planner = Planner(network: network)
    let start = Date()
    _ = planner.plan(
        from: Coordinate(lat: 25.1677, lon: 121.4456), to: Coordinate(lat: 24.8650, lon: 121.5504), live: .empty)
    #expect(Date().timeIntervalSince(start) < 1.5)
}
