import SwiftUI
import SwiftData

// MARK: - Image health (asset QA)

struct ImageHealthReport: Decodable {
    struct SetGap: Decodable, Identifiable { let id: String; let name: String?; let cards: Int; let tcgdex: Int; let fallback: Int; let unresolved: Int; let repaired: Int? }
    struct Lang: Decodable, Identifiable {
        let lang: String; let physical: Int; let tcgdex: Int; let fallback: Int; let unresolved: Int; let repaired: Int?
        let cardcorpus: Int?
        let digitalExcluded: Int; let note: String; let sets: [SetGap]
        var id: String { lang }
    }
    let generated: String
    let langs: [Lang]

    static func bundled() -> ImageHealthReport? {
        guard let u = Bundle.main.url(forResource: "image_health", withExtension: "json"),
              let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(ImageHealthReport.self, from: d)
    }
}

struct ImageHealthView: View {
    @Query private var snapshots: [CardSnapshot]
    @State private var report = ImageHealthReport.bundled()
    @State private var lang = "en"
    @State private var showAll = false

    var body: some View {
        let mine = snapshots.filter { if case .none = ImageResolver.source(key: $0.cardKey, base: $0.image) { return true }; return false }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Every physical card should show its own printing. This screen reports what is still missing instead of hiding those cards. Images are never borrowed from a different printing.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                if let report {
                    Segmented(items: report.langs.map { ($0.lang, $0.lang == "en" ? "English" : "Japanese") }, selection: $lang, compact: true)
                    if let l = report.langs.first(where: { $0.lang == lang }) {
                        Panel {
                            VStack(alignment: .leading, spacing: 10) {
                                row("Physical cards", l.physical, Theme.text)
                                row("TCGdex image", l.tcgdex, Theme.green)
                                row("Repaired TCGdex file (API omitted it)", l.repaired ?? 0, Theme.green)
                                row("Verified fallback (same set, number, name)", l.fallback, Theme.blue)
                                row("CardCorpus (identity checked)", l.cardcorpus ?? 0, Theme.blue)
                                row("No image yet (incl. candidates in review)", l.unresolved, Theme.coral)
                                if l.digitalExcluded > 0 { row("Digital (TCG Pocket) cards excluded", l.digitalExcluded, Theme.secondary) }
                                ProgressLine(value: l.physical == 0 ? 0 : Double(l.tcgdex + l.fallback + (l.repaired ?? 0) + (l.cardcorpus ?? 0)) / Double(l.physical), gradient: [Theme.green, Theme.blue])
                                Text(l.note).font(.pa(12)).foregroundStyle(Theme.secondary)
                                Text("Full-catalog audit of \(report.generated): every image URL the app loads was fetched and its bytes validated. The image-repair job rechecks on a rolling schedule.")
                                    .font(.pa(11)).foregroundStyle(Theme.secondary)
                            }
                        }
                        Text("Sets with unresolved images").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                        ForEach(showAll ? l.sets : Array(l.sets.prefix(25))) { s in
                            NavigationLink(value: Route.set(lang == "en" ? .en : .ja, s.id)) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.name ?? s.id).font(.pa(14, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                        Text("\(s.id) · \(s.cards) cards").font(.pa(11)).foregroundStyle(Theme.secondary)
                                    }
                                    Spacer()
                                    Text("\(s.unresolved) missing").font(.pa(13, .bold)).monospacedDigit().foregroundStyle(Theme.coral)
                                }
                                .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                        if l.sets.count > 25 {
                            Button(showAll ? "Show fewer" : "Show all \(l.sets.count) sets") { showAll.toggle() }.buttonStyle(SecondaryButtonStyle())
                        }
                    }
                } else {
                    ErrorBanner(message: "The bundled image audit is missing from this build.")
                }
                Text("On this device").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        row("Saved cards without an image source", mine.count, mine.isEmpty ? Theme.green : Theme.coral)
                        row("Image downloads that failed this session", ImageFailureLog.shared.failures.count, Theme.secondary)
                    }
                }
                ForEach(mine.prefix(30), id: \.cardKey) { s in
                    CardRow(ref: s.ref, qty: 0)
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Image health")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ label: String, _ v: Int, _ c: Color) -> some View {
        HStack {
            Text(label).font(.pa(14)).foregroundStyle(Theme.text)
            Spacer()
            Text(v.formatted()).font(.pa(15, .bold)).monospacedDigit().foregroundStyle(c)
        }
    }
}

