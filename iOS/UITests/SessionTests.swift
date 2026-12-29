import XCTest

final class SessionTests: XCTestCase {
    @MainActor
    func testSession() {
        let app = XCUIApplication()
        app.launch()
        let direct = app.buttons["Открыть Direct"]
        XCTAssertTrue(direct.waitForExistence(timeout: 8))
        direct.tap()
        let close = app.buttons["Закрыть"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 8))
        close.tap()
        XCTAssertTrue(direct.waitForExistence(timeout: 5))
    }
}
