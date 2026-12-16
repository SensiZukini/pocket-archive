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
                        Image(systemName: "camera.viewfinder").font(.pa(30, .bold)).foregroundStyle(Theme.accent)
                        Text("Scan a stack").font(.pa(30, .heavy)).foregroundStyle(Theme.text)
                        Text("Keep capturing — matching runs in the background. Review everything once, then add it all.")
                            .font(.pa(14)).foregroundStyle(Theme.secondary)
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
                    Text("Scan receipts").font(.pa(18, .bold)).foregroundStyle(Theme.text)
                    ForEach(done.prefix(20)) { s in
                        Button { receipt = s } label: {
                            HStack {
                                Image(systemName: s.statusRaw == "undone" ? "arrow.uturn.backward.circle" : "doc.text.fill").foregroundStyle(Theme.accent)
                                VStack(alignment: .leading) {
                                    Text((s.committedAt ?? s.startedAt).formatted(date: .abbreviated, time: .shortened)).font(.pa(15, .semibold)).foregroundStyle(Theme.text)
                                    Text(ScanReceipt.decode(s.receiptJSON)?.summary ?? s.statusRaw.capitalized).font(.pa(12)).foregroundStyle(Theme.secondary)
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
            Text(n).font(.pa(12, .heavy)).foregroundStyle(Theme.onAccent).frame(width: 22, height: 22).background(Theme.accent, in: Circle())
            Text(t).font(.pa(14)).foregroundStyle(Theme.text)
        }
    }
}

// MARK: - Camera (manual capture only)

/// One tap of the shutter takes exactly one photo. There is no automatic capture: nothing is taken
/// until the shutter is tapped, and a tap while a capture is in flight is ignored.
final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let photo = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "scanner.camera")
    private var configured = false
    @Published var available = false
    @Published var denied = false
    @Published var capturing = false
    var onPhoto: ((UIImage) -> Void)?
    /// Front cameras are mirrored in the preview; the back camera used here is not.
    var mirrored = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                if ok { self.configureAndRun() } else { DispatchQueue.main.async { self.denied = true } }
            }
        default: DispatchQueue.main.async { self.denied = true }
        }
    }

    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    /// Back button / leaving the scanner: no further photo is delivered and the camera is released.
    func shutdown() {
        onPhoto = nil
        stop()
        DispatchQueue.main.async { self.capturing = false }
    }

    private func configureAndRun() {
        queue.async {
            if !self.configured {
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: device) else { return }
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                if self.session.canAddInput(input) { self.session.addInput(input) }
                if self.session.canAddOutput(self.photo) { self.session.addOutput(self.photo) }
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.available = true }
        }
    }

    @discardableResult
    func capture() -> Bool {
        guard available, !capturing else { return false }
        capturing = true
        queue.async {
            guard self.session.isRunning else { DispatchQueue.main.async { self.capturing = false }; return }
            // Portrait, matching the preview, so the outline maps onto the photo without guessing.
            if let c = self.photo.connection(with: .video), c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
            self.photo.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
        return true
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let img = photo.fileDataRepresentation().flatMap { UIImage(data: $0) }
        DispatchQueue.main.async {
            self.capturing = false
            if let img { self.onPhoto?(img) }
        }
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
        override func layoutSubviews() {
            super.layoutSubviews()
            if let c = previewLayer.connection, c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
        }
    }
}

// MARK: - Continuous scanner

