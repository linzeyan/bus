import XCTest

/// Regressions in the place search that need Apple's live search, so they run on a
/// simulator with a network and not in `make check`.
@MainActor
final class PlaceSearchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-debugOrigin", "市府轉運站|25.0405,121.5651"]
    }

    // 使用者：「有些地點還是查不到…我查桃園展演中心、桃園總圖都沒有」. Both are in Apple Maps;
    // a rider who cannot pick the destination cannot plan the trip at all.
    func test_fb20261224b_taoyuanArtsCenterCanBeADestination() {
        search("桃園展演中心", expecting: "展演中心")
    }

    func test_fb20261224b_taoyuanMainLibraryCanBeADestination() {
        search("桃園總圖", expecting: "南平路303號")
    }

    private func search(_ query: String, expecting text: String) {
        app.launch()
        app.buttons.containing(NSPredicate(format: "label CONTAINS '要去哪裡'")).firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(query)
        let place = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 10), "\(query) is not in the results")
        place.tap()
        let trip = app.buttons.containing(NSPredicate(format: "label CONTAINS '抵達'")).firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 20), "no trip to \(query)")
    }
}
