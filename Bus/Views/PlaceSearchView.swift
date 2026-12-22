import MapKit
import SwiftUI
import TransitCore

struct PlaceSearchView: View {
    enum Field { case origin, destination }

    let field: Field
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var completer = SearchCompleter()
    @State private var query = ""
    @State private var stops: [StopPlace] = []

    var body: some View {
        NavigationStack {
            List {
                Button {
                    set(.currentLocation)
                } label: {
                    Label("目前位置", systemImage: "location.fill")
                }
                if !stops.isEmpty {
                    Section("公車站") {
                        ForEach(stops, id: \.self) { s in
                            Button {
                                set(.place(Place(name: s.name, coordinate: s.coordinate)))
                            } label: {
                                Label {
                                    VStack(alignment: .leading) {
                                        Text(s.name)
                                        Text("\(s.routeCount) 條路線停靠").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                } icon: {
                                    Image(systemName: "bus").foregroundStyle(.blue)
                                }
                            }
                            .tint(.primary)
                        }
                    }
                }
                Section {
                    ForEach(completer.results, id: \.self) { c in
                        Button {
                            Task { await choose(c) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(c.title)
                                if !c.subtitle.isEmpty { Text(c.subtitle).font(.footnote).foregroundStyle(.secondary) }
                            }
                        }
                        .tint(.primary)
                    }
                } header: {
                    if !stops.isEmpty && !completer.results.isEmpty { Text("地點") }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: field == .origin ? "起點" : "要去哪裡？")
            .onChange(of: query) {
                completer.query = query
                stops = model.stopPlaces(matching: query)
            }
            .navigationTitle(field == .origin ? "起點" : "目的地")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }

    private func choose(_ c: MKLocalSearchCompletion) async {
        guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: c)).start().mapItems.first else { return }
        let ll: CLLocationCoordinate2D
        if #available(iOS 26, *) { ll = item.location.coordinate } else { ll = item.placemark.coordinate }
        set(.place(Place(name: c.title, coordinate: Coordinate(lat: ll.latitude, lon: ll.longitude))))
    }

    private func set(_ e: Endpoint) {
        switch field {
        case .origin: model.origin = e
        case .destination: model.destination = e
        }
        dismiss()
    }
}

@MainActor
@Observable
final class SearchCompleter: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    var query = "" {
        didSet { completer.queryFragment = query }
    }

    override init() {
        super.init()
        completer.delegate = self
        // Only 雙北 buses are in the pack; biasing here keeps far-away matches out.
        completer.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.03, longitude: 121.55),
            latitudinalMeters: 50_000, longitudinalMeters: 50_000)
        completer.resultTypes = [.address, .pointOfInterest]
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        // MKLocalSearchCompleter calls back on the main thread; read through self so no
        // non-Sendable completion objects cross an isolation boundary.
        MainActor.assumeIsolated { results = self.completer.results }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {}
}
