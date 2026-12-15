import SwiftUI
import SwiftData
import AVFoundation
import Vision
import PhotosUI
import UIKit

// MARK: - Scan tab home

struct ScanHomeView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \ScanSessionRecord.startedAt, order: .reverse) private var sessions: [ScanSessionRecord]
    @Query private var items: [ScanItemRecord]
    @State private var activeSession: ScanSessionRecord?
    @State private var receipt: ScanSessionRecord?

    var body: some View {
        let open = sessions.first { $0.statusRaw == "open" }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    Theme.hero.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 24))
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "camera.viewfinder").font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.accent)
                        Text("Scan a stack").font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.text)
                        Text("Keep capturing — matching runs in the background. Review everything once, then add it all.")
                            .font(.system(size: 14)).foregroundStyle(Theme.secondary)
                    }
                    .padding(18)
                }
                if let open {
                    let n = items.filter { $0.sessionId == open.uid && $0.state != .discarded }.count
                    Button { activeSession = open } label: { Label("Resume scan (\(n) captured)", systemImage: "play.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("scan-resume")
                } else {
                    Button {
                        let s = ScanSessionRecord(); ctx.insert(s); try? ctx.save(); activeSession = s
                    } label: { Label("Start scanning", systemImage: "camera.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("scan-start")
                }
                VStack(alignment: .leading, spacing: 8) {
                    tip("1", "Lay cards on a plain, well-lit surface, one at a time.")
                    tip("2", "Each capture is matched by name, collector number and set total, HP and artwork.")
                    tip("3", "Foil can't be confirmed from one photo. Tilt the card under light and choose the finish in review.")
                }
                .padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
                let done = sessions.filter { $0.statusRaw != "open" }
                if !done.isEmpty {
                    Text("Scan receipts").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                    ForEach(done.prefix(20)) { s in
                        Button { receipt = s } label: {
                            HStack {
                                Image(systemName: s.statusRaw == "undone" ? "arrow.uturn.backward.circle" : "doc.text.fill").foregroundStyle(Theme.accent)
                                VStack(alignment: .leading) {
                                    Text((s.committedAt ?? s.startedAt).formatted(date: .abbreviated, time: .shortened)).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                    Text(ScanReceipt.decode(s.receiptJSON)?.summary ?? s.statusRaw.capitalized).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                            }
                            .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $activeSession) { s in ContinuousScannerView(session: s) }
        .sheet(item: $receipt) { s in ReceiptView(session: s) }
        .appDestinations()
    }

    private func tip(_ n: String, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n).font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.onAccent).frame(width: 22, height: 22).background(Theme.accent, in: Circle())
            Text(t).font(.system(size: 14)).foregroundStyle(Theme.text)
        }
    }
}

// MARK: - Camera

final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let photo = AVCapturePhotoOutput()
    private let video = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "scanner.camera")
    @Published var available = false
    @Published var denied = false
    @Published var steady = false
    var onPhoto: ((UIImage) -> Void)?
    var autoCapture = true
    var onAutoTrigger: (() -> Void)?

    private var lastSig: [UInt8] = []
    private var steadySince: Date?
    private var lastCaptureSig: [UInt8] = []
    private var lastCaptureAt = Date.distantPast

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                if ok { self.configure() } else { DispatchQueue.main.async { self.denied = true } }
            }
        default: DispatchQueue.main.async { self.denied = true }
        }
    }

    func stop() { queue.async { self.session.stopRunning() } }

    private func configure() {
        queue.async {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            if self.session.canAddInput(input) { self.session.addInput(input) }
            if self.session.canAddOutput(self.photo) { self.session.addOutput(self.photo) }
            self.video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            self.video.alwaysDiscardsLateVideoFrames = true
            self.video.setSampleBufferDelegate(self, queue: DispatchQueue(label: "scanner.frames"))
            if self.session.canAddOutput(self.video) { self.session.addOutput(self.video) }
            self.session.commitConfiguration()
            self.session.startRunning()
            DispatchQueue.main.async { self.available = true }
        }
    }

    func capture() {
        queue.async {
            guard self.session.isRunning else { return }
            self.photo.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let data = photo.fileDataRepresentation(), let img = UIImage(data: data) else { return }
        DispatchQueue.main.async { self.onPhoto?(img) }
    }

    /// Steadiness detector for auto-capture: a coarse luma signature per frame. A capture fires
    /// when the view has been steady for 0.8 s and differs from the last captured card.
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0), row = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var sig = [UInt8](repeating: 0, count: 256)
        for gy in 0..<16 { for gx in 0..<16 { sig[gy * 16 + gx] = ptr[(gy * h / 16 + h / 32) * row + (gx * w / 16 + w / 32)] } }
        let diff = Self.distance(sig, lastSig)
        lastSig = sig
        let now = Date()
        if diff < 6 {
            if steadySince == nil { steadySince = now }
        } else {
            steadySince = nil
        }
        let isSteady = steadySince.map { now.timeIntervalSince($0) > 0.8 } ?? false
        DispatchQueue.main.async { if self.steady != isSteady { self.steady = isSteady } }
        if autoCapture, isSteady, now.timeIntervalSince(lastCaptureAt) > 1.5, Self.distance(sig, lastCaptureSig) > 14 {
            lastCaptureSig = sig
            lastCaptureAt = now
            DispatchQueue.main.async { self.onAutoTrigger?() }
        }
    }

    static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        var t = 0
        for i in 0..<a.count { t += abs(Int(a[i]) - Int(b[i])) }
        return t / a.count
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

