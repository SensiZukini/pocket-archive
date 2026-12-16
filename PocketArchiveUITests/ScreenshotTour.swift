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

    /// Image coverage across eras: opens exact printings and set grids by key (launch arguments) and
    /// captures what the app actually renders, including repaired files and honest placeholders.
    func relaunch(_ args: [String]) {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting"] + args
        app.launch()
    }

    func testImageCoverage() {
        let cards = [
            ("40-img-base1-4-charizard-1999", "en/base1-4"),
            ("41-img-basep-1-wotc-promo", "en/basep-1"),
            ("42-img-mep-001-repaired", "en/mep-001"),
            ("43-img-ja-S6H-074-repaired", "ja/S6H-074"),
            ("44-img-ja-PMCG1-unresolved", "ja/PMCG1-001"),
            ("49-img-ja-SV11B-unresolved-official-link", "ja/SV11B-001"),
            ("50-img-ja-ADV1-001-cardcorpus-1st-edition", "ja/ADV1-001"),
            ("51-img-ja-E1-005-cardcorpus-printed-name", "ja/E1-005"),
            ("52-img-ja-neo1-002-cardcorpus", "ja/neo1-002"),
            ("53-img-en-2014xy-1-mcdonalds-cardcorpus", "en/2014xy-1"),
            ("54-img-ja-M2a-cardcorpus-modern", "ja/M2a-200"),
        ]
        for (name, key) in cards {
            relaunch(["-openCard", key])
            shot(name, wait: 9)
        }
        let sets = [("45-set-en-mep", "en/mep"), ("46-set-ja-SM9a", "ja/SM9a"), ("47-set-en-base1", "en/base1"), ("48-set-ja-PCG1", "ja/PCG1"),
                    ("55-set-ja-neo1", "ja/neo1"), ("56-set-en-tk-trainer-kit", "en/tk-hs-g")]
        for (name, key) in sets {
            relaunch(["-openSet", key])
            shot(name, wait: 10)
            app.swipeUp(); app.swipeUp()
            shot(name + "-scrolled", wait: 5)   // lazy grid: images below the fold load on scroll
        }
        relaunch(["-openRoute", "imageReview"])
        shot("57-image-review-awaiting", wait: 9)
    }
}
