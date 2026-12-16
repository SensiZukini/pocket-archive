import SwiftUI
import UIKit
import CoreImage

// MARK: - Print settings & geometry (all physical units in millimetres)

enum Paper: String, CaseIterable, Identifiable {
    case a4, letter, a3, tabloid
    var id: String { rawValue }
    var label: String {
        switch self {
        case .a4: return "A4 (210 × 297 mm)"
        case .letter: return "US Letter (8.5 × 11 in)"
        case .a3: return "A3 (297 × 420 mm)"
        case .tabloid: return "Tabloid (11 × 17 in)"
        }
    }
    var size: CGSize {
        switch self {
        case .a4: return CGSize(width: 210, height: 297)
        case .letter: return CGSize(width: 215.9, height: 279.4)
        case .a3: return CGSize(width: 297, height: 420)
        case .tabloid: return CGSize(width: 279.4, height: 431.8)
        }
    }
    /// The next paper size up in the same family, offered when a page doesn't fit at actual size.
    var larger: Paper? {
        switch self {
        case .a4: return .a3
        case .letter: return .tabloid
        case .a3, .tabloid: return nil
        }
    }
    static var everyday: [Paper] { [.a4, .letter] }
}

enum PrintMode: String, CaseIterable, Identifiable {
    case color, fadedMissing, grayscale, textOnly, checklist
    var id: String { rawValue }
    var label: String {
        switch self {
        case .color: return "Full-color card fronts"
        case .fadedMissing: return "Color owned, faded missing"
        case .grayscale: return "Grayscale"
        case .textOnly: return "Ink-saving text inserts"
        case .checklist: return "Checklist (binder order)"
        }
    }
}

enum PrintSelection: String, CaseIterable, Identifiable {
    case all, missing, owned
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "Full checklist (every pocket)"
        case .missing: return "Missing from collection only"
        case .owned: return "Owned only"
        }
    }
    var short: String { self == .all ? "All" : (self == .missing ? "Missing only" : "Owned only") }
}

/// What to do with a binder page whose layout doesn't fit on the paper at actual card size.
enum OversizeOption: String, CaseIterable, Identifiable {
    case largerPaper, tiled, scaledOverview
    var id: String { rawValue }
    var label: String {
        switch self {
        case .largerPaper: return "Use larger paper (A3 / Tabloid)"
        case .tiled: return "Split across sheets at actual size"
        case .scaledOverview: return "Scaled overview (not actual size)"
        }
    }
}

struct PrintSettings {
    var paper: Paper = .a4
    var cardW: Double = 63
    var cardH: Double = 88
    var gap: Double = 2
    var minMargin: Double = 4
    var mode: PrintMode = .fadedMissing
    var selection: PrintSelection = .all
    var keepPositions = true
    var labelName = true
    var labelNumber = true
    var labelSet = false
    var labelLang = true
    var labelVariant = true
    var ownershipMarker = true
    var cutGuides = true
    var pageNumbers = true
    var title = true
    var calibration = true
    var oversize: OversizeOption = .tiled
    /// Binder pages to print (0-based); nil prints the whole binder.
    var pages: Set<Int>? = nil
}

struct Geometry {
    let cols: Int
    let rows: Int
    let marginX: Double
    let marginY: Double
    let paper: CGSize
    var problems: [String] = []
    var warnings: [String] = []
    var ok: Bool { problems.isEmpty }

    /// How many actual-size inserts fit on a sheet, capped at the wanted layout. Never scales.
    static func compute(_ s: PrintSettings, wantCols: Int, wantRows: Int, paper: Paper? = nil) -> Geometry {
        let paperUsed = paper ?? s.paper
        let p = paperUsed.size
        func fit(_ space: Double, _ card: Double) -> Int {
            guard card > 0 else { return 0 }
            return max(0, Int(floor((space - 2 * s.minMargin + s.gap) / (card + s.gap))))
        }
        let cols = min(wantCols, fit(p.width, s.cardW))
        let rows = min(wantRows, fit(p.height, s.cardH))
        let mx = (p.width - Double(cols) * s.cardW - Double(max(0, cols - 1)) * s.gap) / 2
        let my = (p.height - Double(rows) * s.cardH - Double(max(0, rows - 1)) * s.gap) / 2
        var g = Geometry(cols: cols, rows: rows, marginX: mx, marginY: my, paper: p)
        if cols < 1 || rows < 1 {
            g.problems.append("A \(fmt(s.cardW)) × \(fmt(s.cardH)) mm insert doesn't fit on \(paperUsed.label) with \(fmt(s.minMargin)) mm margins. Reduce the minimum margin or gap; inserts are never shrunk.")
        }
        if g.ok && min(mx, my) < 5 {
            g.warnings.append("Smallest margin is \(fmt(min(mx, my))) mm. Many printers can't print closer than ~5 mm to the edge; check a test page.")
        }
        return g
    }