// MARK: - Continuous scanner

struct ContinuousScannerView: View {
    let session: ScanSessionRecord
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app
    @Query(sort: \ScanItemRecord.capturedAt) private var allItems: [ScanItemRecord]
    @StateObject private var camera = CameraModel()
    @State private var correcting: ScanItemRecord?
    @State private var reviewing = false
    @State private var flash = false
    @State private var photoItem: PhotosPickerItem?
    @State private var processing: Set<UUID> = []

    private var items: [ScanItemRecord] { allItems.filter { $0.sessionId == session.uid && $0.state != .discarded } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.available {
                CameraPreview(session: camera.session).ignoresSafeArea()
                RoundedRectangle(cornerRadius: 18).stroke(camera.steady ? Theme.green : .white.opacity(0.7), lineWidth: 3)
                    .aspectRatio(63.0 / 88.0, contentMode: .fit).padding(.horizontal, 56).padding(.vertical, 140)
                    .allowsHitTesting(false)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: camera.denied ? "video.slash" : "camera").font(.system(size: 40)).foregroundStyle(.white.opacity(0.7))
                    Text(camera.denied ? "Camera access is off. Allow it in Settings, or add photos from your library." : "Camera unavailable on this device. Add photos from your library instead.")
                        .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 40)
                }
            }
            if flash { Color.white.opacity(0.6).ignoresSafeArea().allowsHitTesting(false) }
            VStack {
                topBar
                Spacer()
                tray
                controls
            }
        }
        .onAppear {
            camera.autoCapture = app.settings.scanAutoCapture
            camera.onPhoto = { img in add(img) }
            camera.onAutoTrigger = { shutter() }
            camera.start()
            resumePending()
        }
        .onDisappear { camera.stop() }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) { add(img) }
                photoItem = nil
            }
        }
        .sheet(item: $correcting) { item in CorrectionSheet(item: item) }
        .fullScreenCover(isPresented: $reviewing) {
            ScanReviewView(session: session) { dismiss() }
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Label("Pause", systemImage: "pause.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8).background(.black.opacity(0.45), in: Capsule())
            }
            .accessibilityHint("Keeps this scan so you can resume it later")
            Spacer()
            let pending = items.filter { $0.state == .pending }.count
            Text(pending > 0 ? "Matching \(pending)…" : "\(items.count) captured")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 8).background(.black.opacity(0.45), in: Capsule())
            Spacer()
            Button { reviewing = true } label: {
                Text("Done").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).padding(.vertical, 8).background(Theme.accent, in: Capsule())
            }
            .disabled(items.isEmpty)
            .accessibilityIdentifier("scan-done")
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var tray: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items) { item in
                        Button { correcting = item } label: { TrayThumb(item: item) }
                            .buttonStyle(.plain)
                            .id(item.uid)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: items.isEmpty ? 0 : 112)
            .onChange(of: items.count) { _, _ in
                if let last = items.last { withAnimation(Theme.anim()) { proxy.scrollTo(last.uid, anchor: .trailing) } }
            }
        }
    }

    private var controls: some View {
        HStack(alignment: .center) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Image(systemName: "photo.on.rectangle").font(.system(size: 22)).foregroundStyle(.white)
                    .frame(width: 54, height: 54).background(.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel("Add from photo library")
            Spacer()
            Button { shutter() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                    Circle().fill(.white).frame(width: 64, height: 64)
                }
            }
            .disabled(!camera.available)
            .accessibilityLabel("Capture card")
            Spacer()
            VStack(spacing: 2) {
                Image(systemName: camera.autoCapture ? "a.circle.fill" : "a.circle").font(.system(size: 24))
                Text(camera.autoCapture ? "Auto" : "Manual").font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.white).frame(width: 54, height: 54)
            .onTapGesture { camera.autoCapture.toggle() }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(camera.autoCapture ? "Auto capture on" : "Auto capture off")
        }
        .padding(.horizontal, 28).padding(.bottom, 24).padding(.top, 8)
    }

    private func shutter() {
        guard camera.available else { return }
        if app.settings.scanHaptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        withAnimation(.easeOut(duration: 0.08)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { flash = false }
        camera.capture()
    }

    /// Never blocks: the item is saved as Pending and matched in the background.
    private func add(_ img: UIImage) {
        let item = ScanItemRecord(sessionId: session.uid)
        item.thumbnail = img.normalizedUp().preparingThumbnail(of: CGSize(width: 480, height: 640))?.jpegData(compressionQuality: 0.7)
        ctx.insert(item)
        try? ctx.save()
        process(item, image: img)
    }

    private func resumePending() {
        for item in items where item.state == .pending {
            if let d = item.thumbnail, let img = UIImage(data: d) { process(item, image: img) }
        }
    }

    private func process(_ item: ScanItemRecord, image: UIImage) {
        guard !processing.contains(item.uid) else { return }
        processing.insert(item.uid)
        let langs = app.settings.scanDefaultLanguage.langs
        Task {
            let result = await ScanMatcher.match(image: image, langs: langs)
            apply(result, to: item)
            processing.remove(item.uid)
        }
    }

    @MainActor
    private func apply(_ r: ScanMatcher.Result, to item: ScanItemRecord) {
        item.ocrText = r.ocr
        item.evidence = r.evidence.joined(separator: "\n")
        if let best = r.best {
            item.ref = best.ref
            item.alternatives = r.alternatives.map(\.ref)
            item.variantKey = r.variantKey ?? ""
            item.finishStatus = r.finishStatus
            item.state = r.confident ? .matched : .needsReview
        } else {
            item.state = .failed
            item.failure = r.failure ?? "No match"
        }
        try? ctx.save()
    }
}

