import XCTest

final class Acceptance: XCTestCase {
    func testOpenDownloadAndExport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["请使用网易云音乐 App 扫码"].waitForExistence(timeout: 35))
        app.buttons["进入歌曲搜索"].tap()
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("Hello\n")
        let matches = app.cells.containing(NSPredicate(format: "label CONTAINS[c] %@", "Hello"))
        let download = matches.buttons.firstMatch
        XCTAssertTrue(download.waitForExistence(timeout: 35), app.debugDescription)
        download.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 35), app.debugDescription)
        save.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 15), .completed)
    }
}