    var fitsWhole: Bool { ok }
}

func fmt(_ v: Double) -> String { String(format: v.rounded() == v ? "%.0f" : "%.1f", v) }

private let ptPerMM: CGFloat = 72.0 / 25.4

// MARK: - Sheet plan

struct PrintCell: Hashable {
    let ref: CardRef
    let variantKey: String?
    let owned: Bool
    /// The printing that fills an artwork pocket, when it differs from the one shown.
    let filledBy: CardRef?
}

/// One physical sheet of paper. A binder page becomes one sheet, or several tiles, or one scaled overview.
struct PrintSheet {
    var binderPage: Int
    var pageName: String
    var layout: (cols: Int, rows: Int)       // the binder page's layout
    var paper: Paper
    var cols: Int                            // pockets drawn on this sheet
    var rows: Int
    var cells: [PrintCell?]                  // row-major, cols × rows
    var scale: Double = 1                    // 1 = actual size
    var tile: (index: Int, count: Int, colRange: ClosedRange<Int>, rowRange: ClosedRange<Int>)? = nil
    var checklist: [(pocket: Int, cell: PrintCell)]? = nil

    var isActualSize: Bool { scale == 1 }
}

struct PagePlanner {
    /// Splits one binder page into sheets. Problems are explained, never silently shrunk.
    static func sheets(page index: Int, name: String, cols: Int, rows: Int, cells: [PrintCell?], settings s: PrintSettings) -> (sheets: [PrintSheet], notes: [String]) {
        let g = Geometry.compute(s, wantCols: cols, wantRows: rows)
        var notes: [String] = []
        if g.ok && g.cols >= cols && g.rows >= rows {
            return ([PrintSheet(binderPage: index, pageName: name, layout: (cols, rows), paper: s.paper, cols: cols, rows: rows, cells: cells)], [])
        }
        let label = "Page \(index + 1) (\(cols)×\(rows))"
        switch s.oversize {
        case .largerPaper:
            if let big = s.paper.larger {
                let gb = Geometry.compute(s, wantCols: cols, wantRows: rows, paper: big)
                if gb.ok && gb.cols >= cols && gb.rows >= rows {
                    notes.append("\(label) doesn't fit on \(s.paper.label) at actual size, so it prints on \(big.label).")
                    return ([PrintSheet(binderPage: index, pageName: name, layout: (cols, rows), paper: big, cols: cols, rows: rows, cells: cells)], notes)
                }
            }
            notes.append("\(label) doesn't fit even on the larger paper, so it is split across sheets at actual size.")
            return (tiles(index, name, cols, rows, cells, g, s), notes)
        case .tiled:
            guard g.ok else { return ([], g.problems) }
            let t = tiles(index, name, cols, rows, cells, g, s)
            notes.append("\(label) doesn't fit on \(s.paper.label) at actual size (\(g.cols)×\(g.rows) max), so it prints on \(t.count) sheets at actual size.")
            return (t, notes)
        case .scaledOverview:
            let p = s.paper.size
            let needW = Double(cols) * s.cardW + Double(cols - 1) * s.gap
            let needH = Double(rows) * s.cardH + Double(rows - 1) * s.gap
            let availH = p.height - 2 * s.minMargin - 24     // room for the overview banner
            let scale = min(1, (p.width - 2 * s.minMargin) / needW, availH / needH)
            notes.append("\(label) prints as a scaled overview at \(Int((scale * 100).rounded()))%. It is labelled NOT ACTUAL SIZE and won't fit binder pockets.")
            return ([PrintSheet(binderPage: index, pageName: name, layout: (cols, rows), paper: s.paper, cols: cols, rows: rows, cells: cells, scale: scale)], notes)
        }
    }

