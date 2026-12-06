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

    private func picture(_ name: String) throws {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }

    private func elapsed(_ label: XCUIElement) -> Int {
        let values = label.label.components(separatedBy: " / ")[0].split(separator: ":")
        guard values.count == 2, let minutes = Int(values[0]), let seconds = Int(values[1]) else { return -1 }
        return minutes * 60 + seconds
    }

    func testLyricsAndLaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["请使用网易云音乐 App 扫码"].waitForExistence(timeout: 35))
        app.buttons["进入歌曲搜索"].tap()
        search("Hello", in: app)
        let song = app.cells.containing(.staticText, identifier: "Hello").firstMatch
        XCTAssertTrue(song.images["loadedCover"].waitForExistence(timeout: 45))
        try picture("ios-search")
        export(song.buttons["lyricsDownload"], in: app)
        song.staticTexts["Hello"].tap()
        let words = app.textViews["songLyrics"]
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS[c] %@", "Adele"), object: words)], timeout: 45) == .completed, app.debugDescription)
        try picture("ios-detail")
    }

    func testCoverAndAudio() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["进入歌曲搜索"].tap()
        search("Hello (BPM) 2024", in: app)
        let song = app.cells.containing(.staticText, identifier: "Hello (BPM) 2024").firstMatch
        XCTAssertTrue(song.images["loadedCover"].waitForExistence(timeout: 45), app.debugDescription)
        export(song.buttons["audioDownload"], in: app)
        song.buttons["coverPlay"].tap()
        song.staticTexts["Hello (BPM) 2024"].tap()
        let slider = app.sliders["歌曲进度"]
        let control = app.buttons["transport"]
        let clock = app.staticTexts["elapsed"]
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in self.elapsed(clock) >= 2 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 60), .completed, app.debugDescription)
        XCTAssertEqual(control.label,"暂停")
        control.tap()
        let paused = elapsed(clock)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertLessThanOrEqual(abs(elapsed(clock)-paused),1)
        slider.adjust(toNormalizedSliderPosition: 0.40)
        let sought = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in self.elapsed(clock) > 40 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [sought], timeout: 12), .completed)
        let before = elapsed(clock)
        control.tap()
        let resumed = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in self.elapsed(clock) >= before+2 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [resumed],timeout: 15),.completed)
        try picture("ios-playing")
        let atHome = elapsed(clock)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 6))
        Thread.sleep(forTimeInterval: 15)
        app.activate()
        XCTAssertEqual(control.label, "暂停")
        let afterHome = elapsed(clock)
        XCTAssertGreaterThanOrEqual(afterHome - atHome, 13)
        print("Background playback verified on iPhone: \(atHome)s to \(afterHome)s")
        try picture("ios-returned")
        control.tap()
        let pausedAt = elapsed(clock)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 5)
        app.activate()
        XCTAssertEqual(control.label, "开始播放")
        XCTAssertLessThanOrEqual(abs(elapsed(clock)-pausedAt), 1)
    }
}
