import Foundation

/// What the city feeds say about the next bus of a route at a stop.
public enum Arrival: Sendable, Equatable {
    case inSeconds(Int)
    case notDeparted
    case skipped  // traffic control: the bus won't stop here
    case lastBusGone
    case noServiceToday
    case scheduled(Int)

    /// Feed convention shared by Taipei and New Taipei: seconds, or -1…-4 status codes.
    init?(feedValue: Int) {
        switch feedValue {
        case 0...: self = .inSeconds(feedValue)
        case -1: self = .notDeparted
        case -2: self = .skipped
        case -3: self = .lastBusGone
        case -4: self = .noServiceToday
        default: return nil
        }
    }
}

extension Arrival {
    private static let taipei: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return c
    }()

    init?(taiwanBus text: String, at now: Date) {
        let digits = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        switch text {
        case "進站中": self = .inSeconds(0)
        case "即將進站": self = .inSeconds(60)
        case _ where text.contains("駛離"): self = .lastBusGone
        case _ where text.contains("停駛"): self = .noServiceToday
        case _ where text.contains("不停靠"): self = .skipped
        case _ where text.contains("未發車") || text == "動態發車": self = .notDeparted
        case _ where text.contains(":") && digits.count == 2:
            let parts = Self.taipei.dateComponents([.hour, .minute, .second], from: now)
            let nowSeconds = (parts.hour! * 60 + parts.minute!) * 60 + parts.second!
            var diff = (digits[0] * 60 + digits[1]) * 60 - nowSeconds
            if diff < -12 * 3600 { diff += 24 * 3600 }
            self = .scheduled(max(0, diff))
        case _ where text.hasSuffix("分") && text.contains("時") && digits.count == 2:
            self = .inSeconds((digits[0] * 60 + digits[1]) * 60)
        case _ where text.hasSuffix("時") && digits.count == 1: self = .inSeconds(digits[0] * 3600)
        case _ where text.hasSuffix("分") && digits.count == 1: self = .inSeconds(digits[0] * 60)
        default: return nil
        }
    }
}

public struct RouteStop: Sendable, Hashable {
    public let route: String
    public let stop: String
    public init(route: String, stop: String) {
        self.route = route
        self.stop = stop
    }
}

/// A snapshot of both cities' arrival feeds. Keyed by (route, stop) only: no stop is
/// served in both directions of a route, and the feeds' GoBack field isn't a direction
/// once a bus stops running (measurements/2026-12-01-realtime-feeds.md).
public struct LiveBoard: Sendable {
    public var fetchedAt: Date
    public var arrivals: [RouteStop: Arrival]

    public init(fetchedAt: Date = .distantPast, arrivals: [RouteStop: Arrival] = [:]) {
        self.fetchedAt = fetchedAt
        self.arrivals = arrivals
    }

    public static let empty = LiveBoard()

    /// Combines boards fetched at different times. Countdowns are rebased to the newer
    /// fetch time, so a planner subtracting one age from every arrival stays right for
    /// both cities (their feeds are fetched seconds to a minute apart).
    public static func merged(_ boards: [LiveBoard]) -> LiveBoard {
        var out = LiveBoard(fetchedAt: boards.map(\.fetchedAt).max() ?? .distantPast)
        out.arrivals.reserveCapacity(boards.reduce(0) { $0 + $1.arrivals.count })
        for b in boards {
            let shift = Int(out.fetchedAt.timeIntervalSince(b.fetchedAt))
            for (key, arrival) in b.arrivals {
                out.arrivals[key] =
                    switch arrival {
                    case .inSeconds(let s): .inSeconds(max(0, s - shift))
                    case .scheduled(let s): .scheduled(max(0, s - shift))
                    default: arrival
                    }
            }
        }
        return out
    }
}

public enum Feeds {
    public static let taipei = URL(string: "https://tcgbusfs.blob.core.windows.net/blobbus/GetEstimateTime.gz")!
    public static let newTaipei = URL(
        string: "https://data.ntpc.gov.tw/api/datasets/07f7ccb3-ed00-43c4-966d-08e9dab24e95/csv/file")!