struct TrayThumb: View {
    let item: ScanItemRecord
    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let d = item.thumbnail, let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFill() }
                    else { Color.gray }
                }
                .frame(width: 64, height: 86).clipShape(RoundedRectangle(cornerRadius: 8))
                badge.padding(3)
            }
            Text(item.ref?.name ?? item.state.label).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).lineLimit(1).frame(width: 70)
        }
        .padding(4).background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.ref?.name ?? "Card"), \(item.state.label)")
    }

    @ViewBuilder private var badge: some View {
        switch item.state {
        case .pending: ProgressView().tint(.white).scaleEffect(0.7).frame(width: 20, height: 20).background(.black.opacity(0.6), in: Circle())
        case .matched: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green).background(Circle().fill(.white))
        case .needsReview: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.orange).background(Circle().fill(.white))
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.coral).background(Circle().fill(.white))
        default: EmptyView()
        }
    }
}

// MARK: - Matching

enum ScanMatcher {
    struct Candidate {
        var ref: CardRef
        var score: Int
        var evidence: [String]
    }
    struct Result {
        var ocr = ""
        var best: Candidate?
        var alternatives: [Candidate] = []
        var confident = false
        var variantKey: String?
        var finishStatus = ""
        var evidence: [String] = []
        var failure: String?
    }

