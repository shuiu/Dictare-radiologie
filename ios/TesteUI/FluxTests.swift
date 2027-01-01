import XCTest

@MainActor
final class FluxTests: XCTestCase {
    private let app = XCUIApplication()

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testFromDraftToPublished() {
        continueAfterFailure = false
        app.launchArguments = ["-memorie", "-modelOferit", "NO", "-AppleLanguages", "(ro)", "-AppleLocale", "ro_RO"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Modelul vocal"].waitForExistence(timeout: 10))
        shot("1-model")
        app.buttons["Mai târziu"].tap()
        app.buttons["Raport nou"].tap()

        let exam = app.textFields["Examinare"]
        exam.tap()
        exam.typeText("Ecografie abdominala\n")
        let text = app.textViews["text"]
        text.tap()
        text.typeText("Ficat normal. Nodul in lobul stang de 12 mm, nu se vizualizeaza adenopatii.")
        shot("2-ciorna")
        XCTAssertEqual(text.value as? String, "Ficat normal. Nodul in lobul stang de 12 mm, nu se vizualizeaza adenopatii.")
        app.buttons["Verifică"].tap()
        XCTAssertTrue(app.buttons["Înapoi"].waitForExistence(timeout: 5))
        shot("3-verificare")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Publică'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Corectează"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textViews["text"].exists, "textul publicat nu se editează")
        shot("4-publicat")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Ecografie abdominala"].waitForExistence(timeout: 5))
        shot("5-rapoarte")
    }
}