// MARK: - Data status

struct DataStatusView: View {
    @Environment(AppState.self) private var app
    @Query(sort: \PriceObservation.retrievedAt, order: .reverse) private var observations: [PriceObservation]
    @State private var status: [String: Any] = [:]
    @State private var sources: [[String: Any]] = []
    @State private var error: String?
    @State private var loading = false
    @State private var cacheBytes: Int64 = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Where the numbers come from and how fresh they are. Nothing here is estimated: missing data is shown as missing.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                Text("On this device").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        kv("Catalog source", "TCGdex v2 (live, cached on device)")
                        kv("Catalog cache", ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                        kv("Price source", app.settings.currency == .usd ? "TCGplayer market (via TCGdex)" : "Cardmarket trend (via TCGdex)")
                        kv("Price points recorded here", "\(observations.count)")
                        kv("Newest price point", observations.first.map { $0.retrievedAt.formatted(date: .abbreviated, time: .shortened) } ?? "None yet")
                        kv("Japanese prices", "Not available from the catalog source; use the marketplace links on each card")
                        kv("Sold-listing prices", "No licensed feed configured")
                        kv("Image manifest", "\(ImageResolver.manifest.repair.count + ImageResolver.manifest.full.count) repaired, \(ImageResolver.manifest.cc?.count ?? 0) CardCorpus, \(ImageResolver.manifest.unresolved.count) without an image")
                    }
                }
                Text("Backend").font(.pa(17, .bold)).foregroundStyle(Theme.text)
                if !SupabaseConfig.isConfigured {
                    Panel {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Setup required", systemImage: "wrench.and.screwdriver").font(.pa(15, .bold)).foregroundStyle(Theme.accent)
                            Text("Shared price history, scheduled catalog checks and account sync need a Supabase project. The steps are in docs/SETUP.md in the repository. Until then the app works fully on this device.")
                                .font(.pa(13)).foregroundStyle(Theme.secondary)
                            NavigationLink("Server settings", value: Route.account).font(.pa(14, .semibold))
                        }
                    }
                } else {
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    if let error { ErrorBanner(message: error) { Task { await load() } } }
                    if !status.isEmpty {
                        Panel {
                            VStack(alignment: .leading, spacing: 8) {
                                kv("Published catalog version", str(status["catalog_version"]))
                                kv("Catalog published", date(status["catalog_published_at"]))
                                kv("Last catalog check", date(status["last_catalog_check"]))
                                kv("Last price sync", date(status["last_price_sync"]))
                                kv("Price history starts", str(status["history_starts"]))
                                kv("Physical cards", str(status["cards_total"]))
                                kv("Cards missing images", str(status["images_missing"]))
                            }
                        }
                    }
                    ForEach(sources.indices, id: \.self) { i in
                        let s = sources[i]
                        HStack(alignment: .top) {
                            Circle().fill(color(s["state"] as? String)).frame(width: 10, height: 10).padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(str(s["source"])).font(.pa(14, .semibold)).foregroundStyle(Theme.text)
                                Text("\(str(s["state"])) · last success \(date(s["last_success_at"]))").font(.pa(12)).foregroundStyle(Theme.secondary)
                                if let d = s["detail"] as? String, !d.isEmpty { Text(d).font(.pa(12)).foregroundStyle(Theme.secondary) }
                            }
                            Spacer()
                        }
                        .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Data status")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        cacheBytes = await CatalogAPI.shared.cacheSize()
        guard SupabaseConfig.isConfigured else { return }
        loading = true; defer { loading = false }
        do {
            let d = try await SupabaseClient.shared.publicGet("data_status", query: [URLQueryItem(name: "select", value: "*")])
            status = ((try JSONSerialization.jsonObject(with: d)) as? [[String: Any]])?.first ?? [:]
            let s = try await SupabaseClient.shared.publicGet("source_health", query: [URLQueryItem(name: "select", value: "*"), URLQueryItem(name: "order", value: "source")])
            sources = (try JSONSerialization.jsonObject(with: s)) as? [[String: Any]] ?? []
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.pa(13)).foregroundStyle(Theme.secondary)
            Spacer(minLength: 12)
            Text(v).font(.pa(13, .semibold)).foregroundStyle(Theme.text).multilineTextAlignment(.trailing)
        }
    }
    private func str(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "—" }
        return "\(v)"
    }
    private func date(_ v: Any?) -> String {
        guard let s = v as? String else { return "Never" }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let g = ISO8601DateFormatter()
        guard let d = f.date(from: s) ?? g.date(from: s) else { return s }
        return d.formatted(.relative(presentation: .named))
    }
    private func color(_ s: String?) -> Color {
        switch s { case "ok": return Theme.green; case "stale", "partial": return Theme.accent; case "setup_required": return Theme.blue; default: return Theme.coral }
    }
}

