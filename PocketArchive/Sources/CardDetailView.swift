import SwiftUI
import SwiftData

enum DetailTab: String, CaseIterable { case card, price, collection }

struct CardDetailSheet: View {
    let ref: CardRef
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CardDetailContent(ref: ref)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                                .frame(width: 32, height: 32).background(Theme.panel, in: Circle())
                        }
                        .accessibilityLabel("Close")
                    }
                }
                .appDestinations()
        }
    }
}

struct CardDetailContent: View {
    let ref: CardRef
    @Environment(\.modelContext) private var ctx
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @Query(sort: \CardList.updatedAt, order: .reverse) private var lists: [CardList]
    @State private var state: Loadable<CardDetail> = .loading
    @State private var tab: DetailTab = .card
    @State private var graded = false
    @State private var showMoreVariants = false
    @State private var zoom = false
    @State private var addForm: VariantKind?
    @State private var toast: String?

    private var myHoldings: [Holding] { holdings.filter { $0.cardKey == ref.key && !$0.disposed } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { zoom = true } label: {
                    CardImage(base: ref.image, quality: .high)
                        .frame(maxWidth: 360)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(ref.name) card image. Double tap to zoom.")

                VStack(alignment: .leading, spacing: 8) {
                    Text(ref.name).font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.text)
                    breadcrumb
                }

                addToListMenu

                switch state {
                case .loading:
                    marketRow(detail: nil)
                    if ref.lang == .ja { JapanShoppingBlock(ref: ref, detail: nil) }
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                case .failed(let m):
                    marketRow(detail: nil)
                    if ref.lang == .ja { JapanShoppingBlock(ref: ref, detail: nil) }
                    ErrorBanner(message: m) { Task { await load() } }
                    ownershipSection(detail: nil)
                case .loaded(let d):
                    marketRow(detail: d)
                    if ref.lang == .ja { JapanShoppingBlock(ref: ref, detail: d) }
                    Segmented(items: [(DetailTab.card, "Card"), (DetailTab.price, "Price"), (DetailTab.collection, "Collection")], selection: $tab)
                    switch tab {
                    case .card:
                        ownershipSection(detail: d)
                        CardFacts(detail: d, lang: ref.lang)
                    case .price:
                        PricePanel(detail: d, lang: ref.lang)
                    case .collection:
                        HoldingsPanel(ref: ref, detail: d, holdings: myHoldings)
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 40)
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .loading = state { await load() } }
        .fullScreenCover(isPresented: $zoom) { ZoomView(base: ref.image) }
        .sheet(item: $addForm) { v in
            HoldingForm(ref: ref, detail: stateDetail, variant: v, holding: nil)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.deep)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.green, in: Capsule())
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var stateDetail: CardDetail? {
        if case .loaded(let d) = state { return d }
        return nil
    }

