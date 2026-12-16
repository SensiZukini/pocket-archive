import Foundation
import UIKit
import Vision
import CoreImage

// MARK: - Guide → image geometry
//
// The outline on screen is the analysis region. The preview layer shows the camera frame with
// aspect-fill, so a point on screen maps into the (upright, unmirrored) photo by undoing that fill:
// scale = max(viewW / imageW, viewH / imageH), centred. Everything outside the mapped rectangle is
// discarded before any recognition runs and is never stored or sent anywhere.

enum ScanGeometry {
    static let cardAspect: CGFloat = 63.0 / 88.0

    /// Largest card-shaped outline centred in `area`, with `inset` points of breathing room.
    static func guideRect(in area: CGRect, inset: CGFloat = 24) -> CGRect {
        let a = area.insetBy(dx: inset, dy: inset)
        guard a.width > 0, a.height > 0 else { return .zero }
        var w = a.width
        var h = w / cardAspect
        if h > a.height { h = a.height; w = h * cardAspect }
        return CGRect(x: a.midX - w / 2, y: a.midY - h / 2, width: w, height: h)
    }

    /// Maps a rectangle in preview coordinates into pixel coordinates of the upright photo.
    static func imageRect(guide: CGRect, preview: CGSize, image: CGSize, mirrored: Bool = false) -> CGRect {
        guard preview.width > 0, preview.height > 0, image.width > 0, image.height > 0 else { return .zero }
        let s = max(preview.width / image.width, preview.height / image.height)
        let ox = (preview.width - image.width * s) / 2
        let oy = (preview.height - image.height * s) / 2
        var x = (guide.minX - ox) / s
        let y = (guide.minY - oy) / s
        let w = guide.width / s, h = guide.height / s
        if mirrored { x = image.width - x - w }
        return CGRect(x: x, y: y, width: w, height: h).intersection(CGRect(origin: .zero, size: image))
    }

    /// Upright pixel image at scale 1 (UIImage orientation applied), optionally capped in size.
    static func upright(_ img: UIImage, maxSide: CGFloat? = nil) -> CGImage? {
        let px = CGSize(width: img.size.width * img.scale, height: img.size.height * img.scale)
        let k = maxSide.map { min(1, $0 / max(px.width, px.height)) } ?? 1
        if img.imageOrientation == .up, k == 1, let cg = img.cgImage { return cg }
        let size = CGSize(width: (px.width * k).rounded(), height: (px.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }

    /// Crops with a small margin so a slightly misaligned card edge isn't cut off.
    static func crop(_ cg: CGImage, to rect: CGRect, margin: CGFloat = 0.04) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        let r = rect.insetBy(dx: -rect.width * margin, dy: -rect.height * margin).intersection(bounds).integral
        guard r.width > 20, r.height > 20 else { return nil }
        return cg.cropping(to: r)
    }

    /// Looks for a card-shaped quadrilateral inside the crop and returns it perspective-corrected.
    /// Returns the crop unchanged (found = false) when no confident quad is found.
    static func detectCard(in cg: CGImage) -> (image: CGImage, found: Bool) {
        let req = VNDetectRectanglesRequest()
        req.minimumAspectRatio = 0.55
        req.maximumAspectRatio = 0.85
        req.minimumSize = 0.45
        req.minimumConfidence = 0.6
        req.maximumObservations = 1
        try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([req])
        guard let o = req.results?.first else { return (cg, false) }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        func p(_ v: CGPoint) -> CIVector { CIVector(x: v.x * W, y: v.y * H) }   // Vision: normalized, origin bottom-left (same as CI)
        let ci = CIImage(cgImage: cg)
        guard let f = CIFilter(name: "CIPerspectiveCorrection") else { return (cg, false) }
        f.setValue(ci, forKey: kCIInputImageKey)
        f.setValue(p(o.topLeft), forKey: "inputTopLeft")
        f.setValue(p(o.topRight), forKey: "inputTopRight")
        f.setValue(p(o.bottomLeft), forKey: "inputBottomLeft")
        f.setValue(p(o.bottomRight), forKey: "inputBottomRight")
        guard let out = f.outputImage, let corrected = ScanGeometry.ci.createCGImage(out, from: out.extent) else { return (cg, false) }
        // Keep portrait orientation for the recognisers.
        if corrected.width > corrected.height, let rotated = rotate90(corrected) { return (rotated, true) }
        return (corrected, true)
    }

    static let ci = CIContext()

    private static func rotate90(_ cg: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: cg).oriented(.right)
        return ScanGeometry.ci.createCGImage(ci, from: ci.extent)
    }
}

