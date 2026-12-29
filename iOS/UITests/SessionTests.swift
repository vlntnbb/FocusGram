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

    @MainActor
    func testActivityAndControls() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Статистика"].tap()
        XCTAssertTrue(app.staticTexts["В Instagram"].waitForExistence(timeout: 4))
        app.buttons["30 дней"].tap()
        app.buttons["Готово"].tap()
        app.buttons["Настройки"].tap()
        let settings = XCTAttachment(screenshot: app.screenshot())
        settings.lifetime = .keepAlways
        add(settings)
        app.buttons["Разделы и фильтры"].tap()
        let minimal = app.switches["Минимальный режим"].firstMatch
        XCTAssertTrue(minimal.waitForExistence(timeout: 4))
        let toggle = minimal.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        toggle.tap()
        XCTAssertEqual(minimal.value as? String, "1")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Готово"].tap()
        XCTAssertTrue(app.buttons["Открыть Direct"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Лента подписок"].exists)
        app.buttons["Настройки"].tap()
        app.buttons["Разделы и фильтры"].tap()
        XCTAssertEqual(minimal.value as? String, "1")
        minimal.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(minimal.value as? String, "0")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Время и паузы"].tap()
        XCTAssertTrue(app.switches["Уведомить об окончании"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.switches["Таймер на экране блокировки"].firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Конфиденциальность"].tap()
        XCTAssertTrue(app.switches["Блокировка всего Direct"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["PIN Direct"].exists)
        XCTAssertTrue(app.buttons["PIN приложения"].exists)
    }

    @MainActor
    func testSubscriptionGuideDoesNotRequireManualEntry() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Настройки"].tap()
        let list = app.buttons["Подписчики и подписки"]
        XCTAssertTrue(list.waitForExistence(timeout: 6))
        if !list.isHittable { app.swipeUp() }
        list.tap()
        let instruction = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Пролистай до конца'")).firstMatch
        XCTAssertTrue(instruction.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields.firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'открыть Instagram'")).firstMatch.exists)
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }

    @MainActor
    func testPauseAndCooldown() {
        let app = XCUIApplication()
        let settings = #"{"breathing":5,"cooldown":1,"daily":5}"#.utf8.map { String(format:"%02x", $0) }.joined()
        // Isolate the launch from a previous test's date or spent daily budget.
        app.launchArguments = ["-focusOptions", "<" + settings + ">", "-nextStart", "none", "-days", "none"]
        app.launch()
        let direct = app.buttons["Открыть Direct"]
        XCTAssertTrue(direct.waitForExistence(timeout: 8))
        direct.tap()
        let gate = app.staticTexts["Вдох"]
        guard gate.waitForExistence(timeout: 3) else { XCTFail("No breath gate"); return }
        let timer = app.buttons["sessionTimer"]
        XCTAssertFalse(timer.exists)
        XCTAssertTrue(timer.waitForExistence(timeout: 10))
        // The timer enters the accessibility tree while the full-screen cover is sliding in.
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(timer.isHittable)
        timer.tap()
        XCTAssertTrue(app.buttons["Закрыть"].waitForExistence(timeout: 3))
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(direct.waitForExistence(timeout: 6))
        direct.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'До следующего сеанса'")).firstMatch.exists)
        XCTAssertFalse(timer.exists)
    }
}
