import XCTest
import UIKit
@testable import Pocket_Archive

/// Binder Studio, print planning, wishlist targets, names and scanner logic.
final class StudioTests: XCTestCase {
    private func ref(_ key: String, _ name: String = "Card", localId: String = "1") -> CardRef {
        let (lang, id) = CardRef.parse(key: key)!
        return CardRef(lang: lang, cardId: id, name: name, localId: localId, image: nil, setId: String(id.split(separator: "-").first ?? ""), setName: nil)
    }

    // MARK: Names

    func testJapaneseNamesShowEnglishFirstWithoutChangingIdentity() {
        let r = ref("ja/ADV1-001", "ドガース")
        let d = CardNames.display(r)
        XCTAssertEqual(d.primary, "Koffing")
        XCTAssertEqual(d.secondary, "ドガース")
        XCTAssertEqual(r.key, "ja/ADV1-001", "display names never change the card id")
        let en = CardNames.display(ref("en/base1-4", "Charizard"))
        XCTAssertEqual(en.primary, "Charizard"); XCTAssertNil(en.secondary)
    }

    // MARK: Binder modes

    func testUniqueArtworkGroupsOnlyVerifiedSharedArtwork() {
        let shared = ["en/2017sm-1", "en/sm1-9", "ja/SM1p-001"].map { ref($0) }
        let lone = ref("en/base1-4")
        let own: (String) -> Bool = { $0 == "en/sm1-9" }
        let slots = BinderGenerator.artworkSlots(shared + [lone], pref: .japanese, owned: own)
        XCTAssertEqual(slots.count, 2, "one pocket for the shared artwork, one for the uncertain/unshared card")
        XCTAssertEqual(slots[0].ref?.key, "ja/SM1p-001", "Japanese preference picks the Japanese print")
        XCTAssertEqual(slots[0].printingCount, 3)
        var o = Ownership([]); o.qtyByKey["en/sm1-9"] = 1
        XCTAssertEqual(slots[0].satisfying(o)?.key, "en/sm1-9", "any printing of the artwork fills the pocket")
        XCTAssertEqual(slots[1].state(o), .missing)
        let ownedPref = BinderGenerator.artworkSlots(shared, pref: .owned, owned: own)
        XCTAssertEqual(ownedPref[0].ref?.key, "en/sm1-9")
    }

    func testEveryPrintingUsesDocumentedVariantsAndScope() {
        let keys = PrintingIndex.variantKeys("en/bog-1") ?? []
        XCTAssertTrue(keys.contains("reverse|-|winner|cosmos|jumbo"))
        let narrow = BinderGenerator.printingSlots([ref("en/bog-1")], scope: PrintingScope())
        XCTAssertFalse(narrow.slots.contains { $0.variantKey?.hasSuffix("jumbo") == true }, "jumbo is excluded by default")
        XCTAssertEqual(narrow.excluded.count, 1)
        var wide = PrintingScope(); wide.jumbo = true
        XCTAssertEqual(BinderGenerator.printingSlots([ref("en/bog-1")], scope: wide).slots.count, keys.count)
        let ordered = BinderGenerator.orderedVariants(["reverse|-|-|-|standard", "holo|-|-|-|standard", "normal|-|-|-|standard"])
        XCTAssertEqual(ordered.first, "normal|-|-|-|standard", "base printing first")
        XCTAssertNotEqual(ordered[1], ordered[2], "holo and reverse stay separate pockets")
        XCTAssertTrue(PrintingCategory.isJumbo("normal|-|pikachu|-|jumbo"))
        XCTAssertFalse(PrintingCategory.isJumbo("normal|-|-|-|standard"))
    }

    func testModeChangeNeverDropsCards() {
        let slots = [BinderSlot(ref: ref("en/bog-1")), BinderSlot(ref: ref("en/base1-4"))]
        let change = BinderGenerator.convert(slots: slots, unplaced: [], to: .printing, pref: .owned, scope: PrintingScope(), owned: { _ in false })
        let placed = Set(change.slots.compactMap { $0.ref?.key })
        XCTAssertTrue(placed.contains("en/bog-1") && placed.contains("en/base1-4"))
        XCTAssertEqual(change.toTray.count, 1, "the out-of-scope jumbo printing goes to the tray, not away")
    }

