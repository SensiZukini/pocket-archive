import SwiftUI
import SwiftData
import PhotosUI
import Vision
import UIKit

struct SearchView: View {
    @Environment(AppState.self) private var app
    @AppStorage("recentSearches") private var recentRaw = ""
    @State private var query = ""
    @State private var results: [CardRef] = []
    @State private var speciesHits: [Species] = []
    @State private var searching = false
    @State private var error: String?
    @State private var scanner = false
    @State private var searchTask: Task<Void, Never>?

    private var recents: [String] { recentRaw.split(separator: "\n").map(String.init) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TitlePill(title: "Search", systemImage: "magnifyingglass")
                SearchField(placeholder: "Card name, 日本語名, number…", text: $query)
                    .onSubmit { run(query, remember: true) }
                    .submitLabel(.search)
                ScopePicker()
                Button { scanner = true } label: { Label("Card Scanner", systemImage: "camera.viewfinder") }
                    .buttonStyle(PrimaryButtonStyle())

                if !speciesHits.isEmpty {
                    Text("Pokémon").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(speciesHits.prefix(12)) { s in
                                NavigationLink(value: Route.species(s.id)) {
                                    HStack(spacing: 6) {
                                        AsyncImage(url: s.spriteURL) { $0.interpolation(.none).resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                                            .frame(width: 32, height: 32)
                                        Text("\(s.en) · \(s.ja)").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 6).background(Theme.panel, in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }

                if searching { ProgressView().frame(maxWidth: .infinity).padding() }
                if let error { ErrorBanner(message: error) { run(query, remember: false) } }

                if query.isEmpty && results.isEmpty {
                    if !recents.isEmpty {
                        HStack {
                            Text("Recent searches").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                            Spacer()
                            Button("Clear") { recentRaw = "" }.font(.system(size: 13))
                        }
                        ForEach(recents, id: \.self) { r in
                            Button { query = r; run(r, remember: true) } label: {
                                Label(r, systemImage: "clock.arrow.circlepath").foregroundStyle(Theme.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain)
                        }
                    } else {
                        EmptyState(icon: "sparkle.magnifyingglass", title: "Find any card", message: "Search by English or Japanese name (e.g. Absol or アブソル), or scan a card with the camera.")
                    }
                } else if !searching {
                    Text("\(results.count) cards · \(app.scope.label)").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    if !results.isEmpty { CardGridSection(refs: results) }
                    else if error == nil && !query.isEmpty {
                        EmptyState(icon: "magnifyingglass", title: "No matches", message: "Try the other language's name, fewer words, or browse the Pokémon page instead.")
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: query) { _, new in
            speciesHits = new.count >= 2 ? Array(SpeciesDB.shared.search(new).prefix(12)) : []
            searchTask?.cancel()
            guard new.count >= 2 else { results = []; return }
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if Task.isCancelled { return }
                await search(new)
            }
        }
        .onChange(of: app.scope) { _, _ in if !query.isEmpty { run(query, remember: false) } }
        .fullScreenCover(isPresented: $scanner) { ScannerView() }
        .appDestinations()
    }

    private func run(_ q: String, remember: Bool) {
        if remember, !q.isEmpty {
            var r = recents.filter { $0 != q }
            r.insert(q, at: 0)
            recentRaw = r.prefix(10).joined(separator: "\n")
        }
        searchTask?.cancel()
        searchTask = Task { await search(q) }
    }

    @MainActor
    private func search(_ q: String) async {
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        searching = true
        error = nil
        var out: [CardRef] = []
        var failures: [String] = []
        for lang in app.scope.langs {
            do {
                // Search both by card name and, when the text names a species in another
                // language, by National Dex number so アブソル finds English Absol too.
                var briefs = try await CatalogAPI.shared.cards(lang, name: trimmed)
                if let s = SpeciesDB.shared.search(trimmed).first, briefs.isEmpty || normalize(s.en) == normalize(trimmed) || normalize(s.ja) == normalize(trimmed) {
                    let byDex = try await CatalogAPI.shared.cards(lang, dexId: s.id)
                    let known = Set(briefs.map(\.id))
                    briefs += byDex.filter { !known.contains($0.id) }
                }
                out += briefs.map { CardRef(lang: lang, brief: $0) }
            } catch {
                failures.append("\(lang.label): \(error.localizedDescription)")
            }
        }
        if Task.isCancelled { return }
        results = out
        error = failures.isEmpty ? nil : failures.joined(separator: "\n")
        searching = false
    }
}

// MARK: - Scanner

struct ScanCandidate: Identifiable {
    let ref: CardRef
    let score: Int
    let evidence: [String]
    var id: String { ref.key }
}

/// On-device card identification: Vision OCR (English + Japanese) → species/number extraction →
/// catalog lookup → ranked candidates with the evidence that matched. Nothing is added until
/// the user confirms an exact card.
struct ScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app
    @State private var photoItem: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var showCamera = false
    @State private var stage = "Take or choose a photo of one card, front side, filling most of the frame."
    @State private var working = false
    @State private var ocrLines: [String] = []
    @State private var candidates: [ScanCandidate] = []
    @State private var manual = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let image {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 300).frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Text(stage).font(.system(size: 15)).foregroundStyle(Theme.secondary)
                    HStack(spacing: 10) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                                .buttonStyle(PrimaryButtonStyle())
                        }
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("Photo library", systemImage: "photo")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Theme.deep, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
                        }
                    }
                    if working { ProgressView("Reading card…").frame(maxWidth: .infinity) }

                    if !candidates.isEmpty {
                        Text("Pick the exact card").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                        Text("Same artwork can appear in several sets and languages. Foil, stamps, edition and condition can't be judged from a photo; choose them on the card page.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        ForEach(candidates.prefix(30)) { c in
                            Button {
                                let ref = c.ref
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { app.open(ref) }
                            } label: {
                                HStack(spacing: 12) {
                                    CardImage(base: c.ref.image).frame(width: 70)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(c.ref.name).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                                        Text("\(c.ref.lang.label) · \(c.ref.setId) · No. \(c.ref.localId)").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                                        ForEach(c.evidence, id: \.self) { e in
                                            Label(e, systemImage: "checkmark").font(.system(size: 12)).foregroundStyle(Theme.green)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                            }.buttonStyle(.plain)
                        }
                    }

                    if !ocrLines.isEmpty {
                        DisclosureGroup("Text read from the photo (\(ocrLines.count) lines)") {
                            Text(ocrLines.joined(separator: "\n")).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .foregroundStyle(Theme.text)
                    }

                    if image != nil && !working {
                        Divider().overlay(Theme.border)
                        Text("Not right? Type the name to match manually").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                        HStack {
                            SearchField(placeholder: "Name or 日本語名", text: $manual)
                            Button("Match") { Task { await identify(lines: ocrLines + [manual], manualName: manual) } }
                                .buttonStyle(.borderedProminent).tint(Theme.yellow).foregroundStyle(Theme.deep)
                        }
                    }
                    Text("Recognition runs on this iPhone with Apple Vision (English and Japanese). Photos aren't uploaded or stored.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle("Card Scanner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $showCamera) {
                CameraPicker { img in
                    if let img { Task { await process(img) } }
                }
                .ignoresSafeArea()
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        await process(img)
                    } else {
                        stage = "Couldn't load that photo. Try another one."
                    }
                }
            }
        }
    }

