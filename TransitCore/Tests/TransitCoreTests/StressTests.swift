import Foundation
import Testing

@testable import TransitCore

/// Every engine operation over the shipped pack and one recorded copy of the live feeds,
/// one `PERF {json}` line each. Opt-in: docs/scripts/stress.sh.
private let feeds = ProcessInfo.processInfo.environment["BUS_FEEDS"].map { URL(fileURLWithPath: $0) }

@Suite(.serialized, .enabled(if: feeds != nil)) struct StressTests {
    private static let packURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Bus/Resources/BusPack.json")
    private static let network = Network(pack: try! BusPack.load(from: packURL))

    private static func board() throws -> LiveBoard {
        let now = Date()
        return LiveBoard.merged([
            try Feeds.parseTaipei(Data(contentsOf: feeds!.appendingPathComponent("taipei.gz")), fetchedAt: now),
            Feeds.parseNewTaipei(try Data(contentsOf: feeds!.appendingPathComponent("newtaipei.csv")), fetchedAt: now - 20),
        ])
    }

    @Test func a_loadPack() throws {
        let pack = try measure("load pack") { try BusPack.load(from: Self.packURL) }
        let net = measure("build network") { Network(pack: pack) }
        #expect(net.pack.stops.count > 60_000)
    }

    @Test func b_parseFeeds() throws {
        let taipei = try Data(contentsOf: feeds!.appendingPathComponent("taipei.gz"))
        let csv = try Data(contentsOf: feeds!.appendingPathComponent("newtaipei.csv"))
        let now = Date()
        let t = try measure("parse taipei") { try Feeds.parseTaipei(taipei, fetchedAt: now) }
        let n = measure("parse new taipei") { Feeds.parseNewTaipei(csv, fetchedAt: now - 20) }
        #expect(t.arrivals.count > 1_000 && n.arrivals.count > 1_000)
        let interCity = (0..<40).map { i in
            LiveBoard(
                fetchedAt: now + Double(i),
                arrivals: Dictionary(
                    uniqueKeysWithValues: (0..<60).map { (RouteStop(route: "THB\(i)", stop: "THB\($0)"), .inSeconds($0 * 60)) }))
        }
        for count in [0, 16, 40] {
            let all = [t, n] + interCity.prefix(count)
            let merged = measure("merge 2 cities + \(count) intercity") { LiveBoard.merged(all) }
            #expect(merged.arrivals.count == t.arrivals.count + n.arrivals.count + count * 60)
        }
    }

    @Test func c_plan() throws {
        let live = try Self.board()
        let planner = Planner(network: Self.network)
        var state: UInt64 = 42
        func stop() -> Stop {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Self.network.pack.stops[Int(state >> 33) % Self.network.pack.stops.count]
        }
        for (name, board) in [("no live", LiveBoard.empty), ("live", live)] {
            var times: [(ms: Double, trip: String)] = []
            // The same trips have to get the same answers after a change to the planner.
            var minutes = 0.0
            var found = 0
            for _ in 0..<200 {
                let (a, b) = (stop(), stop())
                let start = ContinuousClock.now
                let plans = planner.plan(from: a.coordinate, to: b.coordinate, live: board, now: board.fetchedAt)
                found += plans.count
                minutes += plans.reduce(0) { $0 + $1.duration } / 60
                times.append(((ContinuousClock.now - start) / .milliseconds(1), "\(a.name)→\(b.name)"))
            }
            times.sort { $0.ms < $1.ms }
            report(
                "plan 200 random trips, \(name)",
                ["p50": times[100].ms, "p95": times[190].ms, "max": times[199].ms, "plans": Double(found), "minutes": minutes])
            print("slowest: \(times.suffix(3).map { "\($0.trip) \(Int($0.ms)) ms" })")
        }
        let main = Coordinate(lat: 25.0478, lon: 121.5170)
        for (name, a, b) in [
            ("main station→city hall", main, Coordinate(lat: 25.0408, lon: 121.5654)),
            ("banqiao→main station", Coordinate(lat: 25.0143, lon: 121.4637), main),
            ("tamsui→wulai", Coordinate(lat: 25.1677, lon: 121.4456), Coordinate(lat: 24.8650, lon: 121.5504)),
        ] {
            for _ in 0..<3 { _ = measure("plan \(name)") { planner.plan(from: a, to: b, live: live) } }
        }
    }

    @Test func d_search() {
        for query in ["台", "台北", "台北車站", "路", "中", "國小", "捷運頂溪", "客運", "轉運", "國道客運站", "台北國道客運站", "路國道客運"] {
            let found = measure("search \(query)") { Self.network.searchStops(query) }
            #expect(!found.isEmpty)
        }
    }

    @Test func e_legPath() {
        let trips = [
            (Coordinate(lat: 25.0521, lon: 121.5439), Coordinate(lat: 24.9904, lon: 121.3125)),
            (Coordinate(lat: 25.1677, lon: 121.4456), Coordinate(lat: 24.8650, lon: 121.5504)),
        ]
        for (a, b) in trips {
            for it in Planner(network: Self.network).plan(from: a, to: b, live: .empty).prefix(2) {
                let points = measure("path \(it.id)") { it.legs.map { Self.network.path(for: $0).count } }
                print("points \(points)")
            }
        }
    }

    /// Half an hour of refreshes in a second: the footprint has to stop growing.
    @Test func f_refreshLoop() throws {
        let planner = Planner(network: Self.network)
        let from = Coordinate(lat: 25.0158, lon: 121.5184)
        let to = Coordinate(lat: 25.0478, lon: 121.5170)
        var footprints: [Double] = []
        for round in 0..<40 {
            try autoreleasepool { _ = planner.plan(from: from, to: to, live: try Self.board()) }
            if round % 10 == 9 { footprints.append(footprintMB()) }
        }
        report("40 refreshes", ["mb10": footprints[0], "mb20": footprints[1], "mb30": footprints[2], "mb40": footprints[3]])
    }
}

private func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Double(info.phys_footprint) / 1_048_576
}

private func report(_ name: String, _ values: [String: Double]) {
    let body = values.sorted { $0.key < $1.key }.map { "\"\($0.key)\":\(String(format: "%.2f", $0.value))" }.joined(separator: ",")
    print("PERF {\"name\":\"\(name)\",\(body)}")
}

@discardableResult private func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
    let before = footprintMB()
    let start = ContinuousClock.now
    let out = try work()
    report(name, ["ms": (ContinuousClock.now - start) / .milliseconds(1), "mbBefore": before, "mbAfter": footprintMB()])
    return out
}