    private static func tiles(_ index: Int, _ name: String, _ cols: Int, _ rows: Int, _ cells: [PrintCell?], _ g: Geometry, _ s: PrintSettings) -> [PrintSheet] {
        let tc = max(1, g.cols), tr = max(1, g.rows)
        let colStarts = Array(stride(from: 0, to: cols, by: tc)), rowStarts = Array(stride(from: 0, to: rows, by: tr))
        let count = colStarts.count * rowStarts.count
        var out: [PrintSheet] = []
        var k = 0
        for r0 in rowStarts {
            for c0 in colStarts {
                let c1 = min(cols, c0 + tc), r1 = min(rows, r0 + tr)
                var sub: [PrintCell?] = []
                for r in r0..<r1 { for c in c0..<c1 { let i = r * cols + c; sub.append(i < cells.count ? cells[i] : nil) } }
                k += 1
                out.append(PrintSheet(binderPage: index, pageName: name, layout: (cols, rows), paper: s.paper, cols: c1 - c0, rows: r1 - r0, cells: sub,
                                      tile: (k, count, (c0 + 1)...c1, (r0 + 1)...r1)))
            }
        }
        return out
    }
}

// MARK: - Engine (same code renders the preview and the exported PDF)

struct PrintJob {
    let title: String
    let settings: PrintSettings
    var sheets: [PrintSheet]
    var notes: [String]
    var problems: [String] = []
    var images: [String: UIImage] = [:]
    var failedImages: Set<String> = []

    /// Builds sheets from the binder's saved arrangement: same pages, same layouts, same pockets.
    static func make(binder: Binder, settings s: PrintSettings, own: Ownership) -> PrintJob {
        let pages = binder.pages
        let slots = binder.slots
        let offsets = BinderLayout.offsets(pages)
        var sheets: [PrintSheet] = []
        var notes: [String] = []
        var problems: [String] = []
        let base = Geometry.compute(s, wantCols: 1, wantRows: 1)
        if !base.ok { problems += base.problems }
        var checklistRows: [(pocket: Int, cell: PrintCell)] = []
        for (pi, page) in pages.enumerated() {
            if let only = s.pages, !only.contains(pi) { continue }
            var cells: [PrintCell?] = []
            for i in 0..<page.capacity {
                let idx = offsets[pi] + i
                guard idx < slots.count, let r = slots[idx].ref else { cells.append(nil); continue }
                let slot = slots[idx]
                let fill = slot.satisfying(own)
                let cell = PrintCell(ref: r, variantKey: slot.variantKey, owned: fill != nil, filledBy: fill?.key == r.key ? nil : fill)
                switch s.selection {
                case .all: cells.append(cell)
                case .missing: cells.append(cell.owned ? nil : cell)
                case .owned: cells.append(cell.owned ? cell : nil)
                }
            }
            if s.mode == .checklist {
                for (i, c) in cells.enumerated() { if let c { checklistRows.append((pocket: offsets[pi] + i, cell: c)) } }
                continue
            }
            if !s.keepPositions {
                let packed = cells.compactMap { $0 }
                cells = packed.map { Optional($0) } + Array(repeating: nil, count: max(0, page.capacity - packed.count))
            }
            if s.selection != .all && cells.allSatisfy({ $0 == nil }) { continue }
            guard base.ok else { continue }
            let r = PagePlanner.sheets(page: pi, name: page.name, cols: page.columns, rows: page.rows, cells: cells, settings: s)
            sheets += r.sheets
            notes += r.notes
        }
        if s.mode == .checklist {
            let perList = 34
            for start in stride(from: 0, to: checklistRows.count, by: perList) {
                sheets.append(PrintSheet(binderPage: -1, pageName: "", layout: (1, 1), paper: s.paper, cols: 1, rows: 1, cells: [],
                                         checklist: Array(checklistRows[start..<min(checklistRows.count, start + perList)])))
            }
        }
        if sheets.isEmpty && problems.isEmpty { notes.append("Nothing to print with these options.") }
        return PrintJob(title: binder.name, settings: s, sheets: sheets, notes: notes, problems: problems)
    }

    var cardCount: Int { sheets.reduce(0) { $0 + $1.cells.compactMap { $0 }.count + ($1.checklist?.count ?? 0) } }
    var totalPages: Int { sheets.count + (settings.calibration ? 1 : 0) }
    var needsImages: Bool { settings.mode != .textOnly && settings.mode != .checklist }
    var ok: Bool { problems.isEmpty }

