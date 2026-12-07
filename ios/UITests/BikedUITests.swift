import XCTest

final class BikedUITests: XCTestCase {
    func testRegisterNavigateAndLogout() throws {
        let app = XCUIApplication()
        app.launch()
        if app.tabBars.firstMatch.exists {
            app.tabBars.buttons["Профиль"].tap()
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
    }
}
