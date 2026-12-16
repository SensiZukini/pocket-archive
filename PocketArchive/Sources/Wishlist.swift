import SwiftUI
import SwiftData

// MARK: - Wishlist targets

enum WishTargetKind: String, CaseIterable, Identifiable, Codable {
    case printing, artwork
    var id: String { rawValue }
    var label: String { self == .printing ? "This exact printing" : "Any printing of this artwork" }
}

enum WishState: String, CaseIterable, Identifiable, Codable {
    case open, partial, fulfilled, paused
    var id: String { rawValue }
    var label: String {
        switch self { case .open: return "Wanted"; case .partial: return "Partly fulfilled"; case .fulfilled: return "Fulfilled"; case .paused: return "Paused" }
    }
    var icon: String {
        switch self { case .open: return "heart"; case .partial: return "circle.lefthalf.filled"; case .fulfilled: return "checkmark.seal.fill"; case .paused: return "pause.circle" }
    }
}

struct WishEvent: Codable, Hashable {
    var date: Date
    var text: String
}

/// Value form of a wishlist target, used for matching (and unit tests).
struct WishTarget: Equatable {
    var kind: WishTargetKind
    var cardKey: String
    var variantKey: String = ""          // "" = any finish of the printing
    var artworkId: String = ""
    var languages: [CardLang] = []       // artwork targets: [] = any language
    var minCondition: Condition? = nil

    static let conditionRank: [Condition: Int] = [.nm: 5, .lp: 4, .mp: 3, .hp: 2, .damaged: 1, .unknown: 0]

    /// True when a copy fulfils this target. Variants must match exactly: a regular holo never
    /// fulfils a reverse-holo target, and a legacy finish flag never matches a detailed variant.
    func matches(cardKey key: String, variantKey v: String, condition: Condition, artworkId art: String) -> Bool {
        switch kind {
        case .printing:
            guard key == cardKey else { return false }
        case .artwork:
            guard !artworkId.isEmpty, art == artworkId else { return false }
            if !languages.isEmpty, let (lang, _) = CardRef.parse(key: key), !languages.contains(lang) { return false }
        }
        if !variantKey.isEmpty && v != variantKey { return false }
        if let minCondition, (WishTarget.conditionRank[condition] ?? 0) < (WishTarget.conditionRank[minCondition] ?? 0) { return false }
        return true
    }
}

