import Foundation
import Testing

@testable import TransitCore

/// A toy network on a straight north-south street, ~111 m per 0.001° of latitude.
/// Origin sits at lat 0, destination at lat 0.03 (~3.3 km away).
private func makeNetwork(_ patterns: [(route: Int, stops: [Int])], routes: [String]) -> Network {
    let stops = (0...40).map { i in
        Stop(uid: "S\(i)", name: "Stop \(i)", coordinate: Coordinate(lat: Double(i) * 0.001, lon: 121.5))
    }
    // Side street for transfers: stops 100+ run east from the main street's stop 15.
    let side = (0...30).map { i in
        Stop(uid: "E\(i)", name: "East \(i)", coordinate: Coordinate(lat: 0.015, lon: 121.5 + Double(i) * 0.001))
    }
    let pack = BusPack(
        stops: stops + side,
        routes: routes.map { Route(uid: $0, name: $0) },
        patterns: patterns.map { Pattern(route: $0.route, direction: 0, name: "", stops: $0.stops) })
    return Network(pack: pack)
}

private let origin = Coordinate(lat: 0, lon: 121.5)
private let destination = Coordinate(lat: 0.03, lon: 121.5)
private let mainLine = Array(0...30)

@Test func directBusIsFound() {
    let net = makeNetwork([(0, mainLine)], routes: ["R1"])
    let result = Planner(network: net).plan(from: origin, to: destination, live: .empty)
    #expect(result.first?.legs.map(\.routeName) == ["R1"])
    #expect(result.first?.legs.first?.waitSource == .estimated)
}

@Test func busPastItsLastRunIsNeverOffered() {
    // 304承德 at 20:10 on 2026-12-01: the feed said "last bus gone", and the first
    // prototype still recommended it, which would leave a rider waiting at the stop.
    let net = makeNetwork([(0, mainLine), (1, mainLine)], routes: ["GONE", "OK"])
    var live = LiveBoard(fetchedAt: Date())
    for s in 0...30 {
        live.arrivals[RouteStop(route: "GONE", stop: "S\(s)")] = .lastBusGone
        live.arrivals[RouteStop(route: "OK", stop: "S\(s)")] = .noServiceToday
    }
    live.arrivals[RouteStop(route: "OK", stop: "S0")] = .inSeconds(300)
    let result = Planner(network: net).plan(from: origin, to: destination, live: live, now: live.fetchedAt)
    #expect(result.map(\.id) == ["OK"])
    #expect(result.first?.legs.first?.waitSource == .live)
}

@Test func subRouteVariantsOfOneRouteAreOneChoice() {
    // 304重慶 and 304重慶返程半 are the same bus to a rider.
    let net = makeNetwork([(0, mainLine), (0, Array(0...28))], routes: ["R1"])
    let result = Planner(network: net).plan(from: origin, to: destination, live: .empty)
    #expect(result.count == 1)
}

@Test func liveArrivalAlreadyGoneBeforeWeReachTheStopIsNotTrusted() {
    // The feed only knows the next bus. If it leaves before we walk there, the bus we
    // would actually catch is unknown — showing "wait 0" was the prototype's bug.
    let net = makeNetwork([(0, Array(5...30))], routes: ["R1"])  // nearest stop ~555 m away
    var live = LiveBoard(fetchedAt: Date())
    live.arrivals[RouteStop(route: "R1", stop: "S5")] = .inSeconds(30)
    let leg = Planner(network: net).plan(from: origin, to: destination, live: live, now: live.fetchedAt).first?.legs.first
    #expect(leg?.waitSource == .missed(nextIn: 30))
}

@Test func feedAgeIsSubtractedFromTheArrival() {
    let net = makeNetwork([(0, mainLine)], routes: ["R1"])
    let fetched = Date()
    var live = LiveBoard(fetchedAt: fetched)
    live.arrivals[RouteStop(route: "R1", stop: "S0")] = .inSeconds(600)
    let leg = Planner(network: net).plan(from: origin, to: destination, live: live, now: fetched + 120).first?.legs.first
    #expect(leg?.boardPosition == 0)
    #expect(abs((leg?.wait ?? 0) - 480) < 1)
}

