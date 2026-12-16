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
    @State private var searchTask: Task<Void, Never>?

    private var recents: [String] { recentRaw.split(separator: "\n").map(String.init) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SearchField(placeholder: "Card name in English or 日本語", text: $query)
                    .onSubmit { run(query, remember: true) }
                    .submitLabel(.search)
                ScopePicker()
                Button { app.tab = .scan } label: { Label("Scan cards", systemImage: "camera.viewfinder") }
                    .buttonStyle(PrimaryButtonStyle())

                if !speciesHits.isEmpty {
                    Text("Pokémon").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(speciesHits.prefix(12)) { s in
                                NavigationLink(value: Route.species(s.id)) {
                                    HStack(spacing: 6) {
                                        AsyncImage(url: s.spriteURL) { $0.interpolation(.none).resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                                            .frame(width: 32, height: 32)
                                        Text("\(s.en) · \(s.ja)").font(.pa(14, .semibold)).foregroundStyle(Theme.text)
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
                            Text("Recent searches").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                            Spacer()
                            Button("Clear") { recentRaw = "" }.font(.pa(13))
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
                    Text("\(results.count) cards · \(app.scope.label)").font(.pa(13)).foregroundStyle(Theme.secondary)
                    if !results.isEmpty { CardGridSection(refs: results) }
                    else if error == nil && !query.isEmpty {
                        EmptyState(icon: "magnifyingglass", title: "No matches", message: "Try the other language's name, fewer words, or browse the Pokémon page instead.")
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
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
                out += briefs.map { CardRef(lang: lang, brief: $0) }.physicalOnly()
            } catch {
                failures.append("\(lang.label): \(error.localizedDescription)")
            }
        }
        // Japanese cards also match their reviewed English name (e.g. a Trainer's English title).
        if app.scope.langs.contains(.ja) {
            let known = Set(out.map(\.key))
            let extra = CardNames.keys(matchingEnglish: trimmed, limit: 24).filter { !known.contains($0) }
            if !extra.isEmpty { out += await BinderSourceLoader.fetch(keys: extra, langs: [.ja]).0.physicalOnly() }
        }
        if Task.isCancelled { return }
        results = out
        error = failures.isEmpty ? nil : failures.joined(separator: "\n")
        searching = false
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

