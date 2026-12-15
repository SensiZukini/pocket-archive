import SwiftUI
import UIKit
import CoreImage

// MARK: - Print settings & geometry (all physical units in millimetres)

enum Paper: String, CaseIterable, Identifiable {
    case a4, letter
    var id: String { rawValue }
    var label: String { self == .a4 ? "A4 (210 × 297 mm)" : "US Letter (215.9 × 279.4 mm)" }
    var size: CGSize { self == .a4 ? CGSize(width: 210, height: 297) : CGSize(width: 215.9, height: 279.4) }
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
    var label: String { rawValue.capitalized }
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
    var ownershipMarker = true
    var cutGuides = true
    var pageNumbers = true
    var title = true
    var calibration = true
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

    static func compute(_ s: PrintSettings, wantCols: Int, wantRows: Int) -> Geometry {
        let p = s.paper.size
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
            g.problems.append("A \(fmt(s.cardW)) × \(fmt(s.cardH)) mm insert doesn't fit on \(s.paper.label) with \(fmt(s.minMargin)) mm margins. Reduce the minimum margin or gap; inserts are never shrunk.")
        }
        if cols < wantCols || rows < wantRows {
            g.warnings.append("The binder's \(wantCols)×\(wantRows) layout can't fit on one sheet at actual card size, so pockets print \(cols)×\(rows) per sheet in binder order.")
        }
        if g.ok && min(mx, my) < 5 {
            g.warnings.append("Smallest margin is \(fmt(min(mx, my))) mm. Many printers can't print closer than ~5 mm to the edge; check a test page.")
        }
        return g
    }
}

func fmt(_ v: Double) -> String { String(format: v.rounded() == v ? "%.0f" : "%.1f", v) }

private let ptPerMM: CGFloat = 72.0 / 25.4

// MARK: - Engine (same code renders the preview and the exported PDF)

struct PrintJob {
    let title: String
    let settings: PrintSettings
    let geometry: Geometry
    /// Pocket contents per printed page, in order. nil = blank pocket kept in place.
    let pages: [[CardRef?]]
    let owned: Set<String>
    var images: [String: UIImage] = [:]
    var failedImages: Set<String> = []

    static func make(binder: Binder, settings: PrintSettings, own: Ownership) -> PrintJob {
        let g = Geometry.compute(settings, wantCols: binder.columns, wantRows: binder.rows)
        let per = max(1, g.cols * g.rows)
        let ownedKeys = Set(binder.slots.compactMap(\.ref).map(\.key).filter { own.owns($0) })
        var refs: [CardRef?] = binder.slots.map(\.ref)
        switch settings.selection {
        case .all: break
        case .missing: refs = refs.map { r in r.flatMap { ownedKeys.contains($0.key) ? nil : $0 } }
        case .owned: refs = refs.map { r in r.flatMap { ownedKeys.contains($0.key) ? $0 : nil } }
        }
        if !settings.keepPositions || settings.mode == .checklist { refs = refs.filter { $0 != nil } }
        while let last = refs.last, last == nil { refs.removeLast() }
        var pages: [[CardRef?]] = []
        if settings.mode == .checklist {
            let perList = 34
            pages = stride(from: 0, to: refs.count, by: perList).map { Array(refs[$0..<min(refs.count, $0 + perList)]) }
        } else {
            pages = stride(from: 0, to: refs.count, by: per).map { Array(refs[$0..<min(refs.count, $0 + per)]) }
        }
        if pages.isEmpty { pages = [[]] }
        return PrintJob(title: binder.name, settings: settings, geometry: g, pages: pages, owned: ownedKeys)
    }

    var cardCount: Int { pages.flatMap { $0 }.compactMap { $0 }.count }
    var totalPages: Int { pages.count + (settings.calibration ? 1 : 0) }
    var pageSizePt: CGSize { CGSize(width: geometry.paper.width * ptPerMM, height: geometry.paper.height * ptPerMM) }
    var needsImages: Bool { settings.mode != .textOnly && settings.mode != .checklist }

