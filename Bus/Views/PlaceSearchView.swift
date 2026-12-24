import MapKit
import SwiftUI
import TransitCore

struct PlaceSearchView: View {
    enum Field { case origin, destination }

    let field: Field
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = PlaceSearch()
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
                    ForEach(search.suggestions) { s in
                        Button {
                            Task { await choose(s) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(s.title).lineLimit(2)
                                if !s.subtitle.isEmpty { Text(s.subtitle).font(.footnote).foregroundStyle(.secondary) }
                            }
                        }
                        .tint(.primary)
                    }
                } header: {
                    if !stops.isEmpty && !search.suggestions.isEmpty { Text("地點") }
                }
                switch search.problem {
                case .offline?:
                    Section {
                        Label("連不上地圖搜尋，地點可能不完整。請檢查網路後再試。", systemImage: "wifi.exclamationmark").font(.footnote)
                    }
                case .notFound? where stops.isEmpty:
                    Section {
                        Text("找不到「\(query)」。換個名稱，或輸入地址試試。").foregroundStyle(.secondary)
                    }
                default: EmptyView()
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: field == .origin ? "起點" : "要去哪裡？")
            .onChange(of: query) {
                search.query = query
                stops = model.stopPlaces(matching: query)
            }
            .navigationTitle(field == .origin ? "起點" : "目的地")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }

    private func choose(_ s: PlaceSuggestion) async {
        var coordinate = s.coordinate
        if let c = s.completion {
            coordinate = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: c)).start().mapItems.first?.point
        }
        guard let coordinate else { return }
        set(.place(Place(name: s.title, coordinate: coordinate)))
    }

    private func set(_ e: Endpoint) {
        switch field {
        case .origin: model.origin = e
        case .destination: model.destination = e
        }
        dismiss()
    }
}

struct PlaceSuggestion: Identifiable {
    let title: String
    let subtitle: String
    var coordinate: Coordinate?
    var completion: MKLocalSearchCompletion?

    var id: [String] { [title, subtitle] }
}

extension MKMapItem {
    var point: Coordinate {
        let ll: CLLocationCoordinate2D
        if #available(iOS 26, *) { ll = location.coordinate } else { ll = placemark.coordinate }
        return Coordinate(lat: ll.latitude, lon: ll.longitude)
    }

    var fullAddress: String {
        if #available(iOS 26, *) { address?.fullAddress ?? "" } else { placemark.title ?? "" }
    }
}

@MainActor
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    enum Problem { case notFound, offline }

    private(set) var suggestions: [PlaceSuggestion] = []
    private(set) var problem: Problem?
    private let completer = MKLocalSearchCompleter()
    private var found: [PlaceSuggestion]?
    private var failed = false
    private var searching: Task<Void, Never>?

    var query = "" {
        didSet {
            completer.queryFragment = query
            searching?.cancel()
            found = nil
            problem = nil
            searching = Task { await search() }
        }
    }

    override init() {
        super.init()
        completer.delegate = self
        completer.region = Self.region
        completer.resultTypes = [.address, .pointOfInterest]
    }

    private static let region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 25.03, longitude: 121.55),
        latitudinalMeters: 50_000, longitudinalMeters: 50_000)

    private func search() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            suggestions = []
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = Self.region
        request.resultTypes = [.address, .pointOfInterest]
        var items: [MKMapItem] = []
        var failed = false
        do {
            items = try await MKLocalSearch(request: request).start().mapItems
        } catch {
            failed = (error as? MKError)?.code != .placemarkNotFound
        }
        guard !Task.isCancelled else { return }
        self.failed = failed
        found = items.map { PlaceSuggestion(title: $0.name ?? query, subtitle: $0.fullAddress, coordinate: $0.point) }
        merge()
    }

    private func merge() {
        guard let found else { return }
        let completions = completer.results.map { PlaceSuggestion(title: $0.title, subtitle: $0.subtitle, completion: $0) }
        var seen = Set<[String]>()
        suggestions = (found + completions).filter { seen.insert($0.id).inserted }
        problem = failed ? .offline : suggestions.isEmpty && !completer.isSearching ? .notFound : nil
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        // MKLocalSearchCompleter calls back on the main thread; read through self so no
        // non-Sendable completion objects cross an isolation boundary.
        MainActor.assumeIsolated { merge() }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { merge() }
    }
}
