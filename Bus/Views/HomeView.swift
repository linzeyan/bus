import SwiftUI
import TransitCore

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: PlaceSearchView.Field?
    @State private var showAbout = false
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    // One row so the swap button can sit beside both fields, as in Maps.
                    HStack(spacing: 12) {
                        VStack(spacing: 0) {
                            endpointRow(icon: "circle.fill", tint: .blue, title: model.origin.name, placeholder: "起點") { editing = .origin }
                            Divider().padding(.leading, 36)
                            endpointRow(icon: "mappin.circle.fill", tint: .red, title: model.destination?.name, placeholder: "要去哪裡？") {
                                editing = .destination
                            }
                        }
                        Button {
                            withAnimation(.snappy) { model.swapEndpoints() }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .disabled(model.destination == nil)
                        .accessibilityLabel("互換起點與目的地")
                    }
                    // Without this the whole row is one tap target and every button fires.
                    .buttonStyle(.borderless)
                }
                notices
                results
            }
            .navigationTitle("公車規劃")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關於", systemImage: "info.circle") { showAbout = true }
                }
            }
            .navigationDestination(for: String.self) { id in
                ItineraryDetailView(id: id)
            }
            .sheet(item: $editing) { field in
                PlaceSearchView(field: field)
            }
            .sheet(isPresented: $showAbout) { AboutView() }
            .onChange(of: model.destination) { model.replan() }
            .onChange(of: model.origin) { model.replan() }
            .onChange(of: model.location.coordinate == nil) { model.replan() }
            #if DEBUG
                // Wait for a plan made with live data: the pre-live first pick can vanish once
                // arrivals land, leaving the pushed screen on "這個方案已不適用".
                .onChange(of: model.isPlanning) {
                    if model.debugOpenFirst, model.hasLive, !model.isPlanning, path.isEmpty,
                        let id = model.itineraries.first?.id
                    {
                        path = [id]
                    }
                }
            #endif
        }
    }

    private func endpointRow(icon: String, tint: Color, title: String?, placeholder: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                Text(title ?? placeholder).foregroundStyle(title == nil ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } icon: {
                Image(systemName: icon).foregroundStyle(tint)
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .tint(.primary)
    }

    @ViewBuilder private var notices: some View {
        if model.usesCurrentLocation && model.location.isDenied {
            Section {
                Text("沒有定位權限。請在「設定」開啟，或點上方起點改用搜尋。").font(.footnote)
            }
        }
        if model.liveError {
            Section {
                Label("暫時拿不到即時到站，以下等車時間為推估。", systemImage: "wifi.exclamationmark").font(.footnote)
            }
        }
    }

    @ViewBuilder private var results: some View {
        if model.destination != nil {
            if model.itineraries.isEmpty {
                Section {
                    if model.isPlanning || model.packVersion == nil {
                        HStack {
                            ProgressView()
                            Text("搜尋路線中…").foregroundStyle(.secondary)
                        }
                    } else if model.originCoordinate == nil || model.destinationCoordinate == nil {
                        Text("正在取得目前位置…").foregroundStyle(.secondary)
                    } else {
                        Text("起訖點步行 1 公里內，找不到能到達的公車。").foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    ForEach(model.itineraries) { it in
                        NavigationLink(value: it.id) { ItineraryRow(itinerary: it) }
                    }
                } header: {
                    Text("現在出發")
                } footer: {
                    Text("乘車時間為推估；「即時」來自臺北市、新北市公車與公路客運動態。")
                }
            }
        }
    }
}

extension PlaceSearchView.Field: Identifiable {
    var id: Self { self }
}