    // MARK: Studio edits

    func testDeletePageMovesCardsToTrayAndLocksHold() {
        let pages = [BinderPage(columns: 2, rows: 1), BinderPage(columns: 2, rows: 1)]
        let slots = ["en/a-1", "en/a-2", "en/a-3", "en/a-4"].map { BinderSlot(ref: ref($0)) }
        var e = BinderEdit(pages: pages, slots: slots, unplaced: [])
        e.deletePage(0)
        XCTAssertEqual(e.pages.count, 1)
        XCTAssertEqual(e.unplaced.compactMap { $0.ref?.key }, ["en/a-1", "en/a-2"])
        XCTAssertEqual(e.slots.compactMap { $0.ref?.key }, ["en/a-3", "en/a-4"])

        var m = BinderEdit(pages: [BinderPage(columns: 4, rows: 1)], slots: ["en/a-1", "en/a-2", "en/a-3", "en/a-4"].map { BinderSlot(ref: ref($0)) }, unplaced: [])
        m.toggleLock(1)
        m.moveShifting(from: 3, to: 0)
        XCTAssertEqual(m.slots.map { $0.ref!.key }, ["en/a-4", "en/a-2", "en/a-1", "en/a-3"], "locked pocket 2 stays put while the others shift")
        m.swap(0, 1)
        XCTAssertEqual(m.slots[1].ref?.key, "en/a-2", "a locked pocket can't be swapped")
        m.remove(0)
        XCTAssertNil(m.slots[0].ref)
        m.insertPage(at: 1, columns: 3, rows: 3)
        XCTAssertEqual(m.pages.count, 2); XCTAssertEqual(m.pages[1].capacity, 9)
        XCTAssertEqual(BinderPage.layouts.count, 16)
    }

    // MARK: Print planning

    func testFourByFourOnA4IsTiledOrUpsizedNeverShrunk() {
        let cells: [PrintCell?] = Array(repeating: nil, count: 16)
        var s = PrintSettings()
        s.oversize = .tiled
        let tiled = PagePlanner.sheets(page: 0, name: "", cols: 4, rows: 4, cells: cells, settings: s)
        XCTAssertGreaterThan(tiled.sheets.count, 1)
        XCTAssertTrue(tiled.sheets.allSatisfy(\.isActualSize))
        XCTAssertFalse(tiled.notes.isEmpty, "the split is explained")
        s.oversize = .largerPaper
        let bigger = PagePlanner.sheets(page: 0, name: "", cols: 4, rows: 4, cells: cells, settings: s)
        XCTAssertEqual(bigger.sheets.count, 1); XCTAssertEqual(bigger.sheets[0].paper, .a3); XCTAssertTrue(bigger.sheets[0].isActualSize)
        s.oversize = .scaledOverview
        let overview = PagePlanner.sheets(page: 0, name: "", cols: 4, rows: 4, cells: cells, settings: s)
        XCTAssertLessThan(overview.sheets[0].scale, 1, "an overview is the only scaled output and is labelled")
        XCTAssertTrue(overview.notes.joined().contains("NOT ACTUAL SIZE"))
    }

    func testPrintFollowsSavedPagesAndSelection() {
        let b = Binder(name: "B", source: "t", scope: .both, columns: 3, rows: 3, refs: [ref("en/a-1"), ref("en/a-2")])
        var s = PrintSettings(); s.calibration = false; s.selection = .missing
        var o = Ownership([]); o.qtyByKey["en/a-1"] = 1
        let job = PrintJob.make(binder: b, settings: s, own: o)
        let printed = job.sheets.flatMap { $0.cells.compactMap { $0?.ref.key } }
        XCTAssertEqual(printed, ["en/a-2"], "missing-only prints only cards not in the collection")
    }

    // MARK: Wishlist

