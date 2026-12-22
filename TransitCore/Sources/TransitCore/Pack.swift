import Foundation

public struct Coordinate: Sendable, Hashable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    /// Equirectangular distance in metres: accurate to well under 1% at city scale,
    /// and the planner calls it hundreds of thousands of times per search.
    public func distance(to other: Coordinate) -> Double {
        let x = (other.lon - lon) * .pi / 180 * cos((lat + other.lat) / 2 * .pi / 180)
        let y = (other.lat - lat) * .pi / 180
        return 6_371_000 * (x * x + y * y).squareRoot()
    }
}

public struct Stop: Sendable, Hashable {
    public let uid: String
    public let name: String
    public let coordinate: Coordinate
}

public struct Route: Sendable, Hashable {
    public let uid: String
    public let name: String
    public var isInterCity: Bool { uid.hasPrefix("THB") }
}

/// One sub-route in one direction: the ordered stops a bus actually serves.
public struct Pattern: Sendable {
    public let route: Int
    public let direction: Int
    public let name: String
    public let stops: [Int]
    public let subRoute: String
    public let boarding: [Int8]

    public init(route: Int, direction: Int, name: String, stops: [Int], subRoute: String = "", boarding: [Int8] = []) {
        self.route = route
        self.direction = direction
        self.name = name
        self.stops = stops
        self.subRoute = subRoute
        self.boarding = boarding
    }

    public func canBoard(at k: Int) -> Bool { boarding.isEmpty || boarding[k] >= 0 }
    public func canAlight(at k: Int) -> Bool { boarding.isEmpty || boarding[k] <= 0 }
}

/// The static network as shipped in BusPack.json (see tools/build_pack.py).
public struct BusPack: Sendable, Decodable {
    public let version: String
    public let stops: [Stop]
    public let routes: [Route]
    public let patterns: [Pattern]
    /// Google-encoded road geometry per (route index, direction); decoded on demand.
    public let shapes: [ShapeKey: String]

    enum CodingKeys: String, CodingKey { case version, stops, routes, patterns, shapes }

    public init(stops: [Stop], routes: [Route], patterns: [Pattern], shapes: [ShapeKey: String] = [:], version: String = "test") {
        self.version = version
        self.stops = stops
        self.routes = routes
        self.patterns = patterns
        self.shapes = shapes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(String.self, forKey: .version)
        stops = try c.decode([StopRow].self, forKey: .stops).map(\.value)
        routes = try c.decode([RouteRow].self, forKey: .routes).map(\.value)
        patterns = try c.decode([PatternRow].self, forKey: .patterns).map(\.value)
        shapes = Dictionary(
            try c.decode([ShapeRow].self, forKey: .shapes).map { ($0.key, $0.encoded) }, uniquingKeysWith: { a, _ in a })
    }

    public static func load(from url: URL) throws -> BusPack {
        try JSONDecoder().decode(BusPack.self, from: Data(contentsOf: url))
    }
}

// The pack stores rows as heterogeneous arrays to stay small; these decode them.
private struct StopRow: Decodable {
    let value: Stop
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        let uid = try c.decode(String.self)
        let name = try c.decode(String.self)
        let lat = try c.decode(Double.self)
        let lon = try c.decode(Double.self)
        value = Stop(uid: uid, name: name, coordinate: Coordinate(lat: lat, lon: lon))
    }
}

public struct ShapeKey: Sendable, Hashable {
    public let route: Int
    public let direction: Int
    public init(route: Int, direction: Int) {
        self.route = route
        self.direction = direction
    }
}

private struct ShapeRow: Decodable {
    let key: ShapeKey
    let encoded: String
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        key = ShapeKey(route: try c.decode(Int.self), direction: try c.decode(Int.self))
        encoded = try c.decode(String.self)
    }
}

private struct RouteRow: Decodable {
    let value: Route
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        value = Route(uid: try c.decode(String.self), name: try c.decode(String.self))
    }
}

private struct PatternRow: Decodable {
    let value: Pattern
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        value = Pattern(
            route: try c.decode(Int.self), direction: try c.decode(Int.self),
            name: try c.decode(String.self), stops: try c.decode([Int].self),
            subRoute: try c.decode(String.self), boarding: try c.decode([Int8].self))
    }
}
