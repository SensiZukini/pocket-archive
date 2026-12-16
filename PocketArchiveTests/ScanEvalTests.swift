import XCTest
import UIKit
import CoreImage
@testable import Pocket_Archive

/// Recognition evaluation on a deterministic, labelled, SYNTHETIC sample: real catalog card images
/// composited into a photo-like frame (background, offset, slight rotation, blur, JPEG loss), then run
/// through the same crop → quad → OCR → rerank pipeline the scanner uses. It is not a substitute for
/// real-camera photos; the summary line says so.
final class ScanEvalTests: XCTestCase {
    struct Outcome { var truth: CardRef; var got: CardRef?; var top3: [String]; var state: ScanItemState; var ms: Double }

    func testScannerEvaluationOnSyntheticSample() async throws {
        let dex = [6, 25, 94, 133, 150, 448]
        var sample: [CardRef] = []
        for lang in [CardLang.en, .ja] {
            for (i, d) in dex.enumerated() {
                guard let briefs = try? await CatalogAPI.shared.cards(lang, dexId: d) else { continue }
                let refs = briefs.map { CardRef(lang: lang, brief: $0) }.filter { PhysicalPolicy.isPhysical($0) && $0.image != nil }.sorted { $0.key < $1.key }
                guard !refs.isEmpty else { continue }
                sample.append(refs[(i * 7 + 3) % refs.count])
                if refs.count > 1 { sample.append(refs[(i * 13 + 11) % refs.count]) }
            }
        }
        sample = Array(Dictionary(sample.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }).values).sorted { $0.key < $1.key }
        guard !sample.isEmpty else { throw XCTSkip("catalog unreachable; no evaluation run") }

        var outcomes: [Outcome] = []
        var skipped = 0
        for (n, truth) in sample.enumerated() {
            guard let url = ImageResolver.url(key: truth.key, base: truth.image, quality: .high),
                  let (data, _) = try? await URLSession.shared.data(from: url), let cardImg = UIImage(data: data),
                  let photo = Self.composite(cardImg, seed: n) else { skipped += 1; continue }
            let preview = CGSize(width: 390, height: 600)
            let guide = ScanGeometry.guideRect(in: CGRect(origin: .zero, size: preview))
            let t0 = Date()
            guard let up = ScanGeometry.upright(photo),
                  let crop = ScanGeometry.crop(up, to: ScanGeometry.imageRect(guide: guide, preview: preview, image: CGSize(width: up.width, height: up.height))) else { skipped += 1; continue }
            let det = ScanGeometry.detectCard(in: crop)
            let r = await ScanMatcher.match(card: det.image, langs: [.en, .ja], quadFound: det.found)
            let ms = Date().timeIntervalSince(t0) * 1000
            let top3 = ([r.best].compactMap { $0 } + r.alternatives).map(\.ref.key)
            outcomes.append(Outcome(truth: truth, got: r.best?.ref, top3: top3, state: r.state, ms: ms))
            print("SCAN-EVAL item truth=\(truth.key) got=\(r.best?.ref.key ?? "-") state=\(r.state.rawValue) ms=\(Int(ms))")
        }
        let n = Double(max(1, outcomes.count))
        let top1 = outcomes.filter { $0.got?.key == $0.truth.key }.count
        let top3 = outcomes.filter { $0.top3.contains($0.truth.key) }.count
        let wrongLang = outcomes.filter { $0.got != nil && $0.got!.lang != $0.truth.lang }.count
        let wrongSet = outcomes.filter { $0.got != nil && $0.got!.lang == $0.truth.lang && $0.got!.setId != $0.truth.setId }.count
        let noMatch = outcomes.filter { $0.state == .failed || $0.state == .retake }.count
        let strongWrong = outcomes.filter { $0.state == .matched && $0.got?.key != $0.truth.key }.count
        let lat = outcomes.map(\.ms).sorted()
        let median = lat.isEmpty ? 0 : lat[lat.count / 2]
        print(String(format: "SCAN-EVAL summary (synthetic composites, simulator, network catalog) n=%d skipped=%d top1=%.1f%% top3=%.1f%% wrongLanguage=%d wrongSet=%d noMatchOrRetake=%d strongMatchButWrong=%d medianLatencyMs=%.0f maxLatencyMs=%.0f",
                     outcomes.count, skipped, Double(top1) / n * 100, Double(top3) / n * 100, wrongLang, wrongSet, noMatch, strongWrong, median, lat.last ?? 0))
        XCTAssertFalse(outcomes.isEmpty)
    }

    /// Deterministic photo-like frame: the card sits roughly inside the scanner outline on a textured
    /// background with a small rotation, then blur and JPEG loss.
    static func composite(_ card: UIImage, seed: Int) -> UIImage? {
        let W: CGFloat = 1500, H: CGFloat = 2000
        let preview = CGSize(width: 390, height: 600)
        let guide = ScanGeometry.imageRect(guide: ScanGeometry.guideRect(in: CGRect(origin: .zero, size: preview)), preview: preview, image: CGSize(width: W, height: H))
        let jitter = CGFloat((seed * 37) % 11 - 5) / 100            // −5%…+5%
        let angle = CGFloat((seed * 53) % 9 - 4) * .pi / 180       // −4°…+4°
        let scale: CGFloat = 0.86 + CGFloat(seed % 3) * 0.03
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let raw = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt).image { c in
            UIColor(red: 0.45, green: 0.36, blue: 0.27, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            UIColor(white: 1, alpha: 0.06).setFill()
            for k in 0..<40 { c.fill(CGRect(x: 0, y: CGFloat(k) * 50 + CGFloat(seed % 7), width: W, height: 9)) }
            let w = guide.width * scale, h = w * 88 / 63
            let ctx = c.cgContext
            ctx.translateBy(x: guide.midX + guide.width * jitter, y: guide.midY + guide.height * jitter * 0.5)
            ctx.rotate(by: angle)
            card.draw(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        }
        guard let ci = CIImage(image: raw), let blur = CIFilter(name: "CIGaussianBlur") else { return nil }
        blur.setValue(ci, forKey: kCIInputImageKey); blur.setValue(1.4, forKey: kCIInputRadiusKey)
        guard let out = blur.outputImage?.cropped(to: ci.extent), let cg = ScanGeometry.ci.createCGImage(out, from: ci.extent),
              let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.45) else { return nil }
        return UIImage(data: jpeg)
    }
}
