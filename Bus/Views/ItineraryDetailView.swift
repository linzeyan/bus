import MapKit
import SwiftUI
import TransitCore

struct ItineraryDetailView: View {
    @Environment(AppModel.self) private var model
    /// Looked up by id so the 30-second live refresh updates this screen too.
    let id: String
    /// Walking geometry from MapKit, keyed by walk index (0 = to the first stop).
    @State private var walks: [Int: [CLLocationCoordinate2D]] = [:]
    @State private var snapshot: Itinerary?

    private var current: Itinerary? { model.itineraries.first(where: { $0.id == id }) }

    var body: some View {
        if let it = current ?? snapshot {
            VStack(spacing: 0) {
                if current == nil {
                    Label("最新結果已沒有這個方案，等車時間不再更新。", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                }
                map(it).frame(maxHeight: .infinity)
                steps(it)
            }
            .onAppear { snapshot = snapshot ?? current }
            .onChange(of: current?.duration) { if let c = current { snapshot = c } }
            .navigationTitle(it.legs.map(\.routeName).joined(separator: " → "))
            .navigationBarTitleDisplayMode(.inline)
            .task(id: it.id) { await loadWalks(it) }
        } else {
            ContentUnavailableView("這個方案已不適用", systemImage: "bus", description: Text("可能末班車已過，請回上一頁看最新方案。"))
        }
    }

    /// The ends of each walk: origin → first stop, alight → next board, last stop → destination.
    private func walkEnds(_ it: Itinerary) -> [(CLLocationCoordinate2D, CLLocationCoordinate2D)] {
        guard let o = model.originCoordinate, let d = model.destinationCoordinate else { return [] }
        var ends = [(o.cl, it.legs[0].board.coordinate.cl)]
        for i in 1..<it.legs.count { ends.append((it.legs[i - 1].alight.coordinate.cl, it.legs[i].board.coordinate.cl)) }
        ends.append((it.legs.last!.alight.coordinate.cl, d.cl))
        return ends
    }

    private func loadWalks(_ it: Itinerary) async {
        for (i, (a, b)) in walkEnds(it).enumerated() where walks[i] == nil {
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
            req.transportType = .walking
            guard let route = try? await MKDirections(request: req).calculate().routes.first else { continue }
            let line = route.polyline
            var pts = [CLLocationCoordinate2D](repeating: .init(), count: line.pointCount)
            line.getCoordinates(&pts, range: NSRange(location: 0, length: line.pointCount))
            walks[i] = pts
        }
    }

    private func map(_ it: Itinerary) -> some View {
        Map(initialPosition: .automatic) {
            // Straight dashes until MapKit's walking route arrives (or if it fails).
            ForEach(Array(walkEnds(it).enumerated()), id: \.offset) { i, ends in
                MapPolyline(coordinates: walks[i] ?? [ends.0, ends.1])
                    .stroke(.gray, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 6]))
            }
            ForEach(Array(it.legs.enumerated()), id: \.offset) { _, leg in
                MapPolyline(coordinates: model.path(for: leg).map(\.cl)).stroke(.blue, lineWidth: 6)
                Marker(leg.board.name, systemImage: "bus.fill", coordinate: leg.board.coordinate.cl).tint(.blue)
                Marker(leg.alight.name, systemImage: "arrow.down.to.line", coordinate: leg.alight.coordinate.cl).tint(.indigo)
            }
            if let o = model.originCoordinate {
                Marker("起點", systemImage: "figure.walk", coordinate: o.cl).tint(.green)
            }
            if let d = model.destinationCoordinate {
                Marker(model.destination?.name ?? "目的地", coordinate: d.cl).tint(.red)
            }
        }
    }

    private func steps(_ it: Itinerary) -> some View {
        List {
            ForEach(Array(it.legs.enumerated()), id: \.offset) { i, leg in
                Label("步行 \(Format.metres(leg.walkBefore)) 到「\(leg.board.name)」", systemImage: "figure.walk")
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        RouteBadge(name: leg.routeName, isInterCity: leg.isInterCity)
                        Spacer()
                    }
                    WaitLabel(leg: leg)
                    Text("坐 \(leg.stopCount) 站，約 \(Format.minutes(leg.ride))，在「\(leg.alight.name)」下車")
                        .font(.subheadline)
                    if i > 0 && leg.waitSource == .live {
                        Text("轉乘時的到站時間會隨車況變動").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Label("步行 \(Format.metres(it.walkAfter)) 到目的地 · \(Format.arrival(after: it.duration)) 抵達", systemImage: "mappin.and.ellipse")
        }
        .listStyle(.plain)
        .frame(height: 320)
    }
}

extension Coordinate {
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}