struct ContinuousScannerView: View {
    let session: ScanSessionRecord
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppState.self) private var app
    @Query(sort: \ScanItemRecord.capturedAt) private var allItems: [ScanItemRecord]
    @StateObject private var camera = CameraModel()
    @State private var correcting: ScanItemRecord?
    @State private var reviewing = false
    @State private var flash = false
    @State private var photoItem: PhotosPickerItem?
    @State private var cropSource: IdentifiedImage?
    @State private var previewFrame: CGRect = .zero
    @State private var guideFrame: CGRect = .zero
    @State private var queue: [UUID] = []
    @State private var worker: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var processingId: UUID?
    @State private var notice: String?

    private var items: [ScanItemRecord] { allItems.filter { $0.sessionId == session.uid && $0.state != .discarded } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.available {
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { previewFrame = g.frame(in: .global) }
                            .onChange(of: g.size) { _, _ in previewFrame = g.frame(in: .global) }
                    })
                    .accessibilityHidden(true)
            }
            // Separate rows: top bar, outline area, tray and controls never overlap.
            VStack(spacing: 0) {
                topBar
                GeometryReader { g in
                    let guide = ScanGeometry.guideRect(in: CGRect(origin: .zero, size: g.size))
                    ZStack(alignment: .topLeading) {
                        if camera.available {
                            RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.9), lineWidth: 3)
                                .frame(width: guide.width, height: guide.height)
                                .offset(x: guide.minX, y: guide.minY)
                            Text("Only the card inside the outline is read")
                                .font(.pa(12, .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.5), in: Capsule())
                                .frame(width: g.size.width)
                                .offset(y: max(0, guide.minY - 30))
                        } else {
                            unavailable.frame(width: g.size.width, height: g.size.height)
                        }
                    }
                    .onAppear { guideFrame = guide.offsetBy(dx: g.frame(in: .global).minX, dy: g.frame(in: .global).minY) }
                    .onChange(of: g.size) { _, _ in
                        let gd = ScanGeometry.guideRect(in: CGRect(origin: .zero, size: g.size))
                        guideFrame = gd.offsetBy(dx: g.frame(in: .global).minX, dy: g.frame(in: .global).minY)
                    }
                }
                .allowsHitTesting(false)
                if let notice {
                    Text(notice).font(.pa(12, .semibold)).foregroundStyle(.white)
                        .padding(8).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                        .padding(.bottom, 4)
                }
                tray
                controls
            }
            if flash { Color.white.opacity(0.5).ignoresSafeArea().allowsHitTesting(false) }
        }
        .onAppear {
            camera.onPhoto = { img in handleCapture(img) }
            camera.start()
            resumePending()
        }
        .onDisappear { stopEverything() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: camera.stop(); worker?.cancel(); worker = nil
            case .active: if !camera.denied { camera.start() }; resumePending()
            default: break
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) { cropSource = IdentifiedImage(image: img) }
                photoItem = nil
            }
        }
        .sheet(item: $cropSource) { src in
            PhotoCropSheet(image: src.image) { crop in addCrop(crop) }
        }
        .sheet(item: $correcting) { item in
            CorrectionSheet(item: item, onRetake: { notice = "Removed. Line up the card inside the outline and tap the shutter to retake." })
        }
        .fullScreenCover(isPresented: $reviewing) {
            ScanReviewView(session: session) { stopEverything(); dismiss() }
        }
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: camera.denied ? "video.slash" : "camera").font(.pa(40)).foregroundStyle(.white.opacity(0.7))
            Text(camera.denied ? "Camera access is off. Allow it in Settings, or add a photo from your library and choose the card area." : "Camera unavailable. Add a photo from your library and choose the card area.")
                .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 40)
            if camera.denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: url).font(.pa(15, .semibold)).foregroundStyle(Theme.accent)
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { stopEverything(); dismiss() } label: {
                Label("Back", systemImage: "chevron.left").font(.pa(15, .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(minHeight: 44).background(.black.opacity(0.45), in: Capsule())
            }
            .accessibilityHint("Stops the camera. Captured cards stay in this scan as drafts.")
            .accessibilityIdentifier("scan-back")
            Spacer()
            let waiting = items.filter { $0.state == .pending }.count
            Text(waiting > 0 ? "Processing \(min(1, waiting))\(waiting > 1 ? " · \(waiting - 1) queued" : "")" : "\(items.count) captured")
                .font(.pa(14, .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 12).frame(minHeight: 36).background(.black.opacity(0.45), in: Capsule())
            Spacer()
            Button { reviewing = true } label: {
                Text("Review").font(.pa(15, .bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).frame(minHeight: 44).background(Theme.accent, in: Capsule())
            }
            .disabled(items.isEmpty)
            .accessibilityIdentifier("scan-done")
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 6)
    }

    private var tray: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items) { item in
                        Button { correcting = item } label: { TrayThumb(item: item, processing: processingId == item.uid) }
                            .buttonStyle(.plain)
                            .id(item.uid)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: items.isEmpty ? 0 : 118)
            .onChange(of: items.count) { _, _ in
                if let last = items.last { withAnimation(Theme.anim()) { proxy.scrollTo(last.uid, anchor: .trailing) } }
            }
        }
    }

    private var controls: some View {
        HStack(alignment: .center) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Image(systemName: "photo.on.rectangle").font(.pa(22)).foregroundStyle(.white)
                    .frame(width: 54, height: 54).background(.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel("Add from photo library")
            .accessibilityHint("You'll choose the card area before anything is analyzed")
            Spacer()
            Button { shutter() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                    Circle().fill(.white.opacity(camera.capturing ? 0.5 : 1)).frame(width: 64, height: 64)
                    if camera.capturing { ProgressView().tint(.black) }
                }
            }
            .disabled(!camera.available || camera.capturing)
            .accessibilityLabel("Capture card")
            .accessibilityHint("Takes one photo. Only the card inside the outline is analyzed.")
            .accessibilityIdentifier("scan-shutter")
            Spacer()
            Color.clear.frame(width: 54, height: 54)
        }
        .padding(.horizontal, 28).padding(.bottom, 20).padding(.top, 8)
    }

    private func shutter() {
        guard camera.capture() else { return }
        if app.settings.scanHaptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        withAnimation(.easeOut(duration: 0.08)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { flash = false }
    }

    /// Maps the outline into the photo, keeps only that region and drops the rest of the frame.
    private func handleCapture(_ img: UIImage) {
        guard let up = ScanGeometry.upright(img) else { return }
        let guide = guideFrame.offsetBy(dx: -previewFrame.minX, dy: -previewFrame.minY)
        let rect = ScanGeometry.imageRect(guide: guide, preview: previewFrame.size, image: CGSize(width: up.width, height: up.height), mirrored: camera.mirrored)
        guard let crop = ScanGeometry.crop(up, to: rect) else { notice = "Couldn't read the outline area. Try again."; return }
        addCrop(crop)
    }

    private func addCrop(_ crop: CGImage) {
        let item = ScanItemRecord(sessionId: session.uid)
        item.thumbnail = UIImage(cgImage: crop).preparingThumbnail(of: fitSize(crop, 900))?.jpegData(compressionQuality: 0.8)
        ctx.insert(item)
        try? ctx.save()
        notice = nil
        enqueue(item.uid)
    }

    private func fitSize(_ cg: CGImage, _ maxSide: CGFloat) -> CGSize {
        let w = CGFloat(cg.width), h = CGFloat(cg.height), k = min(1, maxSide / max(w, h))
        return CGSize(width: w * k, height: h * k)
    }

    private func resumePending() {
        for item in items where item.state == .pending && !queue.contains(item.uid) { queue.append(item.uid) }
        runQueue()
    }

    private func enqueue(_ id: UUID) {
        queue.append(id)
        runQueue()
    }

    /// One capture at a time, in order. A generation token makes sure results that arrive after
    /// Back can't change the session.
    private func runQueue() {
        guard worker == nil, !queue.isEmpty else { return }
        let gen = generation
        let langs = app.settings.scanDefaultLanguage.langs
        worker = Task { @MainActor in
            while !queue.isEmpty, !Task.isCancelled {
                let id = queue.removeFirst()
                let fd = FetchDescriptor<ScanItemRecord>(predicate: #Predicate { $0.uid == id })
                guard let item = try? ctx.fetch(fd).first, item.state == .pending,
                      let data = item.thumbnail, let img = UIImage(data: data), let cg = ScanGeometry.upright(img) else { continue }
                processingId = id
                let detected = await Task.detached(priority: .userInitiated) { ScanGeometry.detectCard(in: cg) }.value
                let result = await ScanMatcher.match(card: detected.image, langs: langs, quadFound: detected.found)
                guard !Task.isCancelled, gen == generation else { break }
                apply(result, analyzed: detected.found ? detected.image : nil, to: item)
            }
            processingId = nil
            worker = nil
        }
    }

    private func stopEverything() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        queue.removeAll()
        processingId = nil
        camera.shutdown()
    }

    @MainActor
    private func apply(_ r: ScanMatcher.Result, analyzed: CGImage?, to item: ScanItemRecord) {
        // Keep the stored picture identical to what recognition analysed.
        if let analyzed { item.thumbnail = UIImage(cgImage: analyzed).preparingThumbnail(of: fitSize(analyzed, 900))?.jpegData(compressionQuality: 0.8) }
        item.ocrText = r.ocr
        item.evidence = r.evidence.joined(separator: "\n")
        if let best = r.best {
            item.ref = best.ref
            item.alternatives = r.alternatives.map(\.ref)
            item.variantKey = r.variantKey ?? ""
            item.finishStatus = r.finishStatus
        }
        item.state = r.state
        item.failure = r.failure ?? ""
        try? ctx.save()
    }
}