    func sizePt(_ paper: Paper) -> CGSize { CGSize(width: paper.size.width * ptPerMM, height: paper.size.height * ptPerMM) }
    func pageSize(_ index: Int) -> CGSize { index < sheets.count ? sizePt(sheets[index].paper) : sizePt(settings.paper) }

    func draw(page index: Int, in ctx: CGContext) {
        let size = pageSize(index)
        UIColor.white.setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        if index >= sheets.count { drawCalibration(ctx, size: size); return }
        let sheet = sheets[index]
        if let rows = sheet.checklist { drawChecklist(ctx, rows: rows, page: index, size: size); return }
        let s = settings
        let scale = CGFloat(sheet.scale)
        let cw = CGFloat(s.cardW) * ptPerMM * scale, ch = CGFloat(s.cardH) * ptPerMM * scale, gap = CGFloat(s.gap) * ptPerMM * scale
        let gridW = CGFloat(sheet.cols) * cw + CGFloat(max(0, sheet.cols - 1)) * gap
        let gridH = CGFloat(sheet.rows) * ch + CGFloat(max(0, sheet.rows - 1)) * gap
        let bannerH: CGFloat = sheet.isActualSize ? 0 : 24
        let x0 = (size.width - gridW) / 2
        let y0 = (size.height - gridH + bannerH) / 2
        let topRoom = y0 - bannerH

        if !sheet.isActualSize {
            // Explicit, unmissable label: a scaled overview must never be mistaken for inserts.
            let banner = CGRect(x: 20, y: max(8, y0 - bannerH - 6), width: size.width - 40, height: bannerH)
            ctx.setFillColor(UIColor(red: 0.85, green: 0.15, blue: 0.1, alpha: 1).cgColor)
            ctx.fill(banner)
            text("SCALED OVERVIEW — NOT ACTUAL SIZE (\(Int((sheet.scale * 100).rounded()))%). Do not cut for binder pockets.",
                 at: banner.insetBy(dx: 6, dy: 5), size: 10, color: .white, align: .center, bold: true)
        } else if s.title && topRoom >= 16 {
            text(header(sheet), at: CGRect(x: x0, y: max(4, topRoom / 2 - 8), width: gridW, height: 16), size: 8, color: .darkGray)
        }
        if s.pageNumbers && topRoom >= 14 {
            text("Sheet \(index + 1) of \(sheets.count) · print at 100% / Actual Size", at: CGRect(x: 0, y: size.height - max(10, topRoom / 2 + 4), width: size.width, height: 12), size: 7, color: .gray, align: .center)
        }
        for (i, cell) in sheet.cells.enumerated() {
            let c = i % max(1, sheet.cols), r = i / max(1, sheet.cols)
            let rect = CGRect(x: x0 + CGFloat(c) * (cw + gap), y: y0 + CGFloat(r) * (ch + gap), width: cw, height: ch)
            drawPocket(ctx, rect: rect, cell: cell, scale: scale)
        }
    }

    func header(_ sheet: PrintSheet) -> String {
        var parts = [title]
        parts.append(sheet.pageName.isEmpty ? "Binder page \(sheet.binderPage + 1)" : "Page \(sheet.binderPage + 1): \(sheet.pageName)")
        parts.append("\(sheet.layout.cols)×\(sheet.layout.rows)")
        if let t = sheet.tile {
            parts.append("tile \(t.index) of \(t.count): columns \(t.colRange.lowerBound)–\(t.colRange.upperBound), rows \(t.rowRange.lowerBound)–\(t.rowRange.upperBound)")
        }
        parts.append("actual size \(fmt(settings.cardW))×\(fmt(settings.cardH)) mm")
        parts.append(settings.selection.short)
        return parts.joined(separator: " · ")
    }