// MARK: - Signals read from the card

struct ScanSignals: Equatable {
    var lines: [String] = []
    var number: String?
    var total: String?
    var hp: Int?
    var suffix: String?          // ex, EX, GX, V, VMAX, VSTAR, LV.X, BREAK… (case preserved)
    var illustrator: String?
    var setCode: String?
    var category: String?        // "Trainer" or "Energy" when the card says so
    var hasJapanese = false
    var nameLine: String?

    static let suffixes = ["VMAX", "VSTAR", "V-UNION", "LV.X", "BREAK", "GX", "EX", "ex", "V", "δ", "☆"]

    /// "ピカチュウex" ends with the token "ex"; "Vortex" doesn't (a Latin letter precedes it).
    static func endsWithToken(_ line: String, _ suf: String) -> Bool {
        guard suf.count >= 2, line.hasSuffix(suf), line.count > suf.count else { return false }
        let before = line[line.index(line.endIndex, offsetBy: -suf.count - 1)]
        return !(before.isASCII && before.isLetter)
    }

    static func parse(_ lines: [String]) -> ScanSignals {
        var s = ScanSignals()
        s.lines = lines
        let text = lines.joined(separator: " ")
        s.hasJapanese = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
        if let m = text.range(of: #"([A-Z]{0,4}\d{1,3}[a-z]?)\s*/\s*([A-Z]{0,4}\d{1,3})"#, options: .regularExpression) {
            let p = text[m].split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count == 2 { s.number = p[0]; s.total = p[1] }
        } else if let m = text.range(of: #"\b(SWSH|SVP|SM|XY|BW|DP|HGSS|SV)\s?-?(\d{2,3})\b"#, options: .regularExpression) {
            s.number = text[m].replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        }
        if let m = text.range(of: #"(?:HP\s*(\d{2,3}))|(?:(\d{2,3})\s*HP)"#, options: [.regularExpression, .caseInsensitive]) {
            s.hp = Int(text[m].filter(\.isNumber))
        }
        if let m = text.range(of: #"Illus\.?\s*([A-Za-z][A-Za-z .'\-]{2,40})"#, options: .regularExpression) {
            s.illustrator = String(text[m]).replacingOccurrences(of: #"^Illus\.?\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        if let m = text.range(of: #"\b(SV|S|SM|XY|BW)\d{1,2}[a-zA-Z]?\b"#, options: .regularExpression) { s.setCode = String(text[m]) }
        let lower = text.lowercased()
        if lower.contains("trainer") || text.contains("トレーナーズ") || text.contains("サポート") || text.contains("グッズ") { s.category = "Trainer" }
        else if (lower.contains("basic") && lower.contains("energy")) || text.contains("基本") && text.contains("エネルギー") { s.category = "Energy" }
        // Name line: the first line with letters that isn't a stage/HP label.
        let skip = ["basic", "stage", "たね", "1進化", "2進化", "trainer", "hp", "pokémon", "pokemon", "evolves"]
        s.nameLine = lines.prefix(4).first { l in
            l.count >= 2 && l.rangeOfCharacter(from: .letters) != nil && !skip.contains { l.lowercased().hasPrefix($0) }
        }
        for line in lines.prefix(4) {
            let tokens = line.replacingOccurrences(of: "-", with: " - ").split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
            if let t = suffixes.first(where: { suf in tokens.contains(suf) || ScanSignals.endsWithToken(line, suf) }) { s.suffix = t; break }
        }
        return s
    }
}

/// Catalog facts for one candidate printing.
struct ScanFacts {
    var key: String
    var lang: CardLang
    var name: String
    var localId: String
    var setId: String
    var official: Int?
    var hp: Int?
    var illustrator: String?
    var category: String?
}

struct ScanScore {
    var score: Int
    var agreements: [String]
    var conflicts: [String]
}

enum ScanScorer {
    /// "064" == "64", "TG05" == "TG5", "SWSH139" == "139" only when the prefix is absent on one side.
    static func numbersEqual(_ a: String, _ b: String) -> Bool {
        func split(_ s: String) -> (String, Int?, String) {
            let u = s.uppercased().replacingOccurrences(of: " ", with: "")
            let prefix = String(u.prefix { $0.isLetter })
            let rest = u.dropFirst(prefix.count)
            let digits = String(rest.prefix { $0.isNumber })
            return (prefix, Int(digits), String(rest.dropFirst(digits.count)))
        }
        let x = split(a), y = split(b)
        guard let nx = x.1, let ny = y.1, nx == ny else { return false }
        if !x.0.isEmpty && !y.0.isEmpty && x.0 != y.0 { return false }
        return x.2 == y.2
    }

    static func suffixToken(of name: String) -> String? {
        let tokens = name.split(separator: " ").map(String.init)
        return ScanSignals.suffixes.first { suf in tokens.contains(suf) || ScanSignals.endsWithToken(name, suf) }
    }

    /// Weighs agreement and conflict between what was read and one candidate's catalog record.
    static func score(_ f: ScanFacts, _ s: ScanSignals) -> ScanScore {
        var score = 0
        var agree: [String] = []
        var conflict: [String] = []
        let text = normalize(s.lines.joined(separator: " "))
        var stem = f.name
        if let suf = suffixToken(of: f.name), stem.hasSuffix(suf) { stem = String(stem.dropLast(suf.count)) }
        let base = normalize(stem)
        if !base.isEmpty && text.contains(base) { score += 25; agree.append("Name \(f.name)") }
        if let n = s.number {
            if numbersEqual(f.localId, n) { score += 40; agree.append("Number \(n)") }
            else { score -= 35; conflict.append("Number reads \(n), card is \(f.localId)") }
        }
        if let t = s.total, let tn = Int(t.filter(\.isNumber)), let off = f.official {
            if tn == off { score += 20; agree.append("Set total /\(t)") }
            else { score -= 20; conflict.append("Set total reads /\(t), set has \(off)") }
        }
        if let hp = s.hp, let fh = f.hp {
            if hp == fh { score += 12; agree.append("HP \(hp)") } else { score -= 15; conflict.append("HP reads \(hp), card has \(fh)") }
        }
        if let ill = s.illustrator, let fi = f.illustrator, !fi.isEmpty {
            if normalize(fi).contains(normalize(ill)) || normalize(ill).contains(normalize(fi)) { score += 10; agree.append("Illustrator \(fi)") }
            else { score -= 8; conflict.append("Illustrator reads \(ill)") }
        }
        if let suf = s.suffix {
            let cardSuf = suffixToken(of: f.name)
            if cardSuf == suf { score += 10; agree.append("Suffix \(suf)") }
            else if let c = cardSuf { score -= 25; conflict.append("Suffix reads \(suf), card is \(c)") }
            else { score -= 15; conflict.append("Suffix reads \(suf), card has none") }
        }
        if s.hasJapanese == (f.lang == .ja) { score += 6 } else { score -= 20; conflict.append("Language looks \(s.hasJapanese ? "Japanese" : "English")") }
        if let code = s.setCode, code.caseInsensitiveCompare(f.setId) == .orderedSame { score += 15; agree.append("Set code \(code)") }
        if let c = s.category, let fc = f.category, c != fc { score -= 15; conflict.append("Reads as \(c), card is \(fc)") }
        return ScanScore(score: score, agreements: agree, conflicts: conflict)
    }

    /// Status from fixed, hand-set thresholds (not a calibrated probability); no percentages are shown.
    static func status(best: ScanScore?, runnerUp: ScanScore?, artworkStrong: Bool) -> ScanItemState {
        guard let best else { return .failed }
        let margin = best.score - (runnerUp?.score ?? 0)
        let anchored = best.agreements.contains { $0.hasPrefix("Number") } || artworkStrong
        if best.score >= 85 && best.conflicts.isEmpty && margin >= 15 && anchored { return .matched }
        if best.score >= 35 { return .needsReview }
        return .failed
    }
}