struct IdentifiedImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// Uploaded photos: choose the card area first; only that area is analyzed.
struct PhotoCropSheet: View {
    let image: UIImage
    let done: (CGImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var center = CGPoint(x: 0.5, y: 0.5)   // fraction of the displayed image
    @State private var widthFraction: CGFloat = 0.7
    @State private var baseWidth: CGFloat = 0.7
    @State private var dragStart: CGPoint?

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                let px = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
                let s = min(g.size.width / px.width, g.size.height / px.height)
                let shown = CGSize(width: px.width * s, height: px.height * s)
                let origin = CGPoint(x: (g.size.width - shown.width) / 2, y: (g.size.height - shown.height) / 2)
                let fw = min(shown.width, shown.width * widthFraction)
                let fh = min(shown.height, fw / ScanGeometry.cardAspect)
                let frame = CGRect(x: origin.x + center.x * shown.width - fw / 2, y: origin.y + center.y * shown.height - fh / 2, width: fw, height: fh)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: g.size.width, height: g.size.height)
                    RoundedRectangle(cornerRadius: 10).stroke(Theme.accent, lineWidth: 3)
                        .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                }
                .contentShape(Rectangle())
                .gesture(SimultaneousGesture(
                    DragGesture().onChanged { v in
                        let start = dragStart ?? center
                        if dragStart == nil { dragStart = center }
                        center = CGPoint(x: min(1, max(0, start.x + v.translation.width / shown.width)), y: min(1, max(0, start.y + v.translation.height / shown.height)))
                    }.onEnded { _ in dragStart = nil },
                    MagnificationGesture().onChanged { widthFraction = min(1, max(0.15, baseWidth * $0)) }.onEnded { _ in baseWidth = widthFraction }
                ))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Use this area") {
                            guard let up = ScanGeometry.upright(image) else { return }
                            let r = CGRect(x: (frame.minX - origin.x) / s, y: (frame.minY - origin.y) / s, width: frame.width / s, height: frame.height / s)
                            if let crop = ScanGeometry.crop(up, to: r, margin: 0) { done(crop) }
                            dismiss()
                        }
                    }
                }
            }
            .padding(12)
            .background(Color.black)
            .navigationTitle("Choose the card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Text("Drag to move the frame and pinch to resize it. Only the framed area is analyzed; the rest of the photo isn't kept.")
                    .font(.pa(12)).foregroundStyle(.white).padding(10).frame(maxWidth: .infinity).background(.black)
            }
        }
    }
}