    private func drawPocket(_ ctx: CGContext, rect: CGRect, cell: PrintCell?, scale: CGFloat) {
        let s = settings
        if s.cutGuides {
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 0.6, alpha: 1).cgColor)
            ctx.setLineWidth(0.4)
            ctx.setLineDash(phase: 0, lengths: [3, 2])
            ctx.stroke(rect)
            ctx.restoreGState()
        }
        guard let cell else { return }
        let ref = cell.ref
        let name = CardNames.display(ref)
        let number = CatalogCorrections.printedNumber(ref.key) ?? ref.localId
        let inner = rect.insetBy(dx: 1.5 * scale, dy: 1.5 * scale)
        var drewImage = false
        if needsImages, let img = images[ref.key] {
            let fitted = aspectFit(img.size, in: inner)
            let faded = s.mode == .fadedMissing && !cell.owned
            let gray = s.mode == .grayscale || faded
            let source = gray ? (grayscale(img) ?? img) : img
            source.draw(in: fitted, blendMode: .normal, alpha: faded ? 0.35 : 1)
            drewImage = true
        }
        let f = max(0.6, scale)
        if !drewImage {
            ctx.setFillColor(UIColor(white: 0.97, alpha: 1).cgColor)
            ctx.fill(inner)
            text(name.primary, at: CGRect(x: inner.minX + 6, y: inner.midY - 44 * f, width: inner.width - 12, height: 30 * f), size: 12 * f, color: .black, align: .center, bold: true)
            if let jp = name.secondary {
                text(jp, at: CGRect(x: inner.minX + 6, y: inner.midY - 16 * f, width: inner.width - 12, height: 14 * f), size: 8 * f, color: .darkGray, align: .center)
            }
            text("\(ref.setName ?? ref.setId)\n\(number) · \(ref.lang.label)", at: CGRect(x: inner.minX + 6, y: inner.midY + 2, width: inner.width - 12, height: 26 * f), size: 8 * f, color: .darkGray, align: .center)
            if let v = cell.variantKey {
                text(VariantLabel.describe(v), at: CGRect(x: inner.minX + 6, y: inner.midY + 28 * f, width: inner.width - 12, height: 12 * f), size: 7 * f, color: .black, align: .center, bold: true)
            }
            if needsImages {
                // A missing image is a catalog gap; it says nothing about whether you own the card.
                let why = failedImages.contains(ref.key) ? "Image didn't download" : "No card image available"
                text(why, at: CGRect(x: inner.minX, y: inner.maxY - 28 * f, width: inner.width, height: 10 * f), size: 6 * f, color: .darkGray, align: .center)
            }
        }
        var parts: [String] = []
        if s.labelName && drewImage { parts.append(name.primary) }
        if s.labelNumber { parts.append(number) }
        if s.labelSet, let n = ref.setName { parts.append(n) }
        if s.labelLang { parts.append(ref.lang.short) }
        if s.labelVariant, drewImage, let v = cell.variantKey { parts.append(VariantLabel.describe(v)) }
        if s.ownershipMarker { parts.append(cell.owned ? "✓ in collection" : "○ not in collection") }
        if !parts.isEmpty {
            let strip = CGRect(x: inner.minX + 3, y: inner.maxY - 13 * f, width: inner.width - 6, height: 11 * f)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: strip, cornerRadius: 3).cgPath)
            ctx.fillPath()
            text(parts.joined(separator: " · "), at: strip.insetBy(dx: 2, dy: 1.5), size: 6 * f, color: .black, align: .center)
        }
    }

    private func drawChecklist(_ ctx: CGContext, rows: [(pocket: Int, cell: PrintCell)], page: Int, size: CGSize) {
        let left: CGFloat = 40
        var y: CGFloat = 56
        text("\(title) — checklist (\(settings.selection.short)) · sheet \(page + 1) of \(sheets.count)", at: CGRect(x: left, y: 24, width: size.width - 80, height: 18), size: 12, color: .black, bold: true)
        for row in rows {
            let ref = row.cell.ref
            let name = CardNames.display(ref)
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineWidth(0.8)
            let box = CGRect(x: left, y: y + 3, width: 10, height: 10)
            ctx.stroke(box)
            if row.cell.owned { text("✓", at: box.insetBy(dx: -1, dy: -2), size: 10, color: .black, align: .center) }
            text("#\(row.pocket + 1)", at: CGRect(x: left + 16, y: y, width: 34, height: 16), size: 8, color: .gray)
            text(name.secondary.map { "\(name.primary) (\($0))" } ?? name.primary, at: CGRect(x: left + 50, y: y, width: 220, height: 16), size: 10, color: .black)
            let variant = row.cell.variantKey.map { " · " + VariantLabel.describe($0) } ?? ""
            text("\(ref.lang.short) · \(ref.setName ?? ref.setId) · \(CatalogCorrections.printedNumber(ref.key) ?? ref.localId)\(variant)",
                 at: CGRect(x: left + 275, y: y, width: size.width - left - 310, height: 16), size: 8, color: .darkGray)
            y += 21
        }
    }

    private func drawCalibration(_ ctx: CGContext, size: CGSize) {
        text("Calibration page", at: CGRect(x: 40, y: 40, width: size.width - 80, height: 20), size: 14, color: .black, bold: true)
        text("Print at 100% / Actual Size (turn off \"Fit to page\" or \"Scale to fit\"). The square below must measure exactly 50 × 50 mm and the card outline \(fmt(settings.cardW)) × \(fmt(settings.cardH)) mm. If it doesn't, your print dialog is scaling the PDF.",
             at: CGRect(x: 40, y: 64, width: size.width - 80, height: 50), size: 9, color: .darkGray)
        let sq = CGRect(x: 40, y: 130, width: 50 * ptPerMM, height: 50 * ptPerMM)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(0.6)
        ctx.stroke(sq)
        text("50 mm", at: CGRect(x: sq.minX, y: sq.maxY + 4, width: sq.width, height: 12), size: 8, color: .black, align: .center)
        let card = CGRect(x: sq.maxX + 30, y: 130, width: CGFloat(settings.cardW) * ptPerMM, height: CGFloat(settings.cardH) * ptPerMM)
        ctx.stroke(card)
        text("\(fmt(settings.cardW)) × \(fmt(settings.cardH)) mm", at: CGRect(x: card.minX, y: card.maxY + 4, width: card.width, height: 12), size: 8, color: .black, align: .center)
        let y0 = card.maxY + 40
        for mm in 0...100 {
            let x = 40 + CGFloat(mm) * ptPerMM
            let h: CGFloat = mm % 10 == 0 ? 10 : (mm % 5 == 0 ? 6 : 3)
            ctx.move(to: CGPoint(x: x, y: y0)); ctx.addLine(to: CGPoint(x: x, y: y0 + h))
            if mm % 10 == 0 { text("\(mm / 10)", at: CGRect(x: x - 6, y: y0 + 11, width: 12, height: 10), size: 6, color: .black, align: .center) }
        }
        ctx.strokePath()
        text("cm", at: CGRect(x: 40 + 102 * ptPerMM, y: y0, width: 30, height: 10), size: 7, color: .black)
        let summary = ([
            "Paper \(settings.paper.label) · insert \(fmt(settings.cardW))×\(fmt(settings.cardH)) mm · gap \(fmt(settings.gap)) mm.",
            "\(cardCount) cards on \(sheets.count) sheets · \(settings.selection.label) · \(failedImages.count) images unavailable.",
            "✓ = in your collection · ○ = not in your collection. \"No card image available\" means the catalog has no image for that printing; it is not about ownership."
        ] + notes).joined(separator: "\n")
        text(summary, at: CGRect(x: 40, y: y0 + 40, width: size.width - 80, height: 200), size: 8, color: .darkGray)
    }

    private func aspectFit(_ img: CGSize, in r: CGRect) -> CGRect {
        guard img.width > 0, img.height > 0 else { return r }
        let scale = min(r.width / img.width, r.height / img.height)
        let w = img.width * scale, h = img.height * scale
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    private func grayscale(_ img: UIImage) -> UIImage? {
        guard let ci = CIImage(image: img) else { return nil }
        let f = CIFilter(name: "CIColorControls")
        f?.setValue(ci, forKey: kCIInputImageKey)
        f?.setValue(0, forKey: kCIInputSaturationKey)
        guard let out = f?.outputImage, let cg = PrintJob.ciContext.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static let ciContext = CIContext()

    private func text(_ s: String, at r: CGRect, size: CGFloat, color: UIColor, align: NSTextAlignment = .left, bold: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size),
            .foregroundColor: color,
            .paragraphStyle: p
        ]
        (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs, context: nil)
    }

    /// Downloads high-resolution card images (bounded concurrency) and reports progress.
    mutating func loadImages(sheetRange: Range<Int>? = nil, progress: @escaping (Double) -> Void) async {
        guard needsImages else { return }
        let range = sheetRange ?? 0..<sheets.count
        let refs = Array(Set(sheets[range].flatMap { $0.cells.compactMap { $0?.ref } }))
        let hasSource = Set(refs.filter { ImageResolver.url(key: $0.key, base: $0.image, quality: .high) != nil }.map(\.key))
        var done = 0
        var loaded = images
        var failed: Set<String> = []
        let total = refs.count
        for start in stride(from: 0, to: total, by: 6) {
            if Task.isCancelled { break }
            let batch = Array(refs[start..<min(total, start + 6)])
            let results: [(String, UIImage?)] = await withTaskGroup(of: (String, UIImage?).self) { group in
                for r in batch {
                    group.addTask {
                        guard let url = ImageResolver.url(key: r.key, base: r.image, quality: .high) else { return (r.key, nil) }
                        guard let result = try? await URLSession.shared.data(from: url),
                              (result.1 as? HTTPURLResponse)?.statusCode == 200,
                              let img = UIImage(data: result.0) else { return (r.key, nil) }
                        return (r.key, img)
                    }
                }
                var out: [(String, UIImage?)] = []
                for await item in group { out.append(item) }
                return out
            }
            for (key, img) in results {
                if let img { loaded[key] = img } else if hasSource.contains(key) { failed.insert(key) }
                done += 1
            }
            let fraction = Double(done) / Double(max(1, total))
            await MainActor.run { progress(fraction) }
        }
        images = loaded
        failedImages = failed
    }

    func renderPDF(to url: URL) throws {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Pocket Archive"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: sizePt(settings.paper)), format: format)
        try renderer.writePDF(to: url) { c in
            for i in 0..<totalPages {
                c.beginPage(withBounds: CGRect(origin: .zero, size: pageSize(i)), pageInfo: [:])
                draw(page: i, in: c.cgContext)
            }
        }
    }

    func previewImage(page: Int) -> UIImage {
        let r = UIGraphicsImageRenderer(size: pageSize(page))
        return r.image { c in draw(page: page, in: c.cgContext) }
    }
}