    private func load() async {
        do {
            let d = try await CatalogAPI.shared.card(ref.lang, ref.cardId)
            state = .loaded(d)
            // Refresh stored facts/prices for owned or listed cards.
            if !myHoldings.isEmpty { _ = CollectionOps.snapshot(for: ref, detail: d, in: ctx); try? ctx.save() }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func flash(_ s: String) {
        withAnimation { toast = s }
        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); withAnimation { toast = nil } }
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Text(ref.lang.short).font(.system(size: 11, weight: .heavy))
                .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.selected, in: Capsule())
            NavigationLink(value: Route.set(ref.lang, ref.setId)) {
                Text(ref.setName ?? ref.setId).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            Text("·")
            Text("No. \(ref.localId)").font(.system(size: 14)).monospacedDigit()
        }
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .overlay(Capsule().stroke(Theme.border))
    }

    private var addToListMenu: some View {
        Menu {
            Button { CollectionOps.toggleWishlist(ref, in: ctx); flash("Wishlist updated") } label: {
                Label("Wishlist (toggle)", systemImage: "heart")
            }
            ForEach(lists.filter { $0.kind == .manual }) { list in
                Button(list.name) { CollectionOps.add(ref, to: list, in: ctx); flash("Added to \(list.name)") }
            }
            Button {
                let l = CardList(name: "New list", kind: .manual)
                ctx.insert(l)
                CollectionOps.add(ref, to: l, in: ctx)
                flash("Added to New list")
            } label: { Label("New list with this card", systemImage: "plus") }
        } label: {
            Label("Add to List", systemImage: "plus.rectangle.on.rectangle")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.deep)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private func marketRow(detail d: CardDetail?) -> some View {
        let official = d?.set?.cardCount?.official
        let q = MarketLinks.englishQuery(name: ref.name, localId: ref.localId, official: official, setName: ref.setName)
        let tcg = MarketLinks.tcgplayer(productId: d?.thirdParty?.tcgplayer, query: q, japanese: ref.lang == .ja)
        HStack(spacing: 10) {
            if let url = tcg.0 {
                Link(destination: url) {
                    marketLabel("TCGplayer", sub: tcg.1 ? "Exact product" : "Search")
                }
            }
            Menu {
                if let u = MarketLinks.ebay(q, sold: false) { Link("Active listings search", destination: u) }
                if let u = MarketLinks.ebay(q, sold: true) { Link("Sold listings search", destination: u) }
            } label: {
                marketLabel("eBay", sub: "Search")
            }
        }
    }

    private func marketLabel(_ title: String, sub: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right.square").foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 14).frame(minHeight: 54)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
    }

    @ViewBuilder
    private func ownershipSection(detail d: CardDetail?) -> some View {
        let kinds = d?.variantKinds ?? [.normal]
        Segmented(items: [(false, "Raw"), (true, "Graded")], selection: $graded, compact: true)
        if graded {
            let slabs = myHoldings.filter { $0.graded }
            VStack(spacing: 10) {
                ForEach(slabs) { h in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(h.gradingCompany) \(h.grade)").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                            Text("\(h.variant.label)\(h.certNumber.isEmpty ? "" : " · cert \(h.certNumber) (not verified)")").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Text("×\(h.quantity)").font(.system(size: 16, weight: .bold)).monospacedDigit().foregroundStyle(Theme.green)
                    }
                    .padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                }
                Button { addForm = kinds.first ?? .normal } label: { Label("Add graded copy", systemImage: "plus") }
                    .buttonStyle(SecondaryButtonStyle())
            }
        } else {
            let primary = Array(kinds.prefix(1))
            let more = Array(kinds.dropFirst())
            ForEach(primary) { v in variantPanel(v, detail: d) }
            if !more.isEmpty {
                Button { withAnimation { showMoreVariants.toggle() } } label: {
                    HStack {
                        Text("Additional Variants (\(more.count))").font(.system(size: 14, weight: .semibold))
                        Rectangle().fill(Theme.border).frame(height: 1)
                        Image(systemName: showMoreVariants ? "chevron.up" : "chevron.down")
                    }
                    .foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
                if showMoreVariants {
                    ForEach(more) { v in variantPanel(v, detail: d) }
                }
            }
            if d?.variants == nil && d != nil {
                Text("The catalog doesn't list variants for this card, so a single Normal entry is shown.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
        if let updated = d?.pricing?.tcgplayer?.updated {
            Text("Prices from TCGplayer via TCGdex · updated \(updated.prefix(10))")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity)
        }
    }

    private func variantPanel(_ v: VariantKind, detail d: CardDetail?) -> some View {
        let raw = myHoldings.filter { !$0.graded && $0.variant == v }
        let qty = raw.reduce(0) { $0 + $1.quantity }
        let price = d?.usdCents(for: v)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(v.label).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                Text(v.detail).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                Text(price.map { app.hideValues ? "••••" : Money.format(cents: $0, currency: "USD") } ?? "Price unavailable")
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(price == nil ? Theme.secondary : Theme.green)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Button {
                    // Remove from the most recently added lot; with several distinct lots, ask.
                    if raw.count == 1, let h = raw.first { CollectionOps.decrement(h, ref: ref, in: ctx) }
                    else if raw.count > 1 { tab = .collection; flash("Choose which copy to remove") }
                } label: {
                    Image(systemName: "minus").font(.system(size: 18, weight: .bold))
                        .frame(width: 44, height: 44)
                        .background(Theme.selected, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(qty == 0 ? Theme.secondary : Theme.text)
                }
                .disabled(qty == 0)
                .accessibilityLabel("Remove one \(v.label)")
                Text("\(qty)").font(.system(size: 18, weight: .bold)).monospacedDigit()
                    .frame(minWidth: 40, minHeight: 44)
                    .background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(Theme.text)
                    .accessibilityLabel("\(qty) owned")
                Button {
                    CollectionOps.add(ref, detail: stateDetail, variant: v, condition: app.quickCondition, in: ctx)
                    flash("Added \(v.label) · \(app.quickCondition.rawValue)")
                } label: {
                    Image(systemName: "plus").font(.system(size: 18, weight: .bold))
                        .frame(width: 44, height: 44)
                        .background(Theme.yellow, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(Theme.deep)
                }
                .accessibilityLabel("Add one \(v.label), condition \(app.quickCondition.rawValue)")
                .contextMenu {
                    Button("Add with details…") { addForm = v }
                }
            }
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.border))
    }
}

// MARK: - Facts

struct CardFacts: View {
    let detail: CardDetail
    let lang: CardLang

    var body: some View {
        let d = detail
        VStack(alignment: .leading, spacing: 14) {
            Divider().overlay(Theme.border)
            if let abilities = d.abilities, !abilities.isEmpty {
                ForEach(abilities, id: \.self) { a in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(a.type ?? "Ability") · \(a.name)").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.coral)
                        if let e = a.effect { Text(e).font(.system(size: 14)).foregroundStyle(Theme.text) }
                    }
                }
            }
            if let attacks = d.attacks {
                ForEach(attacks, id: \.self) { atk in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            HStack(spacing: 3) {
                                ForEach(Array((atk.cost ?? []).enumerated()), id: \.offset) { _, c in EnergyDot(type: c) }
                            }
                            .accessibilityElement()
                            .accessibilityLabel("Cost: " + (atk.cost ?? []).joined(separator: ", "))
                            Text(atk.name).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                            Spacer()
                            if let dmg = atk.damage?.value, !dmg.isEmpty {
                                Text(dmg).font(.system(size: 18, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                                    .accessibilityLabel("Damage \(dmg)")
                            }
                        }
                        if let e = atk.effect, !e.isEmpty { Text(e).font(.system(size: 14)).foregroundStyle(Theme.secondary) }
                    }
                    .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            if let effect = d.effect, !effect.isEmpty {
                Text(effect).font(.system(size: 14)).foregroundStyle(Theme.text)
                    .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            }

            LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], spacing: 14) {
                Chip(label: "Category", value: d.category ?? "Unknown")
                if let types = d.types { Chip(label: "Type", value: types.joined(separator: ", ")) }
                if let hp = d.hp { Chip(label: "HP", value: "\(hp)") }
                if let st = d.stage { Chip(label: "Stage", value: st) }
                if d.category == "Pokemon" {
                    Chip(label: "Weakness", value: typeList(d.weaknesses))
                    Chip(label: "Resistance", value: typeList(d.resistances))
                    Chip(label: "Retreat", value: d.retreat.map(String.init) ?? "Unknown")
                    Chip(label: "Evolves from", value: d.evolveFrom ?? "—")
                }
                if let t = d.trainerType { Chip(label: "Trainer type", value: t) }
                Chip(label: "Rarity", value: d.rarity ?? "Unknown")
                Chip(label: "Language", value: lang.label)
                if let r = d.regulationMark { Chip(label: "Regulation", value: r) }
                if let dex = d.dexId, !dex.isEmpty { Chip(label: "National Dex", value: dex.map { String(format: "#%04d", $0) }.joined(separator: ", ")) }
            }

            if let ill = d.illustrator, !ill.isEmpty {
                NavigationLink(value: Route.illustrator(ill)) {
                    HStack { Image(systemName: "paintbrush.pointed"); Text("Illustrated by \(ill)").font(.system(size: 15, weight: .semibold)); Spacer(); Image(systemName: "chevron.right") }
                        .foregroundStyle(Theme.text).padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
            }
            ForEach(d.dexId ?? [], id: \.self) { id in
                if let s = SpeciesDB.shared.species(id) {
                    NavigationLink(value: Route.species(id)) {
                        HStack { Image(systemName: "circle.circle"); Text("\(s.en) · \(s.ja) \(s.dexLabel)").font(.system(size: 15, weight: .semibold)); Spacer(); Image(systemName: "chevron.right") }
                            .foregroundStyle(Theme.text).padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
            }

            Divider().overlay(Theme.border)
            Text("Legality").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
            if lang == .ja {
                Text("Format legality from the catalog applies to the international game; Japanese regulation may differ.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 10) {
                legal("Standard", d.legal?.standard)
                legal("Expanded", d.legal?.expanded)
            }
            if let desc = d.description, !desc.isEmpty {
                Text(desc).font(.system(size: 13).italic()).foregroundStyle(Theme.secondary)
            }
            Text("Source: TCGdex card \(d.id)\(d.updated.map { " · catalog updated \($0.prefix(10))" } ?? "")")
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
        }
    }

    private func typeList(_ list: [TypeValue]?) -> String {
        guard let list, !list.isEmpty else { return "None listed" }
        return list.map { item in "\(item.type) \(item.value ?? "")" }.joined(separator: ", ")
    }

    private func legal(_ name: String, _ v: Bool?) -> some View {
        let text = v == nil ? "Unknown" : (v! ? "Legal" : "Not legal")
        let color = v == nil ? Theme.secondary : (v! ? Theme.green : Theme.coral)
        return HStack(spacing: 6) {
            Image(systemName: v == true ? "checkmark.circle.fill" : (v == false ? "xmark.circle.fill" : "questionmark.circle"))
            Text("\(name): \(text)")
        }
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 6).overlay(Capsule().stroke(Theme.border))
    }
}

struct EnergyDot: View {
    let type: String
    var body: some View {
        Circle().fill(Theme.typeColor(type)).frame(width: 18, height: 18)
            .overlay(Text(String(type.prefix(1))).font(.system(size: 10, weight: .heavy)).foregroundStyle(.white))
    }
}

// MARK: - Prices

struct PricePanel: View {
    let detail: CardDetail
    let lang: CardLang
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Market prices").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
            if lang == .ja {
                Text("Price sources below track the English market. TCGdex doesn't provide Japanese-market prices, so no price is shown rather than borrowing an English quote. Use the Japan shopping block or Yahoo sold search for realized prices.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("TCGplayer (USD, market price)").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    ForEach(detail.variantKinds) { v in
                        row(v.label, detail.usdCents(for: v).map { Money.format(cents: $0, currency: "USD") })
                    }
                    if let u = detail.pricing?.tcgplayer?.updated { Text("Updated \(u.prefix(16).replacingOccurrences(of: "T", with: " "))").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                    else { Text("No TCGplayer data for this card.").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                }
            }
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Cardmarket (EUR, trend)").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    row("Non-holo", detail.eurCents(for: .normal).map { Money.format(cents: $0, currency: "EUR") })
                    row("Holo / reverse", detail.eurCents(for: .holo).map { Money.format(cents: $0, currency: "EUR") })
                    if let u = detail.pricing?.cardmarket?.updated { Text("Updated \(u.prefix(16).replacingOccurrences(of: "T", with: " "))").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                    else { Text("No Cardmarket data for this card.").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                }
            }
            Text("Market prices are for ungraded near-mint copies. Other conditions and graded copies are not priced here.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
    }

    private func row(_ label: String, _ value: String?) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.secondary)
            Spacer()
            Text(value.map { app.hideValues ? "••••" : $0 } ?? "Unavailable").monospacedDigit()
                .foregroundStyle(value == nil ? Theme.secondary : Theme.green)
        }
        .font(.system(size: 15, weight: .semibold))
    }
}

// MARK: - Holdings

struct HoldingsPanel: View {
    let ref: CardRef
    let detail: CardDetail?
    let holdings: [Holding]
    @Environment(\.modelContext) private var ctx
    @State private var editing: Holding?
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your copies").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
            if holdings.isEmpty {
                Text("You don't own this card yet.").foregroundStyle(Theme.secondary)
            }
            ForEach(holdings) { h in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(h.quantity)× \(h.variant.label) · \(h.graded ? "\(h.gradingCompany) \(h.grade)" : h.condition.rawValue)")
                            .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                        if let c = h.purchaseCents { Text("Paid \(Money.format(cents: c, currency: h.purchaseCurrency)) each").font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                        if !h.location.isEmpty { Text("Location: \(h.location)").font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                        if !h.notes.isEmpty { Text(h.notes).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
                    }
                    Spacer()
                    Button("Edit") { editing = h }.font(.system(size: 14, weight: .semibold))
                    Button {
                        CollectionOps.decrement(h, ref: ref, in: ctx)
                    } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel("Remove one copy from this lot")
                }
                .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            }
            Button { adding = true } label: { Label("Add a copy with details", systemImage: "plus") }
                .buttonStyle(SecondaryButtonStyle())
        }
        .sheet(item: $editing) { h in HoldingForm(ref: ref, detail: detail, variant: h.variant, holding: h) }
        .sheet(isPresented: $adding) { HoldingForm(ref: ref, detail: detail, variant: detail?.variantKinds.first ?? .normal, holding: nil) }
    }
}

