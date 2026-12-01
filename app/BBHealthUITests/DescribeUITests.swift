import XCTest

/// "Add what you did, afterwards" in the simulator with the sample Health workouts and a canned server
/// (`-NavFitDescribeCanned YES`, simulator only, no token): open the Cross training, Add what you did,
/// type a sentence, Send, see "Working it out...", let the ready answer arrive, check the review, change
/// one number, Save, and find one row in History that opens the session.
final class DescribeUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  private func scrollTo(_ app: XCUIApplication, _ e: XCUIElement) {
    var tries = 0
    while !(e.exists && e.isHittable) && tries < 8 { app.swipeUp(); tries += 1 }
  }

  @MainActor
  func testDescribeAHealthWorkoutAfterwards() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-NavFitSample", "YES", "-NavFitUITest", "YES", "-NavFitFresh", "YES", "-NavFitTab", "workouts",
                           "-NavFitTestWorkouts", "YES", "-NavFitDescribeCanned", "YES"]
    app.launch()

    // The Cross training from the Fitness App, an Apple Health workout with no NavFit session.
    let row = app.buttons.matching(identifier: "history.health").matching(NSPredicate(format: "label CONTAINS 'Cross training'")).firstMatch
    XCTAssertTrue(app.buttons["workouts.start"].waitForExistence(timeout: 10))
    scrollTo(app, row)
    XCTAssertTrue(row.exists, "no Cross training in History")
    XCTAssertTrue(row.label.contains("Fitness App"), "row reads \(row.label)")
    let healthRowsBefore = app.buttons.matching(identifier: "history.health").count
    row.tap()

    // Its page: one clear action.
    let add = app.buttons["past.add"]
    XCTAssertTrue(add.waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["past.title"].label, "Cross training")
    XCTAssertTrue(app.staticTexts["Fitness App"].exists)
    add.tap()

    // One sheet with both ways; Tell NavFit first.
    XCTAssertTrue(app.buttons["Tell NavFit"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Enter it myself"].exists)
    let words = element(app, "describe.text")
    XCTAssertTrue(words.waitForExistence(timeout: 5))
    words.tap()
    words.typeText("5 rounds of 10 swings at 24 kilos, 10 burpees and a 200 metre row, then 3 sets of 8 pull-ups")
    app.buttons["describe.send"].tap()

    // The sheet closes at once and the row says it is being worked out.
    let status = app.descendants(matching: .any).matching(identifier: "history.describeStatus").firstMatch
    XCTAssertTrue(status.waitForExistence(timeout: 5), "no status line under the workout")
    XCTAssertTrue(status.label.contains("Working it out..."), "status reads \(status.label)")
    XCTAssertFalse(app.buttons["describe.send"].exists)

    // The canned answer arrives through the sync.
    let ready = NSPredicate(format: "label CONTAINS 'Ready to check'")
    expectation(for: ready, evaluatedWith: status)
    waitForExpectations(timeout: 20)
    let readyRow = app.buttons.matching(identifier: "history.health").matching(NSPredicate(format: "label CONTAINS 'Cross training'")).firstMatch
    readyRow.tap()

    // The review: what NavFit guessed, how sure it is, the exercises, the user's words.
    XCTAssertTrue(app.staticTexts["review.guessed"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["review.guessed"].label.hasPrefix("NavFit guessed:"))
    XCTAssertEqual(app.staticTexts["review.confidence"].label, "Fairly sure")
    XCTAssertTrue(app.staticTexts["Kettlebell Swing"].exists)
    XCTAssertTrue(app.staticTexts["Burpee"].exists)

    // Change one number: the last pull-up set did 7, not 8.
    let reps = app.buttons["past.set.3.2.reps"]
    scrollTo(app, reps)
    XCTAssertTrue(reps.label.contains("8"), "pull-up set reads \(reps.label)")
    reps.tap()
    app.buttons["keypad.7"].tap()
    app.buttons["keypad.close"].tap()
    XCTAssertTrue(reps.label.contains("7"), "pull-up set reads \(reps.label)")
    // The editor never offers to start a set.
    XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == 'Start set'")).firstMatch.exists)

    let save = app.buttons["review.save"]
    scrollTo(app, save)
    save.tap()

    // One row in History for the pair, which opens the session.
    let session = app.buttons.matching(identifier: "history.session").firstMatch
    XCTAssertTrue(session.waitForExistence(timeout: 5), "no session in History")
    XCTAssertEqual(app.buttons.matching(identifier: "history.session").count, 1)
    XCTAssertEqual(app.buttons.matching(identifier: "history.health").count, healthRowsBefore - 1)
    XCTAssertEqual(app.buttons.matching(identifier: "history.health").matching(NSPredicate(format: "label CONTAINS 'Cross training'")).count, 0)
    XCTAssertTrue(session.label.contains("Cross training") && session.label.contains("NavFit with Fitness App"), "row reads \(session.label)")
    scrollTo(app, session)
    session.tap()
    let name = app.staticTexts["summary.name"]
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    XCTAssertEqual(name.label, "Cross training")
    XCTAssertTrue(app.staticTexts["Added afterwards in NavFit, with an Apple Health workout"].exists)
    XCTAssertTrue(app.staticTexts["Pull-up"].exists)
  }
}
