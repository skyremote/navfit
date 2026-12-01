import XCTest

/// Food goals in the simulator (sample data, no server): a day with no goal shows "Set a goal" and an empty
/// ring; setting goals from the Food tab with "Use these as a start" fills the ring against 2,310 kcal,
/// shows what is left, and the Health tab's Food ring follows.
private extension XCUIElement {
  /// Waits up to five seconds for a tab to become the selected one.
  func waitForSelected() -> Bool {
    let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: self)
    return XCTWaiter().wait(for: [done], timeout: 5) == .completed
  }
}

final class FoodGoalsUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  @MainActor
  func testSetGoalsAndSeeWhatIsLeft() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-NavFitSample", "YES", "-NavFitUITest", "YES", "-NavFitTab", "food", "-NavFitFood", "nogoal"]
    app.launch()

    // No goal: the ring says so and the page offers to set one.
    let ring = element(app, "food.ring")
    XCTAssertTrue(ring.waitForExistence(timeout: 10))
    XCTAssertEqual(ring.label, "Food: no goal set")
    XCTAssertTrue(element(app, "food.setGoal").exists)

    // Open the goals, take the starting figures, and see the kcal they add up to before saving.
    app.buttons["food.goals"].tap()
    let start = app.buttons["goals.start"]
    XCTAssertTrue(start.waitForExistence(timeout: 5))
    start.tap()
    XCTAssertEqual(app.textFields["goals.protein"].value as? String, "160")
    XCTAssertEqual(app.textFields["goals.carbs"].value as? String, "300")
    XCTAssertEqual(app.textFields["goals.fat"].value as? String, "70")
    XCTAssertTrue(app.staticTexts["Your macros add up to 2,310 kcal. That is your kcal goal."].waitForExistence(timeout: 3))
    // Nothing is saved until Save: the Food tab under the sheet still has no goal.
    XCTAssertEqual(ring.label, "Food: no goal set")

    // A step on fat changes only fat.
    app.steppers["goals.fat.step"].buttons.element(boundBy: 1).tap()
    XCTAssertEqual(app.textFields["goals.fat"].value as? String, "75")
    XCTAssertTrue(app.staticTexts["Your macros add up to 2,675 kcal. That is your kcal goal."].waitForExistence(timeout: 3))

    let save = app.buttons["goals.save"]
    XCTAssertTrue(save.isEnabled)
    save.tap()

    // The sheet closes; the ring fills against 2,675 kcal (969 eaten is 36 per cent) and the page says what is left.
    XCTAssertTrue(element(app, "food.kcalLine").waitForExistence(timeout: 5))
    XCTAssertEqual(ring.label, "Food: 36 per cent of goal")
    XCTAssertTrue(element(app, "food.kcalLine").label.contains("1,706 kcal left"), element(app, "food.kcalLine").label)
    XCTAssertTrue(element(app, "food.macro.protein").label.contains("146 g left"), element(app, "food.macro.protein").label)
    XCTAssertTrue(element(app, "food.macro.carbs").label.contains("204 g left"), element(app, "food.macro.carbs").label)
    XCTAssertFalse(element(app, "food.setGoal").exists)

    // The Health tab's Food ring follows the same goal.
    app.tabBars.buttons["Health"].tap()
    let healthRing = element(app, "health.foodRing")
    XCTAssertTrue(healthRing.waitForExistence(timeout: 10))
    XCTAssertEqual(healthRing.label, "Food: 36 per cent of goal")

    // A tap on it opens the Food tab.
    XCTAssertFalse(app.tabBars.buttons["Food"].isSelected)
    healthRing.tap()
    let foodTab = app.tabBars.buttons["Food"]
    XCTAssertTrue(NSPredicate(format: "isSelected == true").evaluate(with: foodTab) || foodTab.waitForSelected(), "the Food tab did not open")
    XCTAssertTrue(ring.waitForExistence(timeout: 5))
    XCTAssertEqual(ring.label, "Food: 36 per cent of goal")
  }
}
