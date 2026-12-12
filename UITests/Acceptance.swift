import XCTest
import CoreImage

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
        let replace = app.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 2) { replace.tap() }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 40), .completed)
    }

    private func picture(_ name: String) throws {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let screenshot = XCUIScreen.main.screenshot()
        try screenshot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func elapsed(_ label: XCUIElement) -> Int {
        let values = label.label.components(separatedBy: " / ")[0].split(separator: ":")
        guard values.count == 2, let minutes = Int(values[0]), let seconds = Int(values[1]) else { return -1 }
        return minutes * 60 + seconds
    }

    private func displayedKey() throws -> String {
        let shot = XCUIScreen.main.screenshot().image
        let input = CIImage(cgImage: try XCTUnwrap(shot.cgImage))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let feature = try XCTUnwrap(detector.features(in: input).first as? CIQRCodeFeature)
        let url = try XCTUnwrap(URLComponents(string: try XCTUnwrap(feature.messageString)))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "music.163.com")
        XCTAssertEqual(url.path, "/login")
        return try XCTUnwrap(url.queryItems?.first { $0.name == "codekey" }?.value)
    }

    private func checkKey(_ key: String, expected: Int) throws {
        var url = URLComponents(string: "https://music.163.com/api/login/qrcode/client/login")!
        url.queryItems = ["type":"3", "key":key,"timestamp":String(Date().timeIntervalSince1970)].map { URLQueryItem(name:$0.key,value:$0.value) }
        let done = expectation(description: "QR status")
        URLSession.shared.dataTask(with: try XCTUnwrap(url.url)) { data, _, _ in
            let json = data.flatMap {try? JSONSerialization.jsonObject(with:$0) as? [String:Any]}
            XCTAssertEqual(json?["code"] as? Int, expected)
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 25)
    }

    private func testSystemControls(app: XCUIApplication) throws {
        func openControlCenter() {
            XCUIDevice.shared.press(.home)
            let board = XCUIApplication(bundleIdentifier:"com.apple.springboard")
            let start = board.coordinate(withNormalizedOffset: CGVector(dx:0.92,dy:0.004))
            start.press(forDuration:0.12,thenDragTo:board.coordinate(withNormalizedOffset: CGVector(dx:0.90,dy:0.70)))
            Thread.sleep(forTimeInterval:2)
        }
        openControlCenter()
        let board = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let center = XCUIApplication(bundleIdentifier:"com.apple.ControlCenter")
        let surface = center.state == .runningForeground ? center : board
        func systemButton(_ verb: String) -> XCUIElement {
            surface.buttons.matching(NSPredicate(format:"label ==[c] %@ OR identifier ==[c] %@",verb,verb)).firstMatch
        }
        try picture("ios-system-initial")
        let song = surface.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Hello (BPM) 2024")).firstMatch
        // iOS 18 puts the full-size Now Playing control on the second page.
        if #available(iOS 18.0, *), !song.exists && !systemButton("Pause").exists {
            let lower = surface.coordinate(withNormalizedOffset: CGVector(dx:0.49,dy:0.77))
            let upper = surface.coordinate(withNormalizedOffset: CGVector(dx:0.49,dy:0.24))
            lower.press(forDuration:0.1, thenDragTo:upper)
            Thread.sleep(forTimeInterval:1)
            try picture("ios-music-page")
            print("System media page: " + surface.debugDescription)
            if !song.exists && !systemButton("Pause").exists {
                upper.press(forDuration:0.1, thenDragTo:lower)
            }
        }
        if !song.exists && !systemButton("Pause").exists && surface.buttons["Add Controls"].exists {
            surface.buttons["Add Controls"].tap()
            let gallery = surface.descendants(matching:.any).matching(NSPredicate(format:"label ==[c] %@", "Add a Control")).firstMatch
            if gallery.waitForExistence(timeout:4) {gallery.tap()}
            Thread.sleep(forTimeInterval:2)
            let search = surface.searchFields.firstMatch
            if search.exists {search.tap();search.typeText("Now Playing")}
            print("Control gallery: " + surface.debugDescription)
            try picture("ios-gallery")
            let media = surface.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Now Playing")).allElementsBoundByIndex
            if let choice = media.first(where: {$0.isHittable && !$0.label.contains("No Results") && $0.elementType != .searchField}) {
                choice.tap()
                Thread.sleep(forTimeInterval:1)
                surface.coordinate(withNormalizedOffset: CGVector(dx:0.5,dy:0.89)).tap()
            }
        }
        if !systemButton("Pause").exists && !song.exists {
            // Check the system's other Now Playing surface on simulator images without a CC module.
            app.activate()
            XCUIDevice.shared.press(.home)
            let origin = board.coordinate(withNormalizedOffset: CGVector(dx:0.23,dy:0.003))
            origin.press(forDuration:0.12,thenDragTo:board.coordinate(withNormalizedOffset:CGVector(dx:0.23,dy:0.88)))
            Thread.sleep(forTimeInterval:2)
            try picture("ios-notification-center")
            print("Notification Center: " + board.debugDescription)
            let nativePause = board.buttons.matching(NSPredicate(format:"label ==[c] %@", "Pause")).firstMatch
            let nativeTrack = board.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Hello (BPM) 2024")).firstMatch
            if nativePause.exists && nativeTrack.exists {
                nativePause.tap()
                let nativePlay = board.buttons.matching(NSPredicate(format:"label ==[c] %@", "Play")).firstMatch
                XCTAssertTrue(nativePlay.waitForExistence(timeout:5))
                nativePlay.tap()
                XCTAssertTrue(nativePause.waitForExistence(timeout:5))
                print("Native Notification Center transport verified. Control Center module unavailable on this simulator.")
            }
            app.activate()
            XCTFail("Control Center Now Playing tile unavailable on this simulator")
            return
        }
        print("Control center hierarchy: " + surface.debugDescription)
        let pause = systemButton("Pause")
        XCTAssertTrue(pause.waitForExistence(timeout: 8),surface.debugDescription)
        XCTAssertTrue(surface.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Hello (BPM) 2024")).firstMatch.exists, surface.debugDescription)
        try picture("ios-system")
        pause.tap()
        let play = systemButton("Play")
        XCTAssertTrue(play.waitForExistence(timeout: 8), surface.debugDescription)
        try picture("ios-system-paused")
        app.activate()
        let clock = app.staticTexts["elapsed"]
        let transport = app.buttons["transport"]
        let stopped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "开始播放"), object: transport)
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 8), .completed)
        let pausedAt = elapsed(clock)
        XCTAssertGreaterThanOrEqual(pausedAt, 0)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(elapsed(clock), pausedAt)

        openControlCenter()
        XCTAssertTrue(play.waitForExistence(timeout: 8), surface.debugDescription)
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 8), surface.debugDescription)
        try picture("ios-system-resumed")
        app.activate()
        let resumed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            transport.label == "暂停" && self.elapsed(clock) > pausedAt
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 10), .completed)
        print("Control Center pause and resume verified against the app playback clock")
    }

    func testControlCenterTransport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["进入歌曲搜索"].tap()
        search("Hello (BPM) 2024", in: app)
        let song = app.cells.containing(.staticText, identifier:"Hello (BPM) 2024").firstMatch
        XCTAssertTrue(song.buttons["coverPlay"].waitForExistence(timeout:45))
        song.buttons["coverPlay"].tap()
        song.staticTexts["Hello (BPM) 2024"].tap()
        let clock = app.staticTexts["elapsed"]
        let advancing = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in self.elapsed(clock) >= 2 }, object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[advancing], timeout:60),.completed)
        try testSystemControls(app:app)
    }

    func testLyricsAndLaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["请使用网易云音乐 App 扫码"].waitForExistence(timeout: 35))
        let firstKey = try displayedKey()
        try checkKey(firstKey, expected: 801)
        app.buttons["刷新二维码"].tap()
        XCTAssertTrue(app.staticTexts["请使用网易云音乐 App 扫码"].waitForExistence(timeout:30))
        let newKey = try displayedKey()
        XCTAssertNotEqual(firstKey, newKey)
        try checkKey(newKey, expected:801)
        try checkKey("lyric-invalid-qr", expected:800)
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
