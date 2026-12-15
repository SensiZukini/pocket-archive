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
        shot("01-explore", wait: 3)
        if tapContaining("English Pokémon TCG") {
            shot("02-series", wait: 5)
            if tapContaining("Base") {
                shot("03-sets", wait: 5)
                if tapContaining("Base Set") {
                    shot("04-set-grid", wait: 7)
                    app.swipeUp()
                    shot("05-set-grid-scrolled", wait: 3)
                }
            }
        }
        _ = tapFirst(["tab-collection"])
        shot("06-collection")
        _ = tapFirst(["tab-scan"])
        shot("07-scan")
        _ = tapFirst(["tab-artists"])
        shot("08-artists", wait: 6)
        _ = tapFirst(["tab-lists"])
        shot("09-lists")
        _ = tapFirst(["tab-profile"])
        shot("10-profile")
        if tapFirst(["row-Settings"]) { shot("11-settings", wait: 2); app.swipeUp(); shot("11b-settings-scrolled", wait: 1) }
    }

    func testExtras() {
        _ = tapFirst(["tab-explore"])
        app.swipeUp()
        if tapContaining("Finish guide") { shot("12-finish-guide", wait: 2); app.navigationBars.buttons.firstMatch.tap() }
        if tapContaining("Printing explorer") {
            let field = app.textFields.firstMatch
            if field.waitForExistence(timeout: 5) { field.tap(); field.typeText("Absol") }
            shot("13-printing-explorer", wait: 2)
            if tapContaining("Absol ·") { shot("14-family", wait: 8) }
        }
    }

    func testCardDetail() {
        // Open a well-known card through search: Absol from Japanese and English catalogs.
        _ = tapFirst(["tab-explore"])
        _ = tapFirst(["explore-search"])
        let field = app.textFields.firstMatch
        if field.waitForExistence(timeout: 6) {
            field.tap()
            field.typeText("Absol\n")
            shot("20-search-results", wait: 8)
            let tiles = app.descendants(matching: .any).matching(identifier: "card-tile")
            let tile = tiles.element(boundBy: 1)
            if tile.waitForExistence(timeout: 8) {
                if !tile.isHittable { app.swipeUp() }
                tile.tap(); shot("21-card-detail", wait: 6); app.swipeUp(); shot("22-card-detail-scrolled", wait: 3)
                app.swipeUp(); shot("23-card-detail-variants", wait: 2)
            }
        }
    }

    func testVariantTable() {
        // Base Set Charizard: four catalog variants (Unlimited, 1st Edition Shadowless, Shadowless, 1999-2000 copyright).
        app.open(URL(string: "pocketarchive://card/en/base1-4")!)
        shot("24-charizard", wait: 8)
        app.swipeUp(); shot("25-charizard-variants", wait: 2)
        app.swipeUp(); shot("26-charizard-prices", wait: 2)
        // A Japanese printing.
        app.open(URL(string: "pocketarchive://card/ja/SV2a-006")!)
        shot("27-japanese-card", wait: 8)
    }
}
