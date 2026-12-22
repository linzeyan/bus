import Foundation
import TransitCore

/// The two cities' arrival feeds, fetched independently: Taipei's 150 KB file arrives
/// in ~2 s, New Taipei's 630 KB CSV took ~11 s (2026-12-01), and waiting for both left
/// the first screen without any live data for that long.
enum LiveFeed: CaseIterable, Sendable {
    case taipei, newTaipei

    /// New Taipei's source only updates every 2 minutes.
    var interval: Duration { self == .taipei ? .seconds(30) : .seconds(60) }

    func fetch() async -> LiveBoard? {
        let now = Date()
        var req = URLRequest(
            url: self == .taipei ? Feeds.taipei : Feeds.newTaipei,
            cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
            (resp as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        switch self {
        case .taipei: return try? Feeds.parseTaipei(data, fetchedAt: now)
        case .newTaipei:
            let board = Feeds.parseNewTaipei(data, fetchedAt: now)
            return board.arrivals.isEmpty ? nil : board
        }
    }

    static func fetchInterCity(subRoute: String, route: String) async -> LiveBoard? {
        let now = Date()
        let req = URLRequest(url: Feeds.taiwanBus(subRoute: subRoute), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
            (resp as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? Feeds.parseTaiwanBus(data, route: route, fetchedAt: now)
    }
}
