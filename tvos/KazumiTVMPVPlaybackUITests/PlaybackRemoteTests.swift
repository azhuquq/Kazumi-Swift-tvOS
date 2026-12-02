import XCTest

final class PlaybackRemoteTests: XCTestCase {
    @MainActor
    func testPlaybackRemoteLifecycle() throws {
        let app = XCUIApplication()
        app.launch()
        let remote = XCUIRemote.shared
        for cycle in 1...3 {
            XCTAssertTrue(app.buttons["startPlayback"].waitForExistence(timeout: 15))
            remote.press(.select)
            let status = app.staticTexts["playbackStatus"]
            XCTAssertTrue(NSPredicate(format: "label == 'Playing'").evaluate(with: status)
                || XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Playing'"), object: status)], timeout: 30) == .completed)
            let playing = XCTAttachment(screenshot: app.screenshot())
            playing.name = "MPV actual frame cycle \(cycle)"
            playing.lifetime = .keepAlways
            add(playing)
            remote.press(.playPause)
            XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Paused'"), object: status)], timeout: 5) == .completed)
            func position() -> Double {
                Double(app.staticTexts["playbackTime"].label.split(separator: " ").first ?? "") ?? -100
            }
            let beforeSeek = position()
            remote.press(.right)
            Thread.sleep(forTimeInterval: 1)
            let afterRight = position()
            XCTAssertGreaterThan(afterRight, beforeSeek + 2)
            remote.press(.left)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertLessThan(position(), afterRight - 2)
            remote.press(.playPause)
            XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Playing'"), object: status)], timeout: 5) == .completed)
            remote.press(.menu)
            XCTAssertTrue(app.buttons["startPlayback"].waitForExistence(timeout: 10))
        }
    }
}
