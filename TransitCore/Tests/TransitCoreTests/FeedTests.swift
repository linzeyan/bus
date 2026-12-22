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

@Test func fb20261222f_taiwanBusLiveTimes() throws {
    // taiwanbus.tw writes countdowns, timetable clock times and statuses as text.
    let json = """
        {"time":"19:23:09","data":[
        {"sid":"1","ptime":"5分"},{"sid":"2","ptime":"1時05分"},{"sid":"3","ptime":"20:01"},
        {"sid":"4","ptime":"末班車駛離"},{"sid":"5","ptime":"即將進站"},{"sid":"6","ptime":"不停靠"},
        {"sid":"7","ptime":"19:57發車"},{"sid":"7","ptime":"3分"},{"sid":"8","ptime":"末班資訊"}]}
        """
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Taipei")!
    let at = c.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 19, minute: 23, second: 9))!
    let board = try Feeds.parseTaiwanBus(Data(json.utf8), route: "THB9069", fetchedAt: at)
    func a(_ sid: String) -> Arrival? { board.arrivals[RouteStop(route: "THB9069", stop: "THB\(sid)")] }
    #expect(a("1") == .inSeconds(300))
    #expect(a("2") == .inSeconds(3900))
    #expect(a("3") == .scheduled(37 * 60 + 51))
    #expect(a("4") == .lastBusGone)
    #expect(a("5") == .inSeconds(60))
    #expect(a("6") == .skipped)
    #expect(a("7") == .scheduled(33 * 60 + 51))
    #expect(a("8") == nil)
    #expect(try Feeds.parseTaiwanBus(Data("[]".utf8), route: "THB9069", fetchedAt: at).arrivals.isEmpty)
}