    func draw(page index: Int, in ctx: CGContext) {
        let size = pageSizePt
        UIColor.white.setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        if index >= pages.count { drawCalibration(ctx, size: size); return }
        let s = settings
        let g = geometry
        let marginTopPt = CGFloat(g.marginY) * ptPerMM

        if s.title && marginTopPt >= 18 {
            let t = "\(title) — \(s.selection.label) · \(s.mode.label)"
            text(t, at: CGRect(x: CGFloat(g.marginX) * ptPerMM, y: max(6, marginTopPt / 2 - 6), width: size.width - CGFloat(g.marginX) * 2 * ptPerMM, height: 14), size: 8, color: .darkGray)
        }
        if s.pageNumbers && marginTopPt >= 14 {
            text("Page \(index + 1) of \(pages.count)", at: CGRect(x: 0, y: size.height - marginTopPt / 2 - 5, width: size.width, height: 12), size: 7, color: .gray, align: .center)
        }

        if s.mode == .checklist { drawChecklist(ctx, page: index, size: size); return }

        let cw = CGFloat(s.cardW) * ptPerMM, ch = CGFloat(s.cardH) * ptPerMM, gap = CGFloat(s.gap) * ptPerMM
        for (i, ref) in pages[index].enumerated() {
            let c = i % g.cols, r = i / g.cols
            let rect = CGRect(x: CGFloat(g.marginX) * ptPerMM + CGFloat(c) * (cw + gap),
                              y: CGFloat(g.marginY) * ptPerMM + CGFloat(r) * (ch + gap), width: cw, height: ch)
            drawPocket(ctx, rect: rect, ref: ref)
        }
    }