// MARK: - Finish reference library

struct FinishGuideView: View {
    struct Entry: Identifiable { let id: String; let title: String; let icon: String; let tell: String; let note: String }
    static let entries: [Entry] = [
        .init(id: "normal", title: "Non-holo", icon: "rectangle.portrait", tell: "Flat ink on the artwork and the card body.", note: "The default printing for commons and uncommons in most sets."),
        .init(id: "holo", title: "Holofoil", icon: "sparkles", tell: "Tilt the card: only the artwork window shimmers.", note: "Classic rare holos. Patterns differ by era (Cosmos, Galaxy, Cracked Ice and more)."),
        .init(id: "reverse", title: "Reverse holo", icon: "sparkle", tell: "Tilt the card: the frame and text box shimmer while the artwork stays flat.", note: "Introduced in the e-Card era for English cards; many sets have a reverse version of most cards."),
        .init(id: "firstEdition", title: "1st Edition", icon: "1.circle", tell: "Black \"Edition 1\" stamp at the left edge under the artwork.", note: "English Wizards-era and some later sets. Japanese cards use different marks."),
        .init(id: "shadowless", title: "Shadowless", icon: "square.dashed", tell: "No drop shadow on the right side of the artwork box (Base Set).", note: "An early English Base Set print run. Treated as its own variant, separate from 1st Edition."),
        .init(id: "stamp", title: "Promo and event stamps", icon: "seal", tell: "A small logo or text stamp on the artwork (prerelease, staff, league, set logo).", note: "Each stamp is its own collectible. The app lists only stamps the catalog records for that card."),
        .init(id: "texture", title: "Full-art and textured", icon: "hand.draw", tell: "Run a finger over the card: etched texture you can feel.", note: "Full arts, illustration rares and special arts. Usually part of the card itself, not a separate variant."),
        .init(id: "jp-marks", title: "Japanese marks", icon: "character.ja", tell: "Rarity symbols and set marks differ from English; old Japanese cards have no 1st Edition stamp.", note: "Japanese printings are separate cards in this app and are never merged with English ones."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("How to tell finishes apart with the card in your hand. When a scan cannot tell, the app asks instead of guessing.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                ForEach(Self.entries) { e in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: e.icon).font(.pa(20, .semibold)).foregroundStyle(Theme.accent)
                            .frame(width: 42, height: 42).background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(e.title).font(.pa(16, .bold)).foregroundStyle(Theme.text)
                            Text(e.tell).font(.pa(14)).foregroundStyle(Theme.text)
                            Text(e.note).font(.pa(12)).foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Finish guide")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Card-show mode

struct CardShowView: View {
    @Environment(AppState.self) private var app
    @Query private var lists: [CardList]
    @Query private var entries: [ListEntry]
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]
    @State private var mode = 0

    var body: some View {
        let wish = lists.first { $0.kind == .wishlist }
        let wants = entries.filter { $0.listId == wish?.uid }.compactMap(\.ref)
        let upgrades = holdings.filter { $0.upgradeWanted && !$0.disposed }
        let snap = Dictionary(snapshots.map { ($0.cardKey, $0) }, uniquingKeysWith: { a, _ in a })
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Segmented(items: [(0, "Wants (\(wants.count))"), (1, "Upgrades (\(upgrades.count))")], selection: $mode)
                Text("Screen stays awake while this is open. Values are hidden unless you turned them on in Settings.")
                    .font(.pa(12)).foregroundStyle(Theme.secondary)
                if mode == 0 {
                    if wants.isEmpty { EmptyState(icon: "heart", title: "Wishlist is empty", message: "Tap the heart on any card to add it.") }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(wants) { r in
                            VStack(alignment: .leading, spacing: 6) {
                                CardImage(ref: r).onTapGesture { app.open(r) }
                                Text(r.name).font(.pa(16, .heavy)).foregroundStyle(Theme.text).lineLimit(1)
                                Text("\(r.lang.short) · \(r.setName ?? r.setId) · #\(r.localId)").font(.pa(13, .semibold)).foregroundStyle(Theme.secondary).lineLimit(2)
                            }
                        }
                    }
                } else {
                    if upgrades.isEmpty { EmptyState(icon: "arrow.up.circle", title: "No upgrades wanted", message: "Mark a copy as \"wants upgrade\" from its holding.") }
                    ForEach(upgrades, id: \.uid) { h in
                        if let s = snap[h.cardKey] {
                            HStack(spacing: 12) {
                                CardImage(ref: s.ref).frame(width: 70)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(s.name).font(.pa(18, .heavy)).foregroundStyle(Theme.text)
                                    Text("\(s.lang.short) · \(s.setName) · #\(s.localId)").font(.pa(13)).foregroundStyle(Theme.secondary)
                                    Text("Have \(h.condition.rawValue) \(h.variantLabel) → want \(h.upgradeTarget.isEmpty ? "better" : h.upgradeTarget)")
                                        .font(.pa(14, .semibold)).foregroundStyle(Theme.accent)
                                }
                            }
                            .onTapGesture { app.open(s.ref) }
                        }
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Card-show mode")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

// MARK: - Collection quality center

struct QualityCenterView: View {
    @Environment(AppState.self) private var app
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]

    var body: some View {
        let live = holdings.filter { !$0.disposed }
        let snap = Dictionary(snapshots.map { ($0.cardKey, $0) }, uniquingKeysWith: { a, _ in a })
        let variantReview = live.filter(\.needsVariantReview)
        let unknownCondition = live.filter { $0.condition == .unknown }
        let ownedKeys = Set(live.map(\.cardKey))
        let noImage = snapshots.filter { ownedKeys.contains($0.cardKey) }.filter { if case .none = ImageResolver.source(key: $0.cardKey, base: $0.image) { return true }; return false }
        let noPrice = live.filter { h in snap[h.cardKey]?.price(h.variantRaw, currency: app.settings.currency) == nil }
        let missingSnapshot = live.filter { snap[$0.cardKey] == nil }
        let digital = live.filter { h in snap[h.cardKey].map { PhysicalPolicy.isDigital(setId: $0.setId, lang: $0.lang) } ?? false }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Things in your collection that need a decision from you. Nothing here is fixed automatically.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                section("Needs a variant", "Older entries were saved as a generic finish. Pick the exact edition and finish on the card page.", variantReview, snap)
                section("Condition unknown", "Set a condition so value and binder notes are right.", unknownCondition, snap)
                if !digital.isEmpty {
                    section("Digital cards (TCG Pocket)", "These came from an older version. Pocket cards are digital, so they are no longer listed in the catalog. They are kept until you remove them.", digital, snap)
                }
                section("No price for this variant", "The price source has no quote for the exact variant. The app does not borrow another variant's price.", noPrice, snap)
                if !missingSnapshot.isEmpty {
                    Text("\(missingSnapshot.count) lots have no saved card details. Open them once while online to refresh.")
                        .font(.pa(12)).foregroundStyle(Theme.coral)
                }
                group("No image source", "\(noImage.count)") {
                    ForEach(noImage.prefix(20), id: \.cardKey) { s in Button { app.open(s.ref) } label: { CardRow(ref: s.ref, qty: 0) }.buttonStyle(.plain) }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Quality center")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func section(_ title: String, _ help: String, _ items: [Holding], _ snap: [String: CardSnapshot]) -> some View {
        group(title, "\(items.count)") {
            Text(help).font(.pa(12)).foregroundStyle(Theme.secondary)
            ForEach(items.prefix(30), id: \.uid) { h in
                if let s = snap[h.cardKey] {
                    Button { app.open(s.ref) } label: { CardRow(ref: s.ref, qty: h.quantity) }.buttonStyle(.plain)
                }
            }
        }
    }

    private func group<C: View>(_ title: String, _ count: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.pa(16, .bold)).foregroundStyle(Theme.text)
                Spacer()
                Text(count).font(.pa(14, .heavy)).monospacedDigit()
                    .foregroundStyle(count == "0" ? Theme.green : Theme.accent)
            }
            content()
        }
        .padding(12).background(Theme.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Upgrade tracking

struct UpgradesView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]

    var body: some View {
        let snap = Dictionary(snapshots.map { ($0.cardKey, $0) }, uniquingKeysWith: { a, _ in a })
        let wanted = holdings.filter { $0.upgradeWanted && !$0.disposed }
        let candidates = holdings.filter { !$0.upgradeWanted && !$0.disposed && [Condition.lp, .mp, .hp, .damaged].contains($0.condition) }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Copies you want to replace with a better one.").font(.pa(13)).foregroundStyle(Theme.secondary)
                if wanted.isEmpty { EmptyState(icon: "arrow.up.circle", title: "Nothing marked yet", message: "Mark below, or from a holding on any card page.") }
                ForEach(wanted, id: \.uid) { h in
                    if let s = snap[h.cardKey] {
                        HStack {
                            Button { app.open(s.ref) } label: { CardRow(ref: s.ref, qty: h.quantity) }.buttonStyle(.plain)
                            Button { h.upgradeWanted = false; h.updatedAt = Date(); try? ctx.save() } label: { Image(systemName: "xmark.circle") }
                                .accessibilityLabel("Stop tracking upgrade")
                        }
                        Text("Have \(h.condition.rawValue) · \(h.variantLabel)\(h.upgradeTarget.isEmpty ? "" : " → \(h.upgradeTarget)")")
                            .font(.pa(12)).foregroundStyle(Theme.secondary)
                    }
                }
                if !candidates.isEmpty {
                    Text("Played copies you could upgrade").font(.pa(16, .bold)).foregroundStyle(Theme.text).padding(.top, 6)
                    ForEach(candidates.prefix(40), id: \.uid) { h in
                        if let s = snap[h.cardKey] {
                            HStack {
                                CardRow(ref: s.ref, qty: h.quantity)
                                Button("Track") { h.upgradeWanted = true; h.upgradeTarget = "NM"; h.updatedAt = Date(); try? ctx.save() }
                                    .buttonStyle(SecondaryButtonStyle()).frame(width: 90)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Upgrades")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Missing-card planner

struct StartedSet: Hashable { let key: String; let name: String; let count: Int }

struct MissingCardPlannerView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var ctx
    @Query private var holdings: [Holding]
    @Query private var snapshots: [CardSnapshot]
    @State private var selected: String?
    @State private var set: SetDetail?
    @State private var error: String?
    @State private var message: String?

    var body: some View {
        let own = Ownership(holdings)
        let owned = snapshots.filter { own.owns($0.cardKey) }
        let started = Dictionary(grouping: owned, by: { "\($0.langRaw)|\($0.setId)" })
            .map { StartedSet(key: $0.key, name: $0.value.first?.setName ?? $0.key, count: $0.value.count) }
            .sorted { $0.count > $1.count }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Pick a set you have started. The planner lists what is missing so you can add it to your wishlist in one go.")
                    .font(.pa(13)).foregroundStyle(Theme.secondary)
                if started.isEmpty { EmptyState(icon: "map", title: "No sets started", message: "Add a card first; sets you have started show up here.") }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(started, id: \.key) { s in
                            Button { Task { await pick(s.key) } } label: {
                                Text("\(s.name) · \(s.count)").font(.pa(13, .semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .foregroundStyle(selected == s.key ? Theme.onAccent : Theme.text)
                                    .background(selected == s.key ? Theme.accent : Theme.panel, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let error { ErrorBanner(message: error) }
                if let set, let key = selected, let lang = CardLang(rawValue: String(key.split(separator: "|").first ?? "en")) {
                    let refs = (set.cards ?? []).map { CardRef(lang: lang, brief: $0, setName: set.name) }.physicalOnly()
                    let missing = refs.filter { !own.owns($0.key) }
                    HStack {
                        Text("\(refs.count - missing.count)/\(refs.count) · \(missing.count) missing").font(.pa(15, .bold)).foregroundStyle(Theme.text)
                        Spacer()
                        Button("Add all to wishlist") {
                            let w = CollectionOps.wishlist(in: ctx)
                            for r in missing { CollectionOps.add(r, to: w, in: ctx) }
                            message = "Added \(missing.count) cards to your wishlist (existing entries kept)."
                        }
                        .buttonStyle(SecondaryButtonStyle()).frame(width: 190)
                        .disabled(missing.isEmpty)
                    }
                    if let message { Text(message).font(.pa(12)).foregroundStyle(Theme.green) }
                    ForEach(missing) { r in Button { app.open(r) } label: { CardRow(ref: r, qty: 0) }.buttonStyle(.plain) }
                }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Missing-card planner")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ key: String) async {
        selected = key; set = nil; error = nil; message = nil
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let lang = CardLang(rawValue: parts[0]) else { return }
        do { set = try await CatalogAPI.shared.set(lang, parts[1]) } catch { self.error = error.localizedDescription }
    }
}
