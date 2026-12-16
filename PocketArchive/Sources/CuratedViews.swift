import SwiftUI
import SwiftData

// MARK: - Small shared pieces

/// Compact language-scope control used in screen headers (replaces the old Explore hero).
struct ScopeBadge: View {
    @Environment(AppState.self) private var app
    var body: some View {
        Menu {
            ForEach(LangScope.allCases) { s in
                Button { app.scope = s } label: { if app.scope == s { Label(s.label, systemImage: "checkmark") } else { Text(s.label) } }
            }
        } label: {
            Label(app.scope == .both ? "EN + JP" : app.scope.label, systemImage: "globe")
                .font(.pa(13, .semibold)).foregroundStyle(Theme.text)
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background(Theme.deep, in: Capsule()).overlay(Capsule().stroke(Theme.border))
        }
        .accessibilityLabel("Card languages: \(app.scope.label)")
        .accessibilityHint("Changes which languages are shown")
    }
}

/// Loads catalog refs for a list of card keys (curated records only store keys).
@Observable
final class RefLoader {
    var refs: [String: CardRef] = [:]
    var errors: [String] = []
    var loading = false

    func load(_ keys: [String]) async {
        let missing = keys.filter { refs[$0] == nil }
        guard !missing.isEmpty else { return }
        loading = true
        let r = await BinderSourceLoader.fetch(keys: missing, langs: CardLang.allCases)
        for ref in r.0 { refs[ref.key] = ref }
        errors = r.1
        loading = false
    }
}

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TitlePill(title: "About the catalog", systemImage: "info.circle")
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Physical cards only").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                        Text("Pocket Archive covers printed English and Japanese Pokémon cards. Pokémon TCG Pocket, the digital game, is excluded by the catalog's series and set records, never by a word in a name: the Japanese physical game is called ポケットモンスターカードゲーム (Pocket Monsters Card Game).")
                            .font(.pa(14)).foregroundStyle(Theme.secondary)
                    }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sources").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                        Text("• Catalog, variants and prices: TCGdex (tcgdex.dev).\n• \(CuratedData.attribution): English names for Japanese cards, shared-artwork identity, connecting-art groups, set logos and artist records, plus card pictures that passed identity checks.\n• Extra English images: Pokémon TCG API image host, matched by set, number and name.\n• Pokédex data: PokéAPI.\nPokémon and card images are © their owners. This is an unofficial fan app.")
                            .font(.pa(14)).foregroundStyle(Theme.secondary)
                    }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("What is curated").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                        Text("• \(ConnectingArt.groups.count) connecting-art groups, from CardCorpus piece records.\n• \(Cameos.records.count) cameo records, each reviewed on the card image. Cameo coverage is incomplete.\n• \(CardNames.curated.count) English names for Japanese cards.\n• Logos for \(SetAssets.count) sets. A set without an official logo shows its symbol or its title; those are fallbacks, not logos.\nNothing here is guessed. Missing data is shown as missing.")
                            .font(.pa(14)).foregroundStyle(Theme.secondary)
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Connecting art

struct ConnectingArtView: View {
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @State private var loader = RefLoader()