    /// Taipei serves a gzip file without Content-Encoding, so URLSession hands us the raw bytes.
    public static func parseTaipei(_ data: Data, fetchedAt: Date) throws -> LiveBoard {
        struct Body: Decodable {
            struct Row: Decodable {
                let routeID: Int
                let stopID: Int
                let estimateTime: String
                enum CodingKeys: String, CodingKey {
                    case routeID = "RouteID"
                    case stopID = "StopID"
                    case estimateTime = "EstimateTime"
                }
            }
            let busInfo: [Row]
            enum CodingKeys: String, CodingKey { case busInfo = "BusInfo" }
        }
        let json = data.starts(with: [0x1f, 0x8b]) ? try Gzip.decompress(data) : data
        var board = LiveBoard(fetchedAt: fetchedAt)
        for row in try JSONDecoder().decode(Body.self, from: json).busInfo {
            guard let v = Int(row.estimateTime), let a = Arrival(feedValue: v) else { continue }
            board.arrivals[RouteStop(route: "TPE\(row.routeID)", stop: "TPE\(row.stopID)")] = a
        }
        return board
    }

    public static func taiwanBus(subRoute: String) -> URL {
        URL(string: "https://www.taiwanbus.tw/eBUSPage/Query/ws/getRData.ashx?type=4&key=\(subRoute)")!
    }

    public static func parseTaiwanBus(_ data: Data, route: String, fetchedAt: Date) throws -> LiveBoard {
        struct Body: Decodable {
            struct Row: Decodable {
                let sid: String
                let ptime: String
            }
            let data: [Row]
        }
        var board = LiveBoard(fetchedAt: fetchedAt)
        if data.elementsEqual("[]".utf8) { return board }
        for row in try JSONDecoder().decode(Body.self, from: data).data {
            let key = RouteStop(route: route, stop: "THB\(row.sid)")
            guard board.arrivals[key] == nil, let a = Arrival(taiwanBus: row.ptime, at: fetchedAt) else { continue }
            board.arrivals[key] = a
        }
        return board
    }

    public static func parseNewTaipei(_ data: Data, fetchedAt: Date) -> LiveBoard {
        var board = LiveBoard(fetchedAt: fetchedAt)
        guard var text = String(data: data, encoding: .utf8) else { return board }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var lines = text.split(whereSeparator: \.isNewline).makeIterator()
        guard let header = lines.next() else { return board }
        let cols = header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let r = cols.firstIndex(of: "routeid"), let s = cols.firstIndex(of: "stopid"),
            let e = cols.firstIndex(of: "estimatetime")
        else { return board }
        while let line = lines.next() {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count > max(r, s, e), let v = Int(f[e]), let a = Arrival(feedValue: v) else { continue }
            board.arrivals[RouteStop(route: "NWT\(f[r])", stop: "NWT\(f[s])")] = a
        }
        return board
    }
}

enum GzipError: Error { case notGzip, truncated, inflateFailed }

enum Gzip {
    /// Strips the gzip wrapper (RFC 1952) and inflates the raw deflate body with
    /// Foundation's zlib decoder, which only understands raw deflate.
    static func decompress(_ data: Data) throws -> Data {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw GzipError.notGzip }
        let flags = b[3]
        var i = 10
        if flags & 0x04 != 0 {  // FEXTRA
            guard i + 2 <= b.count else { throw GzipError.truncated }
            i += 2 + (Int(b[i]) | (Int(b[i + 1]) << 8))
        }
        if flags & 0x08 != 0 {
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }  // FNAME
        if flags & 0x10 != 0 {
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }  // FCOMMENT
        if flags & 0x02 != 0 { i += 2 }  // FHCRC
        guard i < b.count - 8 else { throw GzipError.truncated }
        let body = Data(b[i..<(b.count - 8)])
        do {
            return try (body as NSData).decompressed(using: .zlib) as Data
        } catch {
            throw GzipError.inflateFailed
        }
    }
}