    static func match(image: UIImage, langs: [CardLang]) async -> Result {
        var r = Result()
        let lines = await recognizeText(image)
        r.ocr = lines.joined(separator: "\n")
        let text = lines.joined(separator: " ")
        // Collector number + set total ("064/101"), HP ("HP 120" or "120 HP")
        var number: String?, total: String?
        if let m = text.range(of: #"(\d{1,3})\s*/\s*(\d{1,3})"#, options: .regularExpression) {
            let p = text[m].split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count == 2 { number = p[0]; total = p[1] }
        }
        var hp: Int?
        if let m = text.range(of: #"(?:HP\s*(\d{2,3}))|(?:(\d{2,3})\s*HP)"#, options: [.regularExpression, .caseInsensitive]) {
            hp = Int(text[m].filter(\.isNumber))
        }
        let species = SpeciesDB.shared.speciesMentioned(in: text)
        let hasJA = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
        guard !lines.isEmpty else { r.failure = "No text found. Try more light or less glare."; return r }

        var cands: [Candidate] = []
        for s in species.prefix(2) {
            for lang in langs {
                guard let briefs = try? await CatalogAPI.shared.cards(lang, dexId: s.id) else { continue }
                for b in briefs {
                    let ref = CardRef(lang: lang, brief: b)
                    guard PhysicalPolicy.isPhysical(ref) else { continue }
                    var score = 20
                    var ev = ["Name \(lang == .ja ? s.ja : s.en)"]
                    if let number, Int(b.localId) == Int(number) { score += 40; ev.append("Number \(number) matches") }
                    if (lang == .ja) == hasJA { score += 6 }
                    cands.append(Candidate(ref: ref, score: score, evidence: ev))
                }
            }
        }
        if cands.isEmpty, let first = lines.first(where: { $0.count >= 4 && $0.rangeOfCharacter(from: .letters) != nil }) {
            for lang in langs {
                if let briefs = try? await CatalogAPI.shared.cards(lang, name: first) {
                    cands += briefs.map { Candidate(ref: CardRef(lang: lang, brief: $0), score: 15, evidence: ["Name text \"\(first)\""]) }
                        .filter { PhysicalPolicy.isPhysical($0.ref) }
                }
            }
        }
        guard !cands.isEmpty else { r.failure = "Couldn't read a Pokémon or card name. Search manually."; return r }
        cands.sort { $0.score > $1.score }

        // Detail checks (set total, HP) and artwork similarity on the top few only.
        let capturePrint = featurePrint(image)
        var top = Array(cands.prefix(6))
        var details: [String: CardDetail] = [:]
        for i in top.indices {
            let ref = top[i].ref
            if let d = try? await CatalogAPI.shared.card(ref.lang, ref.cardId) {
                details[ref.key] = d
                if let total, let official = d.set?.cardCount?.official, Int(total) == official { top[i].score += 20; top[i].evidence.append("Set total /\(official) matches") }
                if let hp, d.hp == hp { top[i].score += 12; top[i].evidence.append("HP \(hp) matches") }
                if let note = d.set?.name { top[i].ref.setName = note }
            }
            if let capturePrint, let url = ImageResolver.url(key: ref.key, base: ref.image, quality: .low),
               let fetched = try? await URLSession.shared.data(from: url), let img = UIImage(data: fetched.0), let fp = featurePrint(img) {
                var dist: Float = 0
                if (try? capturePrint.computeDistance(&dist, to: fp)) != nil {
                    // Typical distances: ~0.4–0.7 same art, >0.9 different art.
                    let bonus = max(0, min(25, Int((1.0 - Double(dist)) * 40)))
                    if bonus > 0 { top[i].score += bonus; top[i].evidence.append("Artwork similarity \(bonus >= 15 ? "strong" : "weak")") }
                }
            }
        }
        top.sort { $0.score > $1.score }
        let best = top[0]
        r.best = best
        r.alternatives = Array(top.dropFirst().prefix(2))
        let margin = best.score - (top.count > 1 ? top[1].score : 0)
        r.confident = best.score >= 75 && margin >= 15
        r.evidence = best.evidence
        if let d = details[best.ref.key] {
            let vs = d.cardVariants
            if vs.count == 1 {
                r.variantKey = vs[0].key
                r.finishStatus = "Verified: the catalog lists only one variant (\(vs[0].summary))"
            } else {
                r.variantKey = nil
                r.finishStatus = "Unresolved: \(vs.count) variants exist. Tilt the card under light to check for foil, then choose."
            }
        } else {
            r.finishStatus = "Unresolved: card details didn't load."
        }
        return r
    }

