import Foundation
import Testing

@testable import TransitCore

@Test func decodesGooglesReferencePolyline() {
    let pts = Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    #expect(pts.count == 3)
    #expect(abs(pts[0].lat - 38.5) < 1e-9 && abs(pts[0].lon + 120.2) < 1e-9)
    #expect(abs(pts[2].lat - 43.252) < 1e-9 && abs(pts[2].lon + 126.453) < 1e-9)
}

@Test func sliceFollowsTheRoadBetweenTwoStops() {
    // An L-shaped road: north 1 km, then east 1 km. A straight stop-to-stop line would
    // cut the corner — the bug the user saw on the map.
    let road = [Coordinate(lat: 25.0, lon: 121.5), Coordinate(lat: 25.009, lon: 121.5), Coordinate(lat: 25.009, lon: 121.51)]
    let cut = Geometry.slice(road, from: Coordinate(lat: 25.002, lon: 121.5001), to: Coordinate(lat: 25.0091, lon: 121.505))
    #expect(cut?.count == 3)
    #expect(cut.map { abs($0[1].lat - 25.009) < 1e-9 && abs($0[1].lon - 121.5) < 1e-9 } == true)  // passes the corner
}

@Test func sliceRefusesAShapeThatDoesNotPassTheStops() {
    let road = [Coordinate(lat: 25.0, lon: 121.5), Coordinate(lat: 25.01, lon: 121.5)]
    #expect(Geometry.slice(road, from: Coordinate(lat: 25.0, lon: 121.52), to: Coordinate(lat: 25.01, lon: 121.52)) == nil)
}
