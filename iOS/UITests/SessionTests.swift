import XCTest

final class SessionTests: XCTestCase {
    @MainActor
    func testSession() {
        let app = XCUIApplication()
        app.launch()
        let direct = app.buttons["Открыть Direct"]
        XCTAssertTrue(direct.waitForExistence(timeout: 8))
        direct.tap()
        let timer = app.buttons["sessionTimer"]
        let close = app.buttons["Закрыть"]
        let web = app.webViews.firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout: 5))
        XCTAssertTrue(web.waitForExistence(timeout: 8))
        XCTAssertFalse(close.exists)
        XCTAssertLessThanOrEqual(web.frame.minY, timer.frame.minY + 1)
        let initialHeight = web.frame.height
        let collapsed = XCTAttachment(screenshot: app.screenshot())
        collapsed.lifetime = .keepAlways
        add(collapsed)
        timer.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Обновить"].isHittable)
        XCTAssertTrue(app.buttons["Назад"].isHittable)
        XCTAssertTrue(app.buttons["Direct"].isHittable)
        XCTAssertEqual(web.frame.height, initialHeight, accuracy: 1)
        let expanded = XCTAttachment(screenshot: app.screenshot())
        expanded.lifetime = .keepAlways
        add(expanded)
        timer.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        timer.tap()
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
