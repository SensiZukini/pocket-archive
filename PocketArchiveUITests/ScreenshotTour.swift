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

    /// Combined update: shell scroll reachability, Binder Studio, print options, curated content,
    /// wishlist, compare, scanner and About. Simulator only: no camera, no printer.
    func testCombinedUpdate() {
        // Scroll reachability: last grid row must sit above the bottom bar.
        relaunch(["-openSet", "en/base1"])
        Thread.sleep(forTimeInterval: 8)
        for _ in 0..<12 { app.swipeUp() }
        shot("60-scroll-bottom-set-grid", wait: 3)
        _ = tapFirst(["tab-profile"])
        for _ in 0..<6 { app.swipeUp() }
        shot("61-scroll-bottom-profile", wait: 2)

        // Binder from a Pokémon (Unique Artwork), then the studio and print options.
        relaunch(["-openRoute", "species:6"])
        shot("62-species-charizard", wait: 6)
        if tapContaining("Create binder") {
            Thread.sleep(forTimeInterval: 1)
            if tapContaining("Unique Artwork binder") {
                shot("63-binder-start-sheet", wait: 6)
                if tapFirst(["create-binder"]) {
                    shot("64-binder-studio", wait: 8)
                    app.swipeUp()
                    shot("65-binder-studio-tray-legend", wait: 3)
                    app.swipeDown()
                    if tapFirst(["Page settings: layout, name, insert, duplicate, move, delete"]) {
                        shot("66-page-settings-16-layouts", wait: 2)
                        _ = tapFirst(["Done", "Cancel"])
                    }
                    if tapFirst(["Print"]) {
                        shot("67-print-options", wait: 6)
                        app.swipeUp()
                        shot("68-print-options-scrolled", wait: 2)
                    }
                }
            }
        }
        relaunch(["-openRoute", "binders"])
        shot("69-binders-list", wait: 4)

        relaunch(["-openRoute", "connectingArt"])
        shot("70-connecting-art", wait: 6)
        relaunch(["-openRoute", "connecting:pieces-en-hgss1-111"])
        shot("71-connecting-group-legend", wait: 9)
        app.swipeUp()
        shot("72-connecting-group-details", wait: 3)

        relaunch(["-openRoute", "species:133"])
        app.swipeUp()
        shot("73-species-eevee-cameo-button", wait: 6)
        relaunch(["-openRoute", "cameos:133"])
        shot("74-cameo-cards", wait: 9)

        relaunch(["-openRoute", "wishlist"])
        shot("75-wishlist", wait: 4)

        relaunch(["-openCard", "ja/ADV1-001"])
        shot("76-ja-card-english-first", wait: 8)
        relaunch(["-openCard", "en/base1-4"])
        Thread.sleep(forTimeInterval: 6)
        app.swipeUp()
        if tapFirst(["compare-printings"]) || tapContaining("Compare printings") { shot("77-compare-printings", wait: 8) }

        relaunch(["-openRoute", "artist:Mitsuhiro Arita"])
        shot("78-artist-thumbnail-binder", wait: 7)

        relaunch(["-openRoute", "about"])
        shot("79-about-sources", wait: 3)

        relaunch([])
        _ = tapFirst(["tab-scan"])
        shot("80-scan-home", wait: 2)
        if tapFirst(["scan-start", "scan-resume"]) {
            shot("81-scanner-manual-no-camera", wait: 3)
            _ = tapFirst(["scan-back"])
            shot("82-after-back", wait: 2)
        }
    }
}