    static func featurePrint(_ img: UIImage) -> VNFeaturePrintObservation? {
        guard let cg = img.cgImage else { return nil }
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cg, orientation: CGImagePropertyOrientation(img.imageOrientation)).perform([req])
        return req.results?.first
    }

    static func recognizeText(_ img: UIImage) async -> [String] {
        guard let cg = img.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(img.imageOrientation)
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = false
                req.recognitionLanguages = ["ja-JP", "en-US"]
                do {
                    try VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([req])
                    cont.resume(returning: (req.results ?? []).compactMap { $0.topCandidates(1).first?.string })
                } catch {
                    cont.resume(returning: [])
                }
            }
        }
    }
}

// MARK: - Correction (best + at most two alternatives + manual search)

struct CorrectionSheet: View {
    @Bindable var item: ScanItemRecord
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CardRef] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        if let d = item.thumbnail, let img = UIImage(data: d) {
                            Image(uiImage: img).resizable().scaledToFit().frame(width: 110).clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.state.label).font(.system(size: 13, weight: .bold)).foregroundStyle(item.state == .matched ? Theme.green : Theme.coral)
                            if !item.failure.isEmpty { Text(item.failure).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                            ForEach(item.evidence.split(separator: "\n").map(String.init), id: \.self) { e in
                                Label(e, systemImage: "checkmark").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    if let best = item.ref {
                        Text("Current match").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                        choice(best, selected: true)
                    }
                    let alts = item.alternatives
                    if !alts.isEmpty {
                        Text("Other likely matches").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                        ForEach(alts) { a in choice(a, selected: false) }
                    }
                    Text("Search manually").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    HStack {
                        SearchField(placeholder: "Name or 日本語名", text: $query).onSubmit { Task { await search() } }
                        Button("Search") { Task { await search() } }.buttonStyle(.borderedProminent).tint(Theme.accent)
                    }
                    if searching { ProgressView().frame(maxWidth: .infinity) }
                    ForEach(results.prefix(40)) { r in choice(r, selected: false) }
                    Button("Remove this capture", role: .destructive) {
                        item.state = .discarded; try? ctx.save(); dismiss()
                    }
                    .padding(.top, 8)
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle("Fix match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func choice(_ r: CardRef, selected: Bool) -> some View {
        Button {
            if !selected {
                var alts = item.alternatives.filter { $0.key != r.key }
                if let cur = item.ref { alts.insert(cur, at: 0) }
                item.ref = r
                item.alternatives = alts
                item.variantKey = ""
                item.finishStatus = "Chosen by you. Choose the finish in review."
                item.state = .matched
                item.failure = ""
                try? ctx.save()
            }
        } label: {
            HStack(spacing: 12) {
                CardImage(ref: r).frame(width: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.name).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    Text("\(r.lang.label) · \(r.setName ?? r.setId) · No. \(r.localId)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                Spacer()
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green) }
            }
            .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.green : Theme.border))
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        var out: [CardRef] = []
        for lang in CardLang.allCases {
            if let b = try? await CatalogAPI.shared.cards(lang, name: q) { out += b.map { CardRef(lang: lang, brief: $0) } }
            if let s = SpeciesDB.shared.search(q).first, let b = try? await CatalogAPI.shared.cards(lang, dexId: s.id) {
                let have = Set(out.map(\.key))
                out += b.map { CardRef(lang: lang, brief: $0) }.filter { !have.contains($0.key) }
            }
        }
        results = out.physicalOnly()
        searching = false
    }
}

