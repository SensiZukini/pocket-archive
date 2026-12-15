import XCTest

/// Walks the main screens of the running app and writes PNG screenshots to the directory given in
/// SCREENSHOT_DIR (passed from CI as TEST_RUNNER_SCREENSHOT_DIR). Uses live catalog data, so it is
/// a visual review tool, not a pixel-exact regression test.
final class ScreenshotTour: XCTestCase {
    var app: XCUIApplication!
    let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] ?? NSTemporaryDirectory()

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-uiTesting"]
        app.launch()
    }

    func shot(_ name: String, wait: Double = 2.5) {
        Thread.sleep(forTimeInterval: wait)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    func tapFirst(_ labels: [String], timeout: Double = 8) -> Bool {
        for l in labels {
            let q = app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@", l, l))
            if q.firstMatch.waitForExistence(timeout: timeout / Double(labels.count)) { q.firstMatch.tap(); return true }
        }
        return false
    }

    func tapContaining(_ text: String, timeout: Double = 10) -> Bool {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text))
        guard q.firstMatch.waitForExistence(timeout: timeout) else { return false }
        q.firstMatch.tap()
        return true
    }

    func testTour() {
        shot("01-home", wait: 3)
        if tapContaining("English Pokémon TCG") {
            shot("02-series", wait: 5)
            if tapContaining("Base, English") || tapContaining("Base") {
                shot("03-sets", wait: 5)
                if tapContaining("Base Set") {
                    shot("04-set-grid", wait: 7)
                    app.swipeUp()
                    shot("05-set-grid-scrolled", wait: 3)
                }
            }
        }
        _ = tapFirst(["Pokédex", "tab-explore"])
        shot("06-pokedex", wait: 4)
        _ = tapFirst(["Lists", "tab-lists"])
        shot("07-lists")
        _ = tapFirst(["Search", "tab-scan"])
        shot("08-search")
        _ = tapFirst(["Profile", "tab-profile"])
        shot("09-profile")
        _ = tapFirst(["Artists", "tab-artists"])
        shot("10-artists", wait: 5)
    }

    func testCardDetail() {
        // Open a well-known card through search: Absol from Japanese and English catalogs.
        _ = tapFirst(["Search", "tab-explore"])
        let field = app.textFields.firstMatch
        if field.waitForExistence(timeout: 6) {
            field.tap()
            field.typeText("Absol\n")
            shot("20-search-results", wait: 8)
            let tile = app.images.element(boundBy: 2)
            if tile.waitForExistence(timeout: 5) { tile.tap(); shot("21-card-detail", wait: 6); app.swipeUp(); shot("22-card-detail-scrolled", wait: 3) }
        }
    }
}