    var body: some View {
        let own = Ownership(holdings)
        let langs = app.scope.langs
        let shown = ConnectingArt.groups.filter { langs.contains($0.lang_) }
        let hidden = ConnectingArt.groups.count - shown.count
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack { TitlePill(title: "Connecting art", systemImage: "square.grid.2x2"); Spacer(); ScopeBadge() }
                Text("Cards whose pictures join into one larger image. Only groups recorded by CardCorpus's piece data are listed; nothing is inferred from look-alike art.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                Text("Available: LEGEND pairs (English HeartGold & SoulSilver era and the 30th Celebration set; one Japanese pair) and V-UNION sets (English promos, Japanese VMAX Climax). Japanese HGSS-era LEGEND cards aren't in the piece data yet, so they aren't listed.\(hidden > 0 ? " \(hidden) group\(hidden == 1 ? " is" : "s are") hidden by your language setting." : "")")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
                if shown.isEmpty {
                    EmptyState(icon: "square.grid.2x2", title: "No groups in this language", message: "Switch the language scope to see the other language's groups.")
                }
                ForEach(shown) { g in
                    NavigationLink(value: Route.connectingGroup(g.id)) {
                        HStack(spacing: 12) {
                            ConnectingArrangement(group: g, refs: loader.refs, own: own, cardWidth: g.format == "legend" ? 34 : 30, assembled: false)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(g.title).font(.pa(15, .bold)).foregroundStyle(Theme.text).lineLimit(2)
                                Text("\(g.formatLabel) · \(g.lang_.label)").font(.pa(12)).foregroundStyle(Theme.secondary)
                                let owned = g.cards.filter { own.owns($0.key) }.count
                                Label("\(owned) of \(g.cards.count) owned", systemImage: owned == g.cards.count ? "checkmark.seal.fill" : "circle.dashed")
                                    .font(.pa(12, .semibold)).foregroundStyle(owned == g.cards.count ? Theme.green : Theme.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                        }
                        .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Connecting art")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.scope) { await loader.load(shown.flatMap { $0.cards.map(\.key) }) }
    }
}

/// Pieces laid out as sleeved (grid order). `assembled` turns LEGEND spreads 90° so the picture reads.
struct ConnectingArrangement: View {
    let group: ConnectingGroup
    let refs: [String: CardRef]
    let own: Ownership
    var cardWidth: CGFloat = 100
    var assembled = false

    var body: some View {
        let ch = cardWidth * 88 / 63
        let grid = VStack(spacing: assembled ? 0 : 3) {
            ForEach(0..<group.rows, id: \.self) { r in
                HStack(spacing: assembled ? 0 : 3) {
                    ForEach(0..<group.columns, id: \.self) { c in
                        let key = group.cards.first { $0.col == c && $0.row == r }?.key
                        Group {
                            if let key, let ref = refs[key] { CardImage(ref: ref, dimmed: !assembled && !own.owns(key)) }
                            else if let key { CardImage(key: key, base: nil) }
                            else { Color.clear }
                        }
                        .frame(width: cardWidth, height: ch)
                    }
                }
            }
        }
        let w = CGFloat(group.columns) * cardWidth + (assembled ? 0 : CGFloat(group.columns - 1) * 3)
        let h = CGFloat(group.rows) * ch + (assembled ? 0 : CGFloat(group.rows - 1) * 3)
        if assembled && (group.rotation ?? 0) == 90 {
            grid.frame(width: w, height: h).rotationEffect(.degrees(90)).frame(width: h, height: w)
                .accessibilityLabel("\(group.title), assembled picture")
        } else {
            grid.frame(width: w, height: h).accessibilityLabel("\(group.title), \(group.cards.count) pieces as sleeved")
        }
    }
}

struct ConnectingGroupView: View {
    let groupId: String
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @State private var loader = RefLoader()
    @State private var assembled = false
    @State private var showBinder = false
    @State private var createdBinder: UUID?
    @State private var message: String?

    var body: some View {
        if let g = ConnectingArt.group(id: groupId) { content(g) }
        else { EmptyState(icon: "questionmark.square.dashed", title: "Group not found", message: "This connecting-art record isn't in the bundled data.") }
    }

    private func content(_ g: ConnectingGroup) -> some View {
        let own = Ownership(holdings)
        let missing = g.cards.filter { !own.owns($0.key) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(g.title).font(.pa(24, .heavy)).foregroundStyle(Theme.text)
                Text("\(g.formatLabel) · \(g.lang_.label) · \(g.cards.count - missing.count) of \(g.cards.count) owned").font(.pa(13)).foregroundStyle(Theme.secondary)
                Segmented(items: [(false, "As sleeved"), (true, "Assembled picture")], selection: $assembled, compact: true)
                GeometryReader { geo in
                    let avail = geo.size.width
                    let cw: CGFloat = {
                        if assembled && g.format == "legend" { return min(avail / 1.45, 220) }
                        return min((avail - CGFloat(g.columns - 1) * 3) / CGFloat(g.columns), 170)
                    }()
                    ConnectingArrangement(group: g, refs: loader.refs, own: own, cardWidth: cw, assembled: assembled)
                        .frame(maxWidth: .infinity)
                }
                .frame(height: previewHeight(g))
                Text(g.arrangementNote).font(.pa(12)).foregroundStyle(Theme.secondary)

                HStack(spacing: 8) {
                    Button {
                        let w = CollectionOps.wishlist(in: ctx)
                        var n = 0
                        for m in missing { if let r = loader.refs[m.key] { CollectionOps.add(r, to: w, in: ctx); n += 1 } }
                        message = n == 0 ? "Nothing to add: you own every piece." : "Added \(n) missing piece\(n == 1 ? "" : "s") to your wishlist."
                    } label: { Label("Add missing to wishlist", systemImage: "heart") }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(missing.isEmpty || loader.loading)
                    Button { showBinder = true } label: { Label("Create binder layout", systemImage: "book.closed") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                if let message { Text(message).font(.pa(13, .semibold)).foregroundStyle(Theme.green) }

                Text("Pieces").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                ForEach(g.cards, id: \.key) { m in
                    HStack(spacing: 10) {
                        if let r = loader.refs[m.key] { CardImage(ref: r).frame(width: 50) } else { CardImage(key: m.key, base: nil).frame(width: 50) }
                        VStack(alignment: .leading, spacing: 3) {
                            if let r = loader.refs[m.key] { CardTitle(ref: r, size: 14) } else { Text(m.key).font(.pa(14, .bold)) }
                            Text("Position: column \(m.col + 1), row \(m.row + 1) · \(loader.refs[m.key].map { CatalogCorrections.printedNumber($0.key) ?? $0.localId } ?? "")")
                                .font(.pa(12)).foregroundStyle(Theme.secondary)
                            Label(own.owns(m.key) ? "Owned" : "Needed", systemImage: own.owns(m.key) ? "checkmark.seal.fill" : "circle.dashed")
                                .font(.pa(12, .semibold)).foregroundStyle(own.owns(m.key) ? Theme.green : Theme.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if let r = loader.refs[m.key] { app.open(r) } }
                    .accessibilityAddTraits(.isButton)
                }
                Panel {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Evidence").font(.pa(14, .bold)).foregroundStyle(Theme.text)
                        Text(g.evidence).font(.pa(12)).foregroundStyle(Theme.secondary)
                        Text("Status: \(g.status == "verified-source" ? "verified from source records" : g.status)").font(.pa(12, .semibold)).foregroundStyle(Theme.secondary)
                        Text(CuratedData.attribution).font(.pa(11)).foregroundStyle(Theme.secondary)
                    }
                }
                ForEach(loader.errors, id: \.self) { Text($0).font(.pa(11)).foregroundStyle(Theme.coral) }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Connecting art")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loader.load(g.cards.map(\.key)) }
        .sheet(isPresented: $showBinder) {
            BinderStartSheet(preset: BinderRule(kind: .connecting, groupId: g.id, langs: [g.lang]), presetName: g.title, presetMode: .custom, onCreate: { createdBinder = $0 })
        }
        .navigationDestination(item: $createdBinder) { BinderDetailView(binderId: $0) }
    }

    private func previewHeight(_ g: ConnectingGroup) -> CGFloat {
        let w = UIScreen.main.bounds.width - 32
        if assembled && g.format == "legend" { return min(w / 1.45, 220) * 2 }
        let cw = min((w - CGFloat(g.columns - 1) * 3) / CGFloat(g.columns), 170)
        return CGFloat(g.rows) * cw * 88 / 63 + CGFloat(g.rows - 1) * 3
    }
}

// MARK: - Cameos

struct CameoCardsView: View {
    let dexId: Int
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @Query private var lists: [CardList]
    @Query private var entries: [ListEntry]
    @State private var loader = RefLoader()
    @State private var zoomed: Set<String> = []
    @State private var showBinder = false
    @State private var createdBinder: UUID?

    var body: some View {
        let own = Ownership(holdings)
        let species = SpeciesDB.shared.species(dexId)
        let langs = app.scope.langs
        let records = Cameos.forSpecies(dexId).filter { r in r.prints.contains { k in langs.contains { k.hasPrefix($0.rawValue + "/") } } }
        let wl = Set(lists.filter { $0.kind == .wishlist }.map(\.uid))
        let wished = Set(entries.filter { wl.contains($0.listId) }.map(\.cardKey))
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack { TitlePill(title: "\(species?.en ?? "#\(dexId)") cameos", systemImage: "eye"); Spacer(); ScopeBadge() }
                Text("Cards where \(species?.en ?? "this Pokémon") appears in the artwork without being the card's subject. Each record was checked on the card image; the box marks where it appears.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                Label("Coverage is incomplete: only reviewed cameos are listed.", systemImage: "exclamationmark.circle")
                    .font(.pa(12, .semibold)).foregroundStyle(Theme.secondary)
                if records.isEmpty {
                    EmptyState(icon: "eye.slash", title: "No verified cameos in this language", message: "Switch the language scope; a cameo may be recorded only for the other language's printing.")
                } else {
                    Button { showBinder = true } label: { Label("Create cameo binder", systemImage: "book.closed") }.buttonStyle(PrimaryButtonStyle())
                }
                ForEach(records) { rec in
                    let shownKey = rec.prints.first { k in langs.contains { k.hasPrefix($0.rawValue + "/") } } ?? rec.card
                    let isZoomed = zoomed.contains(rec.id)
                    VStack(alignment: .leading, spacing: 10) {
                        CameoImage(ref: loader.refs[shownKey], key: shownKey, box: rec.box, zoomed: isZoomed)
                            .frame(maxWidth: 360).frame(maxWidth: .infinity)
                        HStack {
                            Button(isZoomed ? "Show full card" : "Zoom to \(rec.species)") {
                                if isZoomed { zoomed.remove(rec.id) } else { zoomed.insert(rec.id) }
                            }
                            .buttonStyle(.bordered)
                            Spacer()
                            if let r = loader.refs[shownKey] {
                                Button { CollectionOps.toggleWishlist(r, in: ctx) } label: {
                                    Label(wished.contains(shownKey) ? "On wishlist" : "Wishlist", systemImage: wished.contains(shownKey) ? "heart.fill" : "heart")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        if let r = loader.refs[shownKey] { CardTitle(ref: r, size: 16) }
                        Text(rec.evidence).font(.pa(12)).foregroundStyle(Theme.secondary)
                        ForEach(rec.prints, id: \.self) { k in
                            HStack {
                                Text(k.hasPrefix("ja/") ? "Japanese" : "English").font(.pa(12, .semibold))
                                Text(loader.refs[k].map { "\($0.setName ?? $0.setId) · \($0.localId)" } ?? k).font(.pa(12)).foregroundStyle(Theme.secondary)
                                Spacer()
                                Label(own.owns(k) ? "Owned" : "Not owned", systemImage: own.owns(k) ? "checkmark.seal.fill" : "circle.dashed")
                                    .font(.pa(11, .semibold)).foregroundStyle(own.owns(k) ? Theme.green : Theme.secondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { if let r = loader.refs[k] { app.open(r) } }
                        }
                        Text("Status: verified · reviewed \(rec.reviewed)").font(.pa(11)).foregroundStyle(Theme.secondary)
                    }
                    .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                }
                Panel {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Know another cameo?").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                        Text("Suggestions are reviewed against the card image before they're added. The link opens a public GitHub issue form in your browser; nothing is sent from the app.")
                            .font(.pa(12)).foregroundStyle(Theme.secondary)
                        if let u = suggestURL(species?.en ?? "#\(dexId)") { Link("Suggest a cameo", destination: u).font(.pa(14, .semibold)) }
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Cameo cards")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.scope) { await loader.load(records.flatMap(\.prints)) }
        .sheet(isPresented: $showBinder) {
            BinderStartSheet(preset: BinderRule(kind: .cameo, dexIds: [dexId]), presetName: "\(species?.en ?? "#\(dexId)") cameos", presetMode: .custom, onCreate: { createdBinder = $0 })
        }
        .navigationDestination(item: $createdBinder) { BinderDetailView(binderId: $0) }
    }

    private func suggestURL(_ name: String) -> URL? {
        var c = URLComponents(string: "https://github.com/SensiZukini/pocket-archive/issues/new")
        c?.queryItems = [URLQueryItem(name: "title", value: "Cameo suggestion: \(name)"),
                         URLQueryItem(name: "body", value: "Card (set and number):\nWhere in the artwork:\n")]
        return c?.url
    }
}

/// Full card with the cameo box outlined; zoom scales to the box. Never crops the stored image.
struct CameoImage: View {
    let ref: CardRef?
    let key: String
    let box: [Double]
    var zoomed = false

    var body: some View {
        let b = box.count == 4 ? box : [0, 0, 1, 1]
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let rect = CGRect(x: b[0] * w, y: b[1] * h, width: b[2] * w, height: b[3] * h)
            let scale = zoomed ? min(3.5, min(w / max(rect.width, 1), h / max(rect.height, 1)) * 0.9) : 1
            ZStack(alignment: .topLeading) {
                Group { if let ref { CardImage(ref: ref, quality: .high) } else { CardImage(key: key, base: nil, quality: .high) } }
                    .frame(width: w, height: h)
                Rectangle().stroke(Theme.coral, style: StrokeStyle(lineWidth: zoomed ? 1.5 : 3, dash: [6, 3]))
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: zoomed ? -(rect.midX * scale - w / 2) : 0, y: zoomed ? -(rect.midY * scale - h / 2) : 0)
            .animation(Theme.anim(), value: zoomed)
        }
        .aspectRatio(63.0 / 88.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel(zoomed ? "Zoomed to the cameo" : "Full card with the cameo outlined")
    }
}

// MARK: - Compare printings and finishes

struct CompareOption: Hashable, Identifiable {
    let ref: CardRef
    let variantKey: String?
    var id: String { ref.key + "#" + (variantKey ?? "") }
    var label: String {
        let v = variantKey.map { " · " + VariantLabel.describe($0) } ?? ""
        return "\(ref.lang.short) \(ref.setName ?? ref.setId) \(CatalogCorrections.printedNumber(ref.key) ?? ref.localId)\(v)"
    }
}

/// Side-by-side comparison of real references: other printings of the same verified artwork and the
/// card's documented finishes. Finishes of one printing share its single catalog image, and say so.
struct CompareSheet: View {
    let ref: CardRef
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(AppState.self) private var app
    @Query private var binders: [Binder]
    @State private var loader = RefLoader()
    @State private var left: CompareOption?
    @State private var right: CompareOption?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var message: String?

    private var options: [CompareOption] {
        let prints = ArtworkIndex.prints(of: ref.key)
        var out: [CompareOption] = []
        for k in prints {
            guard let r = k == ref.key ? ref : loader.refs[k] else { continue }
            let vs = PrintingIndex.variantKeys(k) ?? []
            if vs.isEmpty { out.append(CompareOption(ref: r, variantKey: nil)) }
            else { out += BinderGenerator.orderedVariants(vs).map { CompareOption(ref: r, variantKey: $0) } }
        }
        return out
    }

    var body: some View {
        let opts = options
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Compare printings & finishes").font(.pa(20, .heavy)).foregroundStyle(Theme.text)
                    Text("Only catalogued printings are listed: other printings of this artwork (verified by CardCorpus) and each documented finish.")
                        .font(.pa(12)).foregroundStyle(Theme.secondary)
                    HStack(spacing: 8) {
                        picker("Left", selection: $left, opts)
                        picker("Right", selection: $right, opts)
                    }
                    HStack(spacing: 8) {
                        compareImage(left)
                        compareImage(right)
                    }
                    .gesture(
                        SimultaneousGesture(
                            MagnificationGesture().onChanged { scale = min(5, max(1, baseScale * $0)) }.onEnded { _ in baseScale = scale },
                            DragGesture().onChanged { offset = CGSize(width: baseOffset.width + $0.translation.width, height: baseOffset.height + $0.translation.height) }
                                .onEnded { _ in baseOffset = offset }
                        )
                    )
                    HStack {
                        Text("Pinch to zoom, drag to pan; both sides move together.").font(.pa(11)).foregroundStyle(Theme.secondary)
                        Spacer()
                        Button("Reset") { scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero }.font(.pa(12, .semibold))
                    }
                    if let l = left, let r = right, l.ref.key == r.ref.key, l.variantKey != r.variantKey {
                        Label("Same image: the catalog has one photo for this printing, so it can't show the difference between finishes.", systemImage: "info.circle")
                            .font(.pa(12, .semibold)).foregroundStyle(Theme.text)
                    }
                    if let sel = right ?? left {
                        Text("Use \(sel.label)").font(.pa(15, .bold)).foregroundStyle(Theme.text).padding(.top, 6)
                        HStack(spacing: 8) {
                            Button("Add to collection") {
                                CollectionOps.add(sel.ref, detail: nil, variantKey: sel.variantKey ?? VariantKind.normal.rawValue, condition: app.quickCondition, in: ctx)
                                message = "Added 1 × \(sel.label) to your collection."
                            }
                            .disabled(sel.variantKey == nil)
                            Button("Wishlist exactly this") {
                                let w = CollectionOps.wishlist(in: ctx)
                                let e = ListEntry(listId: w.uid, ref: sel.ref)
                                e.variantKey = sel.variantKey ?? ""
                                e.log("Added from Compare")
                                ctx.insert(e); try? ctx.save()
                                message = "Wishlisted \(sel.label)."
                            }
                            Menu("Add to binder") {
                                ForEach(binders) { b in
                                    Button(b.name) {
                                        var s = b.slots
                                        s.append(BinderSlot(ref: sel.ref, variantKey: sel.variantKey))
                                        b.slots = s; try? ctx.save()
                                        message = "Added to \(b.name)."
                                    }
                                }
                            }
                            .disabled(binders.isEmpty)
                        }
                        .buttonStyle(.bordered)
                        .font(.pa(13, .semibold))
                        if sel.variantKey == nil { Text("This printing has no documented variant offline, so choose it on the card page to add it.").font(.pa(11)).foregroundStyle(Theme.secondary) }
                    }
                    if let message { Text(message).font(.pa(13, .semibold)).foregroundStyle(Theme.green) }
                    if loader.loading { ProgressView("Loading other printings…") }
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                await loader.load(ArtworkIndex.prints(of: ref.key).filter { $0 != ref.key })
                let o = options
                // Left: the card that was opened. Right: a different printing, else another finish of it.
                if left == nil { left = o.first { $0.ref.key == ref.key } ?? o.first }
                if right == nil {
                    right = o.first { $0.ref.key != left?.ref.key }
                        ?? o.first { $0.variantKey != left?.variantKey }
                        ?? left
                }
            }
        }
    }

    private func picker(_ title: String, selection: Binding<CompareOption?>, _ opts: [CompareOption]) -> some View {
        Menu {
            ForEach(opts) { o in Button(o.label) { selection.wrappedValue = o } }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.pa(10, .bold)).foregroundStyle(Theme.secondary)
                Text(selection.wrappedValue?.label ?? "Choose").font(.pa(12, .semibold)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .background(Theme.deep, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func compareImage(_ o: CompareOption?) -> some View {
        ZStack {
            if let o { CardImage(ref: o.ref, quality: .high).scaleEffect(scale).offset(offset) }
            else { RoundedRectangle(cornerRadius: 8).fill(Theme.panel).aspectRatio(63.0 / 88.0, contentMode: .fit) }
        }
        .aspectRatio(63.0 / 88.0, contentMode: .fit)
        .clipped()
        .accessibilityLabel(o.map { "\($0.label) image" } ?? "Nothing chosen")
    }
}
