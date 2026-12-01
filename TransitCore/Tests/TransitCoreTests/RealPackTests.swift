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
