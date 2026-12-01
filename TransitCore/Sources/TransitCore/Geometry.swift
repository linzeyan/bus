import Foundation

public enum Polyline {
    /// Google's encoded polyline format (precision 1e5), which TDX ships as EncodedPolyline.
    public static func decode(_ s: String) -> [Coordinate] {
        var out: [Coordinate] = []
        var lat = 0
        var lon = 0
        var it = s.utf8.makeIterator()
        func next() -> Int? {
            var result = 0
            var shift = 0
            while let c = it.next() {
                let b = Int(c) - 63
                result |= (b & 0x1f) << shift
                shift += 5
                if b < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : result >> 1 }
            }
            return nil
        }
        while let dLat = next(), let dLon = next() {
            lat += dLat
            lon += dLon
            out.append(Coordinate(lat: Double(lat) / 1e5, lon: Double(lon) / 1e5))
        }
        return out
    }
}

enum Geometry {
    /// Nearest point on the line to `p`, searching segments from `start` on.
    /// Returns the segment index, the projected point and its distance in metres.
    static func project(_ p: Coordinate, onto line: [Coordinate], from start: Int = 0) -> (segment: Int, point: Coordinate, metres: Double)?
    {
        guard line.count >= 2, start < line.count - 1 else { return nil }
        var best: (Int, Coordinate, Double)?
        // Local flat projection: metres per degree at this latitude.
        let ky = 111_320.0
        let kx = 111_320.0 * cos(p.lat * .pi / 180)
        for i in start..<(line.count - 1) {
            let a = line[i]
            let b = line[i + 1]
            let ax = (a.lon - p.lon) * kx
            let ay = (a.lat - p.lat) * ky
            let bx = (b.lon - p.lon) * kx
            let by = (b.lat - p.lat) * ky
            let dx = bx - ax
            let dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
            let qx = ax + t * dx
            let qy = ay + t * dy
            let d = (qx * qx + qy * qy).squareRoot()
            if best == nil || d < best!.2 {
                best = (i, Coordinate(lat: a.lat + t * (b.lat - a.lat), lon: a.lon + t * (b.lon - a.lon)), d)
            }
        }
        return best
    }

    /// The stretch of `line` a rider is on between two stops, or nil when either stop
    /// is too far from the line to trust it (wrong shape, detour).
    static func slice(_ line: [Coordinate], from a: Coordinate, to b: Coordinate, tolerance: Double = 80) -> [Coordinate]? {
        guard let pa = project(a, onto: line), pa.metres <= tolerance,
            let pb = project(b, onto: line, from: pa.segment), pb.metres <= tolerance
        else { return nil }
        guard pb.segment > pa.segment else { return [pa.point, pb.point] }
        return [pa.point] + line[(pa.segment + 1)...pb.segment] + [pb.point]
    }
}

extension Network {
    /// Road geometry of a leg: the route's shape between its stops, or straight lines
    /// between stops when the shape is missing or doesn't pass near them (~1% of routes).
    public func path(for leg: Leg) -> [Coordinate] {
        let p = pack.patterns[leg.pattern]
        let stops = p.stops[leg.boardPosition...leg.alightPosition].map { pack.stops[$0].coordinate }
        if let enc = pack.shapes[ShapeKey(route: p.route, direction: p.direction)],
            let cut = Geometry.slice(Polyline.decode(enc), from: stops.first!, to: stops.last!)
        {
            return cut
        }
        return stops
    }
}