struct TrayThumb: View {
    let item: ScanItemRecord
    var processing = false
    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let d = item.thumbnail, let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFit() }
                    else { Color.gray }
                }
                .frame(width: 64, height: 89).clipShape(RoundedRectangle(cornerRadius: 6))
                badge.padding(3)
            }
            Text(item.ref.map { CardNames.display($0).primary } ?? statusText).font(.pa(10, .semibold)).foregroundStyle(.white).lineLimit(1).frame(width: 72)
            Text(statusText).font(.pa(9)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).frame(width: 72)
        }
        .padding(4).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.ref.map { CardNames.display($0).primary } ?? "Card"), \(statusText)")
        .accessibilityHint("Shows the capture, candidates and options")
    }

    private var statusText: String { item.state == .pending ? (processing ? "Processing" : "Queued") : item.state.label }

    @ViewBuilder private var badge: some View {
        switch item.state {
        case .pending: ProgressView().tint(.white).scaleEffect(0.7).frame(width: 20, height: 20).background(.black.opacity(0.6), in: Circle())
        case .matched: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green).background(Circle().fill(.white))
        case .needsReview: Image(systemName: "questionmark.circle.fill").foregroundStyle(Color.orange).background(Circle().fill(.white))
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.coral).background(Circle().fill(.white))
        case .retake: Image(systemName: "camera.rotate.fill").foregroundStyle(Theme.coral).background(Circle().fill(.white))
        default: EmptyView()
        }
    }
}

// MARK: - Matching

enum ScanMatcher {
    struct Candidate {
        var ref: CardRef
        var score: ScanScore
        var artworkStrong = false
    }
    struct Result {
        var ocr = ""
        var best: Candidate?
        var alternatives: [Candidate] = []
        var state: ScanItemState = .failed
        var variantKey: String?
        var finishStatus = ""
        var evidence: [String] = []
        var failure: String?
    }

