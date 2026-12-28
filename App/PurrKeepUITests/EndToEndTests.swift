import XCTest

/// Drives the real app in the simulator against a real helper: back up, choose, remove.
/// CI adds the photos in `ci/media` and passes the helper's pairing link in PURRKEEP_PAIR.
final class EndToEndTests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Shared CI machines can be over 20 times slower than usual. Waits end as soon as they succeed,
    /// so this only costs time when something is really missing.
    private let patience: TimeInterval = 90

    override func setUp() { continueAfterFailure = false }

    @MainActor func testConnectScreen() throws {
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        guard app.buttons["choose-drive"].waitForExistence(timeout: patience) else { throw XCTSkip("already paired") }
        shot("1-connect")
        app.buttons["choose-computer"].tap()
        XCTAssertTrue(app.staticTexts["Pair a computer"].waitForExistence(timeout: patience))
    }

    @MainActor func testSortBackUpAndRemove() throws {
        guard let link = ProcessInfo.processInfo.environment["PURRKEEP_PAIR"] else { throw XCTSkip("no helper running") }
        app.launchEnvironment["PURRKEEP_PAIR"] = link
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()

        let allow = app.buttons["Allow photo access"]
        let start = app.buttons["start"]
        let deadline = Date().addingTimeInterval(patience)
        while !allow.exists, !start.exists, Date() < deadline { usleep(300_000) }
        if allow.exists {
            shot("2-access")
            allow.tap()
            let full = springboard.buttons["Allow Full Access"]
            XCTAssertTrue(full.waitForExistence(timeout: patience), "no photo permission prompt. \(springboard.debugDescription)")
            full.tap()
        }
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: patience))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Connected'")).firstMatch.waitForExistence(timeout: patience))
        shot("3-home")

        // Newest group: three photos a second apart. Keep the middle one.
        app.buttons["start"].tap()
        XCTAssertTrue(app.buttons["tile-2"].waitForExistence(timeout: patience))
        XCTAssertFalse(app.buttons["tile-3"].exists)

        // The second photo is wide, so it's trimmed to fit. Its hidden side must not catch taps
        // near the edge of the first photo.
        let edge = app.buttons["tile-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        edge.tap()
        waitUntil(app.buttons["tile-0"], "value == 'Keeping'")
        XCTAssertEqual(app.buttons["tile-1"].value as? String, "Not keeping")
        edge.tap()
        waitUntil(app.buttons["tile-0"], "value == 'Not keeping'")

        app.buttons["tile-1"].tap()
        let decide = app.buttons["decide"]
        XCTAssertEqual(decide.label, "Keep 1, remove 2")
        waitUntil(decide, "enabled == true")
        shot("4-review")

        app.buttons["View photo 2"].tap()
        XCTAssertTrue(app.buttons["Keeping"].waitForExistence(timeout: patience))
        sleep(2)
        shot("5-viewer")
        app.buttons["Done"].tap()
        decide.tap()

        // Next group: a photo and a video. Keep neither.
        XCTAssertTrue(app.buttons["Play video 2"].waitForExistence(timeout: patience))
        waitUntil(decide, "enabled == true")
        XCTAssertEqual(decide.label, "Remove all 2")
        shot("6-video-group")
        decide.tap()
        // The confirmation has the same label as the button that opened it.
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Remove all 2' AND identifier != 'decide'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: patience))
        confirm.tap()

        // Then the one-offs. Keep them all for now.
        XCTAssertTrue(app.staticTexts["One-off shots"].waitForExistence(timeout: patience))
        shot("7-singles")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["litter-box"].tap()
        let empty = app.buttons["empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: patience))
        XCTAssertTrue(empty.label.hasPrefix("Remove 4 from iPhone ("), empty.label)
        shot("8-litter-box")

        // Saying no to iOS must leave everything where it was.
        empty.tap()
        tapSystem("Don’t Allow", "Don't Allow", "Cancel")
        waitUntil(empty, "enabled == true")
        XCTAssertTrue(empty.label.hasPrefix("Remove 4 "), empty.label)

        empty.tap()
        tapSystem("Delete")
        XCTAssertTrue(app.staticTexts["4 items removed"].waitForExistence(timeout: patience))
        shot("9-removed")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Clean as a whisker"].waitForExistence(timeout: patience))

        // Choices survive a relaunch.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '4 removed so far'")).firstMatch.waitForExistence(timeout: patience))
    }

    @MainActor private func tapSystem(_ labels: String...) {
        let deadline = Date().addingTimeInterval(patience)
        while Date() < deadline {
            for host in [springboard, app] {
                for label in labels where host.alerts.buttons[label].exists {
                    host.alerts.buttons[label].tap()
                    return
                }
            }
            usleep(300_000)
        }
        shot("system-prompt-missing")
        XCTFail("no system prompt with \(labels). \(springboard.debugDescription)")
    }

    @MainActor private func waitUntil(_ element: XCUIElement, _ condition: String) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: condition), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: patience), .completed, "\(element) never became \(condition)")
    }

    @MainActor private func shot(_ name: String) {
        let image = XCUIScreen.main.screenshot()
        if let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? image.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
