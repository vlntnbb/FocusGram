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

    @MainActor
    func testPreferences() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Настройки"].tap()
        let autoplay = app.switches["Автовоспроизведение видео"].firstMatch
        XCTAssertTrue(autoplay.waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Скрывать рекламу"].firstMatch.exists)
        let menu = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Рекомендации")).firstMatch
        XCTAssertTrue(menu.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        menu.tap()
        let pause = app.buttons["Пауза на 30 дней"]
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        pause.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Обычная лента вернётся")).firstMatch.waitForExistence(timeout: 3))
        menu.tap()
        app.buttons["Всегда скрывать"].tap()
        app.buttons["Готово"].tap()
    }
}