    /// Recognition on the cropped card only: OCR signals, candidate printings, reranking by agreement
    /// and conflict, then artwork similarity. The base printing is chosen first; the finish separately.
    static func match(card cg: CGImage, langs: [CardLang], quadFound: Bool) async -> Result {
        var r = Result()
        let lines = await recognizeText(cg)
        r.ocr = lines.joined(separator: "\n")
        if lines.count < 2 && !quadFound {
            r.state = .retake
            r.failure = "No card was readable inside the outline. Fill the outline with the card, avoid glare and retake."
            return r
        }
        let sig = ScanSignals.parse(lines)
        let text = lines.joined(separator: " ")

        // Candidate printings from the species named on the card and from the name line.
        var pool: [String: CardRef] = [:]
        let species = Array(SpeciesDB.shared.speciesMentioned(in: text).prefix(2))
        for s in species {
            for lang in langs {
                guard let briefs = try? await CatalogAPI.shared.cards(lang, dexId: s.id) else { continue }
                for b in briefs { let ref = CardRef(lang: lang, brief: b); if PhysicalPolicy.isPhysical(ref) { pool[ref.key] = ref } }
            }
        }
        if species.isEmpty || sig.category == "Trainer", var name = sig.nameLine {
            if let suf = sig.suffix, name.hasSuffix(suf) { name = String(name.dropLast(suf.count)).trimmingCharacters(in: .whitespaces) }
            for lang in langs where name.count >= 2 {
                guard let briefs = try? await CatalogAPI.shared.cards(lang, name: name) else { continue }
                for b in briefs.prefix(80) { let ref = CardRef(lang: lang, brief: b); if PhysicalPolicy.isPhysical(ref) { pool[ref.key] = ref } }
            }
        }
        guard !pool.isEmpty else {
            r.state = quadFound ? .failed : .retake
            r.failure = "Couldn't read a Pokémon or card name. Search manually, or retake with less glare."
            return r
        }

        // Quick pass on catalog briefs (name, number, language), then full facts for the best ten.
        let quick = pool.values.map { ref -> (CardRef, Int) in
            let f = CardFacts(key: ref.key, lang: ref.lang, name: ref.name, localId: ref.localId, setId: ref.setId)
            return (ref, ScanScorer.score(f, sig).score)
        }.sorted { $0.1 > $1.1 }
        var cands: [Candidate] = []
        var details: [String: CardDetail] = [:]
        for (ref, _) in quick.prefix(10) {
            var ref = ref
            var facts = CardFacts(key: ref.key, lang: ref.lang, name: ref.name, localId: ref.localId, setId: ref.setId)
            if let d = try? await CatalogAPI.shared.card(ref.lang, ref.cardId) {
                details[ref.key] = d
                facts.official = d.set?.cardCount?.official
                facts.hp = d.hp
                facts.illustrator = d.illustrator
                facts.category = d.category
                if let n = d.set?.name { ref.setName = n }
            }
            cands.append(Candidate(ref: ref, score: ScanScorer.score(facts, sig)))
        }
        cands.sort { $0.score.score > $1.score.score }

        // Artwork similarity for the leading candidates (a tie-breaker, never the only signal).
        if let capture = featurePrint(cg) {
            for i in cands.indices.prefix(6) {
                let ref = cands[i].ref
                guard let url = ImageResolver.url(key: ref.key, base: ref.image, quality: .low),
                      let fetched = try? await URLSession.shared.data(from: url), let img = UIImage(data: fetched.0),
                      let up = ScanGeometry.upright(img, maxSide: 600), let fp = featurePrint(up) else { continue }
                var dist: Float = 0
                if (try? capture.computeDistance(&dist, to: fp)) != nil {
                    let bonus = max(0, min(25, Int((1.0 - Double(dist)) * 40)))
                    if bonus > 0 {
                        cands[i].score.score += bonus
                        cands[i].score.agreements.append("Artwork similarity \(bonus >= 15 ? "strong" : "weak")")
                        cands[i].artworkStrong = bonus >= 15
                    }
                }
            }
            cands.sort { $0.score.score > $1.score.score }
        }

        let best = cands[0]
        r.best = best
        r.alternatives = Array(cands.dropFirst().prefix(2))
        r.state = ScanScorer.status(best: best.score, runnerUp: cands.count > 1 ? cands[1].score : nil, artworkStrong: best.artworkStrong)
        r.evidence = best.score.agreements + best.score.conflicts.map { "⚠︎ " + $0 }
        if r.state == .failed { r.failure = "No reliable match. Check the candidates or search manually." }
        if let d = details[best.ref.key] {
            let vs = d.cardVariants
            if vs.count == 1 {
                r.variantKey = vs[0].key
                r.finishStatus = "Only one variant is catalogued (\(vs[0].summary))."
            } else {
                r.finishStatus = "\(vs.count) variants exist. A photo can't confirm foil: tilt the card under light, then choose the finish in review."
            }
        } else {
            r.finishStatus = "Card details didn't load; choose the finish in review."
        }
        return r
    }