    private func drawPocket(_ ctx: CGContext, rect: CGRect, ref: CardRef?) {
        let s = settings
        if s.cutGuides {
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 0.6, alpha: 1).cgColor)
            ctx.setLineWidth(0.4)
            ctx.setLineDash(phase: 0, lengths: [3, 2])
            ctx.stroke(rect)
            ctx.restoreGState()
        }
        guard let ref else { return }
        let isOwned = owned.contains(ref.key)
        let inner = rect.insetBy(dx: 1.5, dy: 1.5)
        var drewImage = false
        if needsImages, let img = images[ref.key] {
            let fitted = aspectFit(img.size, in: inner)
            let faded = s.mode == .fadedMissing && !isOwned
            let gray = s.mode == .grayscale || faded
            let source = gray ? (grayscale(img) ?? img) : img
            source.draw(in: fitted, blendMode: .normal, alpha: faded ? 0.35 : 1)
            drewImage = true
        }
        if !drewImage {
            // Text insert (chosen mode, or a clearly marked fallback when the image failed).
            ctx.setFillColor(UIColor(white: 0.97, alpha: 1).cgColor)
            ctx.fill(inner)
            text(ref.name, at: CGRect(x: inner.minX + 6, y: inner.midY - 40, width: inner.width - 12, height: 40), size: 12, color: .black, align: .center, bold: true)
            text("\(ref.setName ?? ref.setId)\n\(ref.localId) · \(ref.lang.label)", at: CGRect(x: inner.minX + 6, y: inner.midY + 4, width: inner.width - 12, height: 36), size: 8, color: .darkGray, align: .center)
            if needsImages && failedImages.contains(ref.key) {
                text("image unavailable", at: CGRect(x: inner.minX, y: inner.maxY - 16, width: inner.width, height: 10), size: 6, color: .red, align: .center)
            }
        }
        // Label strip inside the cutout.
        var parts: [String] = []
        if s.labelName && drewImage { parts.append(ref.name) }
        if s.labelNumber { parts.append(ref.localId) }
        if s.labelSet, let n = ref.setName { parts.append(n) }
        if s.labelLang { parts.append(ref.lang.short) }
        if s.ownershipMarker { parts.append(isOwned ? "✓ owned" : "○ need") }
        if !parts.isEmpty && (drewImage || s.ownershipMarker) {
            let strip = CGRect(x: inner.minX + 3, y: inner.maxY - 13, width: inner.width - 6, height: 11)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.88).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: strip, cornerRadius: 3).cgPath)
            ctx.fillPath()
            text(parts.joined(separator: " · "), at: strip.insetBy(dx: 2, dy: 1.5), size: 6, color: .black, align: .center)
        }
    }

    private func drawChecklist(_ ctx: CGContext, page: Int, size: CGSize) {
        let left: CGFloat = 40
        var y: CGFloat = 48
        text("\(title) checklist", at: CGRect(x: left, y: y - 26, width: size.width - 80, height: 18), size: 13, color: .black, bold: true)
        for ref in pages[page].compactMap({ $0 }) {
            let isOwned = owned.contains(ref.key)
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineWidth(0.8)
            let box = CGRect(x: left, y: y + 3, width: 10, height: 10)
            ctx.stroke(box)
            if isOwned { text("✓", at: box.insetBy(dx: -1, dy: -2), size: 10, color: .black, align: .center) }
            text("\(ref.name)", at: CGRect(x: left + 18, y: y, width: 220, height: 16), size: 10, color: .black)
            text("\(ref.lang.short) · \(ref.setName ?? ref.setId) · \(ref.localId)", at: CGRect(x: left + 240, y: y, width: size.width - left - 280, height: 16), size: 9, color: .darkGray)
            y += 21
        }
    }

    private func drawCalibration(_ ctx: CGContext, size: CGSize) {
        text("Calibration page", at: CGRect(x: 40, y: 40, width: size.width - 80, height: 20), size: 14, color: .black, bold: true)
        text("Print at 100% / Actual Size (turn off \"Fit to page\"). The square below must measure exactly 50 × 50 mm and the card outline 63 × 88 mm.",
             at: CGRect(x: 40, y: 64, width: size.width - 80, height: 40), size: 9, color: .darkGray)
        let sq = CGRect(x: 40, y: 120, width: 50 * ptPerMM, height: 50 * ptPerMM)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(0.6)
        ctx.stroke(sq)
        text("50 mm", at: CGRect(x: sq.minX, y: sq.maxY + 4, width: sq.width, height: 12), size: 8, color: .black, align: .center)
        let card = CGRect(x: sq.maxX + 30, y: 120, width: CGFloat(settings.cardW) * ptPerMM, height: CGFloat(settings.cardH) * ptPerMM)
        ctx.stroke(card)
        text("\(fmt(settings.cardW)) × \(fmt(settings.cardH)) mm", at: CGRect(x: card.minX, y: card.maxY + 4, width: card.width, height: 12), size: 8, color: .black, align: .center)
        // 100 mm ruler with millimetre ticks
        let y0 = card.maxY + 40
        for mm in 0...100 {
            let x = 40 + CGFloat(mm) * ptPerMM
            let h: CGFloat = mm % 10 == 0 ? 10 : (mm % 5 == 0 ? 6 : 3)
            ctx.move(to: CGPoint(x: x, y: y0)); ctx.addLine(to: CGPoint(x: x, y: y0 + h))
            if mm % 10 == 0 { text("\(mm / 10)", at: CGRect(x: x - 6, y: y0 + 11, width: 12, height: 10), size: 6, color: .black, align: .center) }
        }
        ctx.strokePath()
        text("cm", at: CGRect(x: 40 + 102 * ptPerMM, y: y0, width: 30, height: 10), size: 7, color: .black)
        let g = geometry
        let summary = """
        Paper \(settings.paper.label) · \(g.cols)×\(g.rows) pockets per sheet · insert \(fmt(settings.cardW))×\(fmt(settings.cardH)) mm · gap \(fmt(settings.gap)) mm · margins \(fmt(g.marginX)) mm sides, \(fmt(g.marginY)) mm top/bottom.
        \(cardCount) cards on \(pages.count) sheets · \(settings.selection.label) · \(settings.keepPositions ? "original pocket positions kept" : "packed") · \(failedImages.count) images unavailable.
        """
        text(summary, at: CGRect(x: 40, y: y0 + 40, width: size.width - 80, height: 60), size: 8, color: .darkGray)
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
    mutating func loadImages(progress: @escaping (Double) -> Void) async {
        guard needsImages else { return }
        let refs = Array(Set(pages.flatMap { $0 }.compactMap { $0 }))
        var done = 0
        var loaded: [String: UIImage] = [:]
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
                if let img { loaded[key] = img } else { failed.insert(key) }
                done += 1
            }
            let fraction = Double(done) / Double(max(1, total))
            await MainActor.run { progress(fraction) }
        }
        images = loaded
        failedImages = failed
    }

    func renderPDF(to url: URL) throws {
        let bounds = CGRect(origin: .zero, size: pageSizePt)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Pocket Archive"]
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)
        try renderer.writePDF(to: url) { c in
            for i in 0..<totalPages {
                c.beginPage()
                draw(page: i, in: c.cgContext)
            }
        }
    }

    func previewImage(page: Int) -> UIImage {
        let r = UIGraphicsImageRenderer(size: pageSizePt)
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
    @State private var progress: Double?
    @State private var output: URL?
    @State private var error: String?
    @State private var job: Task<Void, Never>?

    var body: some View {
        let draft = PrintJob.make(binder: binder, settings: s, own: own)
        let g = draft.geometry
        NavigationStack {
            Form {
                Section("Paper & insert size") {
                    Picker("Paper", selection: $s.paper) { ForEach(Paper.allCases) { Text($0.label).tag($0) } }
                    Stepper("Insert width \(fmt(s.cardW)) mm", value: $s.cardW, in: 55...80, step: 0.5)
                    Stepper("Insert height \(fmt(s.cardH)) mm", value: $s.cardH, in: 80...100, step: 0.5)
                    Stepper("Gap \(fmt(s.gap)) mm", value: $s.gap, in: 0...8, step: 0.5)
                    Stepper("Minimum margin \(fmt(s.minMargin)) mm", value: $s.minMargin, in: 3...20, step: 0.5)
                }
                Section("Content") {
                    Picker("Style", selection: $s.mode) { ForEach(PrintMode.allCases) { Text($0.label).tag($0) } }
                    Picker("Cards", selection: $s.selection) { ForEach(PrintSelection.allCases) { Text($0.label).tag($0) } }
                    if s.selection != .all && s.mode != .checklist {
                        Picker("Placement", selection: $s.keepPositions) {
                            Text("Keep original pockets").tag(true)
                            Text("Pack together").tag(false)
                        }
                    }
                }
                if s.mode != .checklist {
                    Section("Labels (printed inside each cutout)") {
                        Toggle("Name", isOn: $s.labelName)
                        Toggle("Collector number", isOn: $s.labelNumber)
                        Toggle("Set name", isOn: $s.labelSet)
                        Toggle("Language", isOn: $s.labelLang)
                        Toggle("Owned / need marker", isOn: $s.ownershipMarker)
                        Toggle("Cut guides", isOn: $s.cutGuides)
                        Toggle("Title & page numbers (if margin allows)", isOn: $s.title)
                    }
                }
                Section { Toggle("Add calibration page (ruler + 50 mm square)", isOn: $s.calibration) }

                Section("Summary") {
                    if !g.ok {
                        ForEach(g.problems, id: \.self) { Label($0, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                    }
                    ForEach(g.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    Text("\(s.paper.label), portrait · \(g.cols)×\(g.rows) per sheet · margins \(fmt(g.marginX)) mm sides / \(fmt(g.marginY)) mm top & bottom")
                    Text("\(draft.cardCount) cards on \(draft.pages.count) sheet(s)\(s.calibration ? " + calibration" : "") · scope \(binder.scope.label)")
                    Text("Print at 100% / Actual Size. Don't use \"fit to page\".").font(.footnote).foregroundStyle(.secondary)
                }

                Section("Preview (page 1)") {
                    if let preview {
                        Image(uiImage: preview).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 420)
                            .border(Color.gray.opacity(0.4))
                    }
                    Button("Refresh preview") { Task { await makePreview() } }.disabled(!g.ok)
                }

                Section {
                    if let progress {
                        ProgressView(value: progress) { Text("Downloading card images… \(Int(progress * 100))%") }
                        Button("Cancel", role: .destructive) { job?.cancel(); self.progress = nil }
                    } else {
                        Button { generate() } label: { Label("Generate PDF", systemImage: "doc.richtext") }
                            .disabled(!g.ok)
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
        let full = PrintJob.make(binder: binder, settings: s, own: own)
        guard full.geometry.ok else { return }
        // Only the first sheet's images are loaded for a quick preview; export uses the same engine.
        var first = PrintJob(title: full.title, settings: full.settings, geometry: full.geometry,
                             pages: [full.pages.first ?? []], owned: full.owned)
        await first.loadImages { _ in }
        preview = first.previewImage(page: 0)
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
                    error = "\(j.failedImages.count) card image(s) couldn't be downloaded; those pockets use text inserts marked \"image unavailable\"."
                }
            } catch {
                self.error = "Couldn't write the PDF: \(error.localizedDescription)"
            }
            progress = nil
        }
    }
}