extension ListEntry {
    var targetKind: WishTargetKind {
        get { WishTargetKind(rawValue: targetKindRaw) ?? .printing }
        set { targetKindRaw = newValue.rawValue }
    }
    var state: WishState {
        get { WishState(rawValue: stateRaw) ?? .open }
        set { stateRaw = newValue.rawValue }
    }
    var languages: [CardLang] {
        get { languagesCSV.split(separator: ",").compactMap { CardLang(rawValue: String($0)) } }
        set { languagesCSV = newValue.map(\.rawValue).joined(separator: ",") }
    }
    var minCondition: Condition? {
        get { conditionMin.isEmpty ? nil : Condition(rawValue: conditionMin) }
        set { conditionMin = newValue?.rawValue ?? "" }
    }
    var history: [WishEvent] {
        get { (try? JSONDecoder().decode([WishEvent].self, from: Data(historyJSON.utf8))) ?? [] }
        set { historyJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
    var remaining: Int { max(0, desiredQuantity - fulfilledQty) }
    var isActive: Bool { state == .open || state == .partial }

    var target: WishTarget {
        WishTarget(kind: targetKind, cardKey: cardKey, variantKey: variantKey,
                   artworkId: artworkId.isEmpty ? ArtworkIndex.id(cardKey) : artworkId,
                   languages: languages, minCondition: minCondition)
    }

    var targetLabel: String {
        var parts: [String] = []
        switch targetKind {
        case .printing: parts.append(variantKey.isEmpty ? "Exact printing, any finish" : "Exact: \(VariantLabel.describe(variantKey))")
        case .artwork:
            parts.append("Any printing of this artwork")
            if !languages.isEmpty { parts.append(languages.map(\.label).joined(separator: " or ")) }
        }
        if let c = minCondition { parts.append("\(c.rawValue) or better") }
        return parts.joined(separator: " · ")
    }

    func log(_ text: String) {
        var h = history
        h.append(WishEvent(date: Date(), text: text))
        history = h
        updatedAt = Date()
    }

    /// Records copies received; never changes inventory.
    func fulfil(_ qty: Int, note: String) {
        fulfilledQty = min(desiredQuantity, fulfilledQty + qty)
        state = fulfilledQty >= desiredQuantity ? .fulfilled : .partial
        log(note)
    }
}

extension Notification.Name {
    static let holdingAdded = Notification.Name("PocketArchive.holdingAdded")
}

@MainActor
enum WishMatcher {
    /// Active wishlist entries that a new copy could fulfil.
    static func candidates(cardKey: String, variantKey: String, condition: Condition, in ctx: ModelContext) -> [ListEntry] {
        let w = CollectionOps.wishlist(in: ctx)
        let id = w.uid
        let entries = (try? ctx.fetch(FetchDescriptor<ListEntry>(predicate: #Predicate { $0.listId == id }))) ?? []
        let art = ArtworkIndex.id(cardKey)
        return entries.filter { $0.isActive && $0.target.matches(cardKey: cardKey, variantKey: variantKey, condition: condition, artworkId: art) }
    }
}

struct FulfillmentOffer: Identifiable {
    let id = UUID()
    let holdingId: UUID
    let cardKey: String
    let variantKey: String
    let condition: Condition
    let cardName: String
}

/// Offered (never automatic) when added inventory matches a wishlist target.
struct FulfillmentSheet: View {
    let offers: [FulfillmentOffer]
    let done: () -> Void
    @Environment(\.modelContext) private var ctx
    @State private var handled: Set<UUID> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("You added cards that match your wishlist. Mark them fulfilled, or keep them wanted (for example if you want another copy).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(offers) { o in
                    let matches = WishMatcher.candidates(cardKey: o.cardKey, variantKey: o.variantKey, condition: o.condition, in: ctx)
                    Section("\(o.cardName) · \(VariantLabel.describe(o.variantKey)) · \(o.condition.rawValue)") {
                        if matches.isEmpty { Text(handled.isEmpty ? "No open targets match." : "Done.").foregroundStyle(.secondary) }
                        ForEach(matches) { e in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(e.ref.map { CardNames.display($0).primary } ?? e.cardKey).font(.headline)
                                Text(e.targetLabel).font(.footnote).foregroundStyle(.secondary)
                                Text("\(e.fulfilledQty) of \(e.desiredQuantity) received").font(.footnote)
                                HStack {
                                    Button("Mark 1 received") {
                                        e.fulfil(1, note: "Received from collection add (\(VariantLabel.describe(o.variantKey)), \(o.condition.rawValue))")
                                        try? ctx.save(); handled.insert(o.id)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    Button("Keep wanted") { e.log("Matching copy added; kept on wishlist"); try? ctx.save(); handled.insert(o.id) }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Wishlist match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
    }
}

// MARK: - Wishlist screen

enum WishSort: String, CaseIterable, Identifiable {
    case priority, added, name, price
    var id: String { rawValue }
    var label: String {
        switch self { case .priority: return "Priority"; case .added: return "Date added"; case .name: return "Name"; case .price: return "Target price" }
    }
}

struct WishlistView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(AppState.self) private var app
    @Query private var lists: [CardList]
    @Query(sort: \ListEntry.addedAt, order: .reverse) private var entries: [ListEntry]
    @Query private var holdings: [Holding]
    @State private var stateFilter: Int = 0        // 0 active, 1 fulfilled, 2 all
    @State private var lang: CardLang?
    @State private var kind: WishTargetKind?
    @State private var sort: WishSort = .priority
    @State private var query = ""
    @State private var editing: ListEntry?
    @State private var showBinder = false
    @State private var createdBinder: UUID?

    var body: some View {
        let wl = Set(lists.filter { $0.kind == .wishlist }.map(\.uid))
        let own = Ownership(holdings)
        let all = entries.filter { wl.contains($0.listId) }
        let shown = all.filter { e in
            let st = stateFilter == 0 ? e.isActive || e.state == .paused : (stateFilter == 1 ? e.state == .fulfilled : true)
            let l = lang == nil || e.cardKey.hasPrefix(lang!.rawValue + "/")
            let k = kind == nil || e.targetKind == kind
            let q = query.isEmpty || (e.ref.map { CardNames.searchable($0) } ?? e.cardKey).localizedCaseInsensitiveContains(query)
            return st && l && k && q
        }.sorted(by: sorter)

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TitlePill(title: "Wishlist", systemImage: "heart")
                Text("Targets are an exact printing (optionally one exact variant) or any printing of an artwork. Pocket Archive doesn't watch listings or send price alerts.")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
                SearchField(placeholder: "Filter wishlist", text: $query)
                Segmented(items: [(0, "Wanted"), (1, "Fulfilled"), (2, "All")], selection: $stateFilter, compact: true)
                HStack(spacing: 8) {
                    Menu {
                        Button("Any language") { lang = nil }
                        ForEach(CardLang.allCases) { l in Button(l.label) { lang = l } }
                    } label: { filterChip(lang?.label ?? "Language", icon: "globe") }
                    Menu {
                        Button("Any target") { kind = nil }
                        ForEach(WishTargetKind.allCases) { k in Button(k.label) { kind = k } }
                    } label: { filterChip(kind == nil ? "Target" : (kind == .printing ? "Exact printing" : "Artwork"), icon: "scope") }
                    Menu {
                        Picker("Sort", selection: $sort) { ForEach(WishSort.allCases) { Text($0.label).tag($0) } }
                    } label: { filterChip("Sort: \(sort.label)", icon: "arrow.up.arrow.down") }
                }
                if !all.isEmpty {
                    Button { showBinder = true } label: { Label("Create wishlist binder", systemImage: "book.closed") }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if shown.isEmpty {
                    EmptyState(icon: "heart", title: all.isEmpty ? "Wishlist is empty" : "Nothing matches", message: all.isEmpty ? "Tap the heart on any card, or use Add to wishlist on a card page to choose an exact variant." : "Try another filter.")
                }
                ForEach(shown) { e in
                    WishRow(entry: e, own: own)
                        .onTapGesture { editing = e }
                        .contextMenu {
                            if let r = e.ref { Button("Open card") { app.open(r) } }
                            Button("Edit target") { editing = e }
                            if e.isActive { Button("Mark fulfilled") { e.fulfil(e.remaining, note: "Marked fulfilled"); try? ctx.save() } }
                            Button("Remove from wishlist", role: .destructive) { ctx.delete(e); try? ctx.save() }
                        }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Wishlist")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { WishEditor(entry: $0) }
        .sheet(isPresented: $showBinder) {
            BinderStartSheet(preset: BinderRule(kind: .wishlist), presetName: "Wishlist binder", presetMode: .custom, onCreate: { createdBinder = $0 })
        }
        .navigationDestination(item: $createdBinder) { BinderDetailView(binderId: $0) }
    }

    private func sorter(_ a: ListEntry, _ b: ListEntry) -> Bool {
        switch sort {
        case .priority: return a.priority == b.priority ? a.addedAt > b.addedAt : a.priority < b.priority
        case .added: return a.addedAt > b.addedAt
        case .name:
            return (a.ref.map { CardNames.display($0).primary } ?? a.cardKey).localizedCompare(b.ref.map { CardNames.display($0).primary } ?? b.cardKey) == .orderedAscending
        case .price: return (a.targetCents ?? Int.max) < (b.targetCents ?? Int.max)
        }
    }

    private func filterChip(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.pa(12, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            .padding(.horizontal, 10).frame(minHeight: 36)
            .background(Theme.deep, in: Capsule()).overlay(Capsule().stroke(Theme.border))
    }
}

struct WishRow: View {
    let entry: ListEntry
    let own: Ownership

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let r = entry.ref { CardImage(ref: r).frame(width: 64) }
            VStack(alignment: .leading, spacing: 4) {
                if let r = entry.ref {
                    CardTitle(ref: r, size: 15, lines: 2)
                    Text("\(r.lang.short) · \(r.setName ?? r.setId) · \(CatalogCorrections.printedNumber(r.key) ?? r.localId)").font(.pa(12)).foregroundStyle(Theme.secondary)
                }
                Text(entry.targetLabel).font(.pa(12, .semibold)).foregroundStyle(Theme.text)
                HStack(spacing: 8) {
                    Label(entry.state.label, systemImage: entry.state.icon)
                    Text("\(entry.fulfilledQty)/\(entry.desiredQuantity)")
                    Text(["", "High", "Normal", "Low"][min(3, max(1, entry.priority))])
                    if let c = entry.targetCents { Text("≤ \(Money.format(cents: c, currency: entry.targetCurrency))") }
                }
                .font(.pa(11, .semibold)).foregroundStyle(Theme.secondary)
                if own.owns(entry.cardKey) && entry.isActive {
                    Label("You own a copy of this printing (\(own.qty(entry.cardKey)))", systemImage: "checkmark.seal")
                        .font(.pa(11)).foregroundStyle(Theme.green)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the target editor")
    }
}

struct WishEditor: View {
    @Bindable var entry: ListEntry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @State private var priceText = ""

    var body: some View {
        let ref = entry.ref
        let variants = PrintingIndex.variantKeys(entry.cardKey) ?? []
        let prints = ArtworkIndex.prints(of: entry.cardKey)
        NavigationStack {
            Form {
                if let ref {
                    Section { HStack { CardImage(ref: ref).frame(width: 60); CardTitle(ref: ref, size: 16, lines: 2) } }
                }
                Section("Target") {
                    Picker("Wanted", selection: Binding(get: { entry.targetKind }, set: { entry.targetKind = $0; if $0 == .artwork { entry.artworkId = ArtworkIndex.id(entry.cardKey) } })) {
                        ForEach(WishTargetKind.allCases) { Text($0.label).tag($0) }
                    }
                    if entry.targetKind == .artwork {
                        Text(prints.count > 1 ? "\(prints.count) catalogued printings share this artwork (verified by CardCorpus). Any of them fulfils this target."
                                              : "No other printing of this artwork is verified, so only this printing fulfils it for now.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Picker("Language", selection: $entry.languagesCSV) {
                            Text("Any").tag(""); Text("English only").tag("en"); Text("Japanese only").tag("ja")
                        }
                    }
                    Picker("Variant", selection: $entry.variantKey) {
                        Text("Any finish").tag("")
                        ForEach(BinderGenerator.orderedVariants(variants), id: \.self) { Text(VariantLabel.describe($0)).tag($0) }
                    }
                    Text("An exact variant is matched exactly: a regular holo copy doesn't fulfil a reverse-holo target.").font(.footnote).foregroundStyle(.secondary)
                    Picker("Condition", selection: $entry.conditionMin) {
                        Text("Any").tag("")
                        ForEach([Condition.nm, .lp, .mp, .hp]) { Text("\($0.rawValue) or better").tag($0.rawValue) }
                    }
                }
                Section("Details") {
                    Stepper("Quantity wanted: \(entry.desiredQuantity)", value: $entry.desiredQuantity, in: 1...99)
                    Picker("Priority", selection: $entry.priority) { Text("High").tag(1); Text("Normal").tag(2); Text("Low").tag(3) }
                    HStack {
                        TextField("Target price", text: $priceText).keyboardType(.decimalPad)
                        Picker("", selection: $entry.targetCurrency) { ForEach(["USD", "JPY", "EUR", "GBP", "CAD", "AUD"], id: \.self) { Text($0).tag($0) } }
                            .labelsHidden()
                    }
                    TextField("Notes", text: $entry.notes, axis: .vertical)
                }
                Section("Fulfillment") {
                    Picker("State", selection: Binding(get: { entry.state }, set: { entry.state = $0; entry.log("State set to \($0.label)") })) {
                        ForEach(WishState.allCases) { Text($0.label).tag($0) }
                    }
                    Stepper("Received: \(entry.fulfilledQty) of \(entry.desiredQuantity)", value: Binding(get: { entry.fulfilledQty }, set: { v in
                        let old = entry.fulfilledQty
                        entry.fulfilledQty = max(0, min(entry.desiredQuantity, v))
                        if entry.fulfilledQty != old {
                            entry.state = entry.fulfilledQty >= entry.desiredQuantity ? .fulfilled : (entry.fulfilledQty > 0 ? .partial : .open)
                            entry.log("Received count \(old) → \(entry.fulfilledQty)")
                        }
                    }), in: 0...max(1, entry.desiredQuantity))
                    Text("Changing this never adds or removes cards in your collection.").font(.footnote).foregroundStyle(.secondary)
                    ForEach(entry.history.reversed(), id: \.self) { h in
                        VStack(alignment: .leading) {
                            Text(h.text).font(.footnote)
                            Text(h.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if let ref { WishMarketSection(ref: ref) }
            }
            .navigationTitle("Wishlist target")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let t = priceText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
                        if t.isEmpty { entry.targetCents = nil }
                        else if let d = Double(t) { entry.targetCents = entry.targetCurrency == "JPY" ? Int(d.rounded()) : Int((d * 100).rounded()) }
                        entry.updatedAt = Date()
                        try? ctx.save()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let c = entry.targetCents { priceText = entry.targetCurrency == "JPY" ? "\(c)" : String(format: "%.2f", Double(c) / 100) }
            }
        }
    }
}

/// Outbound links. Each says whether it is an exact product page or a search.
struct WishMarketSection: View {
    let ref: CardRef
    var productId: Int? = nil

    var body: some View {
        let name = CardNames.display(ref)
        let number = CatalogCorrections.printedNumber(ref.key) ?? ref.localId
        let enQuery = MarketLinks.englishQuery(name: name.primary, localId: number, official: nil, setName: ref.setName)
        let jpQuery = [name.secondary ?? ref.name, number].joined(separator: " ")
        let tcg = MarketLinks.tcgplayer(productId: productId, query: ref.lang == .ja ? jpQuery : enQuery, japanese: ref.lang == .ja)
        Section {
            if let u = tcg.0 { Link(tcg.1 ? "TCGplayer · exact product page" : "TCGplayer · search results", destination: u) }
            if let u = MarketLinks.ebay(ref.lang == .ja ? "\(name.primary) \(number) japanese" : enQuery, sold: false) { Link("eBay · active listings search", destination: u) }
            if let u = MarketLinks.ebay(ref.lang == .ja ? "\(name.primary) \(number) japanese" : enQuery, sold: true) { Link("eBay · sold listings search", destination: u) }
            if ref.lang == .ja {
                if let u = Market.mercari.build(jpQuery) { Link("Mercari Japan · search results", destination: u) }
                if let u = Market.yahooAuctions.build(jpQuery) { Link("Yahoo! Auctions · search results", destination: u) }
            }
        } header: { Text("Find it") } footer: {
            Text("Searches open the marketplace's own results; they aren't listings Pocket Archive checked. No alerts are sent.")
        }
    }
}

// MARK: - Sync / backup form of a wishlist target

extension ListEntry {
    /// The wishlist-target fields as one value, stored in `list_entries.target` (jsonb) and in backups.
    struct SyncTarget: Codable, Equatable {
        var kind: String?
        var artworkId: String?
        var languages: String?
        var conditionMin: String?
        var fulfilledQty: Int?
        var state: String?
        var history: String?
    }

    var syncTarget: SyncTarget {
        SyncTarget(kind: targetKindRaw, artworkId: artworkId, languages: languagesCSV, conditionMin: conditionMin,
                   fulfilledQty: fulfilledQty, state: stateRaw, history: historyJSON)
    }

    func apply(_ t: SyncTarget?) {
        guard let t else { return }
        if let v = t.kind { targetKindRaw = v }
        if let v = t.artworkId { artworkId = v }
        if let v = t.languages { languagesCSV = v }
        if let v = t.conditionMin { conditionMin = v }
        if let v = t.fulfilledQty { fulfilledQty = v }
        if let v = t.state { stateRaw = v }
        if let v = t.history { historyJSON = v }
    }
}