    static func featurePrint(_ cg: CGImage) -> VNFeaturePrintObservation? {
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([req])
        return req.results?.first
    }

    static func recognizeText(_ cg: CGImage) async -> [String] {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = false
                req.recognitionLanguages = ["ja-JP", "en-US"]
                do {
                    try VNImageRequestHandler(cgImage: cg, orientation: .up).perform([req])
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
    /// Called after the capture is removed so the scanner can prompt a retake.
    var onRetake: (() -> Void)? = nil
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CardRef] = []
    @State private var searching = false

    private var evidence: [String] { item.evidence.split(separator: "\n").map(String.init) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let d = item.thumbnail, let img = UIImage(data: d) {
                        Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("The analyzed capture (only the area inside the outline)")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Label(item.state.label, systemImage: icon).font(.pa(15, .bold)).foregroundStyle(item.state == .matched ? Theme.green : Theme.coral)
                        if !item.failure.isEmpty { Text(item.failure).font(.pa(13)).foregroundStyle(Theme.secondary) }
                        ForEach(evidence, id: \.self) { e in
                            let conflict = e.hasPrefix("⚠︎")
                            Label(conflict ? String(e.dropFirst(2)) : e, systemImage: conflict ? "exclamationmark.triangle" : "checkmark")
                                .font(.pa(12)).foregroundStyle(conflict ? Theme.coral : Theme.secondary)
                                .accessibilityLabel((conflict ? "Conflict: " : "Agrees: ") + e)
                        }
                        Text("Status comes from which printed details agree or conflict, not from a calibrated probability.")
                            .font(.pa(11)).foregroundStyle(Theme.secondary)
                    }
                    HStack(spacing: 10) {
                        Button { item.state = .discarded; try? ctx.save(); dismiss(); onRetake?() } label: {
                            Label("Retake", systemImage: "camera.rotate").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        Button(role: .destructive) { item.state = .discarded; try? ctx.save(); dismiss() } label: {
                            Label("Remove", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }
                    if let best = item.ref {
                        Text("Current match").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                        choice(best, selected: true)
                    }
                    let alts = item.alternatives
                    if !alts.isEmpty {
                        Text("Other likely matches").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                        ForEach(alts) { a in choice(a, selected: false) }
                    }
                    Text("Search manually").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                    HStack {
                        SearchField(placeholder: "Name or 日本語名", text: $query).onSubmit { Task { await search() } }
                        Button("Search") { Task { await search() } }.buttonStyle(.borderedProminent).tint(Theme.accent)
                    }
                    if searching { ProgressView().frame(maxWidth: .infinity) }
                    ForEach(results.prefix(40)) { r in choice(r, selected: false) }
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle("Capture details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var icon: String {
        switch item.state {
        case .matched: return "checkmark.circle.fill"
        case .needsReview: return "questionmark.circle.fill"
        case .retake: return "camera.rotate.fill"
        case .pending: return "hourglass"
        default: return "xmark.circle.fill"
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
                    let dn = CardNames.display(r)
                    Text(dn.primary).font(.pa(15, .bold)).foregroundStyle(Theme.text)
                    if let j = dn.secondary { Text(j).font(.pa(12)).foregroundStyle(Theme.secondary) }
                    Text("\(r.lang.label) · \(r.setName ?? r.setId) · No. \(r.localId)").font(.pa(12)).foregroundStyle(Theme.secondary)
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
                    Text(item.ref.map { CardNames.display($0).primary } ?? "No match").font(.headline)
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
        let remaining = allItems.filter { $0.sessionId == session.uid && ($0.state == .pending || $0.state == .matched || $0.state == .needsReview || $0.state == .failed || $0.state == .retake) }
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
