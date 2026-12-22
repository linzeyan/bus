import Foundation

public struct StopPlace: Sendable, Hashable {
    public let name: String
    public let coordinate: Coordinate
    public let routeCount: Int
}

extension Network {
    static func searchKey(_ s: String) -> String {
        var k = s.replacingOccurrences(of: "臺", with: "台").replacingOccurrences(of: "捷運", with: "")
        k.removeAll { $0 == "站" || $0.isWhitespace }
        return k
    }

    /// Bus stops whose name matches `query`, one place per cluster of same-named stops.
    public func searchStops(_ query: String, limit: Int = 6) -> [StopPlace] {
        let key = Self.searchKey(query)
        guard !key.isEmpty else { return [] }
        let wantsMRT = query.contains("捷運")
        let hits = stopNames.filter { $0.key.contains(key) }
            .sorted { a, b in
                func rank(_ n: (key: String, name: String, stops: [Int])) -> (Int, Int, Int, Int) {
                    (
                        n.key == key ? 0 : 1, wantsMRT && n.name.contains("捷運") ? 0 : 1, n.key.hasPrefix(key) ? 0 : 1,
                        n.name.count
                    )
                }
                return rank(a) < rank(b)
            }
        var out: [StopPlace] = []
        for hit in hits where out.count < limit {
            var clusters: [[Int]] = []
            for s in hit.stops {
                let c = pack.stops[s].coordinate
                if let i = clusters.firstIndex(where: { pack.stops[$0[0]].coordinate.distance(to: c) < 800 }) {
                    clusters[i].append(s)
                } else {
                    clusters.append([s])
                }
            }
            for cluster in clusters.sorted(by: { $0.count > $1.count }) where out.count < limit {
                let n = Double(cluster.count)
                let lat = cluster.reduce(0) { $0 + pack.stops[$1].coordinate.lat } / n
                let lon = cluster.reduce(0) { $0 + pack.stops[$1].coordinate.lon } / n
                let routes = Set(cluster.flatMap { s in byStop[s].map { pack.patterns[$0.pattern].route } })
                out.append(StopPlace(name: hit.name, coordinate: Coordinate(lat: lat, lon: lon), routeCount: routes.count))
            }
        }
        return out
    }
}