    func testWishTargetsMatchExactly() {
        let reverse = WishTarget(kind: .printing, cardKey: "en/sv1-1", variantKey: "reverse|-|-|-|standard")
        XCTAssertFalse(reverse.matches(cardKey: "en/sv1-1", variantKey: "holo|-|-|-|standard", condition: .nm, artworkId: ""), "a holo never fulfils a reverse target")
        XCTAssertTrue(reverse.matches(cardKey: "en/sv1-1", variantKey: "reverse|-|-|-|standard", condition: .nm, artworkId: ""))
        var lp = reverse; lp.minCondition = .nm
        XCTAssertFalse(lp.matches(cardKey: "en/sv1-1", variantKey: "reverse|-|-|-|standard", condition: .lp, artworkId: ""))
        let art = WishTarget(kind: .artwork, cardKey: "en/sm1-9", artworkId: "A1", languages: [.ja])
        XCTAssertTrue(art.matches(cardKey: "ja/SM1p-001", variantKey: "normal|-|-|-|standard", condition: .nm, artworkId: "A1"))
        XCTAssertFalse(art.matches(cardKey: "en/sm1-9", variantKey: "normal|-|-|-|standard", condition: .nm, artworkId: "A1"), "language filter applies")
    }

    // MARK: Curated

    func testCameoButtonOnlyWithRecords() {
        guard let rec = Cameos.records.first else { return XCTFail("cameo records must load") }
        XCTAssertTrue(Cameos.hasCameo(rec.dex, langs: [.en, .ja]))
        XCTAssertFalse(Cameos.hasCameo(99_999, langs: [.en, .ja]))
        XCTAssertFalse(ConnectingArt.groups.isEmpty)
    }

    // MARK: Scanner

    func testGuideMapsThroughAspectFillAndMirroring() {
        let r = ScanGeometry.imageRect(guide: CGRect(x: 0, y: 0, width: 150, height: 300), preview: CGSize(width: 300, height: 600), image: CGSize(width: 3000, height: 4000))
        XCTAssertEqual(r.minX, 500, accuracy: 0.5); XCTAssertEqual(r.width, 1000, accuracy: 0.5); XCTAssertEqual(r.height, 2000, accuracy: 0.5)
        let m = ScanGeometry.imageRect(guide: CGRect(x: 0, y: 0, width: 150, height: 300), preview: CGSize(width: 300, height: 600), image: CGSize(width: 3000, height: 4000), mirrored: true)
        XCTAssertEqual(m.minX, 1500, accuracy: 0.5)
        let g = ScanGeometry.guideRect(in: CGRect(x: 0, y: 0, width: 390, height: 500))
        XCTAssertEqual(g.width / g.height, ScanGeometry.cardAspect, accuracy: 0.01)
    }

    func testCropKeepsOnlyTheOutline() throws {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in
            UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
            UIColor.blue.setFill(); c.fill(CGRect(x: 100, y: 100, width: 100, height: 140))
        }
        let cg = try XCTUnwrap(ScanGeometry.upright(img))
        let crop = try XCTUnwrap(ScanGeometry.crop(cg, to: CGRect(x: 100, y: 100, width: 100, height: 140), margin: 0))
        XCTAssertEqual(crop.width, 100); XCTAssertEqual(crop.height, 140)
    }

    func testScorerKeepsSuffixAndPenalisesConflicts() {
        let sig = ScanSignals.parse(["Charizard ex", "HP 330", "006/165"])
        XCTAssertEqual(sig.suffix, "ex"); XCTAssertEqual(sig.number, "006"); XCTAssertEqual(sig.hp, 330)
        let right = ScanFacts(key: "en/sv03.5-006", lang: .en, name: "Charizard ex", localId: "006", setId: "sv03.5", official: 165, hp: 330)
        let oldEX = ScanFacts(key: "en/xy12-11", lang: .en, name: "Charizard EX", localId: "11", setId: "xy12", official: 108, hp: 180)
        let a = ScanScorer.score(right, sig), b = ScanScorer.score(oldEX, sig)
        XCTAssertTrue(a.conflicts.isEmpty)
        XCTAssertTrue(b.conflicts.contains { $0.contains("Suffix") }, "ex and EX are different cards")
        XCTAssertGreaterThan(a.score, b.score + 50)
        XCTAssertEqual(ScanScorer.status(best: a, runnerUp: b, artworkStrong: false), .matched)
        XCTAssertNotEqual(ScanScorer.status(best: b, runnerUp: nil, artworkStrong: false), .matched)
        XCTAssertTrue(ScanScorer.numbersEqual("6", "006"))
        XCTAssertFalse(ScanScorer.numbersEqual("SV6", "TG6"))
        XCTAssertFalse(ScanScorer.numbersEqual("6", "7"))
    }
}
