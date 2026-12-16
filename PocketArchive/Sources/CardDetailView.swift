import SwiftUI
import SwiftData

enum DetailTab: String, CaseIterable { case card, price, collection }

struct CardDetailSheet: View {
    let ref: CardRef
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app

    var body: some View {
        NavigationStack {
            CardDetailContent(ref: ref)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.pa(14, .bold))
                                .frame(width: 32, height: 32).background(Theme.panel, in: Circle())
                        }
                        .accessibilityLabel("Close")
                    }
                }
                .appDestinations()
        }
        .sheet(isPresented: Binding(get: { !app.fulfillmentOffers.isEmpty }, set: { if !$0 { app.fulfillmentOffers.removeAll() } })) {
            FulfillmentSheet(offers: app.fulfillmentOffers) { app.fulfillmentOffers.removeAll() }
        }
    }
}

struct CardDetailContent: View {
    let ref: CardRef
    @Environment(\.modelContext) private var ctx
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @Query private var notes: [CardNote]
    @Query(sort: \CardList.updatedAt, order: .reverse) private var lists: [CardList]
    @State private var state: Loadable<CardDetail> = .loading
    @State private var tab: DetailTab = .card
    @State private var graded = false
    @State private var zoom = false
    @State private var reportImage = false
    @State private var addForm: String?
    @State private var toast: String?
    @State private var noteText = ""
    @State private var noteLoaded = false
    @State private var showCompare = false
    @State private var wishEditing: ListEntry?

