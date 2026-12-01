import XCTest

/// Drives the whole strength loop in the simulator: start a workout, add an exercise, type a weight,
/// do two sets with a rest between (and a kill and relaunch in the middle of the rest), finish, pick
/// an effort, see the summary, and find the workout in History.
final class StrengthLoopUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  private func launch(fresh: Bool) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-NavFitSample", "YES", "-NavFitUITest", "YES", "-NavFitTab", "workouts"] + (fresh ? ["-NavFitFresh", "YES"] : [])
    app.launch()
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  @MainActor
  func testWholeWorkoutLoop() throws {
    var app = launch(fresh: true)

    // Start an empty workout and add the bench press from the library.
    let start = app.buttons["workouts.start"]
    XCTAssertTrue(start.waitForExistence(timeout: 10))
    start.tap()
    let add = app.buttons["live.addExercise"]
    XCTAssertTrue(add.waitForExistence(timeout: 5))
    add.tap()
    let search = app.searchFields.firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 5))
    search.tap()
    search.typeText("Bench Press")
    let bench = app.buttons["exercise.ex.bench-press-barbell"]
    XCTAssertTrue(bench.waitForExistence(timeout: 5))
    bench.tap()

    // Type 60 kg and 8 reps on the first set with the keypad, using the arrow to move to reps.
    let kg = app.buttons["set.0.0.kg"]
    XCTAssertTrue(kg.waitForExistence(timeout: 5))
    kg.tap()
    app.buttons["keypad.6"].tap()
    app.buttons["keypad.0"].tap()
    app.buttons["keypad.next"].tap()
    app.buttons["keypad.8"].tap()
    app.buttons["keypad.close"].tap()
    XCTAssertTrue(kg.label.contains("60"), "weight shows \(kg.label)")
    XCTAssertTrue(app.buttons["set.0.0.reps"].label.contains("8"))

    // Set 1: play, then tick. The rest starts by itself.
    let first = app.buttons["set.0.0.button"]
    first.tap()
    XCTAssertEqual(first.value as? String, "running")
    first.tap()
    XCTAssertEqual(first.value as? String, "done")
    let rest = element(app, "live.rest")
    XCTAssertTrue(rest.waitForExistence(timeout: 5), "no rest pill after the first set")
    XCTAssertEqual(rest.value as? String, "counting down")

    // Kill the app in the middle of the rest and open it again: the workout and its rest come back.
    app.terminate()
    app = launch(fresh: false)
    XCTAssertTrue(element(app, "live.rest").waitForExistence(timeout: 10), "the rest did not come back after a relaunch")
    XCTAssertEqual(app.buttons["set.0.0.button"].value as? String, "done")
    XCTAssertTrue(app.buttons["set.0.0.kg"].label.contains("60"))

    // Set 2, from the bar at the bottom: play starts the next set, tick finishes it.
    let barButton = app.buttons["live.bar.button"]
    barButton.tap()
    XCTAssertEqual(app.buttons["set.0.1.button"].value as? String, "running")
    XCTAssertFalse(element(app, "live.rest").exists, "the rest should end when the next set starts")
    barButton.tap()
    XCTAssertEqual(app.buttons["set.0.1.button"].value as? String, "done")
    // The rest actually taken after set 1 is kept under it.
    XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Rest taken'")).firstMatch.exists)

    // Finish, pick an effort of 7, save.
    app.buttons["live.finish"].tap()
    let seven = app.buttons["effort.7"]
    XCTAssertTrue(seven.waitForExistence(timeout: 5))
    seven.tap()
    XCTAssertEqual(app.staticTexts["effort.word"].label, "Hard")
    app.buttons["effort.save"].tap()

    // The summary.
    let name = app.staticTexts["summary.name"]
    XCTAssertTrue(name.waitForExistence(timeout: 10), "no summary after saving")
    let workoutName = name.label
    XCTAssertTrue(app.staticTexts["Total reps"].exists)
    XCTAssertTrue(app.staticTexts["Bench Press"].exists)
    app.buttons["summary.done"].tap()

    // History holds the workout; tapping it opens its summary again.
    let row = app.buttons["history.session"].firstMatch
    var tries = 0
    while !row.isHittable && tries < 6 { app.swipeUp(); tries += 1 }
    XCTAssertTrue(row.exists, "the workout is not in History")
    XCTAssertTrue(row.label.contains(workoutName), "History row reads \(row.label)")
    XCTAssertTrue(row.label.contains("2 sets"))
    row.tap()
    XCTAssertTrue(app.staticTexts["summary.name"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["summary.name"].label, workoutName)
  }
}