@Test func transferIsUsedWhenThereIsNoDirectBus() {
    // R1 runs up the main street to stop 15; R2 runs from stop 15 east then can't reach,
    // so put the destination on the side street instead.
    let net = makeNetwork([(0, Array(0...15)), (1, [15] + Array(100...130).map { $0 - 100 + 41 })], routes: ["R1", "R2"])
    let east = Coordinate(lat: 0.015, lon: 121.525)
    let result = Planner(network: net).plan(from: origin, to: east, live: .empty)
    #expect(result.first?.legs.map(\.routeName) == ["R1", "R2"])
}

@Test func transferOntoARouteThatAlsoStopsAtTheOriginIsDropped() {
    // "Ride 241 one stop, then change to 262區" when 262區 stops at the origin too.
    let net = makeNetwork([(0, [0, 1, 2]), (1, mainLine)], routes: ["SHORT", "LONG"])
    let result = Planner(network: net).plan(from: origin, to: destination, live: .empty)
    #expect(result.allSatisfy { $0.transfers == 0 })
}

@Test func transferThatBarelyBeatsADirectBusIsHidden() {
    let net = makeNetwork([(0, mainLine), (1, Array(0...15)), (2, Array(15...30))], routes: ["DIRECT", "A", "B"])
    let result = Planner(network: net).plan(from: origin, to: destination, live: .empty)
    #expect(result.map(\.id) == ["DIRECT"])
}

@Test func fb20261222c_tripThatNeedsThreeTransfersIsOffered() {
    // 使用者：「要可以轉乘3次或更多」. The planner stopped at one transfer, so a trip
    // that needs four buses came back empty, as if no bus could get there.
    let net = makeNetwork(
        [(0, Array(0...10)), (1, Array(10...20)), (2, Array(20...30)), (3, Array(30...40))], routes: ["A", "B", "C", "D"])
    let far = Coordinate(lat: 0.04, lon: 121.5)
    let result = Planner(network: net).plan(from: origin, to: far, live: .empty)
    #expect(result.first?.legs.map(\.routeName) == ["A", "B", "C", "D"])
}

@Test func fb20261222b_placeAKilometreFromTheNearestStopStillGetsATrip() {
    // 使用者：「起碼一公里內要找到吧」. The nearest stop is ~830 m from the origin,
    // beyond the 600 m walk, and the trip came back empty.
    let net = makeNetwork([(0, Array(0...30))], routes: ["R1"])
    let westOfTheStreet = Coordinate(lat: 0, lon: 121.4918)
    let result = Planner(network: net).plan(from: westOfTheStreet, to: destination, live: .empty)
    #expect(result.first?.legs.map(\.routeName) == ["R1"])
}

@Test func fb20261222e_boardOnlyStopsOfAnInterCityBusCannotBeRiddenBetween() {
    // 國道客運 in Taipei only pick up on the way out: riding one from 市府 to 台北車站
    // isn't allowed, so offering it would leave the rider at the door of a bus that
    // won't take them.
    let stops = (0...40).map { i in
        Stop(uid: "S\(i)", name: "Stop \(i)", coordinate: Coordinate(lat: Double(i) * 0.001, lon: 121.5))
    }
    let flags = (0...30).map { Int8($0 <= 20 ? 1 : -1) }
    let pack = BusPack(
        stops: stops, routes: [Route(uid: "THB1815", name: "1815")],
        patterns: [Pattern(route: 0, direction: 0, name: "", stops: Array(0...30), subRoute: "181501", boarding: flags)])
    let planner = Planner(network: Network(pack: pack))
    #expect(planner.plan(from: origin, to: Coordinate(lat: 0.010, lon: 121.5), live: .empty).isEmpty)
    #expect(planner.plan(from: origin, to: destination, live: .empty).first?.legs.map(\.routeName) == ["1815"])
}
