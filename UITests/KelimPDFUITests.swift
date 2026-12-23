import XCTest

final class KelimPDFUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() { continueAfterFailure = true }

    private func launch(api: String = "http://127.0.0.1:8765/ok") {
        // הווים נקראים באפליקציה רק בתוך #if DEBUG
        app.launchEnvironment = ["UITEST_RESET": "1", "UITEST_API": api]
        // מדלג על מדריך הפתיחה (@AppStorage("seenGuide"))
        app.launchArguments = ["-seenGuide", "YES"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func audit(_ name: String) {
        shot(name)
        do {
            try app.performAccessibilityAudit { issue in
                print("AUDIT \(name): \(issue.compactDescription) | \(issue.element?.label ?? "-")")
                return true // מדווחים, לא מפילים
            }
        } catch { print("AUDIT \(name): failed to run \(error)") }
    }

    private func has(_ part: String, _ wait: TimeInterval = 20) -> Bool {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch.waitForExistence(timeout: wait)
    }

    private func tap(_ label: String) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "missing button \(label)")
        for _ in 0..<5 where !button.isHittable { app.swipeUp() }
        button.tap()
    }

    func testFirstRunGuide() {
        app.launchArguments = ["-seenGuide", "NO"]
        app.launch()
        audit("0-guide")
    }

    func testEveryTabOpens() {
        launch()
        audit("1-home")
        let tabs = app.tabBars.buttons
        for i in 0..<tabs.count {
            tabs.element(boundBy: i).tap()
            audit("tab-\(i)")
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    // להוסיף בדיקה לכל מסלול: הדרך הרגילה, סירוב להסכמה, מגבלה (api: ".../limit"),
    // בלי רשת (api: "http://127.0.0.1:1/x"), ושהמקלדת לא מסתירה את הכפתור הראשי (isHittable)
}
