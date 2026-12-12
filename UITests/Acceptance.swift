import XCTest

final class Acceptance: XCTestCase {
    private func picture(_ name: String) throws {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }

    private func testSystemControls(app: XCUIApplication) throws {
        XCUIDevice.shared.press(.home)
        let board = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let start = board.coordinate(withNormalizedOffset: CGVector(dx:0.92,dy:0.004))
        start.press(forDuration:0.12,thenDragTo:board.coordinate(withNormalizedOffset: CGVector(dx:0.90,dy:0.70)))
        Thread.sleep(forTimeInterval:2)
        let center = XCUIApplication(bundleIdentifier:"com.apple.ControlCenter")
        let surface = center.state == .runningForeground ? center : board
        func systemButton(_ verb: String) -> XCUIElement {
            surface.buttons.matching(NSPredicate(format:"label ==[c] %@ OR identifier ==[c] %@",verb,verb)).firstMatch
        }
        try picture("ios-system-initial")
        let song = surface.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Local Audio Probe")).firstMatch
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
            let nativeTrack = board.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Local Audio Probe")).firstMatch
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
        XCTAssertTrue(surface.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@", "Local Audio Probe")).firstMatch.exists, surface.debugDescription)
        try picture("ios-system")
        pause.tap()
        let play = systemButton("Play")
        XCTAssertTrue(play.waitForExistence(timeout: 8), surface.debugDescription)
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        app.activate()
    }

    func testLocalAudioControlCenter() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Local Audio Probe"].waitForExistence(timeout: 10), app.debugDescription)
        try picture("ios-local-audio")
        try testSystemControls(app: app)
    }
}