// MARK: - Review + commit

struct ScanReceipt: Codable {
    struct Line: Codable { var cardKey: String; var name: String; var variant: String; var condition: String; var quantity: Int; var holdingId: UUID }
    var lines: [Line]
    var committedAt: Date
    var undone: Bool = false
    var summary: String {
        let n = lines.reduce(0) { $0 + $1.quantity }
        return undone ? "Undone · \(n) cards removed again" : "\(n) card\(n == 1 ? "" : "s") added"
    }
    static func decode(_ s: String) -> ScanReceipt? {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try? d.decode(ScanReceipt.self, from: Data(s.utf8))
    }
    func encoded() -> String {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        return (try? String(data: e.encode(self), encoding: .utf8)) ?? ""
    }
}

struct ScanReviewView: View {
    let session: ScanSessionRecord
    let onFinished: () -> Void
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ScanItemRecord.capturedAt) private var allItems: [ScanItemRecord]
    @State private var variants: [String: [CardVariant]] = [:]
    @State private var receipt: ScanSessionRecord?

    private var items: [ScanItemRecord] { allItems.filter { $0.sessionId == session.uid && $0.state != .discarded && $0.state != .committed } }
    private var ready: [ScanItemRecord] { items.filter { $0.ref != nil && !$0.variantKey.isEmpty && $0.state != .pending } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(ready.count) of \(items.count) ready. Cards are added only when you tap Add. Items without a match or finish are skipped and stay in this scan.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if items.contains(where: { $0.ref != nil && $0.variantKey.isEmpty }) {
                        Button("Use the base (non-holo) printing where the finish is unresolved") { useBase() }
                    }
                }
                ForEach(items) { item in row(item) }
            }
            .navigationTitle("Review scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(ready.reduce(0) { $0 + $1.quantity })") { commit() }.disabled(ready.isEmpty)
                        .accessibilityIdentifier("scan-commit")
                }
            }
            .task { await loadVariants() }
            .sheet(item: $receipt, onDismiss: { onFinished() }) { s in ReceiptView(session: s) }
        }
    }

    @ViewBuilder
    private func row(_ item: ScanItemRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let r = item.ref { CardImage(ref: r).frame(width: 48) }
                else if let d = item.thumbnail, let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFit().frame(width: 48) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.ref?.name ?? "No match").font(.headline)
                    if let r = item.ref { Text("\(r.lang.short) · \(r.setName ?? r.setId) · \(r.localId)").font(.caption).foregroundStyle(.secondary) }
                    Text(item.state.label).font(.caption2).foregroundStyle(item.state == .matched ? .green : .orange)
                }
            }
            if let r = item.ref {
                let vs = variants[r.key] ?? []
                Picker("Finish / variant", selection: Binding(get: { item.variantKey }, set: { item.variantKey = $0; try? ctx.save() })) {
                    Text("Choose…").tag("")
                    ForEach(vs) { Text($0.summary).tag($0.key) }
                }
                if !item.finishStatus.isEmpty { Text(item.finishStatus).font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Picker("Condition", selection: Binding(get: { Condition(rawValue: item.conditionRaw) ?? .nm }, set: { item.conditionRaw = $0.rawValue; try? ctx.save() })) {
                        ForEach(Condition.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("×\(item.quantity)", value: Binding(get: { item.quantity }, set: { item.quantity = max(1, $0); try? ctx.save() }), in: 1...99)
                }
            }
        }
        .swipeActions { Button("Remove", role: .destructive) { item.state = .discarded; try? ctx.save() } }
    }

    private func loadVariants() async {
        for item in items {
            guard let r = item.ref, variants[r.key] == nil, let d = try? await CatalogAPI.shared.card(r.lang, r.cardId) else { continue }
            variants[r.key] = d.cardVariants
        }
    }

    private func useBase() {
        for item in items where item.variantKey.isEmpty {
            guard let r = item.ref, let vs = variants[r.key] else { continue }
            if let base = vs.first(where: { $0.finish == "normal" && !$0.isFirstEdition }) {
                item.variantKey = base.key
                item.finishStatus = "Base printing chosen by you."
            }
        }
        try? ctx.save()
    }

    /// Idempotent: each item records the holding it created, so a retry never adds twice.
    private func commit() {
        var lines: [ScanReceipt.Line] = []
        for item in ready {
            guard let r = item.ref else { continue }
            if item.committedHoldingId == nil {
                let h = CollectionOps.add(r, detail: nil, variantKey: item.variantKey, condition: Condition(rawValue: item.conditionRaw) ?? .nm,
                                          quantity: item.quantity, scanSession: session.uid, in: ctx)
                item.committedHoldingId = h.uid
            }
            item.state = .committed
            lines.append(.init(cardKey: r.key, name: r.name, variant: VariantLabel.describe(item.variantKey), condition: item.conditionRaw,
                               quantity: item.quantity, holdingId: item.committedHoldingId!))
        }
        let remaining = allItems.filter { $0.sessionId == session.uid && ($0.state == .pending || $0.state == .matched || $0.state == .needsReview || $0.state == .failed) }
        let prior = ScanReceipt.decode(session.receiptJSON)?.lines ?? []
        session.receiptJSON = ScanReceipt(lines: prior + lines, committedAt: Date()).encoded()
        session.committedAt = Date()
        session.statusRaw = remaining.isEmpty ? "committed" : "open"
        try? ctx.save()
        receipt = session
    }
}

