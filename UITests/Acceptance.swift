import XCTest

final class Acceptance: XCTestCase {
    private func search(_ query: String, in app: XCUIApplication) {
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText(query + "\n")
    }

    private func export(_ button: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(button.waitForExistence(timeout: 40), app.debugDescription)
        button.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 100), app.debugDescription)
        save.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 20), .completed)
    }

    func testLyricsAndLaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["请使用网易云音乐 App 扫码"].waitForExistence(timeout: 35))
        app.buttons["进入歌曲搜索"].tap()
        search("Hello", in: app)
        let song = app.cells.containing(.staticText, identifier: "Hello").firstMatch
        export(song.buttons["lyricsDownload"], in: app)
    }

    func testCoverAndAudio() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["进入歌曲搜索"].tap()
        search("Hello (BPM) 2024", in: app)
        let song = app.cells.containing(.staticText, identifier: "Hello (BPM) 2024").firstMatch
        XCTAssertTrue(song.images["loadedCover"].waitForExistence(timeout: 45), app.debugDescription)
        export(song.buttons["audioDownload"], in: app)
    }
}
