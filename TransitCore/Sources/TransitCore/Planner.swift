import Foundation

public struct PlanOptions: Sendable {
    public var originRadius: Double = 600
    /// Wider than the origin: a big destination (Taipei Main Station) spans several
    /// blocks, and 600 m from its centroid missed 706, which ends at 中華路北站.
    public var destinationRadius: Double = 900
    public var transferRadius: Double = 200
    public var walkSpeed: Double = 4.5 / 3.6
    /// Streets are not straight lines.
    public var walkDetour: Double = 1.3
    /// v1 guess for Taipei city buses; to be calibrated against live arrivals.
    public var busSpeed: Double = 16 / 3.6
    public var dwellPerStop: Double = 20
    public var unknownWait: Double = 600
    /// A transfer has to save at least this much over the best direct bus to be shown.
    public var transferPenalty: Double = 300
    public var maxDirect = 8
    public var maxTransfer = 5

    public init() {}

    func walkSeconds(_ metres: Double) -> Double { metres * walkDetour / walkSpeed }
}

public enum WaitSource: Sendable, Equatable {
    case live  // from the feed
    case notDeparted  // the feed says the next bus hasn't left the terminal
    case estimated  // no usable feed value; options.unknownWait
    /// The feed's next bus arrives in `nextIn` seconds, before we can walk there; the
    /// one after it is unknown, so the wait is options.unknownWait.
    case missed(nextIn: Double)
}

public struct Leg: Sendable {
    public let pattern: Int
    public let routeUID: String
    public let routeName: String
    public let boardPosition: Int
    public let alightPosition: Int
    public let board: Stop
    public let alight: Stop
    public let walkBefore: Double  // metres, to the boarding stop
    public let wait: Double
    public let waitSource: WaitSource
    public let ride: Double
    public var stopCount: Int { alightPosition - boardPosition }
}

public struct Itinerary: Sendable, Identifiable {
    public let legs: [Leg]
    public let walkAfter: Double  // metres, from the last stop to the destination
    public let duration: Double  // seconds, door to door
    public var id: String { legs.map(\.routeUID).joined(separator: ">") }
    public var transfers: Int { legs.count - 1 }
    public var walkTotal: Double { legs.reduce(walkAfter) { $0 + $1.walkBefore } }
}

/// Immutable search structures over a pack. Built once at launch (≈ tens of ms).
public final class Network: Sendable {
    public let pack: BusPack
    let cumulative: [[Double]]  // per pattern: ride seconds from its first stop
    let byStop: [[(pattern: Int, position: Int)]]
    private let grid: [Int64: [Int]]
    private static let cell = 0.002  // degrees, ≈ 200 m

    public init(pack: BusPack, options: PlanOptions = PlanOptions()) {
        self.pack = pack
        cumulative = pack.patterns.map { p in
            var acc = [0.0]
            acc.reserveCapacity(p.stops.count)
            for k in 1..<p.stops.count {
                let a = pack.stops[p.stops[k - 1]].coordinate
                let b = pack.stops[p.stops[k]].coordinate
                acc.append(acc[k - 1] + a.distance(to: b) / options.busSpeed + options.dwellPerStop)
            }
            return acc
        }
        var byStop = Array(repeating: [(pattern: Int, position: Int)](), count: pack.stops.count)
        for (pi, p) in pack.patterns.enumerated() {
            for (k, s) in p.stops.enumerated() { byStop[s].append((pi, k)) }
        }
        self.byStop = byStop
        var grid = [Int64: [Int]]()
        for (i, s) in pack.stops.enumerated() { grid[Self.key(s.coordinate), default: []].append(i) }
        self.grid = grid
    }

    private static func key(_ c: Coordinate) -> Int64 { key(Int64((c.lat / cell).rounded(.down)), Int64((c.lon / cell).rounded(.down))) }
    private static func key(_ y: Int64, _ x: Int64) -> Int64 { y << 32 ^ (x & 0xffff_ffff) }

    /// Stops within `radius` metres, with their straight-line distance.
    public func stops(near c: Coordinate, radius: Double) -> [(stop: Int, metres: Double)] {
        let cy = Int64((c.lat / Self.cell).rounded(.down))
        let cx = Int64((c.lon / Self.cell).rounded(.down))
        let span = Int64(radius / 200) + 1
        var out: [(Int, Double)] = []
        for dy in -span...span {
            for dx in -span...span {
                for s in grid[Self.key(cy + dy, cx + dx)] ?? [] {
                    let m = c.distance(to: pack.stops[s].coordinate)
                    if m <= radius { out.append((s, m)) }
                }
            }
        }
        return out
    }
}

public struct Planner: Sendable {
    public let network: Network
    public var options: PlanOptions

    public init(network: Network, options: PlanOptions = PlanOptions()) {
        self.network = network
        self.options = options
    }