// MARK: - UI

struct BinderPrintSheet: View {
    let binder: Binder
    let own: Ownership
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app
    @State private var s = PrintSettings()
    @State private var appliedDefaults = false
    @State private var preview: UIImage?
    @State private var previewPage = 0
    @State private var progress: Double?
    @State private var output: URL?
    @State private var error: String?
    @State private var job: Task<Void, Never>?
    @State private var allPages = true
    @State private var chosen: Set<Int> = []

    var body: some View {
        let draft = PrintJob.make(binder: binder, settings: s, own: own)
        let pages = binder.pages
        NavigationStack {
            Form {
                Section("Paper & insert size") {
                    Picker("Paper", selection: $s.paper) { ForEach(Paper.allCases) { Text($0.label).tag($0) } }
                    Stepper("Insert width \(fmt(s.cardW)) mm", value: $s.cardW, in: 55...80, step: 0.5)
                    Stepper("Insert height \(fmt(s.cardH)) mm", value: $s.cardH, in: 80...100, step: 0.5)
                    Stepper("Gap \(fmt(s.gap)) mm", value: $s.gap, in: 0...8, step: 0.5)
                    Stepper("Minimum margin \(fmt(s.minMargin)) mm", value: $s.minMargin, in: 3...20, step: 0.5)
                    Text("Inserts always print at the size above. If a page layout doesn't fit, choose what happens below.").font(.footnote).foregroundStyle(.secondary)
                    Picker("Page too big for the paper", selection: $s.oversize) { ForEach(OversizeOption.allCases) { Text($0.label).tag($0) } }
                }
                Section("Pages") {
                    Toggle("Whole binder (\(pages.count) pages)", isOn: $allPages)
                    if !allPages {
                        ForEach(pages.indices, id: \.self) { p in
                            Button {
                                if chosen.contains(p) { chosen.remove(p) } else { chosen.insert(p) }
                            } label: {
                                HStack {
                                    Text(pages[p].name.isEmpty ? "Page \(p + 1)" : "\(p + 1). \(pages[p].name)")
                                    Text(pages[p].layoutLabel).foregroundStyle(.secondary)
                                    Spacer()
                                    Image(systemName: chosen.contains(p) ? "checkmark.circle.fill" : "circle")
                                }
                            }
                            .accessibilityAddTraits(chosen.contains(p) ? .isSelected : [])
                        }
                    }
                }
                Section("Content") {
                    Picker("Style", selection: $s.mode) { ForEach(PrintMode.allCases) { Text($0.label).tag($0) } }
                    Picker("Cards", selection: $s.selection) { ForEach(PrintSelection.allCases) { Text($0.label).tag($0) } }
                    if s.selection != .all && s.mode != .checklist {
                        Picker("Placement", selection: $s.keepPositions) {
                            Text("Keep original pockets").tag(true)
                            Text("Pack together on each page").tag(false)
                        }
                    }
                }
                if s.mode != .checklist {
                    Section("Labels (printed inside each cutout)") {
                        Toggle("Name (English first)", isOn: $s.labelName)
                        Toggle("Collector number", isOn: $s.labelNumber)
                        Toggle("Set name", isOn: $s.labelSet)
                        Toggle("Language", isOn: $s.labelLang)
                        Toggle("Variant (finish, stamp, edition)", isOn: $s.labelVariant)
                        Toggle("In collection / not in collection marker", isOn: $s.ownershipMarker)
                        Toggle("Cut guides", isOn: $s.cutGuides)
                        Toggle("Header & sheet numbers (if margin allows)", isOn: $s.title)
                    }
                }
                Section { Toggle("Add calibration page (ruler + 50 mm square)", isOn: $s.calibration) }

                Section("Summary") {
                    ForEach(draft.problems, id: \.self) { Label($0, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                    ForEach(draft.notes, id: \.self) { Label($0, systemImage: "info.circle").foregroundStyle(.orange) }
                    Text("\(draft.cardCount) cards on \(draft.sheets.count) sheet(s)\(s.calibration ? " + calibration" : "") · matches the binder's saved pages and pockets")
                    Text("Print at 100% / Actual Size. Turn off \"Fit to page\". Check the calibration square before cutting.").font(.footnote).foregroundStyle(.secondary)
                }

                Section("Preview") {
                    if draft.totalPages > 1 {
                        Stepper("Sheet \(min(previewPage, draft.totalPages - 1) + 1) of \(draft.totalPages)", value: $previewPage, in: 0...max(0, draft.totalPages - 1))
                    }
                    if let preview {
                        Image(uiImage: preview).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 420)
                            .border(Color.gray.opacity(0.4))
                            .accessibilityLabel("Preview of sheet \(previewPage + 1)")
                    }
                    Button("Refresh preview") { Task { await makePreview() } }.disabled(!draft.ok || draft.sheets.isEmpty)
                }

                Section {
                    if let progress {
                        ProgressView(value: progress) { Text("Downloading card images… \(Int(progress * 100))%") }
                        Button("Cancel", role: .destructive) { job?.cancel(); self.progress = nil }
                    } else {
                        Button { generate() } label: { Label("Generate PDF", systemImage: "doc.richtext") }
                            .disabled(!draft.ok || draft.sheets.isEmpty)
                    }
                    if let output {
                        ShareLink(item: output) { Label("Save or share \(output.lastPathComponent)", systemImage: "square.and.arrow.up") }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Print binder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .onChange(of: allPages) { _, v in s.pages = v ? nil : chosen }
            .onChange(of: chosen) { _, v in if !allPages { s.pages = v } }
            .onChange(of: previewPage) { _, _ in Task { await makePreview() } }
            .task {
                if !appliedDefaults {
                    appliedDefaults = true
                    s.paper = app.settings.paper == .letter ? .letter : .a4
                }
                await makePreview()
            }
        }
    }

    private func makePreview() async {
        var full = PrintJob.make(binder: binder, settings: s, own: own)
        guard full.ok else { preview = nil; return }
        let p = min(previewPage, max(0, full.totalPages - 1))
        if p < full.sheets.count { await full.loadImages(sheetRange: p..<(p + 1)) { _ in } }
        preview = full.previewImage(page: p)
    }

    private func generate() {
        error = nil
        output = nil
        progress = 0
        let settings = s
        job = Task {
            var j = PrintJob.make(binder: binder, settings: settings, own: own)
            await j.loadImages { p in progress = p }
            if Task.isCancelled { progress = nil; return }
            let safe = binder.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) binder.pdf")
            do {
                try j.renderPDF(to: url)
                output = url
                if !j.failedImages.isEmpty {
                    error = "\(j.failedImages.count) card image(s) couldn't be downloaded; those pockets use text inserts marked \"Image didn't download\"."
                }
            } catch {
                self.error = "Couldn't write the PDF: \(error.localizedDescription)"
            }
            progress = nil
        }
    }
}
