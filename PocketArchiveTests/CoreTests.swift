import XCTest
@testable import Pocket_Archive

final class CoreTests: XCTestCase {
    private func variant(_ json: String) throws -> VariantDetailed {
        try JSONDecoder().decode(VariantDetailed.self, from: Data(json.utf8))
    }

    // Same key format as sync/pa_sync/variants.py (server and app must agree).
    func testCanonicalVariantKeyMatchesServer() throws {
        let v = try variant(#"{"type":"holo","subtype":"shadowless","stamp":["1st-edition"]}"#)
        XCTAssertEqual(CardVariant.canonicalKey(v), "holo|shadowless|1st-edition|-|standard")
        let w = try variant(#"{"type":"normal","stamp":["w-promo","b"]}"#)
        XCTAssertEqual(CardVariant.canonicalKey(w), "normal|-|b,w-promo|-|standard")
    }

    func testLegacyMigrationNeverGuesses() {
        func v(_ finish: String, _ sub: String?, _ stamps: [String]) -> CardVariant {
            CardVariant(key: "\(finish)|\(sub ?? "-")|\(stamps.joined(separator: ","))", finish: finish, subtype: sub, stamps: stamps,
                        foil: nil, size: nil, fromDetailed: true)
        }
        // Base Set Chansey-like: three holo variants that are not 1st Edition -> ambiguous.
        let base = [v("holo", "unlimited", []), v("holo", "shadowless", ["1st-edition"]), v("holo", "shadowless", []), v("holo", "1999-2000-copyright", [])]
        XCTAssertNil(VariantMigration.match(legacy: "holo", in: base))
        XCTAssertEqual(VariantMigration.match(legacy: "firstEdition", in: base)?.subtype, "shadowless")
        XCTAssertNil(VariantMigration.match(legacy: "reverse", in: base))
        XCTAssertTrue(VariantMigration.isLegacy("holo"))
        XCTAssertFalse(VariantMigration.isLegacy("holo|-|-|-|standard"))
    }

    func testPocketExcludedByMetadataNotKeyword() {
        XCTAssertTrue(PhysicalPolicy.isDigital(setId: "A1", lang: .en))
        XCTAssertFalse(PhysicalPolicy.isDigital(setId: "base1", lang: .en))
        XCTAssertEqual(PhysicalPolicy.status(series: "tcgp", lang: .en), .digital)
        // The Japanese physical game is literally "Pocket Monsters Card Game": must stay physical.
        XCTAssertEqual(PhysicalPolicy.status(series: "PMCG", lang: .ja), .physical)
        let r = CardRef(lang: .ja, cardId: "PMCG1-1", name: "ポケットモンスター", localId: "1", image: nil, setId: "PMCG1", setName: "拡張パック")
        XCTAssertTrue(PhysicalPolicy.isPhysical(r))
    }

    func testArtistDirectoryMergesAndDropsDoubledNames() {
        let list = ArtistDirectory.build([(.en, ["Ken Sugimori", "ken sugimori", "\"Big Mama\" Tagawa\"Big Mama\" Tagawa", "\"Big Mama\" Tagawa"]), (.ja, ["Ken Sugimori"])])
        XCTAssertEqual(list.count, 2)
        let ken = list.first { $0.key == "ken sugimori" }
        XCTAssertEqual(ken?.langs, [.en, .ja])
        XCTAssertEqual(ken?.credits.count, 2)
    }

    func testImageResolverHasHonestFallbackOrder() {
        if case .tcgdex = ImageResolver.source(key: "en/base1-4", base: "https://assets.tcgdex.net/en/base/base1/4") {} else { XCTFail() }
        if case .none = ImageResolver.source(key: "ja/nonexistent-1", base: nil) {} else { XCTFail("Japanese cards without images must not borrow one") }
    }

    func testBundledImageHealthReportLoads() {
        let r = ImageHealthReport.bundled()
        XCTAssertNotNil(r)
        XCTAssertEqual(Set(r?.langs.map(\.lang) ?? []), ["en", "ja"])
    }
}
