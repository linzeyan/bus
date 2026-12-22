import Foundation

public struct PlanOptions: Sendable {
    public var originRadius: Double = 600
    /// Wider than the origin: a big destination (Taipei Main Station) spans several
    /// blocks, and 600 m from its centroid missed 706, which ends at 中華路北站.
    public var destinationRadius: Double = 900
    public var fallbackRadius: Double = 1000
    public var transferRadius: Double = 200
    public var walkSpeed: Double = 4.5 / 3.6
    /// Streets are not straight lines.
    public var walkDetour: Double = 1.3
    /// v1 guess for Taipei city buses; to be calibrated against live arrivals.
    public var busSpeed: Double = 16 / 3.6
    public var highwayHop: Double = 2000
    public var highwaySpeed: Double = 60 / 3.6
    public var dwellPerStop: Double = 20
    public var unknownWait: Double = 600
    /// A transfer has to save at least this much over the best direct bus to be shown.
    public var transferPenalty: Double = 300
    public var maxDirect = 8
    public var maxTransfer = 5
    public var maxRides = 5
    public var maxMultiTransfer = 3

    public init() {}

    func walkSeconds(_ metres: Double) -> Double { metres * walkDetour / walkSpeed }

    func hopSeconds(_ metres: Double) -> Double {
        min(metres, highwayHop) / busSpeed + max(0, metres - highwayHop) / highwaySpeed + dwellPerStop
    }
}

public enum WaitSource: Sendable, Equatable {
    case live  // from the feed
    case notDeparted  // the feed says the next bus hasn't left the terminal
    case estimated  // no usable feed value; options.unknownWait
    case scheduled  // a timetable time, not a tracked bus
    /// The feed's next bus arrives in `nextIn` seconds, before we can walk there; the
    /// one after it is unknown, so the wait is options.unknownWait.
    case missed(nextIn: Double)
}