    private var myHoldings: [Holding] { holdings.filter { $0.cardKey == ref.key && !$0.disposed } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { zoom = true } label: {
                    CardImage(ref: ref, quality: .high)
                        .frame(maxWidth: 360)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(ref.name) card image. Double tap to zoom.")
                HStack(spacing: 6) {
                    Text(ImageResolver.provenance(key: ref.key, base: ref.image))
                        .font(.pa(11)).foregroundStyle(Theme.secondary)
                    if ImageResolver.url(key: ref.key, base: ref.image, quality: .high) != nil {
                        Menu {
                            Button { reportImage = true } label: { Label("Report wrong image", systemImage: "flag") }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.pa(13)).foregroundStyle(Theme.secondary)
                        }
                        .accessibilityLabel("Image options")
                    }
                }
                .frame(maxWidth: .infinity)
                .sheet(isPresented: $reportImage) {
                    ReportWrongImageSheet(key: ref.key, imageURL: ImageResolver.url(key: ref.key, base: ref.image, quality: .high))
                }
                if let official = OfficialCardPage.url(for: ref.key) {
                    Link(destination: official) {
                        Label("Official card page (pokemon-card.com)", systemImage: "arrow.up.right.square")
                            .font(.pa(12, .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityHint("Opens the official Japanese card database. Its images are not reproduced in the app.")
                }

                VStack(alignment: .leading, spacing: 8) {
                    let dn = CardNames.display(ref)
                    Text(dn.primary).font(.pa(28, .heavy)).foregroundStyle(Theme.text)
                        .accessibilityIdentifier("card-title")
                    if let jp = dn.secondary {
                        Text(jp).font(.pa(18, .semibold)).foregroundStyle(Theme.secondary)
                            .accessibilityLabel("Japanese name \(jp)")
                    }
                    if dn.basis != .catalog {
                        Text(dn.basis.note).font(.pa(11)).foregroundStyle(Theme.secondary)
                    }
                    if let fix = CatalogCorrections.entry(ref.key), !fix.fields.isEmpty {
                        DisclosureGroup("Verified catalog correction") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(fix.fields) { f in Text("\(f.name): \(f.original) → \(f.corrected)").font(.pa(12)) }
                                Text(fix.evidence).font(.pa(11)).foregroundStyle(Theme.secondary)
                                Text("Status: \(fix.status) · reviewed \(fix.reviewed)").font(.pa(11)).foregroundStyle(Theme.secondary)
                            }
                        }
                        .font(.pa(13, .semibold)).foregroundStyle(Theme.text)
                    }
                    if let printed = ImageResolver.printedName(key: ref.key), printed != ref.name {
                        Text("Printed name: \(printed)")
                            .font(.pa(13, .semibold)).foregroundStyle(Theme.secondary)
                            .accessibilityIdentifier("printed-name")
                    }
                    breadcrumb
                }

                addToListMenu
                HStack(spacing: 8) {
                    Button { showCompare = true } label: { Label("Compare printings", systemImage: "rectangle.split.2x1") }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("compare-printings")
                    if !ConnectingArt.groups(containing: ref.key).isEmpty {
                        NavigationLink(value: Route.connectingGroup(ConnectingArt.groups(containing: ref.key)[0].id)) {
                            Label("Connecting art", systemImage: "square.grid.2x2")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
                if !Cameos.forCard(ref.key).isEmpty {
                    ForEach(Cameos.forCard(ref.key)) { c in
                        NavigationLink(value: Route.cameos(c.dex)) {
                            Label("Cameo: \(c.species) appears in this artwork", systemImage: "eye")
                                .font(.pa(13, .semibold))
                        }
                    }
                }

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
                        familyLink(d)
                        CardFacts(detail: d, lang: ref.lang)
                    case .price:
                        PricePanel(ref: ref, detail: d)
                    case .collection:
                        HoldingsPanel(ref: ref, detail: d, holdings: myHoldings)
                        notesPanel
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 40)
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task { if case .loading = state { await load() } }
        .sheet(isPresented: $showCompare) { CompareSheet(ref: ref) }
        .sheet(item: $wishEditing) { WishEditor(entry: $0) }
        .fullScreenCover(isPresented: $zoom) { ZoomView(ref: ref) }
        .sheet(item: Binding(get: { addForm.map { IdentifiedString(value: $0) } }, set: { addForm = $0?.value })) { v in
            HoldingForm(ref: ref, detail: stateDetail, variantKey: v.value, holding: nil)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.pa(14, .semibold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.accent, in: Capsule())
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
            PriceRecorder.record(ref: ref, detail: d, in: ctx)
            if !myHoldings.isEmpty {
                _ = CollectionOps.snapshot(for: ref, detail: d, in: ctx)
                migrateLegacy(d)
                try? ctx.save()
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Moves legacy variant flags onto the one detailed variant they unambiguously mean.
    /// Ambiguous lots stay as they are and appear under "Needs a variant".
    private func migrateLegacy(_ d: CardDetail) {
        let variants = d.cardVariants
        let movable = myHoldings.filter { $0.needsVariantReview && VariantMigration.match(legacy: $0.variantRaw, in: variants) != nil }
        guard !movable.isEmpty else { return }
        Backup.safetyBackupOnce(ctx, reason: "variant-migration")
        for h in movable {
            if let v = VariantMigration.match(legacy: h.variantRaw, in: variants) {
                h.variantRaw = v.key
                h.updatedAt = Date()
            }
        }
        CollectionOps.log("Updated variant details", ref: ref, in: ctx)
    }

    private func flash(_ s: String) {
        withAnimation(Theme.anim()) { toast = s }
        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); withAnimation(Theme.anim()) { toast = nil } }
    }

    private var loadedSetName: String? {
        if case .loaded(let d) = state { return d.set?.name }
        return nil
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Text(ref.lang.short).font(.pa(11, .heavy))
                .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.selected, in: Capsule())
            NavigationLink(value: Route.set(ref.lang, ref.setId)) {
                Text(loadedSetName ?? ref.setName ?? ref.setId).font(.pa(14, .semibold)).lineLimit(1)
            }
            Text("·")
            Text("No. \(ref.localId)").font(.pa(14)).monospacedDigit()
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
            Button {
                let w = CollectionOps.wishlist(in: ctx)
                let id = w.uid, key = ref.key
                let existing = (try? ctx.fetch(FetchDescriptor<ListEntry>(predicate: #Predicate { $0.listId == id && $0.cardKey == key })))?.first
                let e = existing ?? ListEntry(listId: id, ref: ref)
                if existing == nil { e.log("Added from card page"); ctx.insert(e); try? ctx.save() }
                wishEditing = e
            } label: { Label("Wishlist target (variant, artwork, price)…", systemImage: "heart.text.square") }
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
                .font(.pa(17, .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private func marketRow(detail d: CardDetail?) -> some View {
        let official = d?.set?.cardCount?.official
        let q = MarketLinks.englishQuery(name: CardNames.display(ref).primary, localId: ref.localId, official: official, setName: ref.setName)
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
                Text(title).font(.pa(16, .bold)).foregroundStyle(Theme.text)
                Text(sub).font(.pa(12)).foregroundStyle(Theme.secondary)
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
        let variants = d?.cardVariants ?? []
        Segmented(items: [(false, "Raw"), (true, "Graded")], selection: $graded, compact: true)
        if graded {
            let slabs = myHoldings.filter { $0.graded }
            VStack(spacing: 10) {
                ForEach(slabs) { h in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(h.gradingCompany) \(h.grade)").font(.pa(16, .bold)).foregroundStyle(Theme.text)
                            Text("\(h.variantLabel)\(h.certNumber.isEmpty ? "" : " · cert \(h.certNumber) (not verified)")").font(.pa(13)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Text("×\(h.quantity)").font(.pa(16, .bold)).monospacedDigit().foregroundStyle(Theme.green)
                    }
                    .padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                }
                Button { addForm = variants.first?.key ?? VariantKind.normal.rawValue } label: { Label("Add graded copy", systemImage: "plus") }
                    .buttonStyle(SecondaryButtonStyle())
            }
        } else if d == nil {
            Text("Variant details load with the card. Your copies are listed under Collection.")
                .font(.pa(13)).foregroundStyle(Theme.secondary)
        } else {
            VariantTable(ref: ref, variants: variants, holdings: myHoldings.filter { !$0.graded },
                         onAdd: { v in
                             CollectionOps.add(ref, detail: stateDetail, variantKey: v.key, condition: app.settings.quickCondition, in: ctx)
                             flash("Added \(v.finishLabel) · \(app.settings.quickCondition.rawValue)")
                         },
                         onRemove: { v in
                             let lots = myHoldings.filter { !$0.graded && $0.variantRaw == v.key }
                             if lots.count == 1, let h = lots.first { CollectionOps.decrement(h, ref: ref, in: ctx) }
                             else if lots.count > 1 { tab = .collection; flash("Choose which copy to remove") }
                         },
                         onDetails: { v in addForm = v.key },
                         onAssign: { h, v in
                             Backup.safetyBackupOnce(ctx, reason: "variant-assignment")
                             h.variantRaw = v.key; h.updatedAt = Date()
                             CollectionOps.log("Assigned variant", ref: ref, in: ctx)
                             try? ctx.save()
                         })
            if !(d?.variants_detailed?.isEmpty ?? true) {
                EmptyView()
            } else if d?.variants == nil {
                Text("The catalog doesn't list variants for this card, so a single Non-holo entry is shown.")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
            } else {
                Text("This card only has the catalog's basic variant flags (no edition or stamp detail).")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder
    private func familyLink(_ d: CardDetail) -> some View {
        NavigationLink(value: Route.family(name: d.name, dexIds: d.dexId ?? [])) {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.down.right").font(.pa(18)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Card family & printings").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                    Text("Every \(d.name) printing in English and Japanese, with variants").font(.pa(12)).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
            }
            .padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
        }.buttonStyle(.plain)
    }

    private var notesPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Private notes", systemImage: "lock.doc").font(.pa(16, .bold)).foregroundStyle(Theme.text)
            TextField("Where you got it, trades, things to check…", text: $noteText, axis: .vertical)
                .lineLimit(3...8)
                .padding(12).background(Theme.deep, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(Theme.text)
            HStack {
                Text("Only on your devices and your account.").font(.pa(11)).foregroundStyle(Theme.secondary)
                Spacer()
                Button("Save note") { saveNote(); flash("Note saved") }.font(.pa(14, .semibold))
            }
        }
        .onAppear {
            guard !noteLoaded else { return }
            noteText = notes.first { $0.cardKey == ref.key }?.body ?? ""
            noteLoaded = true
        }
    }

    private func saveNote() {
        if let n = notes.first(where: { $0.cardKey == ref.key }) {
            if noteText.isEmpty { ctx.delete(n) } else { n.body = noteText; n.updatedAt = Date() }
        } else if !noteText.isEmpty {
            let n = CardNote(cardKey: ref.key); n.body = noteText; ctx.insert(n)
        }
        try? ctx.save()
    }
}

struct IdentifiedString: Identifiable { let value: String; var id: String { value } }

/// Variant rows: Edition | Finish | Distribution | Owned | Price | Add.
struct VariantTable: View {
    let ref: CardRef
    let variants: [CardVariant]
    let holdings: [Holding]
    let onAdd: (CardVariant) -> Void
    let onRemove: (CardVariant) -> Void
    let onDetails: (CardVariant) -> Void
    let onAssign: (Holding, CardVariant) -> Void
    @Environment(AppState.self) private var app

    var body: some View {
        let unassigned = holdings.filter { h in h.needsVariantReview && !variants.contains { $0.key == h.variantRaw } }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Variants").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(variants.count) listed").font(.pa(12)).foregroundStyle(Theme.secondary)
            }
            ForEach(variants) { v in row(v) }
            // One image is shared by every listed edition/finish/stamp of this printing.
            if variants.count > 1 || variants.contains(where: { !$0.imageShowsFinish }) {
                Label("Base-printing image; finish not shown", systemImage: "photo.badge.exclamationmark")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
            }
            if let note = ImageResolver.editionNote(key: ref.key) {
                Label(note, systemImage: "1.circle")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
                    .accessibilityIdentifier("edition-note")
            }
            if !unassigned.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Needs a variant", systemImage: "questionmark.diamond").font(.pa(15, .bold)).foregroundStyle(Theme.coral)
                    Text("These copies were added before edition/finish details were available, and more than one variant fits. Pick the right one; nothing is guessed.")
                        .font(.pa(12)).foregroundStyle(Theme.secondary)
                    ForEach(unassigned) { h in
                        HStack {
                            Text("\(h.quantity)× \(h.variantLabel) · \(h.condition.rawValue)").font(.pa(14, .semibold)).foregroundStyle(Theme.text)
                            Spacer()
                            Menu("Assign") {
                                ForEach(variants) { v in Button(v.summary) { onAssign(h, v) } }
                            }.font(.pa(14, .bold))
                        }
                    }
                }
                .padding(12).background(Theme.coral.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
            }
            if let updated = variants.compactMap({ app.settings.currency == .usd ? $0.usdUpdated : $0.eurUpdated }).first {
                Text("\(app.settings.currency == .usd ? "TCGplayer market" : "Cardmarket trend") via TCGdex · provider updated \(updated.prefix(10))")
                    .font(.pa(11)).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func row(_ v: CardVariant) -> some View {
        let qty = holdings.filter { $0.variantRaw == v.key }.reduce(0) { $0 + $1.quantity }
        let cents = app.settings.currency == .usd ? v.usdCents : v.eurCents
        let cur = app.settings.currency == .usd ? "USD" : "EUR"
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    tag(v.editionLabel, strong: v.isFirstEdition)
                    tag(v.finishLabel, strong: v.finish != "normal")
                }
                Text(v.distributionLabel).font(.pa(12)).foregroundStyle(Theme.secondary).lineLimit(2)
                Text(cents.map { app.settings.hideValues ? "••••" : Money.format(cents: $0, currency: cur) } ?? "No price")
                    .font(.pa(14, .semibold)).monospacedDigit()
                    .foregroundStyle(cents == nil ? Theme.secondary : Theme.green)
                if v.sharedCardmarket && app.settings.currency == .eur {
                    Text("Cardmarket prices this together with another variant").font(.pa(10)).foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 4)
            Button { onRemove(v) } label: {
                Image(systemName: "minus").font(.pa(16, .bold)).frame(width: 40, height: 40)
                    .background(Theme.selected, in: RoundedRectangle(cornerRadius: 11))
                    .foregroundStyle(qty == 0 ? Theme.secondary : Theme.text)
            }
            .disabled(qty == 0)
            .accessibilityLabel("Remove one \(v.summary)")
            Text("\(qty)").font(.pa(17, .bold)).monospacedDigit()
                .frame(minWidth: 34, minHeight: 40).background(Theme.deep, in: RoundedRectangle(cornerRadius: 11))
                .foregroundStyle(Theme.text).accessibilityLabel("\(qty) owned")
            Button { onAdd(v) } label: {
                Image(systemName: "plus").font(.pa(16, .bold)).frame(width: 40, height: 40)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 11)).foregroundStyle(Theme.onAccent)
            }
            .accessibilityLabel("Add one \(v.summary), condition \(app.settings.quickCondition.rawValue)")
            .contextMenu { Button("Add with details…") { onDetails(v) } }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(qty > 0 ? Theme.green.opacity(0.6) : Theme.border))
        .accessibilityElement(children: .contain)
    }

    private func tag(_ s: String, strong: Bool) -> some View {
        Text(s).font(.pa(12, .bold)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(strong ? Theme.onAccent : Theme.text)
            .background(strong ? Theme.accent : Theme.selected, in: Capsule())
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
                        Text("\(a.type ?? "Ability") · \(a.name)").font(.pa(16, .bold)).foregroundStyle(Theme.coral)
                        if let e = a.effect { Text(e).font(.pa(14)).foregroundStyle(Theme.text) }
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
                            Text(atk.name).font(.pa(16, .bold)).foregroundStyle(Theme.text)
                            Spacer()
                            if let dmg = atk.damage?.value, !dmg.isEmpty {
                                Text(dmg).font(.pa(18, .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                                    .accessibilityLabel("Damage \(dmg)")
                            }
                        }
                        if let e = atk.effect, !e.isEmpty { Text(e).font(.pa(14)).foregroundStyle(Theme.secondary) }
                    }
                    .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            if let effect = d.effect, !effect.isEmpty {
                Text(effect).font(.pa(14)).foregroundStyle(Theme.text)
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
                    HStack { Image(systemName: "paintbrush.pointed"); Text("Illustrated by \(ill)").font(.pa(15, .semibold)); Spacer(); Image(systemName: "chevron.right") }
                        .foregroundStyle(Theme.text).padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
            }
            ForEach(d.dexId ?? [], id: \.self) { id in
                if let s = SpeciesDB.shared.species(id) {
                    NavigationLink(value: Route.species(id)) {
                        HStack { Image(systemName: "circle.circle"); Text("\(s.en) · \(s.ja) \(s.dexLabel)").font(.pa(15, .semibold)); Spacer(); Image(systemName: "chevron.right") }
                            .foregroundStyle(Theme.text).padding(14).background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
            }

            Divider().overlay(Theme.border)
            Text("Legality").font(.pa(16, .bold)).foregroundStyle(Theme.text)
            if lang == .ja {
                Text("Format legality from the catalog applies to the international game; Japanese regulation may differ.")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 10) {
                legal("Standard", d.legal?.standard)
                legal("Expanded", d.legal?.expanded)
            }
            if let desc = d.description, !desc.isEmpty {
                Text(desc).font(.pa(13).italic()).foregroundStyle(Theme.secondary)
            }
            Text("Source: TCGdex card \(d.id)\(d.updated.map { " · catalog updated \($0.prefix(10))" } ?? "")")
                .font(.pa(11)).foregroundStyle(Theme.secondary)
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
        .font(.pa(13, .semibold)).foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 6).overlay(Capsule().stroke(Theme.border))
    }
}

struct EnergyDot: View {
    let type: String
    var body: some View {
        Circle().fill(Theme.typeColor(type)).frame(width: 18, height: 18)
            .overlay(Text(String(type.prefix(1))).font(.pa(10, .heavy)).foregroundStyle(.white))
    }
}

// MARK: - Prices

struct PricePanel: View {
    let ref: CardRef
    let detail: CardDetail
    @Environment(AppState.self) private var app
    @State private var selected: String = ""

    var body: some View {
        let variants = detail.cardVariants
        VStack(alignment: .leading, spacing: 12) {
            Text("Market prices").font(.pa(18, .bold)).foregroundStyle(Theme.text)
            if ref.lang == .ja {
                Text("TCGdex prices track the international market (TCGplayer, Cardmarket). Japanese-market prices aren't available from a permitted source, so none are shown rather than borrowing an English quote. Use the Japan shopping links for current listings.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
            }
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Variant").font(.pa(13, .semibold)).foregroundStyle(Theme.secondary)
                        Spacer()
                        Text("TCGplayer").font(.pa(13, .semibold)).foregroundStyle(Theme.secondary).frame(width: 80, alignment: .trailing)
                        Text("Cardmarket").font(.pa(13, .semibold)).foregroundStyle(Theme.secondary).frame(width: 86, alignment: .trailing)
                    }
                    ForEach(variants) { v in
                        HStack {
                            Text(v.summary).font(.pa(14, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                            Spacer()
                            value(v.usdCents, "USD").frame(width: 80, alignment: .trailing)
                            value(v.eurCents, "EUR").frame(width: 86, alignment: .trailing)
                        }
                    }
                    if let u = variants.compactMap(\.usdUpdated).first {
                        Text("TCGplayer market price, provider updated \(u.prefix(16).replacingOccurrences(of: "T", with: " "))").font(.pa(11)).foregroundStyle(Theme.secondary)
                    }
                    if let u = variants.compactMap(\.eurUpdated).first {
                        Text("Cardmarket trend, provider updated \(u.prefix(16).replacingOccurrences(of: "T", with: " "))").font(.pa(11)).foregroundStyle(Theme.secondary)
                    }
                    if variants.allSatisfy({ $0.usdCents == nil && $0.eurCents == nil }) {
                        Text("No provider has a price for this card.").font(.pa(13)).foregroundStyle(Theme.secondary)
                    }
                }
            }
            if !variants.isEmpty {
                Text("Price history").font(.pa(18, .bold)).foregroundStyle(Theme.text)
                if variants.count > 1 {
                    Picker("Variant", selection: $selected) {
                        ForEach(variants) { Text($0.summary).tag($0.key) }
                    }
                    .pickerStyle(.menu).tint(Theme.accent)
                }
                PriceHistoryView(cardKey: ref.key, variantKey: selected.isEmpty ? variants[0].key : selected)
            }
            Text("These are provider aggregate quotes for ungraded near-mint copies, not individual sales. Other conditions and graded copies are not priced here.")
                .font(.pa(12)).foregroundStyle(Theme.secondary)
        }
        .onAppear { if selected.isEmpty { selected = variants.first?.key ?? "" } }
    }

    private func value(_ cents: Int?, _ cur: String) -> some View {
        Text(cents.map { app.settings.hideValues ? "••••" : Money.format(cents: $0, currency: cur) } ?? "—")
            .font(.pa(14, .semibold)).monospacedDigit()
            .foregroundStyle(cents == nil ? Theme.secondary : Theme.green)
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
            Text("Your copies").font(.pa(18, .bold)).foregroundStyle(Theme.text)
            if holdings.isEmpty {
                Text("You don't own this card yet.").foregroundStyle(Theme.secondary)
            }
            ForEach(holdings) { h in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(h.quantity)× \(h.variantLabel) · \(h.graded ? "\(h.gradingCompany) \(h.grade)" : h.condition.rawValue)")
                            .font(.pa(15, .bold)).foregroundStyle(Theme.text)
                        if let c = h.purchaseCents { Text("Paid \(Money.format(cents: c, currency: h.purchaseCurrency)) each").font(.pa(13)).foregroundStyle(Theme.secondary) }
                        if !h.location.isEmpty { Text("Location: \(h.location)").font(.pa(13)).foregroundStyle(Theme.secondary) }
                        if h.upgradeWanted { Label("Upgrade wanted\(h.upgradeTarget.isEmpty ? "" : ": \(h.upgradeTarget)")", systemImage: "arrow.up.circle").font(.pa(13)).foregroundStyle(Theme.accent) }
                        if !h.notes.isEmpty { Text(h.notes).font(.pa(13)).foregroundStyle(Theme.secondary) }
                    }
                    Spacer()
                    Button("Edit") { editing = h }.font(.pa(14, .semibold))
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
        .sheet(item: $editing) { h in HoldingForm(ref: ref, detail: detail, variantKey: h.variantRaw, holding: h) }
        .sheet(isPresented: $adding) { HoldingForm(ref: ref, detail: detail, variantKey: detail?.cardVariants.first?.key ?? VariantKind.normal.rawValue, holding: nil) }
    }
}

struct HoldingForm: View {
    let ref: CardRef
    let detail: CardDetail?
    @State var variantKey: String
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
    @State private var upgradeWanted = false
    @State private var upgradeTarget = ""

    private var variantOptions: [(String, String)] {
        var opts = (detail?.cardVariants ?? []).map { ($0.key, $0.summary) }
        if !opts.contains(where: { $0.0 == variantKey }) { opts.insert((variantKey, VariantLabel.describe(variantKey)), at: 0) }
        return opts
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Card") {
                    Text("\(ref.name) · \(ref.lang.label) · \(ref.setName ?? ref.setId) \(ref.localId)")
                    Picker("Variant", selection: $variantKey) {
                        ForEach(variantOptions, id: \.0) { Text($0.1).tag($0.0) }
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
                    Toggle("Want to upgrade this copy", isOn: $upgradeWanted)
                    if upgradeWanted { TextField("Target (e.g. NM, PSA 9)", text: $upgradeTarget) }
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
                            SyncTombstones.record(holding: holding.uid)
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
        upgradeWanted = h.upgradeWanted
        upgradeTarget = h.upgradeTarget
    }

    private func apply(_ h: Holding) {
        h.variantRaw = variantKey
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
        h.upgradeWanted = upgradeWanted
        h.upgradeTarget = upgradeWanted ? upgradeTarget : ""
        h.updatedAt = Date()
    }

    private func save() {
        if let h = holding {
            apply(h)
            CollectionOps.log("Edited copy", ref: ref, in: ctx)
        } else {
            _ = CollectionOps.snapshot(for: ref, detail: detail, in: ctx)
            let h = Holding(cardKey: ref.key, variantKey: variantKey, quantity: quantity, condition: condition)
            apply(h)
            ctx.insert(h)
            CollectionOps.log(graded ? "Added graded \(company) \(grade)" : "Added \(VariantLabel.describe(variantKey))", ref: ref, in: ctx)
        }
        try? ctx.save()
        dismiss()
    }
}

struct ZoomView: View {
    let ref: CardRef
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var last: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            CardImage(ref: ref, quality: .high)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(MagnificationGesture()
                    .onChanged { scale = max(1, min(6, last * $0)) }
                    .onEnded { _ in last = scale })
                .simultaneousGesture(DragGesture()
                    .onChanged { offset = CGSize(width: lastOffset.width + $0.translation.width, height: lastOffset.height + $0.translation.height) }
                    .onEnded { _ in lastOffset = offset })
                .onTapGesture(count: 2) { withAnimation(Theme.anim()) { scale = 1; last = 1; offset = .zero; lastOffset = .zero } }
                .padding()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.pa(16, .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.white.opacity(0.15), in: Circle())
            }
            .padding()
            .accessibilityLabel("Close zoom")
        }
    }
}
