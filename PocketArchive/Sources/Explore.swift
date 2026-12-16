import SwiftUI
import SwiftData

// MARK: - Explore (tab root)

struct ExploreView: View {
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Explore").font(.pa(30, .heavy)).foregroundStyle(Theme.text)
                    Spacer()
                    ScopeBadge()
                }
                NavigationLink(value: Route.search) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.pa(18, .semibold))
                        Text("Search cards, 日本語名, numbers…").font(.pa(16))
                        Spacer()
                    }
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 14).frame(minHeight: 52)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("explore-search")

                Text("Catalogs").font(.pa(18, .bold)).foregroundStyle(Theme.text)
                ForEach(CardLang.allCases) { lang in
                    NavigationLink(value: Route.seriesList(lang)) {
                        catalogCard(lang)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("catalog-\(lang.rawValue)")
                }

                Text("Discover").font(.pa(18, .bold)).foregroundStyle(Theme.text)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    tile("circle.circle", "Pokédex", "1,025 species", Theme.accent, .pokedex)
                    tile("square.stack.3d.down.right", "Printing explorer", "Editions & finishes", Theme.accent2, .printingExplorer)
                    tile("sparkles.rectangle.stack", "Finish guide", "Holo, reverse, stamps", Theme.blue, .finishGuide)
                    tile("theatermasks", "Card-show mode", "Wants at a glance", Theme.green, .cardShow)
                    tile("square.grid.2x2", "Connecting art", "\(ConnectingArt.groups.count) verified groups", Theme.coral, .connectingArt)
                    tile("heart.text.square", "Wishlist", "Targets & marketplace links", Theme.accent, .wishlist)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .appDestinations()
    }

    private func catalogCard(_ lang: CardLang) -> some View {
        HStack(spacing: 14) {
            Text(lang.short).font(.pa(17, .heavy)).foregroundStyle(Theme.onAccent)
                .frame(width: 44, height: 44)
                .background(LinearGradient(colors: lang == .en ? [Theme.accent, Theme.blue] : [Theme.accent2, Theme.coral], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 3) {
                Text("\(lang.label) Pokémon TCG").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                Text(lang == .en ? "International English releases" : "日本語版 · Japanese releases & promos")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.border))
    }

    private func tile(_ icon: String, _ title: String, _ sub: String, _ tint: Color, _ route: Route) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.pa(20, .semibold)).foregroundStyle(tint)
                    .frame(width: 40, height: 40).background(tint.opacity(Theme.colorful ? 0.18 : 0.08), in: RoundedRectangle(cornerRadius: 12))
                Text(title).font(.pa(15, .bold)).foregroundStyle(Theme.text)
                Text(sub).font(.pa(12)).foregroundStyle(Theme.secondary)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.border))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Collection (tab root)