struct ReceiptView: View {
    let session: ScanSessionRecord
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var holdings: [Holding]
    @State private var confirmUndo = false

    var body: some View {
        let r = ScanReceipt.decode(session.receiptJSON)
        NavigationStack {
            List {
                if let r {
                    Section {
                        Text(r.summary).font(.headline)
                        Text(r.committedAt.formatted(date: .complete, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Cards") {
                        ForEach(r.lines, id: \.holdingId) { l in
                            VStack(alignment: .leading) {
                                Text("\(l.quantity)× \(l.name)").font(.subheadline.bold())
                                Text("\(l.variant) · \(l.condition)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !r.undone {
                        Section {
                            Button("Undo this scan", role: .destructive) { confirmUndo = true }
                        } footer: { Text("Removes exactly the copies this scan added. Copies you've edited since are kept.") }
                    }
                } else {
                    Text("Nothing was added in this scan.")
                }
            }
            .navigationTitle("Scan receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Remove the cards this scan added?", isPresented: $confirmUndo, titleVisibility: .visible) {
                Button("Undo scan", role: .destructive) { undo() }
            }
        }
    }

    private func undo() {
        guard var r = ScanReceipt.decode(session.receiptJSON) else { return }
        let ids = Set(r.lines.map(\.holdingId))
        for h in holdings where ids.contains(h.uid) && h.scanSessionId == session.uid {
            // Only remove lots untouched since the scan (edited lots are the user's now).
            if let line = r.lines.first(where: { $0.holdingId == h.uid }), h.quantity == line.quantity {
                SyncTombstones.record(holding: h.uid)
                ctx.delete(h)
            }
        }
        r.undone = true
        session.receiptJSON = r.encoded()
        session.statusRaw = "undone"
        CollectionOps.log("Undid a scan", ref: nil, in: ctx)
        try? ctx.save()
    }
}
