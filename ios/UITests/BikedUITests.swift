import XCTest

final class BikedUITests: XCTestCase {
    func testRegisterNavigateAndLogout() throws {
        let app = XCUIApplication()
        app.launch()
        if app.tabBars.firstMatch.exists {
            app.tabBars.buttons["Профиль"].tap()
            XCTAssertTrue(app.buttons["Настройки"].waitForExistence(timeout: 10))
            app.buttons["Настройки"].tap()
            app.buttons["Выйти из аккаунта"].tap()
            app.buttons["Выйти"].tap()
        }
        app.buttons["Создать аккаунт"].tap()
        app.textFields["Логин"].tap()
        app.textFields["Логин"].typeText("uitest-" + UUID().uuidString)
        app.secureTextFields["Пароль"].tap()
        app.secureTextFields["Пароль"].typeText("BikedUI-test-password\n")
        app.buttons["Зарегистрироваться"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 12))
        for name in ["Маршруты", "Запись", "Байкфит", "Профиль", "Главная"] {
            let tab = app.tabBars.buttons[name]
            tab.tap()
            XCTAssertTrue(tab.isSelected)
        }

        app.buttons["Мессенджер"].tap()
        XCTAssertTrue(app.staticTexts["Диалогов пока нет"].waitForExistence(timeout: 10))

        app.tabBars.buttons["Маршруты"].tap()
        app.buttons["Фильтр маршрутов"].tap()
        XCTAssertTrue(app.textFields["Длина до, км"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["Время до, мин"].exists)
        app.buttons["Готово"].tap()

        if let routeTitle = ProcessInfo.processInfo.environment["BIKED_UI_ROUTE"] {
            app.buttons["Сообщества"].tap()
            let route = app.buttons.containing(.staticText, identifier: routeTitle).firstMatch
            XCTAssertTrue(route.waitForExistence(timeout: 10))
            route.tap()
            app.buttons["Начать тренировку"].tap()
            XCTAssertTrue(app.staticTexts["planned-route"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Старт"].exists)
        }

        app.tabBars.buttons["Байкфит"].tap()
        app.buttons["Байкфиттинг"].tap()
        XCTAssertTrue(app.textFields["Рост, см"].exists)
        XCTAssertTrue(app.buttons["Сбоку"].exists)
        XCTAssertTrue(app.buttons["Спереди"].exists)
        XCTAssertTrue(app.segmentedControls.buttons["Сзади"].exists)
        app.segmentedControls.buttons["Сзади"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "Сзади").count >= 2)
        XCTAssertFalse(app.buttons["Начать анализ"].isEnabled)

        app.tabBars.buttons["Профиль"].tap()
        let settings = app.buttons["Настройки"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        app.buttons["Выйти из аккаунта"].tap()
        app.buttons["Выйти"].tap()
        XCTAssertTrue(app.buttons["Создать аккаунт"].waitForExistence(timeout: 10))
    }
}