    @MainActor
    private func process(_ img: UIImage) async {
        image = img
        candidates = []
        working = true
        stage = "Reading text on the card…"
        let lines = await recognizeText(img)
        ocrLines = lines
        if lines.isEmpty {
            working = false
            stage = "No text found. Use a brighter, sharper photo, or type the name below."
            return
        }
        await identify(lines: lines, manualName: nil)
    }

    @MainActor
    private func identify(lines: [String], manualName: String?) async {
        working = true
        let text = lines.joined(separator: " ")
        // Collector number such as "064/101", "64/100" or promo codes like "SV-P 123".
        var number: String?
        var total: String?
        if let m = text.range(of: #"(\d{1,3})\s*/\s*(\d{1,3})"#, options: .regularExpression) {
            let parts = text[m].split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { number = parts[0]; total = parts[1] }
        }
        var species = SpeciesDB.shared.speciesMentioned(in: manualName ?? text)
        if species.isEmpty, let manualName, let s = SpeciesDB.shared.search(manualName).first { species = [s] }
        guard !species.isEmpty || manualName != nil else {
            working = false
            stage = "Read the text but couldn't spot a Pokémon name. Type the name below to match."
            return
        }
        stage = "Looking up \(species.prefix(2).map(\.en).joined(separator: ", "))\(number.map { " · No. \($0)" } ?? "")…"
        var found: [ScanCandidate] = []
        for s in species.prefix(2) {
            for lang in CardLang.allCases {
                guard let briefs = try? await CatalogAPI.shared.cards(lang, dexId: s.id) else { continue }
                for b in briefs {
                    var score = 10
                    var ev = ["Name: \(lang == .ja ? s.ja : s.en)"]
                    if let number, Int(b.localId) == Int(number) {
                        score += 50; ev.append("Number \(number)\(total.map { "/\($0)" } ?? "") matches")
                    }
                    let hasJA = text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
                    if (lang == .ja) == hasJA { score += 8; ev.append("Language looks \(lang.label)") }
                    found.append(ScanCandidate(ref: CardRef(lang: lang, brief: b), score: score, evidence: ev))
                }
            }
        }
        if let manualName, species.isEmpty, !manualName.isEmpty {
            for lang in CardLang.allCases {
                if let briefs = try? await CatalogAPI.shared.cards(lang, name: manualName) {
                    found += briefs.map { ScanCandidate(ref: CardRef(lang: lang, brief: $0), score: 5, evidence: ["Name search: \(manualName)"]) }
                }
            }
        }
        candidates = found.sorted { $0.score == $1.score ? naturalLess($0.ref.localId, $1.ref.localId) : $0.score > $1.score }
        working = false
        stage = candidates.isEmpty ? "No catalog matches. Check your connection or type the name." :
            (candidates.first?.score ?? 0) >= 60 ? "Best matches first. Confirm the exact card." : "Number not matched; showing every printing of this Pokémon. Pick yours."
    }

    private func recognizeText(_ img: UIImage) async -> [String] {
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
                    let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    cont.resume(returning: lines)
                } catch {
                    cont.resume(returning: [])
                }
            }
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onImage(info[.originalImage] as? UIImage)
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onImage(nil)
            parent.dismiss()
        }
    }
}
