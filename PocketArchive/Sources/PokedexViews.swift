import SwiftUI
import SwiftData

struct PokedexView: View {
    @Query private var snapshots: [CardSnapshot]
    @Query private var holdings: [Holding]
    @State private var query = ""
    @State private var gen: Int? = nil
    @State private var showGens = false
    @AppStorage("animateSprites") private var animate = true
    @State private var caughtOnly: Bool? = nil

    var body: some View {
        let own = Ownership(holdings)
        let caught = Set(snapshots.filter { own.owns($0.cardKey) }.flatMap(\.dexIds))
        let db = SpeciesDB.shared
        let total = db.all.count
        let caughtCount = db.all.filter { caught.contains($0.id) }.count
        let list = db.search(query).filter { gen == nil || $0.gen == gen }.filter { s in
            guard let c = caughtOnly else { return true }
            return caught.contains(s.id) == c
        }

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(caughtCount)").font(.pa(30, .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                    Text("/ \(total) Caught").font(.pa(16, .semibold)).foregroundStyle(Theme.secondary)
                    Spacer()
                    Text("\(total == 0 ? 0 : Int(Double(caughtCount) / Double(total) * 100))%")
                        .font(.pa(26, .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                }
                ProgressLine(value: total == 0 ? 0 : Double(caughtCount) / Double(total))
                Text("A species is caught when you own at least one card that features it.")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
                SearchField(placeholder: "Search Pokémon (English, 日本語, #)", text: $query)
                HStack(spacing: 10) {
                    Button { showGens = true } label: {
                        HStack {
                            Text(gen.map { "Generation \(roman($0))" } ?? "All Generations").font(.pa(15, .semibold))
                            Spacer()
                            Image(systemName: "chevron.down")
                        }
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 14).frame(minHeight: 46)
                        .background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                    }
                    .buttonStyle(.plain)
                    Toggle(isOn: $animate) { Image(systemName: "sparkles") }
                        .toggleStyle(.button).tint(Theme.blue)
                        .accessibilityLabel("Sprite animation")
                }
                Segmented(items: [(Bool?.none, "All"), (Bool?.some(true), "Caught"), (Bool?.some(false), "Missing")], selection: $caughtOnly, compact: true)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(list) { s in
                        NavigationLink(value: Route.species(s.id)) {
                            SpeciesTile(species: s, caught: caught.contains(s.id), animate: animate)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Pokédex")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showGens) {
            GenerationSheet(selection: $gen, generations: db.generations)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }
}

func roman(_ n: Int) -> String {
    let table: [(Int, String)] = [(10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
    var n = n, out = ""
    for (v, s) in table { while n >= v { out += s; n -= v } }
    return out
}

struct SpeciesTile: View {
    let species: Species
    let caught: Bool
    let animate: Bool
    @State private var bob = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: species.spriteURL) { img in
                img.interpolation(.none).resizable().aspectRatio(contentMode: .fit)
            } placeholder: { Color.clear }
            .frame(height: 96)
            .frame(maxWidth: .infinity)
            .saturation(caught ? 1 : 0)
            .opacity(caught ? 1 : 0.45)
            .offset(y: animate && caught && bob ? -3 : 0)
            .animation(animate && caught ? .easeInOut(duration: 1.2).repeatForever(autoreverses: true) : .default, value: bob)
            .onAppear { bob = true }
            Text(species.en).font(.pa(15, .bold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
            HStack {
                Text(species.dexLabel).font(.pa(12, .medium)).monospacedDigit()
                Spacer()
                Text(species.ja).font(.pa(12)).lineLimit(1)
            }.foregroundStyle(Theme.secondary)
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(caught ? Theme.green.opacity(0.4) : Theme.border))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(species.en), \(species.dexLabel), \(caught ? "caught" : "not caught")")
    }
}

struct GenerationSheet: View {
    @Binding var selection: Int?
    let generations: [Int]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            ScrollView {
                VStack(spacing: 10) {
                    row(nil, "All Generations")
                    ForEach(generations, id: \.self) { g in row(g, "Generation \(roman(g))") }
                }
                .padding(16)
            }
            Divider().overlay(Theme.border)
            Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle()).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .padding(.top, 20)
        .screenBackground()
    }

    private func row(_ g: Int?, _ title: String) -> some View {
        Button {
            selection = g
            dismiss()
        } label: {
            HStack {
                Text(title).font(.pa(17, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                if selection == g { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.blue) }
            }
            .padding(.horizontal, 18).frame(minHeight: 56)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Species detail

struct SpeciesDetailView: View {
    let dexId: Int
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]
    @State private var cards: [CardRef] = []
    @State private var loading = true
    @State private var errors: [String] = []
    @State private var message: String?
    @State private var binderMode: BinderMode?
    @State private var createdBinder: UUID?

    var body: some View {
        let s = SpeciesDB.shared.species(dexId)
        let own = Ownership(holdings)
        let scoped = cards.filter { app.scope.langs.contains($0.lang) }
        let have = scoped.filter { own.owns($0.key) }.count
        let ownedValue = snapshots.filter { snap in snap.dexIds.contains(dexId) && own.owns(snap.cardKey) }
            .reduce(into: (cents: 0, priced: 0, total: 0)) { acc, snap in
                acc.total += 1
                if let c = snap.usdPrices.values.max() { acc.cents += c; acc.priced += 1 }
            }

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let s {
                    ZStack(alignment: .top) {
                        LinearGradient(colors: [Theme.typeColor(s.types.first ?? "").opacity(0.55), Theme.bg], startPoint: .top, endPoint: .bottom)
                            .frame(height: 260)
                            .padding(.horizontal, -16)
                        VStack(spacing: 8) {
                            AsyncImage(url: s.artworkURL) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: { ProgressView() }
                                .frame(height: 170)
                            Text(s.en).font(.pa(30, .heavy)).foregroundStyle(Theme.text)
                            Text("\(s.ja) · \(s.dexLabel)").font(.pa(15, .semibold)).foregroundStyle(Theme.secondary)
                            HStack(spacing: 6) {
                                ForEach(s.types, id: \.self) { t in
                                    Text(t.capitalized).font(.pa(13, .bold))
                                        .padding(.horizontal, 10).padding(.vertical, 4)
                                        .foregroundStyle(Theme.typeColor(t))
                                        .overlay(Capsule().stroke(Theme.typeColor(t), lineWidth: 1.5))
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                    evolutions(s)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        stat("Cards (\(app.scope.label))", loading ? "…" : "\(scoped.count)")
                        stat("You own", "\(have)/\(scoped.count)")
                        stat("Height", s.heightText ?? "Unknown")
                        stat("Weight", s.weightText ?? "Unknown")
                        stat("Your value", app.hideValues ? "••••" : (ownedValue.priced == 0 ? "Unavailable" : Money.format(cents: ownedValue.cents, currency: "USD")))
                        stat("Priced", "\(ownedValue.priced) of \(ownedValue.total) owned")
                    }
                    ProgressLine(value: scoped.isEmpty ? 0 : Double(have) / Double(scoped.count), gradient: [Theme.green, Theme.accent])
                    ScopePicker()
                    HStack(spacing: 10) {
                        Button { createMasterSet(s) } label: { Label("Master Set list", systemImage: "list.star") }
                            .buttonStyle(SecondaryButtonStyle())
                        Menu {
                            Button("Unique Artwork binder") { binderMode = .artwork }
                            Button("Every Printing (master set) binder") { binderMode = .printing }
                        } label: {
                            Label("Create binder", systemImage: "book.closed")
                                .font(.pa(15, .semibold)).foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.deep, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
                        }
                    }
                    if Cameos.hasCameo(s.id, langs: app.scope.langs) {
                        NavigationLink(value: Route.cameos(s.id)) {
                            Label("Cameo cards (\(Cameos.forSpecies(s.id).count) verified)", systemImage: "eye")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("cameo-cards")
                    }
                    if let message { Text(message).font(.pa(13)).foregroundStyle(Theme.green) }
                    ForEach(errors, id: \.self) { e in Text(e).font(.pa(12)).foregroundStyle(Theme.coral) }
                    if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                    CardGridSection(refs: scoped)
                } else {
                    EmptyState(icon: "questionmark.circle", title: "Unknown species", message: "No species #\(dexId) in the bundled Pokédex.")
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle(s?.en ?? "Species")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: Binding(get: { binderMode.map { ModeBox(mode: $0) } }, set: { binderMode = $0?.mode })) { box in
            if let s {
                BinderStartSheet(preset: BinderRule(kind: .species, dexIds: [s.id]),
                                 presetName: "\(s.en) \(box.mode == .artwork ? "artwork" : "master set")",
                                 presetRefs: cards.filter { PhysicalPolicy.isPhysical($0) }, presetMode: box.mode,
                                 onCreate: { createdBinder = $0 })
            }
        }
        .navigationDestination(item: $createdBinder) { BinderDetailView(binderId: $0) }
    }

    private struct ModeBox: Identifiable { let mode: BinderMode; var id: String { mode.rawValue } }

    private func evolutions(_ s: Species) -> some View {
        let prev = s.from.flatMap { SpeciesDB.shared.species($0) }
        let next = SpeciesDB.shared.evolutions(of: s)
        let all = (prev.map { [$0] } ?? []) + next
        return Group {
            if !all.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(all) { e in
                            NavigationLink(value: Route.species(e.id)) {
                                HStack(spacing: 6) {
                                    AsyncImage(url: e.spriteURL) { $0.interpolation(.none).resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                                        .frame(width: 36, height: 36)
                                    Text((e.id == prev?.id ? "← " : "→ ") + e.en).font(.pa(14, .semibold)).foregroundStyle(Theme.text)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Theme.panel, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.pa(12, .medium)).foregroundStyle(Theme.secondary)
            Text(value).font(.pa(16, .bold)).monospacedDigit().foregroundStyle(Theme.text)
                .lineLimit(2).minimumScaleFactor(0.7)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard cards.isEmpty else { return }
        loading = true
        var out: [CardRef] = []
        var errs: [String] = []
        for lang in CardLang.allCases {
            do {
                let briefs = try await CatalogAPI.shared.cards(lang, dexId: dexId)
                out += briefs.map { CardRef(lang: lang, brief: $0) }.physicalOnly()
            } catch {
                errs.append("\(lang.label) cards: \(error.localizedDescription)")
            }
        }
        cards = out
        errors = errs
        loading = false
    }

    private func createMasterSet(_ s: Species) {
        let l = CardList(name: "\(s.en) Master Set", kind: .dynamic)
        l.ruleDexId = s.id
        l.ruleLangsCSV = app.scope.langs.map(\.rawValue).joined(separator: ",")
        l.coverImage = cards.first?.image
        ctx.insert(l)
        try? ctx.save()
        message = "Created \"\(l.name)\" (\(app.scope.label), one of each printing). Find it in Lists."
    }

    private func createBinder(_ s: Species, _ refs: [CardRef]) {
        let ordered = refs.sorted { a, b in
            if a.lang != b.lang { return a.lang == .en }
            return a.setId == b.setId ? naturalLess(a.localId, b.localId) : naturalLess(a.setId, b.setId)
        }
        let b = Binder(name: "\(s.en) (\(app.scope.label))", source: "Species #\(s.id)", scope: app.scope, refs: ordered)
        ctx.insert(b)
        try? ctx.save()
        message = "Binder created with \(ordered.count) pockets. Open it from Profile → Binders."
    }
}

struct IllustratorView: View {
    let name: String
    @Environment(AppState.self) private var app
    @State private var cards: [CardRef] = []
    @State private var loading = true
    @State private var errors: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TitlePill(title: name, systemImage: "paintbrush.pointed")
                Text("Every catalog card credited to \(name). Name spellings can differ between sources, so some cards may be credited under another spelling.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                ScopePicker()
                ForEach(errors, id: \.self) { Text($0).font(.pa(12)).foregroundStyle(Theme.coral) }
                if loading { ProgressView().frame(maxWidth: .infinity).padding() }
                CardGridSection(refs: cards.filter { app.scope.langs.contains($0.lang) })
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Illustrator")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard cards.isEmpty else { return }
            var out: [CardRef] = []
            for lang in CardLang.allCases {
                do { out += try await CatalogAPI.shared.cards(lang, illustrator: name).map { CardRef(lang: lang, brief: $0) }.physicalOnly() }
                catch { errors.append("\(lang.label): \(error.localizedDescription)") }
            }
            cards = out
            loading = false
        }
    }
}