    /// Direct and one-transfer itineraries leaving now, best first.
    public func plan(from origin: Coordinate, to destination: Coordinate, live: LiveBoard, now: Date = Date()) -> [Itinerary] {
        let pack = network.pack
        let o = options
        let age = max(0, now.timeIntervalSince(live.fetchedAt))

        let originStops = network.stops(near: origin, radius: o.originRadius)
        var destHits = [Int: [(position: Int, metres: Double)]]()
        for (s, m) in network.stops(near: destination, radius: o.destinationRadius) {
            for (pi, k) in network.byStop[s] { destHits[pi, default: []].append((k, m)) }
        }
        // Transferring onto a route that also stops near the origin is never what a
        // rider would do: they'd board it at the origin.
        var originRoutes = Set<Int>()
        for (s, _) in originStops { for (pi, _) in network.byStop[s] { originRoutes.insert(pack.patterns[pi].route) } }

        func wait(_ pi: Int, _ stop: Int, arriving t: Double) -> (Double, WaitSource)? {
            let key = RouteStop(route: pack.routes[pack.patterns[pi].route].uid, stop: pack.stops[stop].uid)
            switch live.arrivals[key] {
            case .inSeconds(let s)?:
                let eta = Double(s) - age
                // The bus the feed knows about leaves before we get there; the next one is unknown.
                return eta >= t ? (eta - t, .live) : (o.unknownWait, .missed(nextIn: max(0, eta)))
            case .notDeparted?: return (o.unknownWait, .notDeparted)
            case .skipped?, .lastBusGone?, .noServiceToday?: return nil  // would strand the rider
            case nil: return (o.unknownWait, .estimated)
            }
        }

        func leg(_ pi: Int, _ i: Int, _ j: Int, walk: Double, wait w: (Double, WaitSource)) -> Leg {
            let p = pack.patterns[pi]
            let r = pack.routes[p.route]
            return Leg(
                pattern: pi, routeUID: r.uid, routeName: r.name, boardPosition: i, alightPosition: j,
                board: pack.stops[p.stops[i]], alight: pack.stops[p.stops[j]], walkBefore: walk,
                wait: w.0, waitSource: w.1, ride: network.cumulative[pi][j] - network.cumulative[pi][i])
        }

        var best = [String: Itinerary]()
        func offer(_ it: Itinerary) {
            if let old = best[it.id], old.duration <= it.duration { return }
            best[it.id] = it
        }
        var nearCache = [Int: [(stop: Int, metres: Double)]]()

        for (su, sm) in originStops {
            let t0 = o.walkSeconds(sm)
            for (pi, i) in network.byStop[su] {
                guard let w1 = wait(pi, su, arriving: t0) else { continue }
                let p = pack.patterns[pi]
                let cum = network.cumulative[pi]
                let tBoard = t0 + w1.0
                for (j, dm) in destHits[pi] ?? [] where j > i {
                    let l = leg(pi, i, j, walk: sm, wait: w1)
                    offer(Itinerary(legs: [l], walkAfter: dm, duration: tBoard + l.ride + o.walkSeconds(dm)))
                }
                guard i + 1 < p.stops.count else { continue }
                for j in (i + 1)..<p.stops.count {
                    let xs = p.stops[j]
                    let tOff = tBoard + cum[j] - cum[i]
                    let neighbours =
                        nearCache[xs]
                        ?? {
                            let n = network.stops(near: pack.stops[xs].coordinate, radius: o.transferRadius)
                            nearCache[xs] = n
                            return n
                        }()
                    for (tu, tm) in neighbours {
                        let tAt = tOff + o.walkSeconds(tm)
                        for (qi, m) in network.byStop[tu] {
                            let q = pack.patterns[qi]
                            guard q.route != p.route, !originRoutes.contains(q.route),
                                let hits = destHits[qi], hits.contains(where: { $0.position > m }),
                                let w2 = wait(qi, tu, arriving: tAt)
                            else { continue }
                            let first = leg(pi, i, j, walk: sm, wait: w1)
                            for (k, dm) in hits where k > m {
                                let second = leg(qi, m, k, walk: tm, wait: w2)
                                let total = tAt + w2.0 + second.ride + o.walkSeconds(dm)
                                offer(Itinerary(legs: [first, second], walkAfter: dm, duration: total))
                            }
                        }
                    }
                }
            }
        }

        let all = Array(best.values)
        let direct = all.filter { $0.transfers == 0 }.sorted { $0.duration < $1.duration }
        let bestDirect = direct.first?.duration ?? .infinity
        let transfer = all.filter { $0.transfers == 1 && $0.duration + o.transferPenalty < bestDirect }
            .sorted { $0.duration < $1.duration }
        return (direct.prefix(o.maxDirect) + transfer.prefix(o.maxTransfer))
            .sorted { $0.duration + o.transferPenalty * Double($0.transfers) < $1.duration + o.transferPenalty * Double($1.transfers) }
    }
}
