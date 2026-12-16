import XCTest
import UIKit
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
        XCTAssertEqual(ImageResolver.url(key: "en/base1-4", base: "https://assets.tcgdex.net/en/base/base1/4", quality: .high)?.absoluteString,
                       "https://assets.tcgdex.net/en/base/base1/4/high.png")
        if case .none = ImageResolver.source(key: "ja/nonexistent-1", base: nil) {} else { XCTFail("Japanese cards without images must not borrow one") }
    }

    func testBundledImageHealthReportLoads() {
        let r = ImageHealthReport.bundled()
        XCTAssertNotNil(r)
        XCTAssertEqual(Set(r?.langs.map(\.lang) ?? []), ["en", "ja"])
    }

    // Mirrors sync/tests/test_images.py UrlTests: one normaliser, complete URLs preserved.
    func testCentralImageURLNormalisation() {
        XCTAssertEqual(CardImageURL.card("https://assets.tcgdex.net/en/base/base1/4", .high)?.absoluteString,
                       "https://assets.tcgdex.net/en/base/base1/4/high.png")
        XCTAssertEqual(CardImageURL.card("https://assets.tcgdex.net/en/base/base1/4/", .low, ext: "webp")?.absoluteString,
                       "https://assets.tcgdex.net/en/base/base1/4/low.webp")
        for u in ["https://assets.tcgdex.net/en/base/base1/4/high.webp", "https://images.pokemontcg.io/svp/85_hires.png"] {
            XCTAssertEqual(CardImageURL.card(u, .low)?.absoluteString, u, "complete URLs must not be double-suffixed")
        }
        XCTAssertEqual(CardImageURL.asset("https://assets.tcgdex.net/en/base/base1/logo")?.absoluteString,
                       "https://assets.tcgdex.net/en/base/base1/logo.png")
        XCTAssertNil(CardImageURL.card(nil, .low)); XCTAssertNil(CardImageURL.card("", .low))
        XCTAssertEqual(CardImageURL.cardcorpus("fe954845648ed459fd6d4a11311e6bc2", .low)?.absoluteString,
                       "https://img.cardcorpus.com/s1/480/fe954845648ed459fd6d4a11311e6bc2.avif")
        XCTAssertEqual(CardImageURL.cardcorpus("fe954845648ed459fd6d4a11311e6bc2", .high)?.absoluteString,
                       "https://img.cardcorpus.com/s1/960/fe954845648ed459fd6d4a11311e6bc2.avif")
        XCTAssertNil(CardImageURL.cardcorpus("../../etc", .low), "only a 32-hex picture id becomes a URL")
    }

    /// CardCorpus entries resolve to the identity-checked picture; review candidates are never shown;
    /// iOS decodes the AVIF bytes (network: live image host).
    func testCardCorpusImagesResolveAndDecode() async throws {
        let m = ImageResolver.manifest
        let (key, pid) = try XCTUnwrap(m.cc?.first, "the bundled manifest should carry CardCorpus pictures")
        if case .cardcorpus(let id) = ImageResolver.source(key: key, base: nil) { XCTAssertEqual(id, pid) } else { XCTFail() }
        let review = ImageReviewFile.bundled()
        XCTAssertNotNil(review)
        for it in (review?.items ?? []) where it.status != "accepted" {
            XCTAssertNil(ImageResolver.url(key: it.key, base: nil, quality: .low), "\(it.key): a candidate under review must not be displayed")
        }
        let url = try XCTUnwrap(ImageResolver.url(key: key, base: nil, quality: .high))
        let (data, resp) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
        let img = try XCTUnwrap(UIImage(data: data), "AVIF must decode on iOS")
        XCTAssertGreaterThan(img.size.width, 400)
    }

    func testBundledManifestDrivesResolver() throws {
        let m = ImageResolver.manifest
        XCTAssertGreaterThanOrEqual(m.v, 2, "image_manifest.json must be bundled")
        XCTAssertFalse(m.unresolved.isEmpty)
        // Repaired entries resolve to TCGdex even though the API record carries no image.
        let (key, base) = try XCTUnwrap(m.repair.first)
        if case .repaired(let b) = ImageResolver.source(key: key, base: nil) { XCTAssertEqual(b, base) } else { XCTFail() }
        XCTAssertTrue(ImageResolver.url(key: key, base: nil, quality: .high)?.absoluteString.hasPrefix(base + "/") == true)
        // Unresolved entries say why, even when an upstream URL exists (listed file missing / suspect art).
        let (bad, issue) = try XCTUnwrap(m.unresolved.first)
        if case .none(let reason) = ImageResolver.source(key: bad, base: "https://assets.tcgdex.net/x/y/z/1") {
            XCTAssertEqual(reason, m.reasons[issue])
        } else { XCTFail("an unresolved printing must never show a borrowed or broken image") }
        XCTAssertNil(ImageResolver.url(key: bad, base: "https://assets.tcgdex.net/x/y/z/1", quality: .low))
        // Japanese keys never resolve to an English fallback.
        XCTAssertTrue(m.full.keys.allSatisfy { $0.hasPrefix("en/") || $0.hasPrefix("ja/") })
        XCTAssertFalse(m.full.contains { $0.key.hasPrefix("ja/") && $0.value.contains("pokemontcg") })
    }

    /// The binder PDF downloads through the same resolver and embeds real images (network: live CDN).
    func testBinderPDFEmbedsResolvedImages() async throws {
        var s = PrintSettings(); s.calibration = false
        let repairedKey = try XCTUnwrap(ImageResolver.manifest.repair.keys.sorted().first)
        let (rl, rid) = try XCTUnwrap(CardRef.parse(key: repairedKey))
        let refs: [CardRef] = [
            CardRef(lang: .en, cardId: "base1-4", name: "Charizard", localId: "4", image: "https://assets.tcgdex.net/en/base/base1/4", setId: "base1", setName: "Base Set"),
            CardRef(lang: rl, cardId: rid, name: "repaired", localId: "", image: nil, setId: "", setName: nil),
        ]
        let binder = Binder(name: "Test", source: "test", scope: .both, columns: 3, rows: 3, refs: refs)
        var job = PrintJob.make(binder: binder, settings: s, own: Ownership([]))
        XCTAssertEqual(job.sheets.count, 1, "a 3×3 page fits A4 at actual size on one sheet")
        XCTAssertTrue(job.sheets[0].isActualSize)
        await job.loadImages { _ in }
        XCTAssertNotNil(job.images["en/base1-4"], "old card image must download for the PDF")
        XCTAssertNotNil(job.images[repairedKey], "repaired card image must download for the PDF")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("binder-test.pdf")
        try job.renderPDF(to: url)
        let doc = try XCTUnwrap(CGPDFDocument(url as CFURL))
        let page = try XCTUnwrap(doc.page(at: 1)?.dictionary)
        var res: CGPDFDictionaryRef?; var xo: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(page, "Resources", &res))
        XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(res), "XObject", &xo))
        XCTAssertGreaterThanOrEqual(CGPDFDictionaryGetCount(try XCTUnwrap(xo)), 2, "both card images are embedded in the PDF page")
    }
}
