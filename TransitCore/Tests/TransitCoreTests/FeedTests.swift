import Foundation
import Testing

@testable import TransitCore

@Test func taipeiFeedIsAGzipFileWithAFilenameHeader() throws {
    // The Taipei blob has no Content-Encoding, so we inflate it ourselves; real files
    // carry the FNAME header, which this fixture reproduces.
    let gz = Data(
        base64Encoded:
            "H4sICAAAAAAC/2ZlZWQuanNvbgCrVnIqLfbMS8tXsoquVgrKLy1J9XRRsjI00FEKLskvALGNgGzX4pLM3MSS1JDM3FQlKyVDIwMlHSX3fKfE5Gwg10CpVgeXZkMMzbrGyHqNlWpjawFHTQPyhgAAAA=="
    )!
    let board = try Feeds.parseTaipei(gz, fetchedAt: Date())
    #expect(board.arrivals[RouteStop(route: "TPE10", stop: "TPE20")] == .inSeconds(120))
    #expect(board.arrivals[RouteStop(route: "TPE10", stop: "TPE21")] == .lastBusGone)
}

@Test func newTaipeiCSVWithByteOrderMark() {
    let csv = "\u{FEFF}routeid,stopid,estimatetime,goback\r\n17700,187088,-3,3\r\n17700,187089,95,0\r\n"
    let board = Feeds.parseNewTaipei(Data(csv.utf8), fetchedAt: Date())
    #expect(board.arrivals[RouteStop(route: "NWT17700", stop: "NWT187088")] == .lastBusGone)
    #expect(board.arrivals[RouteStop(route: "NWT17700", stop: "NWT187089")] == .inSeconds(95))
}

@Test func feedStatusCodes() {
    #expect(Arrival(feedValue: -1) == .notDeparted)
    #expect(Arrival(feedValue: -2) == .skipped)
    #expect(Arrival(feedValue: -4) == .noServiceToday)
    #expect(Arrival(feedValue: -9) == nil)
}

@Test func mergingRebasesTheOlderCityToTheNewerFetchTime() {
    // New Taipei is fetched up to a minute before Taipei; stamping the merged board with
    // either time alone would skew one city's countdowns by that minute.
    let t = Date()
    let ntpc = LiveBoard(fetchedAt: t, arrivals: [RouteStop(route: "N", stop: "1"): .inSeconds(300)])
    let tpe = LiveBoard(fetchedAt: t + 60, arrivals: [RouteStop(route: "T", stop: "1"): .inSeconds(300)])
    let merged = LiveBoard.empty.merging(ntpc).merging(tpe)
    #expect(merged.fetchedAt == t + 60)
    #expect(merged.arrivals[RouteStop(route: "N", stop: "1")] == .inSeconds(240))
    #expect(merged.arrivals[RouteStop(route: "T", stop: "1")] == .inSeconds(300))
}
