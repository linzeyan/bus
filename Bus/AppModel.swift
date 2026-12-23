import CoreLocation
import Foundation
import Observation
import TransitCore

struct Place: Equatable, Sendable {
    var name: String
    var coordinate: Coordinate
}

/// Either end of a trip. Both ends can be the current location so that swapping
/// origin and destination never loses information.
enum Endpoint: Equatable {
    case currentLocation
    case place(Place)

    var name: String {
        switch self {
        case .currentLocation: "目前位置"
        case .place(let p): p.name
        }
    }
}

@MainActor
@Observable
final class AppModel {
    var origin: Endpoint = .currentLocation
    var destination: Endpoint?
    private(set) var itineraries: [Itinerary] = []
    private(set) var packVersion: String?
    private(set) var live = LiveBoard.empty
    private(set) var liveError = false
    /// False until the first feed fetch finishes: until then a missing arrival means
    /// "still loading", not "this route has no live data".
    var hasLive: Bool { live.fetchedAt != .distantPast }
    private(set) var isPlanning = false

    let location = LocationProvider()
    private var planner: Planner?
    private var boards: [LiveFeed: LiveBoard] = [:]
    private var attempted: Set<LiveFeed> = []
    private var interCityBoards: [Int: LiveBoard] = [:]
    private var interCityInFlight: Set<Int> = []
    private var planning: Task<Void, Never>?

    var originCoordinate: Coordinate? { coordinate(of: origin) }
    var destinationCoordinate: Coordinate? { destination.flatMap(coordinate(of:)) }
    var usesCurrentLocation: Bool { origin == .currentLocation || destination == .currentLocation }

    private func coordinate(of e: Endpoint) -> Coordinate? {
        switch e {
        case .currentLocation: location.coordinate
        case .place(let p): p.coordinate
        }
    }

    func swapEndpoints() {
        guard let d = destination else { return }
        destination = origin
        origin = d
    }

    func start() async {
        location.requestIfNeeded()
        // Decoding 62k stops and building the index takes a moment; keep it off the main thread.
        let network = await Task.detached(priority: .userInitiated) { () -> Network? in
            guard let url = Bundle.main.url(forResource: "BusPack", withExtension: "json"),
                let pack = try? BusPack.load(from: url)
            else { return nil }
            return Network(pack: pack)
        }.value
        guard let network else { return }
        planner = Planner(network: network)
        packVersion = network.pack.version
        #if DEBUG
            applyDebugLaunchArguments()
        #endif
        await refreshLoop()
    }

    /// Live arrivals drive the whole result list, so keep them fresh while the app is open.
    private func refreshLoop() async {
        await withTaskGroup(of: Void.self) { group in
            for feed in LiveFeed.allCases {
                group.addTask { await self.poll(feed) }
            }
        }
    }

    private func poll(_ feed: LiveFeed) async {
        while !Task.isCancelled {
            if let board = await feed.fetch() { boards[feed] = board }
            attempted.insert(feed)
            mergeBoards()
            replan()
            try? await Task.sleep(for: feed.interval)
        }
    }

    private func mergeBoards() {
        let now = Date()
        // Stale beyond five minutes is worse than none: it would show buses long gone.
        let fresh = (Array(boards.values) + interCityBoards.values).filter { now.timeIntervalSince($0.fetchedAt) < 300 }
        guard !fresh.isEmpty else {
            live = .empty
            liveError = attempted.count == LiveFeed.allCases.count
            return
        }
        live = LiveBoard.merged(fresh)
        liveError = false
    }

    func replan() {
        planning?.cancel()
        guard let planner, let from = originCoordinate, let to = destinationCoordinate else {
            itineraries = []
            isPlanning = false
            return
        }
        isPlanning = true
        let live = self.live
        planning = Task {
            let result = await Task.detached(priority: .userInitiated) {
                planner.plan(from: from, to: to, live: live)
            }.value
            guard !Task.isCancelled else { return }
            itineraries = result
            isPlanning = false
            Task { await refreshInterCity() }
        }
    }

    private func refreshInterCity() async {
        guard let planner else { return }
        let net = planner.network
        func isInterCity(_ pi: Int) -> Bool { net.pack.routes[net.pack.patterns[pi].route].isInterCity }
        var wanted = Set<Int>()
        if let o = originCoordinate { wanted = net.interCityPatterns(near: o, radius: planner.options.originRadius) }
        for it in itineraries { for leg in it.legs where isInterCity(leg.pattern) { wanted.insert(leg.pattern) } }
        let now = Date()
        let due = wanted.subtracting(interCityInFlight)
            .filter { interCityBoards[$0].map { now.timeIntervalSince($0.fetchedAt) > 60 } ?? true }
            .prefix(16)
        guard !due.isEmpty else { return }
        interCityInFlight.formUnion(due)
        let fetched = await withTaskGroup(of: (Int, LiveBoard?).self) { group in
            for pi in due {
                let p = net.pack.patterns[pi]
                let route = net.pack.routes[p.route].uid
                group.addTask { (pi, await LiveFeed.fetchInterCity(subRoute: p.subRoute, route: route)) }
            }
            var out: [(Int, LiveBoard?)] = []
            for await r in group { out.append(r) }
            return out
        }
        interCityInFlight.subtract(due)
        for (pi, board) in fetched { interCityBoards[pi] = board ?? LiveBoard(fetchedAt: now) }
        guard fetched.contains(where: { $0.1 != nil }) else { return }
        mergeBoards()
        replan()
    }

    func stopPlaces(matching query: String) -> [StopPlace] {
        planner?.network.searchStops(query) ?? []
    }

    #if DEBUG
        /// The simulator has no typing without XCUITest; `-debugOrigin "name|lat,lon"` and
        /// `-debugDestination "name|lat,lon"` set the endpoints, `-debugOpenFirst YES`
        /// pushes the first itinerary, `-debugSwap YES` swaps the two ends.
        var debugOpenFirst = false

        private func applyDebugLaunchArguments() {
            let d = UserDefaults.standard
            func place(_ key: String) -> Place? {
                guard let s = d.string(forKey: key) else { return nil }
                let parts = s.split(separator: "|")
                let ll = parts.last?.split(separator: ",").compactMap { Double($0) } ?? []
                guard parts.count == 2, ll.count == 2 else { return nil }
                return Place(name: String(parts[0]), coordinate: Coordinate(lat: ll[0], lon: ll[1]))
            }
            if let o = place("debugOrigin") { origin = .place(o) }
            if let t = place("debugDestination") { destination = .place(t) }
            debugOpenFirst = d.bool(forKey: "debugOpenFirst")
            if d.bool(forKey: "debugSwap") { swapEndpoints() }
        }
    #endif

    func path(for leg: Leg) -> [Coordinate] {
        planner?.network.path(for: leg) ?? []
    }
}