struct CollectionView: View {
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]

    var body: some View {
        let own = Ownership(holdings)
        let owned = snapshots.filter { own.owns($0.cardKey) }
        let review = holdings.filter { !$0.disposed && $0.needsVariantReview }.count
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Collection").font(.pa(30, .heavy)).foregroundStyle(Theme.text)
                CollectionValueChart()
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    small("checkmark.shield", "Quality center", review > 0 ? "\(review) to review" : "All tidy", .qualityCenter)
                    small("arrow.up.circle", "Upgrades", "\(holdings.filter { $0.upgradeWanted && !$0.disposed }.count) wanted", .upgrades)
                    small("map", "Missing-card planner", "Finish a set", .planner)
                    small("book.closed", "Binders", "Layouts & PDFs", .binders)
                }
                if owned.isEmpty {
                    EmptyState(icon: "tray", title: "Your collection is empty", message: "Scan a stack or open any card and tap + to add it. Nothing is added automatically.")
                } else {
                    CardGridSection(refs: owned.map(\.ref))
                }
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .appDestinations()
    }

    private func small(_ icon: String, _ title: String, _ sub: String, _ route: Route) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.pa(17, .semibold)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.pa(14, .bold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
                    Text(sub).font(.pa(11)).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Artists

struct ArtistEntry: Identifiable, Hashable {
    let key: String
    let name: String
    var credits: [String]
    var langs: Set<CardLang>
    var id: String { key }
}

enum ArtistDirectory {
    static func key(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "\"", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Merges spellings that differ only in case/punctuation and drops upstream records that are
    /// a name repeated twice (a known catalog glitch), keeping the original credits visible.
    static func build(_ lists: [(CardLang, [String])]) -> [ArtistEntry] {
        var map: [String: ArtistEntry] = [:]
        for (lang, names) in lists {
            for raw in names {
                let n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !n.isEmpty else { continue }
                let k = key(n)
                guard !k.isEmpty, !isDoubled(k) else { continue }
                if var e = map[k] {
                    if !e.credits.contains(n) { e.credits.append(n) }
                    e.langs.insert(lang)
                    map[k] = e
                } else {
                    map[k] = ArtistEntry(key: k, name: n.replacingOccurrences(of: "\"\"", with: "\""), credits: [n], langs: [lang])
                }
            }
        }
        return map.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func isDoubled(_ k: String) -> Bool {
        let w = k.split(separator: " ")
        guard w.count >= 2, w.count % 2 == 0 else { return false }
        return Array(w[0..<(w.count / 2)]) == Array(w[(w.count / 2)...])
    }
}

struct ArtistsView: View {
    @State private var artists: [ArtistEntry] = []
    @State private var query = ""
    @State private var loading = true
    @State private var errors: [String] = []

    var body: some View {
        let q = ArtistDirectory.key(query)
        let shown = artists.filter { q.isEmpty || $0.key.contains(q) }
        let groups = Dictionary(grouping: shown) { a -> String in
            guard let c = a.key.first else { return "#" }
            return c.isLetter ? String(c).uppercased() : "#"
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12, pinnedViews: []) {
                Text("Artists").font(.pa(30, .heavy)).foregroundStyle(Theme.text)
                Text("The illustrators behind every printing. Credits come from the catalog; spellings that differ only in punctuation are merged.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                SearchField(placeholder: "Search artists", text: $query)
                ForEach(errors, id: \.self) { Text($0).font(.pa(12)).foregroundStyle(Theme.coral) }
                if loading { ProgressView().frame(maxWidth: .infinity).padding(30) }
                if !loading && shown.isEmpty { EmptyState(icon: "paintpalette", title: "No artists found", message: "Try another spelling.") }
                Text("\(shown.count) artists").font(.pa(12)).foregroundStyle(Theme.secondary)
                ForEach(groups.keys.sorted(), id: \.self) { letter in
                    Text(letter).font(.pa(14, .heavy)).foregroundStyle(Theme.accent).padding(.top, 6)
                    ForEach(groups[letter] ?? []) { a in
                        NavigationLink(value: Route.artist(a.name, a.credits)) {
                            HStack(spacing: 12) {
                                // Deterministic crop of one credited card's illustration (CardCorpus record), or initials.
                                ArtworkCropThumb(picture: a.credits.lazy.compactMap { ArtistReps.match($0)?.rep.picture }.first,
                                                 fallback: String(a.key.prefix(1)).uppercased(), size: 44)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).font(.pa(15, .semibold)).foregroundStyle(Theme.text)
                                    Text(a.langs.sorted { $0.rawValue < $1.rawValue }.map(\.label).joined(separator: " · ")).font(.pa(11)).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                            }
                            .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .task { if artists.isEmpty { await load() } }
        .refreshable { await load() }
        .appDestinations()
    }

    private func load() async {
        var lists: [(CardLang, [String])] = []
        var errs: [String] = []
        for lang in CardLang.allCases {
            do { lists.append((lang, try await CatalogAPI.shared.illustrators(lang))) }
            catch { errs.append("\(lang.label): \(error.localizedDescription)") }
        }
        artists = ArtistDirectory.build(lists)
        errors = errs
        loading = false
    }
}

/// Artist gallery: every physical printing credited to any of the artist's spellings.
struct ArtistDetailView: View {
    let name: String
    let credits: [String]
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @State private var cards: [CardRef] = []
    @State private var loading = true
    @State private var errors: [String] = []
    @State private var gallery = true
    @State private var showBinder = false
    @State private var createdBinder: UUID?

    var body: some View {
        let own = Ownership(holdings)
        let shown = cards.filter { app.scope.langs.contains($0.lang) }
        let rep = credits.lazy.compactMap { ArtistReps.match($0) }.first
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        ArtworkCropThumb(picture: rep?.rep.picture, fallback: String(name.prefix(1)).uppercased(), size: 64)
                            .accessibilityHidden(true)
                        Text(name).font(.pa(28, .heavy)).foregroundStyle(Theme.text)
                    }
                    if rep != nil {
                        Text("Thumbnail: a crop of one card credited to \(name), not a card scan.").font(.pa(11)).foregroundStyle(Theme.secondary)
                    }
                    if credits.count > 1 { Text("Also credited as: \(credits.filter { $0 != name }.joined(separator: ", "))").font(.pa(12)).foregroundStyle(Theme.secondary) }
                    HStack(spacing: 16) {
                        stat("\(shown.count)", "printings")
                        stat("\(shown.filter { own.owns($0.key) }.count)", "owned")
                        stat("\(Set(shown.map(\.name)).count)", "subjects")
                    }
                }
                ScopePicker()
                Button { showBinder = true } label: { Label("Create artist binder", systemImage: "book.closed") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(loading)
                    .accessibilityIdentifier("artist-binder")
                Segmented(items: [(true, "Gallery"), (false, "Checklist")], selection: $gallery, compact: true)
                ForEach(errors, id: \.self) { Text($0).font(.pa(12)).foregroundStyle(Theme.coral) }
                if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                if gallery {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(shown) { r in
                            CardImage(ref: r, dimmed: !own.owns(r.key))
                                .onTapGesture { app.open(r) }
                                .accessibilityAddTraits(.isButton).accessibilityLabel(r.name)
                        }
                    }
                } else {
                    CardGridSection(refs: shown)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Artist")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showBinder) {
            BinderStartSheet(preset: BinderRule(kind: .artist, credits: credits, artistId: rep?.id),
                             presetName: "\(name) binder", presetRefs: cards, presetMode: .artwork,
                             onCreate: { createdBinder = $0 })
        }
        .navigationDestination(item: $createdBinder) { BinderDetailView(binderId: $0) }
        .task {
            guard cards.isEmpty else { return }
            var out: [CardRef] = []
            var seen = Set<String>()
            for lang in CardLang.allCases {
                for credit in credits {
                    do {
                        for r in try await CatalogAPI.shared.cards(lang, illustrator: credit).map({ CardRef(lang: lang, brief: $0) }).physicalOnly() where seen.insert(r.key).inserted {
                            out.append(r)
                        }
                    } catch { errors.append("\(lang.label): \(error.localizedDescription)") }
                }
            }
            cards = out
            loading = false
        }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.pa(18, .heavy)).monospacedDigit().foregroundStyle(Theme.text)
            Text(l).font(.pa(11)).foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: - Card family / printing explorer

struct CardFamilyView: View {
    let name: String
    let dexIds: [Int]
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @State private var refs: [CardRef] = []
    @State private var loading = true

    var body: some View {
        let own = Ownership(holdings)
        let bySet = Dictionary(grouping: refs, by: { "\($0.lang.rawValue)|\($0.setName ?? $0.setId)" })
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(name).font(.pa(28, .heavy)).foregroundStyle(Theme.text)
                Text("Every printing named \"\(name)\" in the physical English and Japanese catalogs. Open a printing to see its editions, finishes and stamps as separate variants.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                HStack {
                    Text("\(refs.count) printings · \(refs.filter { own.owns($0.key) }.count) owned").font(.pa(13, .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                }
                if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                ForEach(bySet.keys.sorted(), id: \.self) { k in
                    let items = bySet[k] ?? []
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(items.first?.lang.short ?? "").font(.pa(10, .heavy)).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.selected, in: Capsule())
                            Text(items.first?.setName ?? items.first?.setId ?? "").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                        }
                        ForEach(items) { r in
                            Button { app.open(r) } label: { CardRow(ref: r, qty: own.qty(r.key)) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Printings")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard refs.isEmpty else { return }
            var out: [CardRef] = []
            for lang in CardLang.allCases {
                if let dex = dexIds.first, let b = try? await CatalogAPI.shared.cards(lang, dexId: dex) {
                    out += b.map { CardRef(lang: lang, brief: $0) }.filter { lang == .ja || normalize($0.name) == normalize(name) }
                } else if let b = try? await CatalogAPI.shared.cards(lang, name: name) {
                    out += b.filter { normalize($0.name) == normalize(name) }.map { CardRef(lang: lang, brief: $0) }
                }
            }
            // Japanese names differ from English: for species cards keep exact-name matches when possible.
            if let dex = dexIds.first, let s = SpeciesDB.shared.species(dex) {
                let jaExact = out.filter { $0.lang == .ja && normalize($0.name).contains(normalize(s.ja)) }
                let enName = normalize(name)
                let suffix = enName.replacingOccurrences(of: normalize(s.en), with: "")
                if !suffix.isEmpty { out = out.filter { $0.lang == .en || normalize($0.name).hasSuffix(suffix) } }
                else if !jaExact.isEmpty { out = out.filter { $0.lang == .en } + jaExact.filter { normalize($0.name) == normalize(s.ja) } }
            }
            refs = out.physicalOnly().sorted { a, b in a.lang != b.lang ? a.lang == .en : naturalLess(a.setId, b.setId) }
            loading = false
        }
    }
}

/// Entry point for the Printing Explorer: pick a Pokémon, see its printing families.
struct PrintingExplorerView: View {
    @State private var query = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Printing explorer").font(.pa(28, .heavy)).foregroundStyle(Theme.text)
                Text("Pick a Pokémon to compare its printings across sets and languages, then open a printing to see which editions, finishes and stamps exist. Only combinations the catalog lists are shown.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                SearchField(placeholder: "Pokémon name, 日本語名 or #", text: $query)
                ForEach(SpeciesDB.shared.search(query).prefix(query.isEmpty ? 0 : 30)) { s in
                    NavigationLink(value: Route.family(name: s.en, dexIds: [s.id])) {
                        HStack(spacing: 12) {
                            AsyncImage(url: s.spriteURL) { $0.interpolation(.none).resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                                .frame(width: 44, height: 44)
                            Text("\(s.en) · \(s.ja)").font(.pa(15, .semibold)).foregroundStyle(Theme.text)
                            Spacer()
                            Text(s.dexLabel).font(.pa(12)).monospacedDigit().foregroundStyle(Theme.secondary)
                        }
                        .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                if query.isEmpty {
                    EmptyState(icon: "square.stack.3d.down.right", title: "Start with a Pokémon", message: "Try Absol, Charizard or ピカチュウ.")
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Printing explorer")
        .navigationBarTitleDisplayMode(.inline)
    }
}