struct HoldingForm: View {
    let ref: CardRef
    let detail: CardDetail?
    @State var variant: VariantKind
    let holding: Holding?
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var quantity = 1
    @State private var condition: Condition = .nm
    @State private var graded = false
    @State private var company = "PSA"
    @State private var grade = ""
    @State private var cert = ""
    @State private var price = ""
    @State private var currency = "USD"
    @State private var acquired = Date()
    @State private var hasDate = false
    @State private var location = ""
    @State private var notes = ""
    @State private var seller = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Card") {
                    Text("\(ref.name) · \(ref.lang.label) · \(ref.setName ?? ref.setId) \(ref.localId)")
                    Picker("Variant", selection: $variant) {
                        ForEach(detail?.variantKinds ?? VariantKind.allCases) { Text($0.label).tag($0) }
                    }
                    Stepper("Quantity: \(quantity)", value: $quantity, in: 1...999)
                }
                Section("Condition") {
                    Toggle("Graded", isOn: $graded)
                    if graded {
                        Picker("Company", selection: $company) {
                            ForEach(["PSA", "BGS", "CGC", "ARS", "SGC", "Other"], id: \.self) { Text($0) }
                        }
                        TextField("Grade (e.g. 10, 9.5)", text: $grade)
                        TextField("Certificate number (optional)", text: $cert)
                        Text("Certificates are stored as entered and are not verified.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Picker("Condition", selection: $condition) {
                            ForEach(Condition.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
                Section("Acquisition (optional)") {
                    HStack {
                        TextField("Price paid per card", text: $price).keyboardType(.decimalPad)
                        Picker("", selection: $currency) {
                            ForEach(["USD", "JPY", "EUR", "GBP", "CAD", "AUD"], id: \.self) { Text($0) }
                        }.labelsHidden()
                    }
                    Toggle("Record date", isOn: $hasDate)
                    if hasDate { DatePicker("Acquired", selection: $acquired, displayedComponents: .date) }
                    TextField("Seller", text: $seller)
                }
                Section("Storage & notes") {
                    TextField("Binder / page / box", text: $location)
                    TextField("Notes", text: $notes, axis: .vertical)
                }
                if let holding {
                    Section {
                        Button("Mark as sold / traded (keeps history)") {
                            holding.disposed = true
                            holding.updatedAt = Date()
                            CollectionOps.log("Marked sold/traded", ref: ref, in: ctx)
                            try? ctx.save()
                            dismiss()
                        }
                        Button("Delete this lot", role: .destructive) {
                            ctx.delete(holding)
                            CollectionOps.log("Deleted lot", ref: ref, in: ctx)
                            try? ctx.save()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(holding == nil ? "Add copy" : "Edit copy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear(perform: populate)
        }
    }

    private var cents: Int? {
        let cleaned = price.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, let dec = Decimal(string: cleaned) else { return nil }
        let scaled = currency == "JPY" ? dec : dec * 100
        return NSDecimalNumber(decimal: scaled).rounding(accordingToBehavior: nil).intValue
    }

    private func populate() {
        guard let h = holding else { return }
        quantity = h.quantity
        condition = h.condition
        graded = h.graded
        company = h.gradingCompany.isEmpty ? "PSA" : h.gradingCompany
        grade = h.grade
        cert = h.certNumber
        if let c = h.purchaseCents {
            price = h.purchaseCurrency == "JPY" ? "\(c)" : String(format: "%.2f", Double(c) / 100)
        }
        currency = h.purchaseCurrency
        if let a = h.acquiredAt { acquired = a; hasDate = true }
        location = h.location
        notes = h.notes
        seller = h.seller
    }

    private func save() {
        if let h = holding {
            h.variantRaw = variant.rawValue
            h.quantity = quantity
            h.conditionRaw = condition.rawValue
            h.graded = graded
            h.gradingCompany = graded ? company : ""
            h.grade = graded ? grade : ""
            h.certNumber = graded ? cert : ""
            h.purchaseCents = cents
            h.purchaseCurrency = currency
            h.acquiredAt = hasDate ? acquired : nil
            h.location = location
            h.notes = notes
            h.seller = seller
            h.updatedAt = Date()
            CollectionOps.log("Edited copy", ref: ref, in: ctx)
            try? ctx.save()
        } else {
            let h = CollectionOps.add(ref, detail: detail, variant: variant, condition: condition, quantity: quantity,
                                      graded: graded, company: company, grade: grade, purchaseCents: cents, currency: currency,
                                      acquired: hasDate ? acquired : nil, location: location, notes: notes, in: ctx)
            h.certNumber = graded ? cert : ""
            h.seller = seller
            try? ctx.save()
        }
        dismiss()
    }
}

struct ZoomView: View {
    let base: String?
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var last: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            CardImage(base: base, quality: .high)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(MagnificationGesture()
                    .onChanged { scale = max(1, min(6, last * $0)) }
                    .onEnded { _ in last = scale })
                .simultaneousGesture(DragGesture()
                    .onChanged { offset = CGSize(width: lastOffset.width + $0.translation.width, height: lastOffset.height + $0.translation.height) }
                    .onEnded { _ in lastOffset = offset })
                .onTapGesture(count: 2) { withAnimation { scale = 1; last = 1; offset = .zero; lastOffset = .zero } }
                .padding()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.white.opacity(0.15), in: Circle())
            }
            .padding()
            .accessibilityLabel("Close zoom")
        }
    }
}