public struct Leg: Sendable {
    public let pattern: Int
    public let routeUID: String
    public let routeName: String
    public let isInterCity: Bool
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
    let stopNames: [(key: String, name: String, stops: [Int])]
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
                acc.append(acc[k - 1] + options.hopSeconds(a.distance(to: b)))
            }
            return acc
        }
        var byStop = Array(repeating: [(pattern: Int, position: Int)](), count: pack.stops.count)
        for (pi, p) in pack.patterns.enumerated() {
            for (k, s) in p.stops.enumerated() { byStop[s].append((pi, k)) }
        }
        self.byStop = byStop
        var names = [String: [Int]]()
        for (i, s) in pack.stops.enumerated() { names[s.name, default: []].append(i) }
        stopNames = names.map { (Self.searchKey($0.key), $0.key, $0.value) }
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

    public func interCityPatterns(near c: Coordinate, radius: Double) -> Set<Int> {
        var out = Set<Int>()
        for (s, _) in stops(near: c, radius: radius) {
            for (pi, _) in byStop[s] where pack.routes[pack.patterns[pi].route].isInterCity { out.insert(pi) }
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

    /// Itineraries leaving now, best first. Nothing within the usual walk → widen it once.
    public func plan(from origin: Coordinate, to destination: Coordinate, live: LiveBoard, now: Date = Date()) -> [Itinerary] {
        let found = search(from: origin, to: destination, live: live, now: now)
        guard found.isEmpty, options.fallbackRadius > min(options.originRadius, options.destinationRadius) else { return found }
        var wide = self
        wide.options.originRadius = max(options.originRadius, options.fallbackRadius)
        wide.options.destinationRadius = max(options.destinationRadius, options.fallbackRadius)
        return wide.search(from: origin, to: destination, live: live, now: now)
    }

    private func search(from origin: Coordinate, to destination: Coordinate, live: LiveBoard, now: Date) -> [Itinerary] {
        let pack = network.pack
        let o = options
        let age = max(0, now.timeIntervalSince(live.fetchedAt))

        let originStops = network.stops(near: origin, radius: o.originRadius)
        var destHits = [Int: [(position: Int, metres: Double)]]()
        let destStops = network.stops(near: destination, radius: o.destinationRadius)
        for (s, m) in destStops {
            for (pi, k) in network.byStop[s] where pack.patterns[pi].canAlight(at: k) { destHits[pi, default: []].append((k, m)) }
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
            case .scheduled(let s)?:
                let eta = Double(s) - age
                return eta >= t ? (eta - t, .scheduled) : (o.unknownWait, .missed(nextIn: max(0, eta)))
            case .notDeparted?: return (o.unknownWait, .notDeparted)
            case .skipped?, .lastBusGone?, .noServiceToday?: return nil  // would strand the rider
            case nil: return (o.unknownWait, .estimated)
            }
        }

        func leg(_ pi: Int, _ i: Int, _ j: Int, walk: Double, wait w: (Double, WaitSource)) -> Leg {
            let p = pack.patterns[pi]
            let r = pack.routes[p.route]
            return Leg(
                pattern: pi, routeUID: r.uid, routeName: r.name, isInterCity: r.isInterCity, boardPosition: i, alightPosition: j,
                board: pack.stops[p.stops[i]], alight: pack.stops[p.stops[j]], walkBefore: walk,
                wait: w.0, waitSource: w.1, ride: network.cumulative[pi][j] - network.cumulative[pi][i])
        }

        var best = [String: Itinerary]()
        func offer(_ it: Itinerary) {
            if let old = best[it.id], old.duration <= it.duration { return }
            best[it.id] = it
        }
        var nearCache = [Int: [(stop: Int, metres: Double)]]()
        func near(_ s: Int) -> [(stop: Int, metres: Double)] {
            if let n = nearCache[s] { return n }
            let n = network.stops(near: pack.stops[s].coordinate, radius: o.transferRadius)
            nearCache[s] = n
            return n
        }

        for (su, sm) in originStops {
            let t0 = o.walkSeconds(sm)
            for (pi, i) in network.byStop[su] where pack.patterns[pi].canBoard(at: i) {
                guard let w1 = wait(pi, su, arriving: t0) else { continue }
                let p = pack.patterns[pi]
                let cum = network.cumulative[pi]
                let tBoard = t0 + w1.0
                for (j, dm) in destHits[pi] ?? [] where j > i {
                    let l = leg(pi, i, j, walk: sm, wait: w1)
                    offer(Itinerary(legs: [l], walkAfter: dm, duration: tBoard + l.ride + o.walkSeconds(dm)))
                }
                guard i + 1 < p.stops.count else { continue }
                for j in (i + 1)..<p.stops.count where p.canAlight(at: j) {
                    let xs = p.stops[j]
                    let tOff = tBoard + cum[j] - cum[i]
                    for (tu, tm) in near(xs) {
                        let tAt = tOff + o.walkSeconds(tm)
                        for (qi, m) in network.byStop[tu] {
                            let q = pack.patterns[qi]
                            guard q.route != p.route, !originRoutes.contains(q.route), q.canBoard(at: m),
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

        func score(_ it: Itinerary) -> Double { it.duration + o.transferPenalty * Double(it.transfers) }
        let all = Array(best.values)
        let direct = all.filter { $0.transfers == 0 }.sorted { $0.duration < $1.duration }
        let bestDirect = direct.first?.duration ?? .infinity
        let transfer = all.filter { $0.transfers == 1 && $0.duration + o.transferPenalty < bestDirect }
            .sorted { $0.duration < $1.duration }
        var shown = Array(direct.prefix(o.maxDirect) + transfer.prefix(o.maxTransfer))

        let multi = rounds(
            originStops: originStops, destStops: destStops, originRoutes: originRoutes,
            cutoff: shown.map(\.duration).min() ?? .infinity, near: near, wait: wait, leg: leg)
        let fastestMulti = multi.map(\.duration).min() ?? .infinity
        var added = 0
        for transfers in Set(multi.map(\.transfers)).sorted() where added < o.maxMultiTransfer {
            let bar = shown.map(score).min() ?? .infinity
            let better = multi.filter { $0.transfers == transfers && score($0) < bar && $0.duration <= fastestMulti * 1.25 }
                .sorted { $0.duration < $1.duration }
            let take = better.prefix(o.maxMultiTransfer - added)
            shown += take
            added += take.count
        }
        return shown.sorted { score($0) < score($1) }
    }

    private enum Via {
        case origin(metres: Double)
        case ride(pattern: Int, board: Int, alight: Int, wait: (Double, WaitSource), boardRound: Int)
        case walk(from: Int, metres: Double)
    }

    private struct Label {
        let time: Double
        let via: Via
    }

    /// RAPTOR rounds for itineraries of three or more buses.
    private func rounds(
        originStops: [(stop: Int, metres: Double)],
        destStops: [(stop: Int, metres: Double)],
        originRoutes: Set<Int>,
        cutoff: Double,
        near: (Int) -> [(stop: Int, metres: Double)],
        wait: (Int, Int, Double) -> (Double, WaitSource)?,
        leg: (Int, Int, Int, Double, (Double, WaitSource)) -> Leg
    ) -> [Itinerary] {
        let pack = network.pack
        let o = options
        guard o.maxRides >= 3 else { return [] }
        var rounds: [[Int: Label]] = [[:]]
        var best = [Int: Double]()
        var marked = Set<Int>()
        for (s, m) in originStops {
            let t = o.walkSeconds(m)
            rounds[0][s] = Label(time: t, via: .origin(metres: m))
            best[s] = t
            marked.insert(s)
        }
        var bestAtDestination = cutoff
        var candidates: [(round: Int, stop: Int, walkAfter: Double, total: Double)] = []

        func latest(_ s: Int, before k: Int) -> (Label, Int)? {
            for r in stride(from: k - 1, through: 0, by: -1) {
                if let l = rounds[r][s] { return (l, r) }
            }
            return nil
        }

        for k in 1...o.maxRides where !marked.isEmpty {
            var queue = [Int: Int]()
            for s in marked {
                for (pi, pos) in network.byStop[s] where queue[pi].map({ pos < $0 }) ?? true { queue[pi] = pos }
            }
            var current = [Int: Label]()
            for (pi, start) in queue {
                let p = pack.patterns[pi]
                if k > 1 && originRoutes.contains(p.route) { continue }
                let cum = network.cumulative[pi]
                var boarded: (position: Int, time: Double, wait: (Double, WaitSource), round: Int)?
                for j in start..<p.stops.count {
                    let s = p.stops[j]
                    if let b = boarded, p.canAlight(at: j) {
                        let t = b.time + cum[j] - cum[b.position]
                        if t < (best[s] ?? .infinity) && t < bestAtDestination {
                            best[s] = t
                            current[s] = Label(
                                time: t, via: .ride(pattern: pi, board: b.position, alight: j, wait: b.wait, boardRound: b.round))
                        }
                    }
                    guard j + 1 < p.stops.count, p.canBoard(at: j), let (l, r) = latest(s, before: k) else { continue }
                    let onBoard = boarded.map { $0.time + cum[j] - cum[$0.position] } ?? .infinity
                    guard l.time < onBoard, let w = wait(pi, s, l.time), l.time + w.0 < onBoard else { continue }
                    let departs = l.time + w.0
                    boarded = (j, departs, w, r)
                }
            }
            let rodeTo = Set(current.keys)
            for s in rodeTo {
                let t0 = current[s]!.time
                for (n, m) in near(s) where n != s {
                    let t = t0 + o.walkSeconds(m)
                    if t < (best[n] ?? .infinity), !rodeTo.contains(n) {
                        best[n] = t
                        current[n] = Label(time: t, via: .walk(from: s, metres: m))
                    }
                }
            }
            for (s, m) in destStops {
                guard let l = current[s], case .ride = l.via else { continue }
                let total = l.time + o.walkSeconds(m)
                bestAtDestination = min(bestAtDestination, total)
                if k >= 3 { candidates.append((k, s, m, total)) }
            }
            rounds.append(current)
            marked = Set(current.keys)
        }

        var out = [String: Itinerary]()
        for c in candidates {
            var legs = [Leg]()
            var label = rounds[c.round][c.stop]!
            while case .ride(let pi, let i, let j, let w, let br) = label.via {
                var board = rounds[br][pack.patterns[pi].stops[i]]!
                var walk = 0.0
                switch board.via {
                case .origin(let m): walk = m
                case .walk(let from, let m):
                    walk = m
                    board = rounds[br][from]!
                case .ride: break
                }
                legs.append(leg(pi, i, j, walk, w))
                label = board
            }
            legs.reverse()
            guard legs.count >= 3, Set(legs.map { pack.patterns[$0.pattern].route }).count == legs.count else { continue }
            let it = Itinerary(legs: legs, walkAfter: c.walkAfter, duration: c.total)
            if let old = out[it.id], old.duration <= it.duration { continue }
            out[it.id] = it
        }
        return Array(out.values)
    }
}
