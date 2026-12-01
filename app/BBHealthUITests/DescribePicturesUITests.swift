import XCTest

/// A picture instead of words, in the simulator with the sample Health workouts and the canned server
/// (`-NavFitDescribeCanned YES`). The picture comes in through a simulator-only switch
/// (`-NavFitInjectPicture <path>`), so no system picker is needed: open the Cross training, Add what you
/// did, the picture is attached, no words, Send, see "Sending pictures..." then "Working it out...",
/// let the ready answer arrive, see the picture strip on the review, open it full size, Save, one row.
final class DescribePicturesUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  private func scrollTo(_ app: XCUIApplication, _ e: XCUIElement) {
    var tries = 0
    while !(e.exists && e.isHittable) && tries < 8 { app.swipeUp(); tries += 1 }
  }

  @MainActor
  private func wait(_ e: XCUIElement, labelContains text: String, timeout: TimeInterval) {
    let seen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: e)
    XCTAssertEqual(XCTWaiter.wait(for: [seen], timeout: timeout), .completed, "status never read \(text); it reads \(e.label)")
  }

  @MainActor
  func testDescribeWithAPicture() throws {
    // A made-up picture from the unit tests' fixtures (the simulator reads the Mac's disk).
    let picture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("BBHealthTests/Contract/pic-known-1.jpg").path
    try XCTSkipUnless(FileManager.default.fileExists(atPath: picture), "the fixture picture is missing")
    let app = XCUIApplication()
    app.launchArguments = ["-NavFitSample", "YES", "-NavFitUITest", "YES", "-NavFitFresh", "YES", "-NavFitTab", "workouts",
                           "-NavFitTestWorkouts", "YES", "-NavFitDescribeCanned", "YES", "-NavFitInjectPicture", picture, "-NavFitCannedPace", "10"]
    app.launch()

    let row = app.buttons.matching(identifier: "history.health").matching(NSPredicate(format: "label CONTAINS 'Cross training'")).firstMatch
    XCTAssertTrue(app.buttons["workouts.start"].waitForExistence(timeout: 10))
    scrollTo(app, row)
    row.tap()
    let add = app.buttons["past.add"]
    XCTAssertTrue(add.waitForExistence(timeout: 5))
    add.tap()

    // The picture is attached and shrunk; the count says so; words stay empty and Send is live.
    let thumb = app.buttons["attach.thumb.0"]
    XCTAssertTrue(thumb.waitForExistence(timeout: 15), "the picture was not attached")
    XCTAssertEqual(app.staticTexts["attach.count"].label, "1 of 6")
    XCTAssertTrue(app.buttons["attach.remove.0"].exists)
    XCTAssertTrue(app.staticTexts["A screenshot from another app, a photo of your notes, or a PDF."].exists)
    let send = app.buttons["describe.send"]
    XCTAssertTrue(send.isEnabled)
    send.tap()

    // On the row: sending, then working, then ready.
    let status = app.descendants(matching: .any).matching(identifier: "history.describeStatus").firstMatch
    XCTAssertTrue(status.waitForExistence(timeout: 5), "no status line under the workout")
    // Each state lasts about 10 seconds here (-NavFitCannedPace 10), so a slow run still sees it.
    wait(status, labelContains: "Sending pictures...", timeout: 8)
    wait(status, labelContains: "Working it out...", timeout: 25)
    wait(status, labelContains: "Ready to check", timeout: 40)
    app.buttons.matching(identifier: "history.health").matching(NSPredicate(format: "label CONTAINS 'Cross training'")).firstMatch.tap()

    // The review shows the user's picture above the answer, and it opens full size.
    XCTAssertTrue(app.staticTexts["review.guessed"].waitForExistence(timeout: 10))
    let strip = app.buttons["review.picture.0"]
    XCTAssertTrue(strip.waitForExistence(timeout: 5), "no picture strip on the review")
    XCTAssertTrue(app.staticTexts["Your picture"].exists)
    strip.tap()
    let close = app.buttons["viewer.close"]
    XCTAssertTrue(close.waitForExistence(timeout: 5), "the picture did not open full size")
    close.tap()
    XCTAssertTrue(app.staticTexts["review.guessed"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["review.words"].label, "None: the pictures only.")

    let save = app.buttons["review.saveTop"]
    XCTAssertTrue(save.isEnabled)
    save.tap()

    // One row for the pair, which opens the session.
    let session = app.buttons.matching(identifier: "history.session").firstMatch
    XCTAssertTrue(session.waitForExistence(timeout: 5), "no session in History")
    XCTAssertEqual(app.buttons.matching(identifier: "history.session").count, 1)
    XCTAssertEqual(app.buttons.matching(identifier: "history.health").matching(NSPredicate(format: "label CONTAINS 'Cross training'")).count, 0)
    XCTAssertTrue(session.label.contains("NavFit with Fitness App"), "row reads \(session.label)")
  }
}
