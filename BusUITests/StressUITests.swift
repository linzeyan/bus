import XCTest

/// Every screen a user spends time on, at its largest realistic load. Opt-in, driven by
/// docs/scripts/stress-ui.sh, which injects a main-thread monitor and cuts its log by the
/// marks written here. Asserts only that each screen was reached.
@MainActor
final class StressUITests: XCTestCase {
    private var app: XCUIApplication!
    private var marks: FileHandle?
    private let environment = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        try XCTSkipUnless(environment["STRESS_OUT"] != nil, "Opt-in: run docs/scripts/stress-ui.sh.")
        continueAfterFailure = false
        let path = (environment["STRESS_OUT"] ?? "") + "/marks.tsv"
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        marks = FileHandle(forWritingAtPath: path)
        try marks?.seekToEnd()
    }

    func test1Idle() {
        launch()
        phase("idle-no-destination", settle: 65) {}
        phase("about") {
            for _ in 0..<5 {
                app.buttons["關於"].tap()
                app.buttons["完成"].tap()
            }
        }
    }

    func test2Trip() {
        launch()
        phase("type-search") { pick("台北車站") }
        phase("first-results", settle: 15) { XCTAssertTrue(firstTrip.waitForExistence(timeout: 20)) }
        phase("idle-results", settle: 65) {}
        phase("scroll-results") {
            for _ in 0..<10 { app.swipeUp(velocity: .fast) }
            for _ in 0..<10 { app.swipeDown(velocity: .fast) }
        }
        phase("swap", settle: 5) { for _ in 0..<20 { app.buttons["互換起點與目的地"].tap() } }
        XCTAssertTrue(firstTrip.waitForExistence(timeout: 20))
        for round in 1...2 {
            phase("open-trip-\(round)") {
                for _ in 0..<8 {
                    firstTrip.tap()
                    sleep(1)
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                    XCTAssertTrue(firstTrip.waitForExistence(timeout: 10))
                }
            }
        }
        phase("map-pan") {
            firstTrip.tap()
            let map = app.maps.firstMatch
            XCTAssertTrue(map.waitForExistence(timeout: 10))
            for _ in 0..<10 {
                map.swipeLeft(velocity: .fast)
                map.swipeUp(velocity: .fast)
            }
        }
        phase("idle-trip", settle: 65) {}
    }

    func test3ManyDestinations() {
        launch()
        for (index, name) in ["桃園", "基隆", "淡水", "烏來", "坪林", "三峽", "林口", "宜蘭"].enumerated() {
            phase("destination-\(index + 1)", settle: 6) { pick(name) }
        }
        phase("idle-end", settle: 65) {}
    }

    /// Place search, answered by the injected stub, runs beside the stop search on every key.
    func test4PlaceSearch() {
        launch()
        app.buttons.matching(NSPredicate(format: "label != '互換起點與目的地' AND label != '關於'")).element(boundBy: 1).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let names = ["桃園展演中心", "國道客運站", "咖啡", "中正路", "zzqqxx"]
        for round in 1...4 {
            phase("type-places-\(round)") {
                for name in names {
                    for character in name { field.typeText(String(character)) }
                    sleep(1)
                    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: name.count))
                }
            }
        }
        phase("scroll-places") {
            field.typeText("咖啡")
            sleep(2)
            for _ in 0..<5 { app.swipeUp(velocity: .fast) }
            for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        }
        phase("idle-search", settle: 30) {}
    }

    private var firstTrip: XCUIElement {
        app.buttons.containing(NSPredicate(format: "label CONTAINS '抵達'")).firstMatch
    }

    private func pick(_ name: String) {
        app.buttons.matching(NSPredicate(format: "label != '互換起點與目的地' AND label != '關於'")).element(boundBy: 1).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        for character in name { field.typeText(String(character)) }
        let stop = app.buttons.containing(NSPredicate(format: "label CONTAINS '條路線停靠'")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        stop.tap()
    }

    // MARK: - Driving

    private func launch(_ arguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launchEnvironment = [
            "DYLD_INSERT_LIBRARIES": [environment["STRESS_DYLIB"], environment["STRESS_STUB"]].compactMap { $0 }.joined(separator: ":"),
            "STALLMON_OUT": (environment["STRESS_OUT"] ?? "") + "/stallmon.tsv",
            "STALLMON_APP": "Bus",
            "STUB_DIR": environment["STUB_DIR"] ?? "",
            "STUB_LOG": (environment["STRESS_OUT"] ?? "") + "/requests.tsv",
        ]
        phase("launch", settle: 3) { app.launch() }
    }

    private func phase(_ name: String, settle: UInt32 = 2, _ body: () -> Void) {
        mark(name, "begin")
        body()
        sleep(settle)
        mark(name, "end")
    }

    private func mark(_ name: String, _ edge: String) {
        marks?.write(Data("\(Date().timeIntervalSince1970)\t\(name)\t\(edge)\n".utf8))
    }
}
